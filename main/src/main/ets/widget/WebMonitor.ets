import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import { GlobalContextHolder } from '../utils/GlobalContextHolder';

export interface WebHit {
  path: string;
  direction: string;
  bytes: number;
  at: number;
}
export interface WebPrefs {
  pinned: boolean;
  paths: string[];
  limit: number;
  filter: boolean;
}
interface FileTotal {
  last: WebHit;
  count: number;
}
interface Snapshot {
  history: WebHit[];
  totals: FileTotal[];
  running: boolean;
  checked: number;
}
interface CardConfig {
  size: number;
  prefs: WebPrefs;
}

// 仅 Web 服务所在进程写快照，卡片扩展仅读快照。配置按实例分文件保存。
const SNAP = 'activity.json';
let current: Snapshot | undefined;
let pending: number = -1;
let pulse: number = -1;
let lastFlush: number = 0;
let pinned = new Set<string>();

function folder(ctx: common.Context): string {
  return ctx.filesDir + '/web_monitor';
}
function configName(id: string): string {
  if (!/^\d{1,20}$/.test(id)) throw new Error('Invalid form ID');
  return id + '.json';
}
function write(ctx: common.Context, name: string, data: string): void {
  const dir = folder(ctx);
  if (!fs.accessSync(dir)) fs.mkdirSync(dir, true);
  const target = dir + '/' + name;
  const tmp = target + '.part';
  const file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
  try {
    fs.writeSync(file.fd, data);
  } finally {
    fs.closeSync(file);
  }
  fs.renameSync(tmp, target);
}
function load(ctx: common.Context): Snapshot {
  try {
    const data = JSON.parse(fs.readTextSync(folder(ctx) + '/' + SNAP)) as Snapshot;
    if (Array.isArray(data.history) && Array.isArray(data.totals)) return data;
  } catch (_) {}
  return { history: [], totals: [], running: false, checked: 0 };
}
function live(ctx: common.Context): Snapshot {
  if (!current) current = load(ctx);
  return current;
}
function readConfig(ctx: common.Context, id: string, size: number): CardConfig {
  try {
    const cfg = JSON.parse(fs.readTextSync(folder(ctx) + '/' + configName(id))) as CardConfig;
    if ((!size || size === cfg.size) && cfg.prefs && Array.isArray(cfg.prefs.paths)) return cfg;
  } catch (_) {}
  const prefs: WebPrefs = { pinned: false, paths: [], limit: size === 4 ? 1 : 3, filter: true };
  return { size: size === 4 ? 4 : 8, prefs: prefs };
}
function cardIds(ctx: common.Context): string[] {
  try {
    return fs.listFileSync(folder(ctx)).filter((file: string) => /^\d{1,20}\.json$/.test(file))
      .map((file: string) => file.slice(0, -5));
  } catch (_) {
    return [];
  }
}
function two(n: number): string {
  return String(n).padStart(2, '0');
}
function hm(d: Date): string {
  return `${two(d.getHours())}:${two(d.getMinutes())}`;
}
function when(at: number): string {
  const d = new Date(at);
  if (d.toDateString() === new Date().toDateString()) return `${hm(d)}:${two(d.getSeconds())}`;
  return `${two(d.getMonth()+1)}-${two(d.getDate())} ${hm(d)}`;
}
function ignored(hit: WebHit): boolean {
  return hit.direction === 'down' && /\.(css|js|map|woff2?|ttf|ico)$|(^|\/)favicon(\.[^/]*)?$/i.test(hit.path);
}
function render(id: string, cfg: CardConfig, state: Snapshot): Record<string, string> {
  const p = cfg.prefs;
  const status = !state.running ? '已停止' : Date.now() - state.checked > 12 * 60000 ? '待确认' : '运行中';
  const data: Record<string, string> = {
    'id': id, 'size': String(cfg.size), 'status': status, 'mode': p.pinned ? '指定文件' : '最近访问',
    'updated': state.checked ? hm(new Date(state.checked)) : '--:--'
  };
  const paths: string[] = p.pinned ? p.paths.slice(0, p.limit) : [];
  if (!p.pinned) {
    for (const total of state.totals) {
      if (p.filter && ignored(total.last)) continue;
      paths.push(total.last.path);
      if (paths.length >= p.limit) break;
    }
  }
  data['rows'] = String(paths.length);
  for (let i = 0; i < 3; i++) {
    const path = paths[i] ?? '';
    const total = state.totals.find((t: FileTotal) => t.last.path === path);
    data['name' + i] = path.substring(path.lastIndexOf('/') + 1).replace(/[\x00-\x1f\u202a-\u202e]/g, '');
    data['time' + i] = total ? when(total.last.at) : '未访问';
    data['count' + i] = `${total ? total.count : 0}次`;
    data['arrow' + i] = total ? (total.last.direction === 'up' ? '↑' : '↓') : '';
  }
  return data;
}
function push(id: string, cfg: CardConfig, state: Snapshot): Promise<void> {
  return formProvider.updateForm(id, formBindingData.createFormBindingData(render(id, cfg, state)));
}
function failed(): void {
  console.warn('WebMonitor: card update deferred');
}
export function addWebCard(ctx: common.Context, id: string, size: number): Record<string, string> {
  const cfg = readConfig(ctx, id, size);
  try {
    write(ctx, configName(id), JSON.stringify(cfg));
  } catch (_) { failed(); }
  return render(id, cfg, load(ctx));
}
export function refreshWebCard(ctx: common.Context, id: string): void {
  push(id, readConfig(ctx, id, 0), load(ctx)).catch(failed);
}
export function removeWebCard(ctx: common.Context, id: string): void {
  try {
    fs.unlinkSync(folder(ctx) + '/' + configName(id));
  } catch (_) {}
}
export function getWebPrefs(id: string, size: number): WebPrefs {
  const ctx = GlobalContextHolder.getInstance().uiAbilityContext;
  if (!ctx) throw new Error('Missing context');
  return readConfig(ctx, id, size).prefs;
}
export async function saveWebPrefs(id: string, size: number, prefs: WebPrefs): Promise<void> {
  const ctx = GlobalContextHolder.getInstance().uiAbilityContext;
  if (!ctx || !fs.accessSync(folder(ctx) + '/' + configName(id))) throw new Error('Card removed');
  const old = readConfig(ctx, id, 0);
  if (size !== old.size || !Number.isInteger(prefs.limit) || prefs.limit < 1 || prefs.limit > (size === 4 ? 1 : 3) ||
    (prefs.pinned && !prefs.paths.length)) throw new Error('Invalid layout');
  const cfg: CardConfig = { size: size, prefs: prefs };
  write(ctx, configName(id), JSON.stringify(cfg));
  try {
    await push(id, cfg, live(ctx));
    if (prefs.pinned) prefs.paths.forEach((path: string) => { pinned.add(path); });
  } catch (err) {
    if (fs.accessSync(folder(ctx) + '/' + configName(id))) write(ctx, configName(id), JSON.stringify(old));
    throw err as Error;
  }
}
export function getHistory(): WebHit[] {
  const ctx = GlobalContextHolder.getInstance().uiAbilityContext;
  return ctx ? live(ctx).history.slice() : [];
}
function flush(): void {
  clearTimeout(pending);
  pending = -1;
  const ctx = GlobalContextHolder.getInstance().uiAbilityContext;
  if (!ctx) return;
  const state = live(ctx);
  lastFlush = Date.now();
  state.checked = lastFlush;
  try {
    write(ctx, SNAP, JSON.stringify(state));
    pinned.clear();
    for (const id of cardIds(ctx)) {
      const cfg = readConfig(ctx, id, 0);
      if (cfg.prefs.pinned) cfg.prefs.paths.forEach((path: string) => { pinned.add(path); });
      push(id, cfg, state).catch(failed);
    }
  } catch (_) { failed(); }
  AppStorage.setOrCreate<number>('WebHistoryVersion', (AppStorage.get<number>('WebHistoryVersion') ?? 0) + 1);
}
export function clearHistory(): void {
  const ctx = GlobalContextHolder.getInstance().uiAbilityContext;
  if (!ctx) return;
  const state = live(ctx);
  state.history = [];
  state.totals = [];
  flush();
}
export function setWebRunning(running: boolean): void {
  const ctx = GlobalContextHolder.getInstance().uiAbilityContext;
  if (!ctx) return;
  const state = live(ctx);
  state.running = running;
  clearInterval(pulse);
  // 仅服务存活期间确认状态；系统回调读取过期快照时不宣称仍在运行。
  if (running) pulse = setInterval(flush, 5 * 60000);
  flush();
}
export function recordTransfer(path: string, direction: string, bytes: number): void {
  const ctx = GlobalContextHolder.getInstance().uiAbilityContext;
  if (!ctx || !path) return;
  const state = live(ctx);
  const hit: WebHit = { path: path.replace(/^\/+/, ''), direction: direction, bytes: bytes, at: Date.now() };
  state.history.unshift(hit);
  if (state.history.length > 200) state.history.pop();
  const index = state.totals.findIndex((t: FileTotal) => t.last.path === hit.path);
  const count = index < 0 ? 1 : state.totals.splice(index, 1)[0].count + 1;
  const total: FileTotal = { last: hit, count: count };
  state.totals.unshift(total);
  if (state.totals.length > 500) {
    for (let i = state.totals.length - 1; i > 0; i--) {
      if (!pinned.has(state.totals[i].last.path)) {
        state.totals.splice(i, 1);
        break;
      }
    }
  }
  // 每笔传输均计数，连续请求最多每两秒合并落盘并刷新一次。
  if (pending === -1) pending = setTimeout(flush, Math.max(0, 2000 - (Date.now() - lastFlush)));
}
