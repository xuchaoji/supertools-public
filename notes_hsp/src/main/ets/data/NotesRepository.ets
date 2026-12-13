import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { Note, NoteMeta, WELCOME_MARKDOWN, countChars, deriveTitle, makeSnippet } from '../model/Note';
import { compareNotes, managementTime, normalizeTags } from '../model/NoteManagement';
import { NotesTransaction, validNoteId, writeStaged } from './NotesTransaction';

const TAG: string = 'NotesRepository';
const MAX_TITLE_LENGTH: number = 60;

function copyMeta(source: NoteMeta): NoteMeta {
  const meta = new NoteMeta();
  meta.id = source.id;
  meta.title = source.title;
  meta.autoTitle = source.autoTitle === true;
  meta.createdAt = source.createdAt;
  meta.updatedAt = source.updatedAt;
  meta.chars = source.chars;
  meta.snippet = source.snippet;
  meta.pinnedAt = managementTime(source.pinnedAt);
  meta.deletedAt = managementTime(source.deletedAt);
  meta.tags = normalizeTags(source.tags);
  return meta;
}

function makeMeta(note: Note): NoteMeta {
  const meta = new NoteMeta();
  meta.id = note.id;
  meta.title = note.title;
  meta.autoTitle = note.autoTitle;
  meta.createdAt = note.createdAt;
  meta.updatedAt = note.updatedAt;
  meta.pinnedAt = managementTime(note.pinnedAt);
  meta.deletedAt = managementTime(note.deletedAt);
  meta.tags = normalizeTags(note.tags);
  meta.chars = countChars(note.content);
  meta.snippet = makeSnippet(note.content);
  return meta;
}

function validMeta(meta: NoteMeta): boolean {
  return !!meta && validNoteId(meta.id) && typeof meta.title === 'string' &&
    typeof meta.createdAt === 'number' && typeof meta.updatedAt === 'number' &&
    typeof meta.chars === 'number' && typeof meta.snippet === 'string';
}

/** 正文仍为原始 .md；每篇 .meta.json 备份标题等不可推导字段，index.json 用于快速列表。 */
export class NotesRepository {
  private static instance: NotesRepository | null = null;
  private rootDir: string = '';
  private indexFile: string = '';
  private seedMarker: string = '';
  private transaction: NotesTransaction = new NotesTransaction('');
  private byId: Map<string, NoteMeta> = new Map<string, NoteMeta>();
  private ready: boolean = false;
  private needsRecovery: boolean = false;

  public static getInstance(): NotesRepository {
    if (NotesRepository.instance === null) {
      NotesRepository.instance = new NotesRepository();
    }
    return NotesRepository.instance;
  }

  public init(context: common.UIAbilityContext): void {
    if (this.ready) {
      this.ensureReady();
      return;
    }
    this.rootDir = `${context.filesDir}/markdown_notes`;
    this.indexFile = `${this.rootDir}/index.json`;
    this.seedMarker = `${this.rootDir}/.seeded`;
    if (!fs.accessSync(this.rootDir)) {
      fs.mkdirSync(this.rootDir, true);
    }
    this.transaction = new NotesTransaction(this.rootDir);
    this.transaction.recover();
    this.reconcile();
    this.ready = true;
    this.seedIfEmpty();
  }

  public isReady(): boolean {
    return this.ready;
  }

  public list(sort: string = 'updated', tag: string = '', pinnedOnly: boolean = false): NoteMeta[] {
    this.ensureReady();
    const result: NoteMeta[] = [];
    const key = tag.trim().toLowerCase();
    this.byId.forEach((item: NoteMeta) => {
      if (!item.deletedAt && (!pinnedOnly || item.pinnedAt > 0) &&
        (!key || item.tags.some((name: string) => name.toLowerCase() === key))) {
        result.push(copyMeta(item));
      }
    });
    return result.sort((a: NoteMeta, b: NoteMeta) => compareNotes(a, b, sort));
  }

  public listTrash(): NoteMeta[] {
    this.ensureReady();
    const result: NoteMeta[] = [];
    this.byId.forEach((item: NoteMeta) => {
      if (item.deletedAt > 0) {
        result.push(copyMeta(item));
      }
    });
    return result.sort((a: NoteMeta, b: NoteMeta) => compareNotes(a, b, 'deleted'));
  }

