import { common } from '@kit.AbilityKit';
import { buffer, util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { Note, NoteMeta } from '../model/Note';
import { documentNote, MAX_BATCH, MAX_DOCUMENT_BYTES, MAX_PACKAGE_BYTES, packLibrary, previewMerge, TransferCodec, TransferPreview, unpackLibrary } from '../model/TransferCore';
import { NotesSdk } from './NotesSdk';

class SystemCodec implements TransferCodec {
  bytes(text: string): number {
    return buffer.byteLength(text, 'utf8');
  }

  sha256(text: string): string {
    const hash = cryptoFramework.createMd('SHA256');
    if (text.length > 0) {
      const input: cryptoFramework.DataBlob = { data: new util.TextEncoder().encodeInto(text) };
      hash.updateSync(input);
    }
    return buffer.from(hash.digestSync().data).toString('hex');
  }
}

const codec = new SystemCodec();

async function readUtf8(uri: string, limit: number): Promise<string> {
  const file = await fs.open(uri, fs.OpenMode.READ_ONLY);
  try {
    const size = (await fs.stat(file.fd)).size;
    if (size < 0 || size > limit) {
      throw new Error('文件过大');
    }
    const bytes = new Uint8Array(size);
    const chunk = new ArrayBuffer(Math.min(65536, size + 1));
    let offset = 0;
    while (true) {
      const count = await fs.read(file.fd, chunk);
      if (count === 0) {
        break;
      }
      if (count < 0 || offset + count > size) {
        throw new Error('读取时文件已更改');
      }
      bytes.set(new Uint8Array(chunk, 0, count), offset);
      offset += count;
    }
    if (offset !== size) {
      throw new Error('读取不完整');
    }
    if (!size) {
      return '';
    }
    // 反向逐字节验证，避免解码器替换损坏序列或吞掉 BOM。
    const text = buffer.from(bytes).toString('utf8');
    const encoded = new util.TextEncoder().encodeInto(text);
    if (encoded.length !== bytes.length || encoded.some((b: number, i: number) => b !== bytes[i])) {
      throw new Error('编码不是 UTF-8');
    }
    return text;
  } finally {
    await fs.close(file);
  }
}

async function writePackage(uri: string, raw: string): Promise<void> {
  const bytes = new util.TextEncoder().encodeInto(raw);
  const file = await fs.open(uri, fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  try {
    let offset = 0;
    while (offset < bytes.length) {
      const written = await fs.write(file.fd, bytes.buffer.slice(offset, Math.min(offset + 262144, bytes.length)));
      if (written <= 0) {
        throw new Error('备份写入不完整');
      }
      offset += written;
    }
    await fs.fsync(file.fd);
  } finally {
    await fs.close(file);
  }
}

function allMetadata(): NoteMeta[] {
  return NotesSdk.list().concat(NotesSdk.listTrash());
}

/** 无 UI 服务。先预览，再由调用方确认后提交。提交时仓库再次检查 ID，禁止覆盖。 */
export class NoteTransferService {
  static backup(): string {
    const notes: Note[] = [];
    let size = 0;
    for (const meta of allMetadata()) {
      const note = meta.deletedAt ? NotesSdk.loadTrash(meta.id) : NotesSdk.load(meta.id);
      if (note === null) {
        throw new Error('读取笔记失败，已停止备份');
      }
      size += codec.bytes(note.content);
      if (size > MAX_PACKAGE_BYTES) {
        throw new Error('备份超过 32 MiB');
      }
      notes.push(note);
    }
    return packLibrary(notes, codec);
  }

  static previewRestore(raw: string): TransferPreview {
    return previewMerge(unpackLibrary(raw, codec), allMetadata(), () => NotesSdk.createDraft().id, true);
  }

  static async previewImport(uris: string[]): Promise<TransferPreview> {
    if (!uris.length || uris.length > MAX_BATCH) {
      throw new Error('一次请选择 1 至 100 个文件');
    }
    const docs: Note[] = [];
    const errors: string[] = [];
    let remaining = MAX_PACKAGE_BYTES;
    for (const uri of uris) {
      let name = `文件 ${docs.length + errors.length + 1}`;
      try {
        name = new fileUri.FileUri(uri).name;
        const text = await readUtf8(uri, Math.min(remaining, MAX_DOCUMENT_BYTES));
        docs.push(documentNote(name, text, codec));
        remaining -= codec.bytes(text);
      } catch (error) {
        errors.push(`${name}：${(error as Error).message || '读取失败'}`);
      }
    }
    if (errors.length) {
      throw new Error(`${errors.length} 个文件未通过检查，本批未导入。\n${errors.join('\n')}`);
    }
    return previewMerge(docs, allMetadata(), () => NotesSdk.createDraft().id);
  }

  static commit(plan: TransferPreview): void {
    if (plan.notes.length) {
      NotesSdk.insertBatch(plan.notes);
    }
  }
}

async function confirmTransfer(ui: UIContext, title: string, message: string, action: string): Promise<boolean> {
  try {
    const answer = await ui.getPromptAction().showDialog({ title: title, message: message,
      buttons: [{ text: '取消', color: '#808080' }, { text: action, color: '#0A59F7' }] });
    return answer.index === 1;
  } catch (error) {
    return false;
  }
}

async function saveLibrary(ui: UIContext, view: picker.DocumentViewPicker): Promise<string> {
  const count = NotesSdk.list().length;
  const trash = NotesSdk.listTrash().length;
  if (!await confirmTransfer(ui, '备份全部笔记', `包含 ${count} 篇笔记和回收站 ${trash} 篇。备份为明文 JSON，请妥善保管。`, '选择位置')) {
    return '';
  }
  const raw = NoteTransferService.backup();
  const options = new picker.DocumentSaveOptions();
  options.newFileNames = [`MarkdownNotes-${Date.now()}.json`];
  const paths = await view.save(options);
  if (!paths || !paths.length) {
    return '';
  }
  await writePackage(paths[0], raw);
  return `已备份 ${count + trash} 篇，含回收站 ${trash} 篇`;
}

async function mergeLibrary(ui: UIContext, view: picker.DocumentViewPicker, restore: boolean): Promise<string> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = restore ? 1 : MAX_BATCH;
  options.fileSuffixFilters = restore ? ['笔记备份|.json'] : ['Markdown 和文本|.md,.txt'];
  const paths = await view.select(options);
  if (!paths || !paths.length) {
    return '';
  }
  const plan = restore ? NoteTransferService.previewRestore(await readUtf8(paths[0], MAX_PACKAGE_BYTES)) :
    await NoteTransferService.previewImport(paths);
  const count = plan.notes.length;
  if (!count) {
    return '备份中没有笔记';
  }
  const action = restore ? '恢复' : '导入';
  const conflicts = plan.conflicts;
  let detail = `新增 ${count - plan.trashCount} 篇，回收站 ${plan.trashCount} 篇。\n冲突 ${conflicts.length} 篇，均以副本合并，不覆盖现有笔记。`;
  if (conflicts.length) {
    detail += '\n' + conflicts.slice(0, 5).join('\n') + (conflicts.length > 5 ? '\n…' : '');
  }
  if (!await confirmTransfer(ui, `${action}预览`, detail, `确认${action}`)) {
    return '';
  }
  NoteTransferService.commit(plan);
  return `已${action} ${count} 篇，冲突副本 ${conflicts.length} 篇`;
}

let busy = false;

/** 宿主入口；取消返回空串。完成后刷新当前列表。 */
export async function runTransfer(context: UIContext, action: string): Promise<string> {
  if (busy) {
    return '正在处理其他笔记文件';
  }
  busy = true;
  try {
    const host = context.getHostContext() as common.UIAbilityContext;
    NotesSdk.init(host);
    const view = new picker.DocumentViewPicker(host);
    if (action === 'backup') {
      return await saveLibrary(context, view);
    }
    if (action !== 'import' && action !== 'restore') {
      return '未知的笔记操作';
    }
    return await mergeLibrary(context, view, action === 'restore');
  } catch (error) {
    const reason = (error as Error).message || '请检查文件和存储空间';
    const message = action === 'backup' ? '备份未完成' : '处理失败，现有笔记未修改';
    try {
      await context.getPromptAction().showDialog({ title: message, message: reason,
        buttons: [{ text: '知道了', color: '#0A59F7' }] });
      return '';
    } catch (dialogError) {
      return message;
    }
  } finally {
    busy = false;
  }
}
