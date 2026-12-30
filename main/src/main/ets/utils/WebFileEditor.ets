import { fileIo as fs } from '@kit.CoreFileKit';
import { buffer, taskpool, util } from '@kit.ArkTS';

export const WEB_EDIT_LIMIT: number = 2 * 1024 * 1024;

@Concurrent
function readEditorText(path: string, limit: number): string | number {
  if (fs.statSync(path).size > limit) return -1;
  const text = fs.readTextSync(path);
  if (buffer.byteLength(text, 'utf8') > limit) return -1;
  return text;
}

export async function loadWebText(path: string): Promise<string | number> {
  return await taskpool.execute(readEditorText, path, WEB_EDIT_LIMIT) as string | number;
}

/** 暂存文件与 wwwroot 同文件系统，但不允许被 HTTP 列出或下载。 */
@Concurrent
function commitEditorText(filesDir: string, path: string, original: string, text: string, copyName: string,
  limit: number): string {
  const size = buffer.byteLength(text, 'utf8');
  if (size > limit) {
    return 'oversize';
  }
  const tmp = `${filesDir}/.web-edit-${util.generateRandomUUID(true)}.part`;
  const file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
  let committed = false;
  try {
    try {
      if (size > 0 && fs.writeSync(file.fd, text) !== size) {
        throw new Error('Incomplete web editor write');
      }
      fs.fsyncSync(file.fd);
    } finally {
      fs.closeSync(file);
    }
    if (copyName) {
      if (copyName.includes('/') || copyName === '.' || copyName === '..') throw new Error('Invalid copy name');
      // 模式 1 在目标已存在时抛错，不能覆盖其他副本。
      fs.moveFileSync(tmp, path.slice(0, path.lastIndexOf('/') + 1) + copyName, 1);
    } else {
      // HTTP 上传不在编辑器队列中，提交前再次核对原文。
      if (!fs.accessSync(path) || fs.statSync(path).size > limit || fs.readTextSync(path) !== original) {
        return 'conflict';
      }
      fs.renameSync(tmp, path);
    }
    committed = true;
    return 'saved';
  } finally {
    if (!committed) {
      try {
        fs.unlinkSync(tmp);
      } catch (_) {
        // 删除失败不得掩盖原始错误，也不能改动原文件。
      }
    }
  }
}

export function webCopyName(name: string): string {
  const dot = name.lastIndexOf('.');
  const base = dot > 0 ? name.slice(0, dot) : '文本';
  const ext = dot >= 0 ? name.slice(dot) : '.txt';
  const stem = buffer.byteLength(base, 'utf8') > 200 ? '文本' : base;
  return `${stem}-副本-${util.generateRandomUUID(true).slice(0, 8)}${ext}`;
}

export async function saveWebText(filesDir: string, path: string, original: string, text: string,
  copyName: string = ''): Promise<string> {
  // 同名串行队列避免本应用多个编辑窗口同时通过原文校验。
  const runner = new taskpool.SequenceRunner('web-file-editor');
  const task = new taskpool.Task(commitEditorText, filesDir, path, original, text, copyName, WEB_EDIT_LIMIT);
  return await runner.execute(task) as string;
}