  public listTags(): string[] {
    this.ensureReady();
    const all: string[] = [];
    this.byId.forEach((item: NoteMeta) => {
      if (!item.deletedAt) {
        for (const label of item.tags) {
          all.push(label);
        }
      }
    });
    return normalizeTags(all).sort((a: string, b: string) => a.localeCompare(b));
  }

  public createDraft(): Note {
    const note = new Note();
    note.id = NotesRepository.newId();
    note.createdAt = Date.now();
    note.updatedAt = note.createdAt;
    note.autoTitle = true;
    return note;
  }

  public load(id: string): Note | null {
    return this.readNote(id, false);
  }

  /** 检索只读正文，异步 I/O 避免在主线程逐篇阻塞和重复构造完整模型。 */
  public async readForSearch(id: string): Promise<string | null> {
    this.ensureReady();
    const meta = this.byId.get(id);
    if (!meta || meta.deletedAt > 0) {
      return null;
    }
    return fs.readText(this.notePath(id));
  }

  public loadTrash(id: string): Note | null {
    return this.readNote(id, true);
  }

  private readNote(id: string, trash: boolean): Note | null {
    this.ensureReady();
    const meta = this.byId.get(id);
    if (!meta || (meta.deletedAt > 0) !== trash || !fs.accessSync(this.notePath(id, trash))) {
      return null;
    }
    const note = new Note();
    note.id = id;
    note.content = fs.readTextSync(this.notePath(id, trash));
    note.createdAt = meta.createdAt;
    note.updatedAt = meta.updatedAt;
    note.autoTitle = meta.autoTitle;
    note.title = meta.title || deriveTitle(note.content);
    note.tags = meta.tags.slice();
    note.pinnedAt = meta.pinnedAt;
    note.deletedAt = meta.deletedAt;
    return note;
  }

  /** 空标题请求自动模式。返回显示标题，不回写入参，避免连续保存意外锁定标题。 */
  public save(note: Note): Note {
    this.ensureReady();
    const saved = new Note();
    saved.id = note.id || NotesRepository.newId();
    if (!validNoteId(saved.id)) {
      throw new Error('Invalid note id');
    }
    saved.content = note.content;
    saved.autoTitle = note.title.trim().length === 0;
    saved.title = saved.autoTitle ? deriveTitle(saved.content) : note.title.trim().substring(0, MAX_TITLE_LENGTH);
    const old = this.byId.get(saved.id);
    if (old?.deletedAt || fs.accessSync(this.notePath(saved.id, true))) {
      throw new Error('Restore trashed note before saving');
    }
    saved.tags = old ? old.tags.slice() : normalizeTags(note.tags);
    saved.pinnedAt = old ? old.pinnedAt : managementTime(note.pinnedAt);
    if (old && old.autoTitle === saved.autoTitle && old.title === saved.title &&
      fs.readTextSync(this.notePath(saved.id)) === saved.content) {
      saved.createdAt = old.createdAt;
      saved.updatedAt = old.updatedAt;
      return saved;
    }
    saved.updatedAt = Date.now();
    saved.createdAt = old ? old.createdAt : (note.createdAt > 0 ? note.createdAt : saved.updatedAt);
    const meta = makeMeta(saved);
    this.commit(saved.id, saved.content, meta);
    return saved;
  }

  /** 仅新增，保留导入时间戳和管理状态；任一 ID 冲突整批失败。 */
  public insertBatch(notes: Note[]): void {
    this.ensureReady();
    if (notes.length === 0) {
      return;
    }
    const batch = new Set<string>();
    const metas: NoteMeta[] = [];
    for (const note of notes) {
      if (!validNoteId(note.id) || this.byId.has(note.id) || batch.has(note.id)) {
        throw new Error('Invalid or duplicate import id');
      }
      batch.add(note.id);
      const meta = makeMeta(note);
      if (!meta.title) {
        meta.title = deriveTitle(note.content);
      }
      metas.push(meta);
    }
    try {
      this.transaction.insertBatch(notes.map((note: Note) => note.id), notes.map((note: Note) => note.content),
        metas.map((meta: NoteMeta) => JSON.stringify(meta)), this.nextIndex('', metas),
        metas.map((meta: NoteMeta) => meta.deletedAt > 0));
      for (const meta of metas) {
        this.byId.set(meta.id, meta);
      }
    } catch (error) {
      this.needsRecovery = true;
      throw new Error('Batch insert failed: ' + String(error));
    }
  }

