import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

export const EDIT_LIMIT: number = 2 * 1024 * 1024;

export interface EditText {
  text: string;
  bom: boolean;
  ending: string;
  mixed: Uint8Array | null;
}

// Reject C0/C1 binary controls and unpaired UTF-16 surrogates before encoding.
function validText(value: string): boolean {
  if (/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]/.test(value)) return false;
  for (let i = 0; i < value.length; i++) {
    const u = value.charCodeAt(i);
    if (u < 0xd800 || u > 0xdfff) continue;
    if (u >= 0xdc00 || ++i >= value.length) return false;
    const low = value.charCodeAt(i);
    if (low < 0xdc00 || low > 0xdfff) return false;
  }
  return true;
}

const EOLS: string[] = ['\n', '\r\n', '\r'];

export function parseEdit(data: Uint8Array): EditText {
  if (data.length > EDIT_LIMIT) throw new Error('size');
  const bom = data.length >= 3 && data[0] === 239 && data[1] === 187 && data[2] === 191;
  const payload = bom ? data.slice(3) : data;
  const raw = payload.length ? util.TextDecoder.create('utf-8', { fatal: true, ignoreBOM: true })
    .decodeWithStream(payload) : '';
  if (!validText(raw)) throw new Error('binary');
  const check = new util.TextEncoder().encodeInto(raw);
  if (check.length !== payload.length) throw new Error('encoding');
  for (let i = 0; i < check.length; i++) {
    if (check[i] !== payload[i]) throw new Error('encoding');
  }
  const endings = new Uint8Array(raw.length);
  let count = 0;
  let start = 0;
  let mixed = false;
  for (let i = 0; i < raw.length; i++) {
    if (i - start >= 32768) throw new Error('longLine');
    if (raw[i] !== '\r' && raw[i] !== '\n') continue;
    const style = raw[i] === '\n' ? 0 : raw[i + 1] === '\n' ? 1 : 2;
    if (style === 1) i++;
    start = i + 1;
    endings[count++] = style;
    if (style !== endings[0]) mixed = true;
  }
  return { text: raw.replace(/\r\n?/g, '\n'), bom: bom, ending: EOLS[count ? endings[0] : 0],
    mixed: mixed ? endings.slice(0, count) : null };
}

export function editBytes(doc: EditText, text: string, normalize: boolean): Uint8Array {
  if (text.length > EDIT_LIMIT || text.includes('\r') || !validText(text)) throw new Error('text');
  let raw = text;
  if (doc.mixed && !normalize) {
    const endings = doc.mixed;
    let index = 0;
    raw = text.replace(/\n/g, (): string => EOLS[endings[index++]] || '\n');
    if (index !== endings.length) throw new Error('mixed');
  } else if (!normalize && doc.ending !== '\n') {
    raw = text.replace(/\n/g, doc.ending);
  }
  const bytes = new util.TextEncoder().encodeInto((doc.bom ? '\ufeff' : '') + raw);
  if (bytes.length > EDIT_LIMIT) throw new Error('size');
  return bytes;
}

export async function editDigest(bytes: Uint8Array): Promise<string> {
  const md = cryptoFramework.createMd('SHA256');
  if (bytes.length) await md.update({ data: bytes });
  const hash = (await md.digest()).data;
  let hex = '';
  for (let i = 0; i < hash.length; i++) hex += hash[i].toString(16).padStart(2, '0');
  return hex;
}

// Unlink before putting any data in the cache file. Only our fd and native's dup survive.
export async function openEditFile(dir: string): Promise<fs.File> {
  const path = `${dir}/.sftp-edit-${util.generateRandomUUID(true)}`;
  const f = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
  try {
    await fs.unlink(path);
    return f;
  } catch (_) {
    await fs.close(f);
    throw new Error('temp');
  }
}

export async function readEditBytes(fd: number): Promise<Uint8Array> {
  const n = (await fs.stat(fd)).size;
  if (!Number.isSafeInteger(n) || n < 0 || n > EDIT_LIMIT) throw new Error('size');
  const data = new Uint8Array(n);
  const block = new ArrayBuffer(Math.min(n, 128 * 1024));
  let pos = 0;
  while (pos < n) {
    const read = await fs.read(fd, block);
    if (read <= 0 || pos + read > n) throw new Error('read');
    data.set(new Uint8Array(block, 0, read), pos);
    pos += read;
  }
  return data;
}

export async function writeEditBytes(fd: number, bytes: Uint8Array): Promise<void> {
  let pos = 0;
  while (pos < bytes.length) {
    const n = await fs.write(fd, bytes.buffer.slice(pos, Math.min(pos + 128 * 1024, bytes.length)));
    if (n <= 0) throw new Error('write');
    pos += n;
  }
  await fs.fsync(fd);
}
