import { fileIo as fs } from '@kit.CoreFileKit';
import { BrowserChannel } from './SftpBrowser';
import { SyncNode, SyncOp } from './SftpSync';

export interface Verification { checked: number; failed: number; }

// Never infer equality from metadata. Build the candidates from both trees, not the existing differences.
export async function verifyContents(channel: BrowserChannel, left: SyncNode[], localRoot: string,
  right: SyncNode[], remoteRoot: string, ops: SyncOp[], progress: (n: number) => void,
  stopped: () => boolean): Promise<Verification> {
  const targets = new Map<string, SyncNode>();
  for (const row of right) targets.set(row.path, row);
  const matches: SyncNode[] = [];
  let budget = 0;
  for (const row of left) {
    if (row.dir || row.link || !row.path.startsWith(localRoot + '/')) continue;
    const other = targets.get(remoteRoot + row.path.slice(localRoot.length));
    if (!other || other.link || other.dir || other.size !== row.size) continue;
    budget += row.size;
    matches.push(row);
    if (budget > 256 * 1024 * 1024 || matches.length > 40) throw new Error('深度对比超出上限，请缩小目录或关闭深度对比');
  }
  const result: Verification = { checked: 0, failed: 0 };
  const plan = new Map<string, SyncOp>();
  for (const item of ops) plan.set(item.key, item);
  for (const row of matches) {
    if (stopped()) throw new Error('对比已停止，不生成计划');
    const key = row.path.slice(localRoot.length + 1);
    const other = targets.get(remoteRoot + '/' + key)!;
    progress(result.checked + result.failed + 1);
    try {
      const file = await fs.open(row.path, fs.OpenMode.READ_ONLY | fs.OpenMode.NOFOLLOW);
      try {
        const reply = await channel.request('digest', other.path, 'sha256', file.fd);
        const current = await fs.stat(file.fd);
        if (!reply.digest || !reply.data || !/^[0-9a-f]{64}$/.test(reply.digest) || !/^[0-9a-f]{64}$/.test(reply.data) ||
          reply.path !== other.path || current.size !== row.size || current.mtime !== row.mtime ||
          reply.meta.mtime !== other.mtime || reply.meta.size !== other.size) throw new Error('文件发生变化');
        if (reply.digest === reply.data) plan.delete(key);
        else if (!plan.has(key)) plan.set(key, { kind: 'conflict', key: key, left: row.path, right: other.path, size: row.size });
        result.checked++;
      } finally { await fs.close(file); }
    } catch (_) {
      result.failed++;
      plan.set(key, { kind: 'conflict', key: key, left: row.path, right: other.path, size: row.size });
    }
  }
  if (stopped()) throw new Error('对比已停止，不生成计划');
  ops.length = 0;
  plan.forEach((op: SyncOp) => { ops.push(op); });
  return result;
}
