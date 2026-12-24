import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { BackgroundServiceManager } from '../utils/BackgroundServiceManager';
import { ProxyConfig, ProxySession } from './Models';
import { Archive, sanitize } from './Archive';
import { ProxyEngine } from './Engine';
import { checkDebugHost, prepareCert, resetCert } from './DebugCert';

export function debugError(host: string, lan: boolean, upstream: string): string {
  if (lan || upstream.trim()) return 'HTTPS 调试仅限本机，请选“仅本机”并清空上游主机';
  if (!checkDebugHost(host)) return '请填写单个公网域名，不含 IP、通配符、协议、端口或路径';
  return '';
}

export function domains(text: string): string[] {
  const out: string[] = [];
  for (const raw of text.split(/[,\n]/)) {
    const item = raw.trim().toLowerCase().replace(/^\*\./, '').replace(/\.$/, '');
    if (!raw.trim()) continue;
    if (!item || item.length > 253 || !item.split('.').every((label: string) =>
      /^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$/.test(label))) {
      throw new Error('域名格式无效，请用英文逗号或换行分隔，不含协议、端口和路径');
    }
    if (!out.includes(item)) out.push(item);
  }
  return out;
}

export function matchesDomain(host: string, list: string[]): boolean {
  const name = host.toLowerCase().replace(/:\d+$/, '').replace(/\.$/, '');
  return list.some((item: string) => name === item || name.endsWith('.' + item));
}

function weight(s: ProxySession): number {
  return s.requestBody.length + s.responseBody.length + s.requestHeaders.length + s.responseHeaders.length +
    s.url.length + s.error.length + s.frames.reduce((sum: number, f) => sum + f.text.length + 128, 0) + 512;
}

class ProxyController {
  config: ProxyConfig = new ProxyConfig();
  sessions: ProxySession[] = [];
  running: boolean = false;
  paused: boolean = false;
  startedAt: number = 0;
  revision: number = 0;
  warning: string = '';
  private engine: ProxyEngine = new ProxyEngine();
  private archive?: Archive;
  private ready?: Promise<void>;
  private saving: Promise<void> = Promise.resolve();
  private timer: number = -1;
  private generation: number = 0;
  private starting: boolean = false;
  private exportingCert: boolean = false;
  private clearedAt: number = -1;

  async init(context: common.UIAbilityContext): Promise<void> {
    if (!this.ready) {
      this.archive = new Archive(context);
      this.ready = this.archive.load().then((rows: ProxySession[]) => {
        this.config.persist = rows.length > 0;
        this.merge(rows);
      }).catch(() => {
        this.warning = '无法读取历史，请检查存储空间或清空历史';
        this.revision++;
      });
    }
    await this.ready;
  }

  private requireIdle(): void {
    if (this.starting || this.running) throw new Error('代理正在运行或启动中');
    if (this.exportingCert) throw new Error('请等待证书导出完成');
  }

  private certificate(host: string): ArrayBuffer {
    try {
      const der = prepareCert(host);
      if (!der.byteLength) throw new Error('空证书');
      return der;
    } catch (_) {
      throw new Error('无法准备调试证书，请检查域名或重置证书后重试');
    }
  }

