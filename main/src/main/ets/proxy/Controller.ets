import { toolActivity } from '../model/ToolActivity';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { BackgroundServiceManager } from '../utils/BackgroundServiceManager';
import { ProxyConfig, ProxySession } from './Models';
import { Archive, sanitize } from './Archive';
import { ProxyEngine } from './Engine';
import { CertInfo, DebugCert, RULES, putAsset, readAsset, removeAsset } from './DebugCert';
import { validateDebug } from './DebugRules';
import { hostMatchesPattern, splitDomainRules, validDomainPattern } from './DomainRules';
import { debugReset } from 'libhdc_z.so';
import { util } from '@kit.ArkTS';

function ruleBytes(c: ProxyConfig): Uint8Array {
  // Never restore a LAN grant as a loopback grant after process restart.
  const values = [c.debugEnabled && !c.lan ? '1' : '0', c.debugHost, c.debugExclude, c.include, c.exclude, c.block];
  return new util.TextEncoder().encodeInto(JSON.stringify(values));
}

export function debugError(c: ProxyConfig): string {
  const error = validateDebug(c);
  if (error) return error;
  if ((c.debugEnabled || c.debugHost || c.debugExclude) && ruleBytes(c).length > 900) return '授权、排除与过滤规则合计过长，请精简至 900 字节以内';
  return '';
}

export function domains(text: string): string[] {
  const out = splitDomainRules(text);
  for (const item of out) {
    if (!validDomainPattern(item)) {
      throw new Error('域名格式无效，请用英文逗号或换行分隔，支持完整域名、*.example.com 或标签通配，不含协议、端口和路径');
    }
  }
  return out;
}

export function matchesDomain(host: string, list: string[]): boolean {
  return list.some((item: string) => hostMatchesPattern(host, item));
}

function weight(s: ProxySession): number {
  return s.requestBody.length + s.responseBody.length + s.requestHeaders.length + s.responseHeaders.length +
    s.url.length + s.error.length + s.frames.reduce((sum: number, f) => sum + f.text.length + 128, 0) + 512;
}

