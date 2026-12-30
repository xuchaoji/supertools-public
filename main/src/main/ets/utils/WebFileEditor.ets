import { fileIo as fs } from '@kit.CoreFileKit';
import { buffer, util } from '@kit.ArkTS';

export const WEB_EDIT_LIMIT: number = 2 * 1024 * 1024;

/** 只用于 App 内文本编辑。暂存文件与 wwwroot 同文件系统，但不允许被 HTTP 列出或下载。 */
export function saveWebText(filesDir: string, path: string, original: string, text: string): boolean {
  const size = buffer.byteLength(text, 'utf8');
  if (size > WEB_EDIT_LIMIT) {
    throw new Error('Web editor size limit');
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
    // 两个窗口或 HTTP 上传可能已改写源文件。只在提交前核对，不声称提供跨进程文件锁。
    if (!fs.accessSync(path) || fs.statSync(path).size > WEB_EDIT_LIMIT || fs.readTextSync(path) !== original) {
      return false;
    }
    fs.renameSync(tmp, path);
    committed = true;
    return true;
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
