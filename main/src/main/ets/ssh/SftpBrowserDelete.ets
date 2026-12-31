import { absolute, BrowserChannel, FileEntry, FileMeta, isLink, joinPath, validName } from './SftpBrowser';

export interface Removal {
  path: string;
  directory: boolean;
  meta: FileMeta;
}

function sameItem(a: FileMeta, b: FileMeta, directory: boolean, listing: boolean = false): boolean {
  // Removing children changes their parent's size and mtime, but not its ownership or type.
  return a.mode === b.mode && a.uid === b.uid && a.gid === b.gid &&
    (directory || (a.size === b.size && a.mtime === b.mtime &&
      (a.link === b.link || (listing && isLink(a) && isLink(b)))));
}

/** Read-only preview first. Never turn an unreviewed directory entry into an operation. */
export class DeletePlan {
  readonly actions: Removal[] = [];
  private seen: Set<string> = new Set<string>();
  private channel: BrowserChannel;
  private base: string;
  private parents: Map<string, FileMeta> = new Map<string, FileMeta>();
  completed: number = 0;
  stopped: boolean = false;

  constructor(channel: BrowserChannel, base: string) {
    this.channel = channel;
    this.base = base;
  }

  private check(): void {
    if (this.stopped) throw new Error('已停止删除任务');
  }

  async plan(items: FileEntry[]): Promise<void> {
    if (!this.base || absolute(this.base) !== this.base || !items.length || items.length > 200) {
      throw new Error('请在有效目录中选择 1 至 200 项');
    }
    const meta = (await this.channel.request('stat', this.base)).meta;
    if (isLink(meta) || (meta.mode & 0xf000) !== 0x4000) throw new Error('当前路径已变化，请刷新');
    this.parents.set(this.base, meta);
    for (const item of items) await this.scan(this.base, item, 1);
  }

  private async scan(folder: string, item: FileEntry, depth: number): Promise<void> {
    this.check();
    if (depth > 16 || this.seen.size >= 200) throw new Error('删除范围超过 200 项或 16 层，请分批处理');
    const path = joinPath(folder, item.name);
    if (path === '/' || absolute(path) !== path || this.seen.has(path)) throw new Error('已阻止不安全或重复路径');
    this.seen.add(path);
    const meta = (await this.channel.request('stat', path)).meta;
    const type = meta.mode & 0xf000;
    const directory = type === 0x4000 && !isLink(meta);
    if (!sameItem(item, meta, directory, true) || item.dir !== directory ||
      (!directory && type !== 0x8000 && type !== 0xa000)) throw new Error('文件已变化或类型不支持，请刷新');
    if (directory) {
      this.parents.set(path, meta);
      const result = await this.channel.request('list', path);
      if (result.path !== path || result.skipped || !Array.isArray(result.entries) ||
        result.entries.some((entry: FileEntry) => !validName(entry.name))) {
        throw new Error('目录含未能安全列出的项目或路径已改变，未执行删除');
      }
      for (const child of result.entries) await this.scan(path, child, depth + 1);
    }
    this.actions.push({ path: path, directory: directory, meta: meta });
  }

  // SFTP v3 has no unlinkat. Recheck the resolved parent and its path components immediately before mutation.
  async execute(progress: (done: number) => void): Promise<void> {
    for (const action of this.actions) {
      this.check();
      if (action.path === '/' || !this.seen.has(action.path)) throw new Error('无效的删除目标');
      const parts = action.path.slice(1).split('/');
      let parent = '/';
      for (let i = 0; i < parts.length - 1; i++) {
        this.check();
        parent = joinPath(parent, parts[i]);
        const meta = (await this.channel.request('stat', parent)).meta;
        const expected = this.parents.get(parent);
        if (isLink(meta) || (meta.mode & 0xf000) !== 0x4000 || (expected && !sameItem(expected, meta, true))) {
          throw new Error('父目录已改变，删除已停止');
        }
      }
      const current = (await this.channel.request('stat', action.path)).meta;
      if (!sameItem(current, action.meta, action.directory)) throw new Error('检测到文件变化，删除已停止');
      this.check();
      await this.channel.request(action.directory ? 'rmdir' : 'unlink', action.path);
      this.completed++;
      progress(this.completed);
    }
  }
}
