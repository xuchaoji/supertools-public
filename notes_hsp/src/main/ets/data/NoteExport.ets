import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { deriveTitle } from '../model/Note';

export function exportName(title: string, content: string): string {
  const name = (title.trim() || deriveTitle(content)).replace(/[\\/:*?"<>|\x00-\x1f]/g, '_')
    .replace(/\.md$/i, '').substring(0, 60).replace(/[\ud800-\udbff]$/, '').replace(/^[. ]+|[. ]+$/g, '');
  return `${name || '未命名笔记'}.md`;
}

/** 直接导出调用时的原文快照；即使沙箱保存失败也可另存。 */
export async function exportMarkdown(context: common.UIAbilityContext, title: string, content: string): Promise<boolean> {
  const options = new picker.DocumentSaveOptions();
  options.newFileNames = [exportName(title, content)];
  const paths = await new picker.DocumentViewPicker(context).save(options);
  if (!paths || !paths.length) {
    return false;
  }
  const bytes = new util.TextEncoder().encodeInto(content);
  const dest = await fs.open(paths[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  try {
    let offset = 0;
    while (offset < bytes.byteLength) {
      const written = await fs.write(dest.fd, bytes.buffer.slice(offset, bytes.byteLength));
      if (written <= 0) {
        throw new Error('Incomplete export');
      }
      offset += written;
    }
  } finally {
    await fs.close(dest);
  }
  return true;
}
