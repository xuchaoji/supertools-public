import { Note, NoteMeta } from './Note';

// JSON UTF-8 单文件包；校验用于发现损坏，不是签名或加密。
export const MAX_DOCUMENT_BYTES: number = 4 * 1024 * 1024;
export const MAX_PACKAGE_BYTES: number = 32 * 1024 * 1024;
export const MAX_BATCH: number = 100;
const MAX_LIBRARY: number = 10000;
const FORMAT: string = 'supertools.notes.v1';

export interface TransferCodec {
  bytes(text: string): number;
  sha256(text: string): string;
}

interface ManifestEntry {
  id: string;
  title: string;
  autoTitle: boolean;
  createdAt: number;
  updatedAt: number;
  pinnedAt: number;
  deletedAt: number;
  tags: string[];
  size: number;
  sha256: string;
}

interface Manifest {
  format: string;
  createdAt: number;
  count: number;
  includesTrash: boolean;
  entries: ManifestEntry[];
}

interface BackupPackage {
  manifest: Manifest;
  checksum: string;
  bodies: string[];
}

function ensure(condition: boolean, reason: string): void {
  if (!condition) {
    throw new Error(reason);
  }
}

function timestamp(value: number): boolean {
  return Number.isSafeInteger(value) && value >= 0;
}

function validUnicode(text: string): boolean {
  return typeof text === 'string' && !/[\ud800-\udfff]/u.test(text);
}

function validateEntry(entry: ManifestEntry, text: string, codec: TransferCodec, seen: Set<string>): void {
  ensure(!!entry && validUnicode(entry.id) && entry.id.length > 0 && entry.id.length <= 255 &&
    !/[\\/\x00]/.test(entry.id) && entry.id !== '.' && entry.id !== '..' && !seen.has(entry.id), '笔记 ID 重复或无效');
  seen.add(entry.id);
  ensure(validUnicode(entry.title) && entry.title.length > 0 && entry.title.length <= 60 && typeof entry.autoTitle === 'boolean' &&
    timestamp(entry.createdAt) && timestamp(entry.updatedAt) && timestamp(entry.pinnedAt) && timestamp(entry.deletedAt) &&
    Array.isArray(entry.tags), '笔记元数据无效');
  const tags = new Set<string>();
  for (const tag of entry.tags) {
    ensure(validUnicode(tag) && tag.length > 0 && tag.trim() === tag && !tags.has(tag.toLowerCase()), '标签无效');
    tags.add(tag.toLowerCase());
  }
  ensure(validUnicode(text) && codec.bytes(text) === entry.size && codec.sha256(text) === entry.sha256, '正文大小或 SHA-256 校验失败');
}

export function packLibrary(notes: Note[], codec: TransferCodec): string {
  ensure(notes.length <= MAX_LIBRARY, '备份超过 10000 篇');
  const manifest: Manifest = { format: FORMAT, createdAt: Date.now(), count: notes.length, includesTrash: true, entries: [] };
  const bodies: string[] = [];
  const seen = new Set<string>();
  let total = 0;
  for (const n of notes) {
    total += codec.bytes(n.content);
    ensure(total <= MAX_PACKAGE_BYTES, '备份超过 32 MiB');
    const entry: ManifestEntry = { id: n.id, title: n.title, autoTitle: n.autoTitle, createdAt: n.createdAt,
      updatedAt: n.updatedAt, pinnedAt: n.pinnedAt, deletedAt: n.deletedAt, tags: n.tags,
      size: codec.bytes(n.content), sha256: codec.sha256(n.content) };
    validateEntry(entry, n.content, codec, seen);
    manifest.entries.push(entry);
    bodies.push(n.content);
  }
  const pkg: BackupPackage = { manifest: manifest, checksum: codec.sha256(JSON.stringify(manifest)), bodies: bodies };
  const raw = JSON.stringify(pkg);
  ensure(codec.bytes(raw) <= MAX_PACKAGE_BYTES, '备份超过 32 MiB');
  return raw;
}

