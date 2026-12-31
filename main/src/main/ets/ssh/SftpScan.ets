import { absolute, BrowserChannel, isLink, joinPath, plain, validName } from './SftpBrowser';

export interface ScanRow {
  path: string;
  dir: boolean;
  size: number;
  mtime: number;
}

export class SftpScan {
  rows: ScanRow[] = [];
  stopped: boolean = false;
  skipped: number = 0;
  bytes: number = 0;
  dirs: number = 0;
  files: number = 0;
  limited: boolean = false;
  private seen: Set<string> = new Set<string>();
  private channel: BrowserChannel;
  private progress: (count: number) => void;
  private characters: number = 0;

  constructor(channel: BrowserChannel, progress: (count: number) => void) {
    this.channel = channel;
    this.progress = progress;
  }

  async walk(folder: string, depth: number = 0): Promise<number> {
    if (this.stopped || this.limited) return 0;
    if (depth > 32 || this.dirs >= 500 || this.rows.length >= 10000) { this.limited = true; return 0; }
    if (!folder || absolute(folder) !== folder) throw new Error('不安全的目录路径');
    const listing = await this.channel.request('list', folder);
    if (listing.path !== folder) throw new Error('远端真实路径与预期不符');
    this.skipped += listing.skipped || 0;
    this.dirs++;
    this.progress(this.rows.length);
    let size = 0;
    for (const item of listing.entries) {
      if (this.stopped || this.limited) break;
      if (!validName(item.name) || isLink(item) || (!item.dir && !plain(item))) { this.skipped++; continue; }
      const path = joinPath(folder, item.name);
      if (this.seen.has(path) || path.length > 4096) { this.skipped++; continue; }
      this.characters += path.length;
      if (this.rows.length >= 10000 || this.characters > 1000000) { this.limited = true; break; }
      this.seen.add(path);
      const row: ScanRow = { path: path, size: 0, dir: item.dir, mtime: item.mtime };
      if (item.dir) {
        this.rows.push(row);
        try { row.size = await this.walk(path, depth + 1); }
        catch (_) { this.skipped++; }
      } else {
        if (!Number.isSafeInteger(item.size) || item.size < 0 || !Number.isSafeInteger(this.bytes + item.size)) {
          this.skipped++;
          continue;
        }
        this.bytes += item.size;
        this.files++;
        row.size = item.size;
        this.rows.push(row);
      }
      size += row.size;
    }
    return size;
  }

  search(query: string, filesOnly: boolean, byName: boolean): ScanRow[] {
    const term = query.trim().toLowerCase();
    const result = this.rows.filter((row: ScanRow) => (!filesOnly || !row.dir) &&
      (!term || row.path.slice(row.path.lastIndexOf('/') + 1).toLowerCase().includes(term)));
    return result.sort((a: ScanRow, b: ScanRow) => {
      if (!byName && a.size !== b.size) return b.size - a.size;
      return a.path < b.path ? -1 : a.path > b.path ? 1 : 0;
    });
  }
}
