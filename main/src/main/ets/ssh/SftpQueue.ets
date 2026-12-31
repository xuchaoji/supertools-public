import { fileIo as fs } from '@kit.CoreFileKit';
import ssh from 'libsshterm.so';
import { util } from '@kit.ArkTS';
import { absolute, BrowserChannel, FileReply } from './SftpBrowser';
import { SyncBaseline, SyncNode } from './SftpSync';
import { PreferencesUtil } from '@pura/harmony-utils';

interface SavedTransfer {
  remote: string;
  uri: string;
  download: boolean;
  staging: string;
  resumable: boolean;
}
interface SavedBatch { at: number; scope: string; items: SavedTransfer[]; }

interface TransferProgress {
  done: number;
  total: number;
  control: number;
}

export interface TransferSession {
  id: number;
  state: string;
  message: string;
  read(): void;
  close(): void;
}

@ObservedV2
export class TransferItem {
  readonly remote: string;
  readonly uri: string;
  readonly download: boolean;
  readonly staging: string;
  resumable: boolean = false;
  directory: boolean = false;
  tree: boolean = false;
  overwrite: boolean = false;
  expectedLocal?: SyncNode;
  expectedRemote?: SyncNode;
  localStaging: string = '';
  @Trace state: string = '等待中';
  @Trace error: string = '';
  @Trace done: number = 0;
  @Trace total: number = 0;
  @Trace speed: number = 0;
  constructor(remote: string, uri: string, download: boolean, previous: string = '') {
    this.remote = remote;
    this.uri = uri;
    this.download = download;
    this.staging = previous || (download ? remote : remote.slice(0, remote.lastIndexOf('/') + 1) + '.sftp-u' +
      util.generateRandomUUID(true).replace(/-/g, '').toLowerCase() + '.part');
  }
}

// One consumer of native sftpPoll per session. The queue survives closing the browser.
@ObservedV2
export class SftpQueue {
  @Trace dedicated: boolean = false;
  @Trace isolated: boolean = false;
  @Trace canIsolate: boolean = false;
  private factory: (() => Promise<TransferSession>) | null = null;
  private secondary: TransferSession | null = null;
  private poller: number = -1;
  private transferId: number = 0;

  allowIndependent(factory: () => Promise<TransferSession>): void {
    this.factory = factory;
    this.canIsolate = true;
  }

  private releaseSecondary(): void {
    if (this.poller !== -1) clearInterval(this.poller);
    this.poller = -1;
    if (this.secondary) {
      this.channel.close();
      this.secondary.close();
      this.secondary = null;
      this.channel = new BrowserChannel(this.id);
    }
    this.transferId = this.id;
    this.isolated = false;
  }

  private async openSecondary(): Promise<void> {
    if (!this.factory || this.closed || this.cancelAll) throw new Error('独立传输不可用');
    const session = await this.factory();
    if (this.closed || this.cancelAll) { session.close(); throw new Error('已取消'); }
    this.secondary = session;
    const until = Date.now() + 45000;
    while (session.state !== 'ready') {
      if (this.closed || this.cancelAll || Date.now() > until) throw new Error('独立传输连接已停止或超时');
      if (session.state === 'closed') throw new Error(session.message || '独立传输已断开');
      if (session.state === 'challenge' || session.state === 'verify') throw new Error('需要交互认证，请关闭独立传输');
      await new Promise<void>((resolve) => { setTimeout(() => resolve(), 100); });
      if (this.closed || this.cancelAll) throw new Error('已取消');
      session.read();
    }
    this.channel.close();
    this.channel = new BrowserChannel(session.id);
    this.transferId = session.id;
    this.isolated = true;
    this.poller = setInterval(() => { if (session.state !== 'closed') session.read(); }, 250);
  }
  private baselineKey: string = '';
  private baseline?: SyncBaseline;

  remember(key: string, left: SyncNode[], right: SyncNode[]): void {
    this.baselineKey = key;
    this.baseline = { left: left.slice(), right: right.slice() };
  }

  previous(key: string): SyncBaseline | undefined {
    return key === this.baselineKey ? this.baseline : undefined;
  }
  @Trace items: TransferItem[] = [];
  @Trace running: boolean = false;
  @Trace current: number = -1;
  @Trace summary: string = '';
  private id: number;
  private channel: BrowserChannel;
  private closed: boolean = false;
  private cancelAll: boolean = false;
  private timer: number = -1;
  private started: boolean = false;
  constructor(id: number) {
    this.id = id;
    this.transferId = id;
    this.channel = new BrowserChannel(id);
  }

