import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import { PageNames } from '../constant/PageNames';

export interface QuickItem {
  key: string;
  label: string;
  icon: string;
  route: string;
}

// 卡片仅开放公开工具。来自 Want 的参数不能直接作为路由名。
export const QUICK_ITEMS: QuickItem[] = [
  { key: 'record', label: '录屏', icon: '●', route: PageNames.SCREEN_RECORD },
  { key: 'notes', label: '笔记', icon: '文', route: PageNames.MARKDOWN_NOTES_PAGE },
  { key: 'color', label: '取色器', icon: '◈', route: PageNames.COLOR_PICKER },
  { key: 'qr', label: '二维码', icon: '▦', route: PageNames.QR_CODE_PAGE },
  { key: 'web', label: '本地服务', icon: '⇄', route: PageNames.LOCAL_WEB_PAGE },
  { key: 'device', label: '设备信息', icon: '◎', route: PageNames.DEVICE_INFO_PAGE },
  { key: 'text', label: '编解码', icon: 'A', route: PageNames.STR_CONVERT },
  { key: 'home', label: '工具箱', icon: '＋', route: PageNames.HOME_PAGE }
];

export function getQuickRoute(key: string): string {
  if (key === 'webEdit') return 'WebEditPage';
  if (key === 'edit') return 'QuickEditPage';
  const item = QUICK_ITEMS.find((entry: QuickItem) => entry.key === key);
  return item ? item.route : '';
}

export function defaultKeys(size: number): string[] {
  return QUICK_ITEMS.slice(0, size === 8 ? 8 : 4).map((entry: QuickItem) => entry.key);
}

function pathFor(context: common.Context, id: string): string {
  if (!/^\d{1,20}$/.test(id)) throw new Error('Invalid form ID');
  return `${context.filesDir}/quick_${id}.txt`;
}

function valid(keys: string[]): boolean {
  return (keys.length === 4 || keys.length === 8) && keys.every((key: string) =>
    QUICK_ITEMS.some((entry: QuickItem) => entry.key === key));
}

// 扩展和主应用可能分属不同进程，直接读同一沙箱内的小文件，避免缓存不同步。
export function getKeys(context: common.Context, id: string, size: number): string[] {
  try {
    const keys = fs.readTextSync(pathFor(context, id)).split(',');
    if (valid(keys) && (size === 0 || size === keys.length)) return keys;
  } catch (_) {
    // 新卡片尚无配置。
  }
  return defaultKeys(size);
}

function store(context: common.Context, id: string, keys: string[]): void {
  const path = pathFor(context, id);
  const temp = path + '.tmp';
  const file = fs.openSync(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
  try {
    fs.writeSync(file.fd, keys.join(','));
  } finally {
    fs.closeSync(file);
  }
  fs.renameSync(temp, path);
}

function payload(id: string, keys: string[]): Record<string, string> {
  const data: Record<string, string> = { 'id': id, 'size': String(keys.length) };
  keys.forEach((key: string, index: number) => {
    const item = QUICK_ITEMS.find((entry: QuickItem) => entry.key === key) ?? QUICK_ITEMS[index];
    data['key' + index] = key;
    data['label' + index] = item.label;
    data['icon' + index] = item.icon;
  });
  return data;
}

export function readCard(context: common.Context, id: string, size: number): Record<string, string> {
  const keys = getKeys(context, id, size);
  if (size > 0) {
    try {
      store(context, id, keys);
    } catch (_) {
      console.warn('QuickCard: unable to persist initial layout');
    }
  }
  return payload(id, keys);
}

export async function saveCard(context: common.Context, id: string, keys: string[]): Promise<void> {
  if (!valid(keys)) throw new Error('Invalid quick tools');
  const previous = getKeys(context, id, 0);
  store(context, id, keys);
  try {
    await formProvider.updateForm(id, formBindingData.createFormBindingData(payload(id, keys)));
  } catch (err) {
    store(context, id, previous);
    throw err as Error;
  }
}

export function removeCard(context: common.Context, id: string): void {
  try {
    fs.unlinkSync(pathFor(context, id));
  } catch (_) {
    // 临时卡片可能没有配置文件。
  }
}
