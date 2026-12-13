import { fileIo as fs } from '@kit.CoreFileKit';
import { buffer } from '@kit.ArkTS';

/** 单进程同步仓库；日志记录笔记 ID，不接受任意路径。 */
interface ChangeRecord {
  id: string;
  batch?: string[];
  existed: boolean[];
}

export function validNoteId(id: string): boolean {
  return typeof id === 'string' && id.length > 0 && id !== '.' && id !== '..' && !/[\\/\x00]/.test(id);
}

function removeIfPresent(path: string): void {
  if (fs.accessSync(path)) {
    fs.unlinkSync(path);
  }
}

/** 仅写临时文件，短写或落盘失败时保留原文件。 */
export function writeStaged(path: string, text: string): void {
  const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
  try {
    if (text.length > 0 && fs.writeSync(file.fd, text) !== buffer.byteLength(text, 'utf8')) {
      throw new Error('Short write in notes repository');
    }
    fs.fsyncSync(file.fd);
  } finally {
    fs.closeSync(file);
  }
}

/**
 * 同目录 rename，不依赖覆盖已有目标的行为。pending → done 是唯一提交点。
 * pending 时用备份回滚；done 时只收尾。恢复中再次退出也可重入。
 */
export class NotesTransaction {
  private root: string;
  private pending: string;
  private done: string;

  constructor(root: string) {
    this.root = root;
    this.pending = `${root}/.notes-pending`;
    this.done = `${root}/.notes-done`;
  }

  private targets(id: string): string[] {
    if (!validNoteId(id)) {
      throw new Error('Invalid note id');
    }
    return [`${this.root}/${id}.md`, `${this.root}/${id}.meta.json`, `${this.root}/index.json`,
      `${this.root}/${id}.trash`, `${this.root}/${id}.trash.json`];
  }

  private batchTargets(ids: string[]): string[] {
    if (!Array.isArray(ids) || !ids.length || new Set<string>(ids).size !== ids.length) {
      throw new Error('Invalid batch ids');
    }
    const paths: string[] = [`${this.root}/index.json`];
    for (const id of ids) {
      const files = this.targets(id);
      paths.push(files[0], files[1], files[3], files[4]);
    }
    return paths;
  }

  private slot(index: number): string {
    return `${this.root}/.notes-${index}`;
  }

  public recover(): void {
    if (fs.accessSync(this.pending)) {
      const record: ChangeRecord = JSON.parse(fs.readTextSync(this.pending)) as ChangeRecord;
      const paths = record.batch ? this.batchTargets(record.batch) : this.targets(record.id);
      if (!record.batch && Array.isArray(record.existed) && record.existed.length === 3) {
        paths.length = 3;
      }
      if (!Array.isArray(record.existed) || record.existed.length !== paths.length ||
        record.existed.some((value: boolean) => typeof value !== 'boolean')) {
        throw new Error('Invalid notes transaction');
      }
      for (let i = 0; i < paths.length; i++) {
        const backup = `${this.slot(i)}.bak`;
        if (!record.existed[i]) {
          removeIfPresent(paths[i]);
        } else if (fs.accessSync(backup)) {
          removeIfPresent(paths[i]);
          fs.renameSync(backup, paths[i]);
        } else if (!fs.accessSync(paths[i])) {
          throw new Error('Missing note backup');
        }
      }
      fs.unlinkSync(this.pending);
    }
    this.cleanup();
  }

  private cleanup(): void {
    for (let i = 0; i < 5; i++) {
      removeIfPresent(`${this.slot(i)}.tmp`);
      removeIfPresent(`${this.slot(i)}.bak`);
    }
    removeIfPresent(`${this.pending}.tmp`);
    removeIfPresent(this.done);
  }

  /** 仅新增。先写回滚日志，再创建新文件；只有索引需要备份。 */
  public insertBatch(ids: string[], contents: string[], metas: string[], index: string, trashed: boolean[]): void {
    this.recover();
    const paths = this.batchTargets(ids);
    if (contents.length !== ids.length || metas.length !== ids.length || trashed.length !== ids.length) {
      throw new Error('Invalid batch size');
    }
    const existed = paths.map((path: string) => fs.accessSync(path));
    if (existed.slice(1).includes(true)) {
      throw new Error('Import would overwrite existing notes');
    }
    const record: ChangeRecord = { id: ids[0], batch: ids, existed: existed };
    try {
      writeStaged(`${this.pending}.tmp`, JSON.stringify(record));
      fs.renameSync(`${this.pending}.tmp`, this.pending);
      for (let i = 0; i < ids.length; i++) {
        const pos = 1 + i * 4 + (trashed[i] ? 2 : 0);
        writeStaged(paths[pos], contents[i]);
        writeStaged(paths[pos + 1], metas[i]);
      }
      writeStaged(`${this.slot(0)}.tmp`, index);
      if (existed[0]) {
        fs.renameSync(paths[0], `${this.slot(0)}.bak`);
      }
      fs.renameSync(`${this.slot(0)}.tmp`, paths[0]);
      fs.renameSync(this.pending, this.done);
    } catch (error) {
      this.recover();
      throw new Error(`Batch commit failed: ${String(error)}`);
    }
    this.finish();
  }

  /** null 表示删除正文和元数据，空字符串仍是有效正文。 */
  public commit(id: string, content: string | null, meta: string | null, index: string, trashed: boolean = false): void {
    this.recover();
    const paths = this.targets(id);
    const values: (string | null)[] = trashed ? [null, null, index, content, meta] : [content, meta, index, null, null];
    const record: ChangeRecord = { id: id, existed: paths.map((path: string) => fs.accessSync(path)) };
    try {
      for (let i = 0; i < paths.length; i++) {
        const value = values[i];
        if (value !== null) {
          writeStaged(`${this.slot(i)}.tmp`, value);
        }
      }
      writeStaged(`${this.pending}.tmp`, JSON.stringify(record));
      fs.renameSync(`${this.pending}.tmp`, this.pending);
      for (let i = 0; i < paths.length; i++) {
        if (record.existed[i]) {
          fs.renameSync(paths[i], `${this.slot(i)}.bak`);
        }
        if (values[i] !== null) {
          fs.renameSync(`${this.slot(i)}.tmp`, paths[i]);
        }
      }
      fs.renameSync(this.pending, this.done);
    } catch (error) {
      this.recover();
      throw new Error(`Notes transaction failed: ${String(error)}`);
    }
    this.finish();
  }

  private finish(): void {
    // 提交后即使清理失败也不可回滚；下次写入或重启重试清理。
    try {
      this.cleanup();
    } catch (error) {
      console.warn(`NotesTransaction cleanup deferred: ${JSON.stringify(error)}`);
    }
  }
}
