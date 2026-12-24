import { common } from '@kit.AbilityKit';
import { BackgroundServiceManager } from '../utils/BackgroundServiceManager';
import { ProxyConfig, ProxySession } from './Models';
import { Archive, sanitize } from './Archive';
import { ProxyEngine } from './Engine';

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

  async start(config: ProxyConfig): Promise<void> {
    if (this.starting || this.running) throw new Error('代理正在运行或启动中');
    if (!this.ready) throw new Error('请先打开网络抓包面板');
    const include = domains(config.include);
    const exclude = domains(config.exclude);
    config.block = domains(config.block).join(',');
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

  async importHar(): Promise<void> {
    if (!this.archive) throw new Error('尚未初始化');
    const rows = await this.archive.importHar();
    this.merge(rows);
    this.schedule();
  }

  async exportHar(): Promise<void> {
    if (!this.archive) throw new Error('尚未初始化');
    await this.archive.exportHar(this.sessions);
  }
}

export const controller: ProxyController = new ProxyController();
