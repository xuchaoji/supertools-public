import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { Toast } from '../utils/Toast';

interface Appearance {
  theme: string;
  cursorStyle: string;
  cursorBlink: boolean;
  lineHeight: number;
}
interface Snippet {
  name: string;
  text: string;
}

export function appearanceText(raw: string): string {
  if (typeof raw !== 'string' || raw.length > 512) return '';
  const a = JSON.parse(raw) as Appearance;
  if (!['midnight', 'solarizedDark', 'solarizedLight', 'monokai', 'dracula', 'paper', 'green'].includes(a.theme) ||
    !['bar', 'block', 'underline'].includes(a.cursorStyle) || typeof a.cursorBlink !== 'boolean' ||
    ![1, 1.15, 1.3, 1.5].includes(a.lineHeight)) return '';
  const clean: Appearance = { theme: a.theme, cursorStyle: a.cursorStyle, cursorBlink: a.cursorBlink, lineHeight: a.lineHeight };
  return JSON.stringify(clean);
}

export function snippetText(raw: string): string {
  if (typeof raw !== 'string' || raw.length > 160000) return '';
  const items = JSON.parse(raw) as Snippet[];
  if (!Array.isArray(items) || items.length > 32) return '';
  const clean: Snippet[] = [];
  for (const item of items) {
    if (typeof item.name !== 'string' || !item.name.trim() || item.name.length > 32 ||
      typeof item.text !== 'string' || !item.text || item.text.length > 2048 ||
      /[\x00-\x08\x0b-\x1f\x7f-\x9f]/.test(item.text)) return '';
    clean.push({ name: item.name, text: item.text });
  }
  return JSON.stringify(clean);
}

// Fixed sandbox paths. Do not put long commands in a single Preferences value (8 KiB limit).
export function snippetsAt(dir: string, raw?: string): string {
  const path = dir + '/ssh-snippets-v1.json';
  if (!dir) return '';
  if (raw === undefined) return fs.accessSync(path) ? snippetText(fs.readTextSync(path)) : '[]';
  const text = snippetText(raw);
  if (!text) return '';
  const temp = path + '.tmp';
  const f = fs.openSync(temp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
  try {
    const bytes = new util.TextEncoder().encodeInto(text);
    if (fs.writeSync(f.fd, bytes.buffer) !== bytes.length) throw new Error('Incomplete write');
  } finally { fs.closeSync(f); }
  fs.renameSync(temp, path);
  return text;
}

export function allowedUrl(value: string): boolean {
  return typeof value === 'string' && value.length <= 2048 &&
    !/[\s\\\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2066-\u2069]/.test(value) &&
    /^https?:\/\/(?:[a-z0-9.-]+|\[[0-9a-f:]+\])(?::\d{1,5})?(?:[/?#]|$)/i.test(value);
}

export async function saveTranscript(ctx: common.UIAbilityContext, text: string): Promise<void> {
  try {
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [`SSH-${Date.now()}.txt`];
    const files = await new picker.DocumentViewPicker(ctx).save(options);
    if (!files.length) return;
    const file = await fs.open(files[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      const bytes = new util.TextEncoder().encodeInto(text);
      let offset = 0;
      while (offset < bytes.length) {
        const count = await fs.write(file.fd, bytes.buffer.slice(offset));
        if (count <= 0) throw new Error('Incomplete write');
        offset += count;
      }
    } finally { await fs.close(file); }
    Toast.show('已导出终端文本');
  } catch (_) { Toast.show('未完成导出'); }
}