  private requireMeta(id: string, trash: boolean): NoteMeta {
    this.ensureReady();
    const old = this.byId.get(id);
    if (!old || (old.deletedAt > 0) !== trash || !fs.accessSync(this.notePath(id, trash))) {
      throw new Error('Note not found');
    }
    if (fs.accessSync(this.notePath(id, !trash))) {
      throw new Error('Duplicate note on disk');
    }
    return copyMeta(old);
  }

  private updateMeta(meta: NoteMeta, fromTrash: boolean): NoteMeta {
    const content = fs.readTextSync(this.notePath(meta.id, fromTrash));
    this.commit(meta.id, content, meta);
    return copyMeta(meta);
  }

  public setPinned(id: string, pinned: boolean): NoteMeta {
    const meta = this.requireMeta(id, false);
    if (pinned === (meta.pinnedAt > 0)) {
      return meta;
    }
    meta.pinnedAt = pinned ? Date.now() : 0;
    return this.updateMeta(meta, false);
  }

  public setTags(id: string, tags: string[]): NoteMeta {
    const meta = this.requireMeta(id, false);
    const result = normalizeTags(tags);
    if (result.length === meta.tags.length && result.every((label: string, i: number) => label === meta.tags[i])) {
      return meta;
    }
    meta.tags = result;
    return this.updateMeta(meta, false);
  }

  public trash(id: string): NoteMeta {
    const meta = this.requireMeta(id, false);
    meta.deletedAt = Date.now();
    return this.updateMeta(meta, false);
  }

  public restore(id: string): NoteMeta {
    const meta = this.requireMeta(id, true);
    meta.deletedAt = 0;
    return this.updateMeta(meta, true);
  }

  public purge(id: string): void {
    this.requireMeta(id, true);
    this.commit(id, null, null);
  }

  /** 兼容旧调用方；彻底删除只能显式调用 purge。 */
  public delete(id: string): void {
    this.trash(id);
  }

  private nextIndex(replacedId: string, additions: NoteMeta[]): string {
    const active: NoteMeta[] = [];
    this.byId.forEach((item: NoteMeta) => {
      if (!item.deletedAt && item.id !== replacedId) {
        active.push(item);
      }
    });
    for (const meta of additions) {
      if (!meta.deletedAt) {
        active.push(meta);
      }
    }
    return JSON.stringify(active);
  }

  private commit(id: string, content: string | null, meta: NoteMeta | null): void {
    try {
      this.transaction.commit(id, content, meta ? JSON.stringify(meta) : null,
        this.nextIndex(id, meta ? [meta] : []), meta !== null && meta.deletedAt > 0);
      if (meta) {
        this.byId.set(id, meta);
      } else {
        this.byId.delete(id);
      }
    } catch (error) {
      this.needsRecovery = true;
      throw new Error('Note commit failed: ' + String(error));
    }
  }

  private ensureReady(): void {
    if (!this.ready) {
      throw new Error('NotesRepository is not initialized');
    }
    if (this.needsRecovery) {
      this.transaction.recover();
      this.needsRecovery = false;
    }
  }

  private notePath(id: string, trash: boolean = false): string {
    return `${this.rootDir}/${id}${trash ? '.trash' : '.md'}`;
  }

  private parseIndex(path: string): NoteMeta[] {
    const raw = fs.readTextSync(path);
    try {
      const entries = JSON.parse(raw) as NoteMeta[];
      if (Array.isArray(entries)) {
        return entries.filter((item: NoteMeta) => validMeta(item));
      }
    } catch (error) {
      console.warn(`${TAG} rebuilding invalid index`);
    }
    return [];
  }

