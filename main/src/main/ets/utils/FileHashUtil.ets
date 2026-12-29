import { fileIo as fs } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

export interface FileDigest {
  name: string;
  value: string;
}

const ALGORITHMS: string[] = ['MD5', 'SHA1', 'SHA256', 'SHA512'];
const HEX_LENGTHS: number[] = [32, 40, 64, 128];

export function compareDigest(input: string, results: FileDigest[]): string {
  const value = input.replace(/\s/g, '').toLowerCase();
  if (!value) return '';
  const index = HEX_LENGTHS.indexOf(value.length);
  if (index < 0 || !/^[0-9a-f]+$/.test(value)) {
    return '请输入 32、40、64 或 128 位十六进制校验值';
  }
  const name = ALGORITHMS[index];
  const result = results.find((item: FileDigest) => item.name === name);
  if (!result) return `已识别 ${name}，等待计算结果`;
  return result.value === value ? `${name} 校验一致` : `${name} 校验不一致`;
}

function hex(bytes: Uint8Array): string {
  let value = '';
  for (let i = 0; i < bytes.length; i++) {
    value += bytes[i].toString(16).padStart(2, '0');
  }
  return value;
}

// 每个任务独占文件描述符和一块缓冲区；完成全部 update 后才复用缓冲区。
export async function hashFile(uri: string, cancelled: () => boolean,
  progress: (done: number, total: number) => void): Promise<FileDigest[]> {
  const file = await fs.open(uri, fs.OpenMode.READ_ONLY);
  try {
    if (cancelled()) return [];
    const before = await fs.stat(file.fd);
    const size = before.size;
    if (!Number.isSafeInteger(size) || size < 0) throw new Error('无法获取文件大小');
    if (cancelled()) return [];
    progress(0, size);
    const engines = ALGORITHMS.map((name: string) => cryptoFramework.createMd(name));
    const buffer = new ArrayBuffer(256 * 1024);
    let done = 0;
    let last = Date.now();
    while (done < size) {
      if (cancelled()) return [];
      const count = await fs.read(file.fd, buffer);
      if (cancelled()) return [];
      if (count <= 0 || done + count > size) throw new Error('读取不完整或文件已更改');
      const bytes = new Uint8Array(buffer, 0, count);
      for (const engine of engines) {
        await engine.update({ data: bytes });
        if (cancelled()) return [];
      }
      done += count;
      const now = Date.now();
      if (now - last >= 100) {
        progress(done, size);
        last = now;
      }
    }
    const after = await fs.stat(file.fd);
    if (after.size !== size || after.mtime !== before.mtime) throw new Error('读取时文件已更改');
    const results: FileDigest[] = [];
    for (let i = 0; i < engines.length; i++) {
      if (cancelled()) return [];
      const bytes = (await engines[i].digest()).data;
      results.push({ name: ALGORITHMS[i], value: hex(bytes) });
    }
    if (cancelled()) return [];
    progress(size, size);
    return results;
  } finally {
    await fs.close(file);
  }
}