/** 先校验全部清单和正文再返回，任何损坏都不产生可提交的部分结果。 */
export function unpackLibrary(raw: string, codec: TransferCodec): Note[] {
  ensure(codec.bytes(raw) <= MAX_PACKAGE_BYTES, '备份超过 32 MiB');
  const pkg = JSON.parse(raw) as BackupPackage;
  ensure(!!pkg && !!pkg.manifest && pkg.manifest.format === FORMAT, '备份格式或版本不支持');
  const manifest = pkg.manifest;
  ensure(timestamp(manifest.createdAt) && manifest.includesTrash === true && Array.isArray(manifest.entries) &&
    Array.isArray(pkg.bodies) && manifest.count === pkg.bodies.length && manifest.count === manifest.entries.length &&
    manifest.count <= MAX_LIBRARY && pkg.checksum === codec.sha256(JSON.stringify(manifest)), '清单数量或 SHA-256 校验失败');
  const result: Note[] = [];
  const seen = new Set<string>();
  for (let i = 0; i < manifest.count; i++) {
    const entry = manifest.entries[i];
    validateEntry(entry, pkg.bodies[i], codec, seen);
    const note = new Note();
    note.id = entry.id;
    note.title = entry.title;
    note.autoTitle = entry.autoTitle;
    note.createdAt = entry.createdAt;
    note.updatedAt = entry.updatedAt;
    note.pinnedAt = entry.pinnedAt;
    note.deletedAt = entry.deletedAt;
    note.tags = entry.tags.slice();
    note.content = pkg.bodies[i];
    result.push(note);
  }
  return result;
}

/** 原文不转换换行、不去空白。来源文件名只用作标题。 */
export function documentNote(name: string, content: string, codec: TransferCodec): Note {
  ensure(/\.(md|txt)$/i.test(name), '仅支持 .md 和 .txt');
  ensure(validUnicode(content) && !content.includes('\x00'), '不是有效的 UTF-8 文本');
  ensure(codec.bytes(content) <= MAX_DOCUMENT_BYTES, '文件超过 4 MiB');
  const note = new Note();
  note.content = content;
  note.title = name.replace(/^.*[\\/]/, '').replace(/\.(md|txt)$/i, '').trim().slice(0, 60).replace(/[\ud800-\udbff]$/, '') || '未命名笔记';
  note.createdAt = Date.now();
  note.updatedAt = note.createdAt;
  return note;
}

export class TransferPreview {
  notes: Note[] = [];
  conflicts: string[] = [];
  trashCount: number = 0;
}

/** 所有导入项一律新 ID。仅重名时显式加后缀；ID 冲突但标题唯一时保留原标题。 */
export function previewMerge(incoming: Note[], existing: NoteMeta[], newId: () => string, restore: boolean = false): TransferPreview {
  const plan = new TransferPreview();
  const ids = new Set<string>(existing.map((n: NoteMeta) => n.id));
  const titles = new Set<string>(existing.map((n: NoteMeta) => n.title.trim().toLowerCase()));
  const reserved = new Set<string>(incoming.map((n: Note) => n.id));
  for (const src of incoming) {
    const note = new Note();
    note.id = newId();
    ensure(!!note.id && !reserved.has(note.id) && !ids.has(note.id), '生成笔记 ID 冲突，请重试');
    note.content = src.content;
    note.title = src.title;
    note.autoTitle = src.autoTitle;
    note.createdAt = src.createdAt;
    note.updatedAt = src.updatedAt;
    note.pinnedAt = src.pinnedAt;
    note.deletedAt = src.deletedAt;
    note.tags = src.tags.slice();
    let suffix = 0;
    while (titles.has(note.title.trim().toLowerCase())) {
      suffix++;
      const tail = suffix === 1 ? '（副本）' : `（副本 ${suffix}）`;
      note.title = src.title.slice(0, 60 - tail.length).replace(/[\ud800-\udbff]$/, '') + tail;
      note.autoTitle = false;
    }
    if (suffix > 0 || ids.has(src.id)) {
      plan.conflicts.push(suffix > 0 ? `${src.title} → ${note.title}` : `${src.title}（分配新 ID）`);
    }
    if (note.deletedAt > 0) {
      plan.trashCount++;
    }
    // 同一备份中本就同名的笔记不相互冲突，恢复到空库时应保留原始标题与自动模式。
    if (!restore || suffix > 0) {
      titles.add(note.title.trim().toLowerCase());
    }
    ids.add(note.id);
    plan.notes.push(note);
  }
  return plan;
}
