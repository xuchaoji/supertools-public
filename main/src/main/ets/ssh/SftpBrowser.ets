import { PreferencesUtil } from '@pura/harmony-utils';
import ssh from 'libsshterm.so';

export interface FileMeta {
  mode: number;
  uid: number;
  gid: number;
  mtime: number;
  size: number;
  link: string;
}

export interface FileEntry extends FileMeta {
  name: string;
  dir: boolean;
}

export interface FileReply {
  error: string;
  path: string;
  entries: FileEntry[];
  meta: FileMeta;
  skipped?: number;
  data?: string;
  offset?: number;
  capacity?: number;
  available?: number;
}

export interface BookmarkSet {
  host: string;
  last: string;
  stars: string[];
}

export const EDIT_LIMIT = 2 * 1024 * 1024;
export const TRANSFER_LIMIT = 128 * 1024 * 1024;
export const SORTS: string[] = ['名称', '修改时间', '大小', '类型'];

export function validName(name: string): boolean {
  return typeof name === 'string' && name.length > 0 && name.length <= 255 && name.trim() === name &&
    name !== '.' && name !== '..' && !/[\/\\\x00-\x1f\x7f-\x9f\u061c\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff\ufffd]/.test(name);
}

export function absolute(path: string): string {
  if (typeof path !== 'string' || !path.startsWith('/') || path.length > 4096) return '';
  const parts = path.split('/').filter((part: string) => !!part);
  return parts.every((part: string) => validName(part)) ? '/' + parts.join('/') : '';
}

export function joinPath(folder: string, name: string): string {
  if (!validName(name) || !folder || absolute(folder) !== folder) throw new Error('请检查文件名和目录路径');
  return (folder === '/' ? '/' : folder + '/') + name;
}

export function parentPath(path: string): string {
  return path.substring(0, path.lastIndexOf('/')) || '/';
}

export function unitSize(bytes: number): string {
  if (bytes < 0) return '未知大小';
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1048576) return `${(bytes / 1024).toFixed(1)} KB`;
  if (bytes < 1073741824) return `${(bytes / 1048576).toFixed(1)} MB`;
  return `${(bytes / 1073741824).toFixed(2)} GB`;
}

