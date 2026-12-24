import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { ProxySession } from './Models';
import { byteSize, project } from './ArchivePrivacy';
import { encodeHar, parseHar, MAX_BYTES, MAX_ITEMS } from './ArchiveHar';

export function sanitize(s: ProxySession): ProxySession {
  return project(s, false);
}

// Use the opened descriptor for size and content, including picker URIs. No temporary copy of imported traffic.
async function readBounded(path: string): Promise<string> {
  const file = await fs.open(path, fs.OpenMode.READ_ONLY);
  try {
    const size = (await fs.stat(file.fd)).size;
    if (size > MAX_BYTES) throw new Error('文件超过 8 MiB');
    if (!Number.isSafeInteger(size) || size <= 0) throw new Error('文件为空或大小未知');
    const bytes = new Uint8Array(size);
    const chunk = new ArrayBuffer(Math.min(size, 256 * 1024));
    let offset = 0;
    while (offset < size) {
      const read = await fs.read(file.fd, chunk);
      if (read <= 0 || offset + read > size) throw new Error('文件读取不完整，请重试');
      bytes.set(new Uint8Array(chunk, 0, read), offset);
      offset += read;
    }
    if ((await fs.stat(file.fd)).size !== size) throw new Error('读取时文件已更改');
    try {
      return util.TextDecoder.create('utf-8', { fatal: true }).decodeWithStream(bytes);
    } catch (_) {
      throw new Error('文件必须是 UTF-8 编码');
    }
  } finally {
    await fs.close(file);
  }
}

async function writeAll(path: string, text: string, create: boolean): Promise<void> {
  const file = await fs.open(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC | (create ? fs.OpenMode.CREATE : 0));
  try {
    const bytes = new util.TextEncoder().encodeInto(text);
    let offset = 0;
    while (offset < bytes.byteLength) {
      const end = Math.min(offset + 256 * 1024, bytes.byteLength);
      const count = await fs.write(file.fd, bytes.buffer.slice(offset, end));
      if (count <= 0) throw new Error('文件写入不完整，请检查存储空间');
      offset += count;
    }
    await fs.fsync(file.fd);
  } finally {
    await fs.close(file);
  }
}

function encodeHistory(sessions: ProxySession[]): string {
  const rows: string[] = [];
  let total = 2;
  for (const session of sessions) {
    if (rows.length >= MAX_ITEMS) break;
    const safe = project(session, true);
    if (!safe.url) continue;
    const row = JSON.stringify(safe);
    total += byteSize(row) + (rows.length ? 1 : 0);
    if (total > MAX_BYTES) break;
    rows.push(row);
  }
  return '[' + rows.join(',') + ']';
}

async function store(path: string, sessions: ProxySession[]): Promise<void> {
  const temp = path + '.part';
  try {
    if (sessions.length === 0) {
      if (fs.accessSync(path)) await fs.unlink(path);
      return;
    }
    await writeAll(temp, encodeHistory(sessions), true);
    await fs.rename(temp, path);
  } finally {
    if (fs.accessSync(temp)) await fs.unlink(temp);
  }
}

// Multiple pages may point to the same history. Never let a pending older write resurrect cleared data.
let writes: Promise<void> = Promise.resolve();

export class Archive {
  private context: common.UIAbilityContext;
  private path: string;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.path = context.filesDir + '/proxy-history-v1.json';
  }

  async load(): Promise<ProxySession[]> {
    await writes;
    if (!fs.accessSync(this.path)) return [];
    try {
      const data = JSON.parse(await readBounded(this.path)) as ProxySession[];
      if (!Array.isArray(data) || data.length > MAX_ITEMS) throw new Error('invalid history');
      const sessions: ProxySession[] = [];
      for (const item of data) {
        if (!item || typeof item.url !== 'string' || typeof item.method !== 'string' || !Number.isFinite(item.time)) {
          throw new Error('invalid session');
        }
        const safe = project(item, true);
        if (!safe.url) throw new Error('invalid address');
        sessions.push(safe);
      }
      return sessions;
    } catch (_) {
      throw new Error('本地历史无效或读取失败，可清空后重试');
    }
  }

  async save(sessions: ProxySession[]): Promise<void> {
    const snapshot = sessions.slice(0, MAX_ITEMS);
    const next = writes.then(() => store(this.path, snapshot));
    writes = next.catch(() => {});
    await next;
  }

  async importHar(): Promise<ProxySession[]> {
    const document = new picker.DocumentViewPicker(this.context);
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    const uris = await document.select(options);
    if (!uris || !uris.length) throw new Error('已取消');
    return parseHar(await readBounded(uris[0]));
  }

  async exportHar(sessions: ProxySession[]): Promise<void> {
    const text = encodeHar(sessions);
    const document = new picker.DocumentViewPicker(this.context);
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [`SuperTools-${Date.now()}.har`];
    const uris = await document.save(options);
    if (!uris || !uris.length) throw new Error('已取消');
    await writeAll(uris[0], text, false);
  }
}