  private restoreMeta(id: string, sidecar: string, hasSidecar: boolean, trash: boolean): NoteMeta {
    if (hasSidecar) {
      const raw = fs.readTextSync(`${this.rootDir}/${sidecar}`);
      try {
        const meta = JSON.parse(raw) as NoteMeta;
        if (validMeta(meta) && meta.id === id) {
          return copyMeta(meta);
        }
      } catch (error) {
        console.warn(`${TAG} rebuilding invalid metadata`);
      }
    }
    const note = new Note();
    note.id = id;
    note.content = fs.readTextSync(this.notePath(id, trash));
    note.createdAt = fs.statSync(this.notePath(id, trash)).mtime * 1000;
    note.updatedAt = note.createdAt;
    note.title = deriveTitle(note.content);
    note.autoTitle = true;
    return makeMeta(note);
  }

  /** 只读缺项正文。正常启动不扫描全文；升级时给旧记录补齐独立元数据。 */
  private reconcile(): void {
    const files = new Set<string>(fs.listFileSync(this.rootDir));
    const cache = new Map<string, NoteMeta>();
    // 旧版曾先删除 index 再 rename，优先挽救遗留临时索引里的手动标题。
    const indexPath = files.has('index.json') ? this.indexFile : `${this.indexFile}.tmp`;
    const entries: NoteMeta[] = fs.accessSync(indexPath) ? this.parseIndex(indexPath) : [];
    for (const item of entries) {
      cache.set(item.id, item);
    }
    const next: NoteMeta[] = [];
    this.byId.clear();
    let repair = !files.has('index.json');
    files.forEach((name: string) => {
      const trash = name.endsWith('.trash');
      if (!trash && !name.endsWith('.md')) {
        return;
      }
      const id = name.substring(0, name.length - (trash ? 6 : 3));
      if (!validNoteId(id)) {
        return;
      }
      if (this.byId.has(id)) {
        throw new Error('Duplicate note on disk');
      }
      const sidecar = id + (trash ? '.trash.json' : '.meta.json');
      const cached = trash ? undefined : cache.get(id);
      const meta = cached ? copyMeta(cached) : this.restoreMeta(id, sidecar, files.has(sidecar), trash);
      // 删除状态以正文后缀为准；索引丢失或回收站元数据损坏不能复活已删除内容。
      meta.deletedAt = trash ? (meta.deletedAt || meta.updatedAt || Date.now()) : 0;
      this.byId.set(id, meta);
      if (!trash) {
        next.push(meta);
        if (!cached) {
          repair = true;
        }
      }
      if (!files.has(sidecar)) {
        const path = `${this.rootDir}/${sidecar}`;
        try {
          writeStaged(`${path}.tmp`, JSON.stringify(meta));
          fs.renameSync(`${path}.tmp`, path);
        } catch (error) {
          // 磁盘满仍允许读取原库，下一次启动重试。
          console.warn(`${TAG} metadata backup deferred`);
        }
      }
    });
    if (repair || entries.length !== next.length) {
      try {
        const temp = `${this.indexFile}.repair`;
        writeStaged(temp, JSON.stringify(next));
        // 只有缓存可以在重建时被替换，正文与元数据保持不变。
        fs.renameSync(temp, this.indexFile);
      } catch (error) {
        console.warn(`${TAG} index repair deferred`);
      }
    }
  }

  /** 示例只在首次空库创建，绝不根据标题或正文关键词替换旧笔记。 */
  private seedIfEmpty(): void {
    if (fs.accessSync(this.seedMarker)) {
      return;
    }
    try {
      if (this.byId.size === 0) {
        const note = this.createDraft();
        note.title = '欢迎使用 Markdown 笔记';
        note.content = WELCOME_MARKDOWN;
        this.save(note);
      }
      writeStaged(`${this.seedMarker}.tmp`, '1');
      fs.renameSync(`${this.seedMarker}.tmp`, this.seedMarker);
    } catch (error) {
      console.warn(`${TAG} welcome note deferred: ${JSON.stringify(error)}`);
    }
  }

  private static newId(): string {
    return `n_${Date.now().toString(36)}_${Math.floor(Math.random() * 1000000).toString(36)}`;
  }
}
