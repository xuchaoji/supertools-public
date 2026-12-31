import { fileIo as fs } from '@kit.CoreFileKit';
import { absolute, BrowserChannel, isLink, joinPath, plain, validName } from './SftpBrowser';
import { TransferItem } from './SftpQueue';

// Build the entire plan before creating anything. Both roots are new directories.
export class SftpTree {
  readonly tasks: TransferItem[] = [];
  bytes: number = 0;
  folders: number = 0;
  stopped: boolean = false;
  private channel: BrowserChannel;
  private paths: Set<string> = new Set<string>();

  constructor(channel: BrowserChannel) { this.channel = channel; }

  private check(depth: number): void {
    if (this.stopped) throw new Error('扫描已取消');
    if (depth > 32 || this.tasks.length >= 2048) throw new Error('目录超过 32 层或 2048 项，请分批处理');
  }

  private add(remote: string, local: string, download: boolean, directory: boolean, size: number): void {
    this.check(0);
    if (!Number.isSafeInteger(size) || size < 0 || !Number.isSafeInteger(this.bytes + size)) throw new Error('无法确定文件大小');
    const key = download ? local.normalize('NFC').toLowerCase() : remote;
    if (this.paths.has(key) || absolute(remote) !== remote || !local.startsWith('/')) throw new Error('包含冲突或不安全的路径');
    this.paths.add(key);
    const item = new TransferItem(remote, local, download);
    item.directory = directory;
    item.tree = true;
    item.total = size;
    this.tasks.push(item);
    this.bytes += size;
    if (directory) this.folders++;
  }

  async upload(local: string, remote: string, depth: number = 1): Promise<void> {
    this.check(depth);
    const info = await fs.lstat(local);
    if (!info.isDirectory()) throw new Error('本地来源不是普通目录');
    this.add(remote, local, false, true, 0);
    const names = await fs.listFile(local, { recursion: false, listNum: 2049 });
    if (names.length + this.tasks.length > 2048) throw new Error('目录过大，请分批处理');
    for (const name of names) {
      this.check(depth);
      const src = joinPath(local, name);
      const dest = joinPath(remote, name);
      const stat = await fs.lstat(src);
      if (stat.isDirectory()) await this.upload(src, dest, depth + 1);
      else if (stat.isFile()) this.add(dest, src, false, false, stat.size);
      else throw new Error('目录中有链接或特殊文件，未上传');
    }
  }

  async download(remote: string, local: string, depth: number = 1): Promise<void> {
    this.check(depth);
    const meta = (await this.channel.request('stat', remote)).meta;
    if (isLink(meta) || (meta.mode & 0xf000) !== 0x4000) throw new Error('远端目录已变化');
    const listing = await this.channel.request('list', remote);
    if (listing.path !== remote || listing.skipped) throw new Error('目录路径变化或存在不可用条目，未下载');
    this.add(remote, local, true, true, 0);
    for (const item of listing.entries) {
      this.check(depth);
      if (isLink(item) || !validName(item.name) || /[:*?"<>|]/.test(item.name) || item.name.endsWith('.')) {
        throw new Error('目录中有链接或本机不支持的文件名，未下载');
      }
      const src = joinPath(remote, item.name);
      const dest = joinPath(local, item.name);
      if (item.dir) await this.download(src, dest, depth + 1);
      else if (plain(item)) this.add(src, dest, true, false, item.size);
      else throw new Error('不支持下载特殊文件');
    }
  }
}