export function fileTime(seconds: number): string {
  if (!seconds || seconds < 0) return '时间未知';
  const d = new Date(seconds * 1000);
  const year = new Date().getFullYear() === d.getFullYear() ? '' : d.getFullYear() + '-';
  return `${year}${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

function pad(n: number): string { return n.toString().padStart(2, '0'); }

export function octal(mode: number): string { return (mode & 0xfff).toString(8).padStart(4, '0'); }

export function symbolic(mode: number): string {
  let result = '';
  for (let i = 0; i < 9; i++) {
    const bit = 1 << (8 - i);
    const on = !!(mode & bit);
    if (i % 3 === 2 && (mode & (1 << (11 - Math.floor(i / 3))))) {
      const special = i === 8 ? 't' : 's';
      result += on ? special : special.toUpperCase();
    } else result += on ? 'rwx'.charAt(i % 3) : '-';
  }
  return result;
}

export function isLink(item: FileMeta): boolean {
  return !!item.link || (item.mode & 0xf000) === 0xa000;
}

export function plain(item: FileEntry): boolean {
  return !item.dir && !isLink(item) && (item.mode & 0xf000) === 0x8000;
}

export function extension(name: string): string {
  const index = name.lastIndexOf('.');
  return index > 0 ? name.substring(index + 1).toLowerCase() : '';
}

export function editable(item: FileEntry): boolean {
  if (!plain(item) || item.size > EDIT_LIMIT) return false;
  return !/^(zip|gz|tgz|xz|bz2|rar|7z|tar|iso|apk|hap|hsp|app|so|dylib|dll|bin|o|a|class|jar|exe|deb|rpm|db|sqlite3?|pdf|docx?|xlsx?|pptx?|jpg|jpeg|png|bmp|gif|webp|heic|ico|woff2?|ttf|otf|mp[34]|mov|wav|flac|mkv|avi|webm|ogg)$/i.test(extension(item.name));
}

export function filterItems(items: FileEntry[], query: string, hidden: boolean, sort: number, reverse: boolean): FileEntry[] {
  const text = query.toLowerCase();
  const visible = items.filter((entry: FileEntry) => (hidden || !entry.name.startsWith('.')) &&
    entry.name.toLowerCase().includes(text));
  return visible.sort((a: FileEntry, b: FileEntry) => {
    if (a.dir !== b.dir) return a.dir ? -1 : 1;
    let delta = 0;
    if (sort === 1) delta = a.mtime - b.mtime;
    if (sort === 2) delta = a.size - b.size;
    if (sort === 3) delta = extension(a.name).localeCompare(extension(b.name));
    return (reverse ? -1 : 1) * (delta || a.name.localeCompare(b.name));
  });
}

// Keep the preferences key short even for long host names. Check identity on read, not just the hash.
function bookmarkKey(host: string): string {
  let hash = 0;
  for (let i = 0; i < host.length; i++) hash = (hash * 31 + host.charCodeAt(i)) | 0;
  return `ssh.locations.v1.${hash}`;
}

export function locations(host: string): BookmarkSet {
  const empty: BookmarkSet = { host: host, last: '', stars: [] };
  if (!host) return empty;
  try {
    const raw: string = PreferencesUtil.getStringSync(bookmarkKey(host), '');
    if (!raw) return empty;
    const saved = JSON.parse(raw) as BookmarkSet;
    if (saved.host !== host || !Array.isArray(saved.stars)) return empty;
    const stars = saved.stars.filter((v: string) => !!v && absolute(v) === v).slice(0, 32);
    return { host: host, last: absolute(saved.last), stars: stars };
  } catch (_) { return empty; }
}

export function persistLocations(host: string, last: string, stars: string[]): boolean {
  if (!host) return false;
  try {
    const state: BookmarkSet = { host: host, last: last, stars: stars };
    const text = JSON.stringify(state);
    if (text.length > 24000) return false;
    PreferencesUtil.putSync(bookmarkKey(host), text);
    return true;
  } catch (_) { return false; }
}

/** One asynchronous consumer while the browser owns an operation. Never poll while an editor owns the session. */
export class BrowserChannel {
  private id: number;
  private closed: boolean = false;
  private abort: (() => void) | null = null;

  constructor(id: number) { this.id = id; }

  close(): void {
    this.closed = true;
    if (this.abort) this.abort();
  }

  hashFile(fd: number): Promise<string> {
    return new Promise<string>((resolve, reject) => {
      if (this.closed || this.abort || !Number.isInteger(fd) || fd < 0) {
        reject(new Error('连接或文件不可用')); return;
      }
      if (!ssh.sftpEx(this.id, 'digest', '', 'sha256', fd)) {
        reject(new Error('摘要请求未接受')); return;
      }
      const timer = setInterval(() => {
        try {
          const raw: string = ssh.sftpPoll(this.id);
          if (!raw) return;
          clearInterval(timer); this.abort = null;
          const reply = JSON.parse(raw) as FileReply;
          if (reply.error || !reply.digest) reject(new Error(reply.error || '文件摘要失败'));
          else resolve(reply.digest);
        } catch (_) {
          clearInterval(timer); this.abort = null; reject(new Error('无法读取文件摘要'));
        }
      }, 75);
      this.abort = () => { clearInterval(timer); this.abort = null; reject(new Error('面板已关闭')); };
    });
  }

  request(op: string, path: string, arg: string = '', fd: number = -1): Promise<FileReply> {
    return new Promise<FileReply>((resolve, reject) => {
      if (this.closed || this.abort) {
        reject(new Error('连接不可用或正在处理其他文件'));
        return;
      }
      try {
        if (!ssh.sftpEx(this.id, op, path, arg, fd)) {
          reject(new Error('请求未接受，请检查路径或稍后重试'));
          return;
        }
      } catch (_) {
        reject(new Error('无法启动文件操作，请检查路径和连接'));
        return;
      }
      const timer = setInterval(() => {
        try {
          const raw: string = ssh.sftpPoll(this.id);
          if (!raw) return;
          clearInterval(timer);
          this.abort = null;
          const reply = JSON.parse(raw) as FileReply;
          if (reply.error) reject(new Error(reply.error));
          else resolve(reply);
        } catch (_) {
          clearInterval(timer);
          this.abort = null;
          reject(new Error('无法读取 SFTP 响应，请检查连接'));
        }
      }, 75);
      this.abort = () => {
        clearInterval(timer);
        this.abort = null;
        reject(new Error('面板已关闭'));
      };
    });
  }
}