  async exportCertificate(context: common.UIAbilityContext, host: string, lan: boolean, upstream: string): Promise<boolean> {
    this.requireIdle();
    const error = debugError(host, lan, upstream);
    if (error) throw new Error(error);
    this.exportingCert = true;
    try {
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [`SuperTools-Debug-${Date.now()}.cer`];
      const uris = await new picker.DocumentViewPicker(context).save(options);
      if (!uris || !uris.length) return false;
      const der = this.certificate(host);
      const file = await fs.open(uris[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        let offset = 0;
        while (offset < der.byteLength) {
          const count = await fs.write(file.fd, der.slice(offset));
          if (count <= 0) throw new Error('证书写入不完整');
          offset += count;
        }
        await fs.fsync(file.fd);
      } finally {
        await fs.close(file);
      }
      return true;
    } finally {
      this.exportingCert = false;
    }
  }

  resetCertificate(): void {
    this.requireIdle();
    resetCert();
    this.config.debugHost = '';
    this.revision++;
  }

  async start(input: ProxyConfig): Promise<void> {
    this.requireIdle();
    if (!this.ready) throw new Error('请先打开网络抓包面板');
    const config = JSON.parse(JSON.stringify(input)) as ProxyConfig;
    const include = domains(config.include);
    const exclude = domains(config.exclude);
    const blocked = domains(config.block);
    config.block = blocked.join(',');
    if (config.debugHost) {
      const error = debugError(config.debugHost, config.lan, config.upstreamHost);
      if (error) throw new Error(error);
      if ((include.length && !matchesDomain(config.debugHost, include)) || matchesDomain(config.debugHost, exclude) ||
        matchesDomain(config.debugHost, blocked)) {
        throw new Error('HTTPS 调试域名与记录范围或阻止规则冲突，请调整规则或关闭解密');
      }
      this.certificate(config.debugHost);
    }
    this.starting = true;
    const current = ++this.generation;
    try {
      await this.ready;
      if (current !== this.generation) return;
      this.warning = '';
      await this.engine.start(config, (s: ProxySession) => {
        if (current !== this.generation || this.paused || s.time <= this.clearedAt) return;
        if ((include.length && !matchesDomain(s.host, include)) || matchesDomain(s.host, exclude)) return;
        this.add(s);
      }, () => current === this.generation && !this.paused);
      if (current !== this.generation) {
        this.engine.stop();
        return;
      }
      const forget = this.config.persist && !config.persist;
      this.config = config;
      this.running = true;
      this.paused = false;
      this.startedAt = Date.now();
      this.revision++;
      if (forget) this.writeHistory(true);
      else if (config.persist) this.schedule();
      const background = await BackgroundServiceManager.setProxyActive(true);
      if (!background && current === this.generation) {
        this.warning = '未获得数据传输后台任务，切到后台可能中断代理';
        this.revision++;
      }
    } catch (e) {
      this.stop();
      throw new Error('启动失败，请检查端口占用、监听地址和代理规则');
    } finally {
      this.starting = false;
    }
  }

  stop(): void {
    this.generation++;
    this.engine.stop();
    this.running = false;
    this.paused = false;
    this.revision++;
    BackgroundServiceManager.setProxyActive(false);
    if (this.config.persist) this.writeHistory(false);
  }

  togglePause(): void {
    if (!this.running) return;
    this.paused = !this.paused;
    this.revision++;
  }

  private merge(front: ProxySession[]): void {
    const next: ProxySession[] = [];
    let size = 0;
    for (const s of front.concat(this.sessions)) {
      size += weight(s);
      if (next.length >= 300 || size > 6 * 1024 * 1024) break;
      next.push(s);
    }
    this.sessions = next;
    this.revision++;
  }

  add(s: ProxySession): void {
    this.merge([sanitize(s)]);
    this.schedule();
  }

  clear(): void {
    this.clearedAt = Date.now();
    this.sessions = [];
    this.revision++;
    this.writeHistory(true);
  }

  toggleFavorite(id: string): void {
    const s = this.sessions.find((row: ProxySession) => row.id === id);
    if (s) {
      s.favorite = !s.favorite;
      this.revision++;
      this.schedule();
    }
  }

  private schedule(): void {
    if (this.timer >= 0 || !this.config.persist) return;
    this.timer = setTimeout(() => this.writeHistory(false), 1200);
  }

  private writeHistory(erase: boolean): void {
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1;
    const storage = this.archive;
    if (!storage) return;
    this.saving = this.saving.then(async () => {
      await storage.save(erase || !this.config.persist ? [] : this.sessions);
    }).catch(() => {
      this.warning = erase ? '历史清除失败，请重试' : '保存历史失败，请检查存储空间';
      this.revision++;
    });
  }

  async importHar(context: common.UIAbilityContext): Promise<void> {
    if (!this.archive) throw new Error('尚未初始化');
    const rows = await this.archive.importHar(context);
    this.merge(rows);
    this.schedule();
  }

  async exportHar(context: common.UIAbilityContext): Promise<void> {
    if (!this.archive) throw new Error('尚未初始化');
    await this.archive.exportHar(this.sessions, context);
  }
}

export const controller: ProxyController = new ProxyController();