class ProxyController {
  private cert: DebugCert = new DebugCert();
  get certInfo(): CertInfo { return this.cert.info; }
  config: ProxyConfig = new ProxyConfig();
  sessions: ProxySession[] = [];
  running: boolean = false;
  paused: boolean = false;
  startedAt: number = 0;
  revision: number = 0;
  warning: string = '';
  private engine: ProxyEngine = new ProxyEngine();
  get diagnostics(): string { return this.running ? this.engine.diagnostics : ''; }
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
      }).then(() => this.restoreDebug());
    }
    await this.ready;
  }

  private requireIdle(): void {
    if (this.starting || this.running) throw new Error('代理正在运行或启动中');
    if (this.exportingCert) throw new Error('请等待证书或配置操作完成');
  }

  private async restoreDebug(): Promise<void> {
    try {
      await this.cert.load();
      const bytes = await readAsset(RULES);
      if (!bytes.length) return;
      const values = JSON.parse(util.TextDecoder.create('utf-8', { fatal: true }).decodeWithStream(bytes)) as string[];
      if (!Array.isArray(values) || values.length !== 6 || !values.every((v: string) => typeof v === 'string')) {
        throw new Error('rules');
      }
      const c = new ProxyConfig();
      // 现在默认同时监听局域网，重启后不自动恢复解密授权，避免把旧的仅回环授权扩大到同网设备。
      c.debugEnabled = false;
      c.debugHost = values[1];
      c.debugExclude = values[2];
      c.include = values[3];
      c.exclude = values[4];
      c.block = values[5];
      if (debugError(c)) throw new Error('rules');
      this.applyRules(c);
    } catch (_) {
      this.warning = '无法恢复 HTTPS 调试设置，解密已关闭，请检查安全存储';
    } finally {
      this.revision++;
    }
  }

  private applyRules(c: ProxyConfig): void {
    this.config.debugHost = c.debugHost;
    this.config.debugExclude = c.debugExclude;
    this.config.debugEnabled = c.debugEnabled;
    this.config.include = c.include;
    this.config.exclude = c.exclude;
    this.config.block = c.block;
  }

  async saveSettings(c: ProxyConfig): Promise<void> {
    this.requireIdle();
    const error = debugError(c);
    if (error) throw new Error(error);
    domains(c.include);
    domains(c.exclude);
    domains(c.block);
    this.exportingCert = true;
    try {
      await this.ready;
      const bytes = ruleBytes(c);
      if (bytes.length <= 900 && (c.debugHost || c.debugExclude || c.debugEnabled)) await putAsset(RULES, bytes);
      else if (this.config.debugHost || this.config.debugExclude || this.config.debugEnabled) await removeAsset(RULES);
      this.applyRules(c);
      this.config.lan = c.lan;
      this.config.clientIp = c.clientIp;
    } finally {
      this.exportingCert = false;
      this.revision++;
    }
  }

  async exportCertificate(context: common.UIAbilityContext): Promise<boolean> {
    this.requireIdle();
    this.exportingCert = true;
    try {
      await this.ready;
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [`SuperTools-Debug-${Date.now()}.cer`];
      const uris = await new picker.DocumentViewPicker(context).save(options);
      if (!uris || !uris.length) return false;
      const der = await this.cert.publicDer();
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
      await this.cert.markExported();
      return true;
    } finally {
      this.exportingCert = false;
      this.revision++;
    }
  }

  async renewCertificate(): Promise<void> {
    this.requireIdle();
    this.exportingCert = true;
    try {
      await this.ready;
      this.config.debugEnabled = false;
      if (this.config.debugHost || this.config.debugExclude) await putAsset(RULES, ruleBytes(this.config));
      else await removeAsset(RULES);
      await this.cert.renew();
    } finally {
      this.exportingCert = false;
      this.revision++;
    }
  }

  async resetCertificate(): Promise<void> {
    this.requireIdle();
    this.exportingCert = true;
    try {
      await this.ready;
      await removeAsset(RULES);
      this.config.debugEnabled = false;
      this.config.debugHost = '';
      this.config.debugExclude = '';
      await this.cert.destroy();
    } finally {
      this.exportingCert = false;
      this.revision++;
    }
  }

  async start(input: ProxyConfig): Promise<void> {
    this.requireIdle();
    if (!this.ready) throw new Error('请先打开网络抓包面板');
    const config = JSON.parse(JSON.stringify(input)) as ProxyConfig;
    const include = domains(config.include);
    const exclude = domains(config.exclude);
    const blocked = domains(config.block);
    config.block = blocked.join(',');
    const error = debugError(config);
    if (error) throw new Error(error);
    this.starting = true;
    const current = ++this.generation;
    try {
      await this.ready;
      if (current !== this.generation) return;
      this.warning = '';
      if (config.debugEnabled) {
        await this.cert.load(true);
        if (current !== this.generation) { debugReset(); return; }
        if (!this.certInfo.exported || this.certInfo.expires <= Date.now()) throw new Error('CA');
        this.warning = this.certInfo.warning;
      }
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
      this.publishStatus();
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
      if (config.debugEnabled && (!this.certInfo.exported || this.certInfo.expires <= Date.now())) {
        throw new Error(this.certInfo.warning || '请先导出当前 CA 并在测试客户端信任');
      }
      throw new Error('启动失败，请检查端口占用、监听地址和代理规则');
    } finally {
      this.starting = false;
    }
  }

  stop(): void {
    this.generation++;
    this.engine.stop();
    debugReset();
    this.running = false;
    this.paused = false;
    this.publishStatus();
    this.revision++;
    BackgroundServiceManager.setProxyActive(false);
    if (this.config.persist) this.writeHistory(false);
  }

  togglePause(): void {
    if (!this.running) return;
    this.paused = !this.paused;
    this.publishStatus();
    this.revision++;
  }

  private publishStatus(): void {
    toolActivity.proxy = this.running ? `${this.paused ? '已暂停' : '抓包中'} · ${this.sessions.length} 条` : '';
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
    this.publishStatus();
    this.revision++;
  }

  add(s: ProxySession): void {
    this.merge([sanitize(s)]);
    this.schedule();
  }

  clear(): void {
    this.clearedAt = Date.now();
    this.sessions = [];
    this.publishStatus();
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
