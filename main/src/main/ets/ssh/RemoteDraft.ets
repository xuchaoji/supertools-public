import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { editDigest, readEditBytes, writeEditBytes } from './RemoteEditText';

export interface DraftRecord {
  at: number;
  scope: string;
  path: string;
  digest: string;
  text: string;
}

export function checkDraft(raw: string, scope: string, path: string, now: number): DraftRecord | null {
  try {
    const d = JSON.parse(raw) as DraftRecord;
    if (!scope || d.scope !== scope || d.path !== path || !Number.isSafeInteger(d.at) || d.at > now ||
      now - d.at > 604800000 || typeof d.digest !== 'string' || !/^[a-f0-9]{64}$/.test(d.digest) ||
      typeof d.text !== 'string' || d.text.includes('\r') || /[\x00-\x08\x0b\x0c\x0e-\x1f]/.test(d.text)) return null;
    let lineStart = 0;
    for (let i = 0; i < d.text.length; i++) {
      if (i - lineStart >= 32768) return null;
      if (d.text[i] === '\n') lineStart = i + 1;
    }
    return d;
  } catch (_) { return null; }
}

async function location(dir: string, scope: string, path: string): Promise<string> {
  if (!scope || !path.startsWith('/')) throw new Error('仅已保存的主机可暂存草稿');
  const key = await editDigest(new util.TextEncoder().encodeInto(JSON.stringify([scope, path])));
  return `${dir}/sftp-draft-${key}`;
}

export async function writeDraft(dir: string, scope: string, path: string, digest: string, text: string): Promise<void> {
  const target = await location(dir, scope, path);
  const d: DraftRecord = { at: Date.now(), scope: scope, path: path, digest: digest, text: text };
  const raw = JSON.stringify(d);
  const bytes = new util.TextEncoder().encodeInto(raw);
  if (bytes.length > 2097152 || !checkDraft(raw, scope, path, Date.now())) throw new Error('草稿格式或大小超限，请导出');
  const tmp = target + '.' + util.generateRandomUUID(true);
  const file = await fs.open(tmp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.NOFOLLOW);
  try {
    try { await writeEditBytes(file.fd, bytes); } finally { await fs.close(file); }
    await fs.rename(tmp, target);
  } catch (_) {
    try { await fs.unlink(tmp); } catch (_) {}
    throw new Error('草稿写入失败');
  }
}

export async function readDraft(dir: string, scope: string, path: string): Promise<DraftRecord | null> {
  if (!scope) return null;
  try {
    const target = await location(dir, scope, path);
    const f = await fs.open(target, fs.OpenMode.READ_ONLY | fs.OpenMode.NOFOLLOW);
    let raw = '';
    try { raw = util.TextDecoder.create('utf-8', { fatal: true }).decodeWithStream(await readEditBytes(f.fd)); }
    finally { await fs.close(f); }
    const saved = checkDraft(raw, scope, path, Date.now());
    if (!saved) await fs.unlink(target);
    return saved;
  } catch (_) { return null; }
}

export async function forgetDraft(dir: string, scope: string, path: string): Promise<void> {
  if (scope) await fs.unlink(await location(dir, scope, path));
}