  private scope: string = '';
  private stamp: number = 0;
  private static writers: Map<string, number> = new Map<string, number>();
  @Trace recoveryNotice: string = '';

  private storageKey(): string {
    let hash = 0;
    for (let i = 0; i < this.scope.length; i++) hash = (hash * 31 + this.scope.charCodeAt(i)) | 0;
    return `ssh.transfer.v3.${hash}`;
  }

  private safeRecord(row: SavedTransfer): boolean {
    if (typeof row.uri !== 'string' || !/^file:\/\/[^/]+\//.test(row.uri) || row.uri.length > 8192 ||
      /[?#\\\x00-\x1f]/.test(row.uri) || typeof row.remote !== 'string' || !row.remote || row.remote === '/' ||
      absolute(row.remote) !== row.remote || typeof row.staging !== 'string' || typeof row.download !== 'boolean' ||
      typeof row.resumable !== 'boolean') return false;
    const dir = row.remote.slice(0, row.remote.lastIndexOf('/') + 1);
    return row.download ? row.staging === row.remote : row.staging.startsWith(dir) &&
      /^\.sftp-u[0-9a-f]{32}\.part$/.test(row.staging.slice(dir.length));
  }

  persist(): void {
    if (!this.scope || !this.stamp || this.closed || SftpQueue.writers.get(this.scope) !== this.id) return;
    const pending: SavedTransfer[] = [];
    for (const item of this.items) {
      if (item.state === '已完成' || item.state === '已取消' || item.state === '取消中' || item.overwrite || item.tree || item.directory) continue;
      const row: SavedTransfer = { remote: item.remote, uri: item.uri, download: item.download,
        staging: item.staging, resumable: item.resumable };
      if (this.safeRecord(row)) pending.push(row);
    }
    const saved: SavedBatch = { at: this.stamp, scope: this.scope, items: pending };
    try {
      const raw = JSON.stringify(saved);
      const oversized = pending.length > 100 || raw.length > 18000;
      PreferencesUtil.putSync(this.storageKey(), !pending.length || oversized ? '' : raw);
      this.recoveryNotice = oversized ? '任务信息过大，仅保留在内存' : '';
    } catch (_) { this.recoveryNotice = '本机任务快照写入失败'; }
  }

  restorePersisted(scope: string): boolean {
    if (this.closed || this.running || !scope) return false;
    this.scope = scope;
    if (SftpQueue.writers.has(scope)) return false;
    if (this.items.length) return false;
    try {
      const raw: string = PreferencesUtil.getStringSync(this.storageKey(), '');
      if (!raw || raw.length > 18000) return false;
      const saved = JSON.parse(raw) as SavedBatch;
      if (saved.scope !== scope) return false;
      if (!Number.isSafeInteger(saved.at) || saved.at > Date.now() || Date.now() - saved.at > 7 * 86400000 ||
        !Array.isArray(saved.items) || !saved.items.length || saved.items.length > 100 ||
        !saved.items.every((row: SavedTransfer) => this.safeRecord(row))) {
        PreferencesUtil.putSync(this.storageKey(), '');
        return false;
      }
      const items = saved.items.map((row: SavedTransfer): TransferItem => {
        const item = new TransferItem(row.remote, row.uri, row.download, row.staging);
        item.resumable = row.resumable;
        item.state = '等待手动恢复';
        return item;
      });
      this.restore(items);
      this.recoveryNotice = '请核对原路径。授权过期时需通过选择器重新授权相同文件。';
      return true;
    } catch (_) { return false; }
  }

  forget(): void {
    if (this.running) return;
    if (this.scope) {
      try { PreferencesUtil.putSync(this.storageKey(), ''); }
      catch (_) { this.recoveryNotice = '清除快照失败'; return; }
    }
    this.stamp = 0;
    this.items = [];
    this.summary = '';
    this.recoveryNotice = '';
  }

  snapshot(): TransferItem[] {
    return this.items.filter((t: TransferItem) => !t.overwrite && t.state !== '已完成').map((item: TransferItem) => {
      const pending = new TransferItem(item.remote, item.uri, item.download, item.staging);
      pending.directory = item.directory;
      pending.tree = item.tree;
      pending.resumable = item.resumable;
      pending.state = '连接中断';
      return pending;
    });
  }

  restore(pending: TransferItem[]): void {
    if (!this.running && !this.items.length && pending.length) {
      this.items = pending;
      this.summary = `有 ${pending.length} 项等待手动恢复`;
    }
  }

  close(): void {
    this.persist();
    if (SftpQueue.writers.get(this.scope) === this.id) SftpQueue.writers.delete(this.scope);
    this.closed = true;
    this.releaseSecondary();
    this.channel.close();
    this.clearTimer();
    this.items = [];
  }

  private clearTimer(): void {
    if (this.timer !== -1) clearInterval(this.timer);
    this.timer = -1;
  }

  control(command: number): void {
    if (this.closed || !this.running || this.current < 0) return;
    if (command === 2) this.cancelAll = true;
    const item = this.items[this.current];
    try {
      if (this.started && ssh.transferControl(this.transferId, command)) {
        item.state = command === 2 ? '取消中' : command === 1 ? '已暂停' : '传输中';
        item.speed = 0;
      }
    } catch (_) { item.error = '控制失败，请核对连接'; }
  }

  private monitor(item: TransferItem): void {
    let last = Date.now();
    let bytes = 0;
    this.timer = setInterval(() => {
      try {
        const raw: string = ssh.transferStatus(this.transferId);
        if (!raw) return;
        const progress = JSON.parse(raw) as TransferProgress;
        item.done = progress.done;
        item.total = progress.total;
        const now = Date.now();
        if (now - last >= 800 || progress.control !== 0) {
          item.speed = progress.control === 0 ? Math.max(0, (item.done - bytes) * 1000 / (now - last)) : 0;
          last = now;
          bytes = item.done;
        }
      } catch (_) { /* The completion poll reports disconnection. */ }
    }, 300);
  }

  private async checkTarget(item: TransferItem): Promise<void> {
    if (!item.overwrite) return;
    const left = item.expectedLocal;
    const right = item.expectedRemote;
    if (!left || !right || left.path !== item.uri || right.path !== item.remote) throw new Error('缺少预览信息，已拒绝覆盖');
    const local = await fs.lstat(item.uri);
    const remote = (await this.channel.request('stat', item.remote)).meta;
    if (!local.isFile() || local.size !== left.size || local.mtime !== left.mtime ||
      (remote.mode & 0xf000) !== 0x8000 || remote.size !== right.size || remote.mtime !== right.mtime ||
      this.closed || this.cancelAll) throw new Error('两侧文件已变化或操作取消，请重新对比');
  }

  private async execute(item: TransferItem): Promise<void> {
    item.state = '准备中';
    await this.checkTarget(item);
    if (item.directory) {
      if (item.download) await fs.mkdir(item.uri, false);
      else await this.channel.request('mkdir', item.remote);
      item.state = '已完成';
      return;
    }
    let mode = item.download ? (item.resumable ? fs.OpenMode.READ_WRITE : fs.OpenMode.WRITE_ONLY) : fs.OpenMode.READ_ONLY;
    if (item.tree) {
      mode |= fs.OpenMode.NOFOLLOW;
      if (item.download && !item.resumable && !item.overwrite) {
        if (await fs.access(item.uri)) throw new Error('本地目标已存在，未覆盖');
        mode |= fs.OpenMode.CREATE;
      } else if (!(await fs.lstat(item.uri)).isFile()) throw new Error('本地文件类型已改变');
      if (this.closed || this.cancelAll) throw new Error('已取消');
    }
    const destination = item.download && item.overwrite ? this.localStaging(item) : item.uri;
    if (item.download && item.overwrite) {
      mode = fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.NOFOLLOW;
      if (await fs.access(destination)) throw new Error('临时位置已存在，未覆盖本机文件');
    }
    const file = await fs.open(destination, mode);
    let request: Promise<FileReply>;
    try {
      if (this.closed || this.cancelAll) throw new Error('已取消');
      if (item.download && (!item.resumable || item.overwrite) && (await fs.stat(file.fd)).size !== 0) {
        throw new Error('保存位置已有文件，未覆盖');
      }
      if (this.closed || this.cancelAll) throw new Error('已取消');
      request = this.channel.request(item.download ? 'download' : 'upload', item.staging, item.resumable ? 'resume' : '', file.fd);
      item.resumable = true;
      if (!item.tree) this.persist();
    } finally {
      try { fs.closeSync(file); } catch (_) { /* Native owns a duplicate. */ }
    }
    this.started = true;
    item.state = '传输中';
    this.monitor(item);
    try {
      try { await request; } catch (e) {
        if (item.download && item.overwrite) { try { await fs.unlink(destination); } catch (_) {} }
        throw new Error((e as Error).message || '操作失败');
      }
      if (!item.download) {
        this.started = false;
        item.state = '提交中';
        if (this.closed || this.cancelAll) {
          try { await this.channel.request('unlink', item.staging); } catch (_) { /* Do not delete an unverified name. */ }
          throw new Error('已停止');
        }
        await this.checkTarget(item);
        await this.channel.request(item.overwrite ? 'replace' : 'rename', item.staging, item.remote);
      }
      if (item.download && item.overwrite) {
        await this.checkTarget(item);
        await fs.rename(destination, item.uri);
      }
      item.done = item.total;
      item.state = '已完成';
    } finally {
      this.clearTimer();
      this.started = false;
      item.speed = 0;
    }
  }

  private localStaging(item: TransferItem): string {
    if (!item.localStaging) item.localStaging = item.uri.slice(0, item.uri.lastIndexOf('/') + 1) +
      '.sftp-d' + util.generateRandomUUID(true).replace(/-/g, '').toLowerCase() + '.part';
    return item.localStaging;
  }

  retry(): void {
    if (this.closed || this.running) return;
    const batch = this.items.filter((item: TransferItem) => !item.overwrite && item.state !== '已完成');
    for (const item of batch) {
      item.error = '';
      item.done = 0;
      item.total = 0;
      item.state = '等待中';
    }
    this.run(batch);
  }

  async run(batch: TransferItem[]): Promise<void> {
    if (this.closed || this.running || !batch.length) return;
    this.stamp = Date.now();
    if (this.scope && batch.some((t: TransferItem) => !t.overwrite && !t.tree && t.uri.startsWith('file://'))) {
      SftpQueue.writers.set(this.scope, this.id);
    } else if (SftpQueue.writers.get(this.scope) === this.id) SftpQueue.writers.delete(this.scope);
    this.items = batch;
    this.persist();
    this.cancelAll = false;
    this.running = true;
    this.summary = '';
    let done = 0;
    try {
      if (this.dedicated && this.factory && batch.every((t: TransferItem) => !t.tree && !t.overwrite && !t.directory)) {
        this.current = 0;
        batch[0].state = '独立连接中';
        try { await this.openSecondary(); }
        catch (e) {
          for (const task of batch) {
            task.state = this.cancelAll ? '已取消' : '失败';
            task.error = (e as Error).message || '无法打开独立连接，请核对主机';
          }
          return;
        }
      }
      for (let i = 0; i < batch.length; i++) {
        if (this.closed) return;
        const item = batch[i];
        if (this.cancelAll) { item.state = '已取消'; continue; }
        this.current = i;
        try {
          try { await this.execute(item); }
          catch (failure) {
            if (!this.isolated || !this.secondary || this.closed || this.cancelAll || item.state !== '传输中') {
              throw new Error((failure as Error).message || '操作失败');
            }
            this.secondary.read();
            if (this.secondary.state !== 'closed' || !/连接中断|连接已关闭|操作超时|连接断开/.test(this.secondary.message)) {
              throw new Error((failure as Error).message || '操作失败');
            }
            this.releaseSecondary();
            item.state = '重新连接中';
            try { await this.openSecondary(); }
            catch (e) { throw new Error((e as Error).message || '重连失败'); }
            await this.execute(item);
          }
          done++;
          this.persist();
        } catch (e) {
          const connectionLost = item.state === '重新连接中' || this.secondary?.state === 'closed';
          item.state = this.cancelAll ? '已取消' : '失败';
          // A failed parent must never fall through into an existing directory.
          item.error = ((e as Error).message || '本地文件不可用') +
            (!item.download && (!item.tree || item.directory) ? ` · 临时位置 ${item.staging}` : '');
          if (connectionLost && !this.cancelAll) {
            for (let j = i + 1; j < batch.length; j++) batch[j].state = '等待手动恢复';
            break;
          }
          if (item.tree) this.cancelAll = true;
        }
      }
    } finally {
      this.releaseSecondary();
      this.current = -1;
      this.summary = `已完成 ${done} / ${batch.length}`;
      this.running = false;
      this.persist();
    }
  }
}
