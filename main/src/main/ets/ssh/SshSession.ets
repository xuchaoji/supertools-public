import ssh from 'libsshterm.so';
import { preferences } from '@kit.ArkData';
import { SshConnect } from './SshStore';

interface WireEvent {
  type: string;
  data: string;
}

let nextId = Date.now();

@ObservedV2
export class SshSession {
  readonly id: number = ++nextId;
  readonly target: SshConnect;
  private pending: SshConnect | null;
  private pins: preferences.Preferences;
  private pinKey: string;
  private serial: number = 0;
  private chunks: string[] = [];
  private bytes: number = 0;
  @Trace state: string = 'connecting';
  @Trace message: string = '正在建立安全连接…';
  @Trace fingerprint: string = '';
  @Trace previous: string = '';
  @Trace output: string = '';

  constructor(config: SshConnect, pins: preferences.Preferences) {
    this.pins = pins;
    this.pinKey = `[${config.host.toLowerCase()}]:${config.port}`;
    this.target = { host: config.host, port: config.port, user: config.user, label: config.label, key: '', password: '' };
    this.pending = config;
    try {
      ssh.start(this.id, config.host, config.port);
    } catch (e) {
      this.close('无法建立连接，请检查地址和端口');
    }
  }

  private pin(): string {
    const value = this.pins.getSync(this.pinKey, '');
    if (typeof value !== 'string') throw new Error('Invalid host key record');
    return value;
  }

  private authenticate(): void {
    const config = this.pending;
    if (!config || this.state === 'closed' || this.pin() !== this.fingerprint) {
      this.close('主机指纹记录已变化，请重新连接');
      return;
    }
    this.pending = null;
    this.state = 'auth';
    this.message = '正在认证并打开终端…';
    ssh.auth(this.id, config.user, config.password, config.key);
  }

  async trust(): Promise<void> {
    if (this.state !== 'verify') return;
    this.state = 'saving';
    this.message = '正在保存已核对的指纹…';
    try {
      if (this.pin() !== this.previous) {
        this.close('另一会话已修改主机记录，请重新连接');
        return;
      }
      this.pins.putSync(this.pinKey, this.fingerprint);
      await this.pins.flush();
      if (this.state === 'saving') this.authenticate();
    } catch (e) {
      this.close('主机记录保存或认证失败');
    }
  }

  read(): void {
    if (this.state === 'closed') return;
    let changed = false;
    try {
      for (let i = 0; i < 12; i++) {
        const raw: string = ssh.poll(this.id);
        if (!raw) break;
        const ev = JSON.parse(raw) as WireEvent;
        if (ev.type === 'fingerprint' && this.state === 'connecting') {
          if (!/^SHA256:[A-Za-z0-9+/]{43}=?$/.test(ev.data)) throw new Error('Invalid fingerprint');
          this.fingerprint = ev.data;
          this.previous = this.pin();
          if (this.previous === ev.data) {
            this.authenticate();
          } else {
            this.state = 'verify';
            this.message = this.previous ? '警告：主机指纹发生变化' : '首次连接，请核实服务器身份';
          }
        } else if (ev.type === 'ready' && this.state === 'auth') {
          this.state = 'ready';
          this.message = '已连接';
        } else if (ev.type === 'truncated' && this.state === 'ready') {
          this.chunks = [];
          this.bytes = 0;
          this.serial++;
          changed = true;
        } else if (ev.type === 'data' && this.state === 'ready') {
          const chunk = `${this.serial++}:${ev.data}`;
          this.chunks.push(chunk);
          this.bytes += chunk.length;
          while (this.chunks.length > 1 && (this.bytes > 262144 || this.chunks.length > 512)) {
            this.bytes -= this.chunks.shift()!.length;
          }
          changed = true;
        } else if (ev.type === 'error' || ev.type === 'closed') {
          this.close(ev.data || '连接已关闭');
          return;
        } else {
          this.close('会话状态异常，请重新连接');
          return;
        }
      }
      if (changed) this.output = this.chunks.join(',');
    } catch (e) {
      this.close('无法处理 SSH 会话，请检查连接或本机存储');
    }
  }

  send(text: string): void {
    if (this.state !== 'ready') return;
    try { ssh.write(this.id, text); } catch (e) { this.close('终端写入失败'); }
  }

  resize(cols: number, rows: number): void {
    if (this.state !== 'ready') return;
    try { ssh.resize(this.id, cols, rows); } catch (e) { this.close('终端尺寸更新失败'); }
  }

  close(message: string = '已断开'): void {
    if (this.state === 'closed') return;
    this.state = 'closed';
    this.message = message;
    this.pending = null;
    this.output = '';
    this.chunks = [];
    try { ssh.close(this.id); } catch (e) { /* already released */ }
  }
}
