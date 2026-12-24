import { CpamcClient, ConfigSnapshot } from './CpamcClient';

export interface RouteMember {
  id: string;
  title: string;
  family: string;
  group: string;
  priority: number;
  weight: number | null;
  canPriority: boolean;
  canWeight: boolean;
  disabled: boolean;
  models: string[];
}

export interface RouteChange {
  id: string;
  priority?: number;
  weight?: number | null;
}

type Fields = Record<string, Object>;
interface FileRef { name: string; index: string }
interface Catalog { path: string; excluded: string[]; prefix: string; force: boolean; row: RouteMember }
interface Target { family: string; group: number; key: number }
interface Board {
  rows: RouteMember[];
  files: Map<string, FileRef>;
  targets: Map<string, Target>;
  catalogs: Catalog[];
}
interface FileList { files: Fields[] }
interface ModelList { models: Fields[] }
const COMPAT = 'openai-compatibility';
const FAMILIES: string[] = ['gemini', 'interactions', 'codex', 'meta', 'xai', 'claude', 'vertex', COMPAT];

function emptyBoard(): Board {
  return { rows: [], files: new Map<string, FileRef>(), targets: new Map<string, Target>(), catalogs: [] };
}

function text(v?: Object): string { return typeof v === 'string' ? v.trim() : ''; }
function safeLabel(v: Object, fallback: string): string {
  const s = text(v);
  if (!s || s.length > 100 || /[:@?&#\\\x00-\x1f]|\/\/|(?:sk-|AIza|ghp_|eyJ|Bearer |token-|api-key|authorization)|[a-z0-9_-]{32,}/i.test(s)) {
    return fallback;
  }
  return s;
}
function flag(v?: Object): boolean { return v === true || text(v).toLowerCase() === 'true'; }
function intField(v?: Object): number | null {
  if (typeof v !== 'number' && !/^[+-]?\d+$/.test(text(v))) return null;
  return Number.isSafeInteger(Number(v)) ? Number(v) : null;
}
function records(v?: Object): Fields[] {
  if (v === null || v === undefined) return [];
  if (!Array.isArray(v) || !(v as Object[]).every((x: Object) => !!x && typeof x === 'object' && !Array.isArray(x))) {
    throw new Error('路由列表格式异常，请刷新。');
  }
  return v as Fields[];
}
function modelNames(v?: Object): string[] {
  if (!Array.isArray(v)) return [];
  const models: string[] = [];
  const seen = new Set<string>();
  for (const item of v as Object[]) {
    if (!item) continue;
    const obj = item as Fields;
    const name = safeLabel(typeof item === 'string' ? item : obj['alias'] || obj['name'] || obj['id'], '');
    if (name && !seen.has(name.toLowerCase())) {
      seen.add(name.toLowerCase());
      models.push(name);
    }
  }
  return models;
}

// Glob matching without compiling server-supplied regular expressions.
function excludedBy(model: string, rule: string): boolean {
  const value = model.toLowerCase();
  const pattern = rule.toLowerCase();
  const parts = pattern.split('*');
  if (parts.length === 1) return pattern === value;
  const tail = parts[parts.length - 1];
  if (!value.startsWith(parts[0]) || !value.endsWith(tail)) return false;
  let offset = parts[0].length;
  for (let i = 1; i < parts.length - 1; i++) {
    const pos = value.indexOf(parts[i], offset);
    if (pos < 0) return false;
    offset = pos + parts[i].length;
  }
  return offset + tail.length <= value.length;
}
function assignModels(cat: Catalog, names: string[]): void {
  const result: string[] = [];
  names.forEach((name: string) => {
    if (cat.excluded.some((rule: string) => excludedBy(name, rule))) return;
    if (!cat.force || !cat.prefix) result.push(name);
    if (cat.prefix) result.push(`${cat.prefix}/${name}`);
  });
  cat.row.models = result;
}

function readConfig(snap: ConfigSnapshot, board: Board): void {
  const api = snap.data['api-keys'] as Fields;
  if (!api) return;
  const routing = snap.data['routing'] as Fields;
  const writable = !!snap.etag.trim() && snap.etag.trim() !== '*' && !snap.etag.startsWith('W/');
  for (const family of FAMILIES) {
    const compat = family === COMPAT;
    const groups = records(api[family]);
    // Raw identities live only for this pass, never in the board, row id, diagnostics or storage.
    const counts = new Map<string, number>();
    const identity = (group: Fields, key: Fields): string => JSON.stringify([text(group['name']),
      text(group['base-url']), text(key['api-key'])]);
    if (!compat) {
      groups.forEach((group: Fields) => {
        records(group['keys']).forEach((key: Fields) => {
          const id = identity(group, key);
          counts.set(id, (counts.get(id) || 0) + 1);
        });
      });
    }
    groups.forEach((group: Fields, g: number) => {
      const keys = records(group['keys']);
      const groupName = safeLabel(group['name'], `${compat ? 'OpenAI 兼容' : family} #${g + 1}`);
      for (let k = compat ? -1 : 0; k < keys.length; k++) {
        const key = k < 0 ? group : keys[k];
        const id = `config:${family}:${g}:${k}`;
        const rules = key['excluded-models'] ?? group['excluded-models'];
        const excluded = !compat && Array.isArray(rules) ? (rules as Object[]).map((r: Object) => text(r)) : [];
        const editable = writable && (compat || counts.get(identity(group, key)) === 1);
        const row: RouteMember = {
          id: id, family: family, group: groupName,
          title: k < 0 ? `${groupName} · 组优先级` : `${groupName} · Key ${k + 1}`,
          priority: intField(compat ? group['priority'] : key['priority'] ?? group['priority']) ?? 0,
          weight: k < 0 ? null : intField(key['weight']),
          canPriority: editable && (!compat || k < 0), canWeight: editable && k >= 0,
          disabled: compat ? flag(group['disabled']) : excluded.includes('*'), models: []
        };
        const names = modelNames(compat ? group['models'] : key['models'] ?? group['models']);
        const channel = family === 'interactions' ? 'gemini-interactions' : family;
        const cat: Catalog = { path: `/routing/model-definitions/${channel}`, excluded: excluded,
          prefix: safeLabel(compat ? group['prefix'] : key['prefix'] ?? group['prefix'], ''),
          force: routing?.['force-model-prefix'] === true, row: row };
        if (names.length) assignModels(cat, names);
        else if (!compat && !row.disabled) board.catalogs.push(cat);
        board.rows.push(row);
        board.targets.set(id, {family: family, group: g, key: k});
      }
    });
  }
}

function readFiles(list: FileList, board: Board): void {
  if (!Array.isArray(list.files)) throw new Error('无法核对凭据列表。');
  const files = records(list.files);
  const counts = new Map<string, number>();
  files.forEach((f: Fields) => {
    const name = text(f['name']);
    counts.set(name, (counts.get(name) || 0) + 1);
  });
  files.forEach((f: Fields, i: number) => {
    const name = text(f['name']);
    if (!name) return;
    const id = `file:${i}`;
    const writable = !flag(f['runtime_only'] ?? f['runtimeOnly']) && counts.get(name) === 1 &&
      f['name'] === name && !/[\\/\x00-\x1f]/.test(name) && name !== '..' && name !== '.';
    const row: RouteMember = {
      id: id, family: safeLabel(f['type'] || f['provider'], 'unknown'), group: '文件凭据',
      title: safeLabel(name.replace(/\.json$/i, ''), `文件凭据 #${i + 1}`),
      priority: intField(f['priority']) ?? 0, weight: intField(f['weight']),
      canPriority: writable, canWeight: writable,
      disabled: flag(f['disabled']) || f['status'] === 'disabled', models: modelNames(f['models'])
    };
    board.rows.push(row);
    const index = f['auth_index'] ?? f['authIndex'];
    board.files.set(id, {name: name, index: typeof index === 'number' ? String(index) : text(index)});
    if (!row.disabled && !row.models.length && counts.get(name) === 1) {
      board.catalogs.push({path: '/credentials/models?name=' + encodeURIComponent(name), excluded: [],
        force: false, prefix: '', row: row});
    }
  });
}

function matches(row: RouteMember, change: RouteChange): boolean {
  return (change.priority === undefined || row.priority === change.priority) &&
    (change.weight === undefined || row.weight === change.weight);
}
function clean(obj: Fields, clearWeight: boolean = false): Fields {
  const result: Fields = {};
  Object.keys(obj).forEach((key: string) => {
    if (key === '__proto__') throw new Error('配置字段异常');
    if (key !== 'auth_index' && key !== 'auth-index' && !(clearWeight && key === 'weight')) result[key] = obj[key];
  });
  return result;
}
function configPatch(snap: ConfigSnapshot, board: Board, changes: RouteChange[]): Fields {
  const families: Fields = {};
  const api = snap.data['api-keys'] as Fields;
  for (const change of changes) {
    const target = board.targets.get(change.id);
    if (!target) throw new Error('配置成员已变化。');
    const family = target.family;
    if (!families[family]) {
      // v8 uses array replacement: copy only complete touched families, including unedited siblings.
      const copy = records(api[family]).map((source: Fields): Fields => {
        const group = clean(source);
        if (Array.isArray(group['keys'])) group['keys'] = records(group['keys']).map((key: Fields) => clean(key));
        return group;
      });
      families[family] = copy;
    }
    const group = (families[family] as Fields[])[target.group];
    const obj = target.key < 0 ? group : records(group['keys'])[target.key];
    if (change.priority !== undefined) obj['priority'] = change.priority;
    if (change.weight === null) records(group['keys'])[target.key] = clean(obj, true);
    else if (change.weight !== undefined) obj['weight'] = change.weight;
  }
  return { 'api-keys': families };
}

export class RouteMembers {
  private client: CpamcClient;
  private board: Board = emptyBoard();
  private etag: string = '';
  private busy: boolean = false;

  constructor(client: CpamcClient) { this.client = client; }

  private async files(): Promise<FileList> {
    return await this.client.request('/credentials') as FileList;
  }

  private async models(board: Board): Promise<void> {
    const paths = new Map<string, Catalog[]>();
    board.catalogs.forEach((cat: Catalog) => {
      const list: Catalog[] = paths.get(cat.path) || [];
      list.push(cat);
      paths.set(cat.path, list);
    });
    const queue = Array.from(paths.keys());
    let cursor = 0;
    const worker = async (): Promise<void> => {
      while (cursor < queue.length) {
        const path = queue[cursor++];
        try {
          const payload = await this.client.request(path) as ModelList;
          const names = modelNames(payload.models);
          paths.get(path)?.forEach((cat: Catalog) => assignModels(cat, names));
        } catch { /* A missing catalog does not make the routing policy unreadable. */ }
      }
    };
    await Promise.all([worker(), worker(), worker(), worker()]);
    board.catalogs = [];
  }

  async load(): Promise<RouteMember[]> {
    if (this.busy) throw new Error('正在处理路由，请稍后重试。');
    this.busy = true;
    this.board = emptyBoard();
    this.etag = '';
    try {
      const board = emptyBoard();
      const snap = await this.client.configSnapshot();
      readConfig(snap, board);
      readFiles(await this.files(), board);
      await this.models(board);
      this.board = board;
      this.etag = snap.etag;
      return JSON.parse(JSON.stringify(board.rows)) as RouteMember[];
    } catch {
      throw new Error('路由读取失败，请检查配置与凭据的访问权限。');
    } finally { this.busy = false; }
  }

  private valid(row: RouteMember, change: RouteChange): boolean {
    if (change.priority !== undefined && (!row.canPriority || !Number.isSafeInteger(change.priority))) return false;
    if (change.weight !== undefined && (!row.canWeight || (change.weight !== null &&
      (!Number.isSafeInteger(change.weight) || change.weight < 0 || change.weight > 1000000)))) return false;
    return change.priority !== undefined || change.weight !== undefined;
  }

  private async checkFile(change: RouteChange, verify: boolean): Promise<FileRef> {
    const original = this.board.files.get(change.id);
    const row = this.board.rows.find((r: RouteMember) => r.id === change.id);
    if (!original || !row) throw new Error('凭据已变化');
    const fresh = emptyBoard();
    readFiles(await this.files(), fresh);
    const current = fresh.rows.find((r: RouteMember) => fresh.files.get(r.id)?.name === original.name);
    if (!current || !current.canPriority || current.family !== row.family ||
      fresh.files.get(current.id)?.index !== original.index || (verify ? !matches(current, change) :
      current.priority !== row.priority || current.weight !== row.weight || current.disabled !== row.disabled)) {
      throw new Error('凭据冲突或回读未确认');
    }
    return original;
  }

  private async latest(): Promise<ConfigSnapshot> {
    const snap = await this.client.configSnapshot();
    if (!this.etag || snap.etag !== this.etag) throw new Error('配置已变化');
    return snap;
  }

  async apply(changes: RouteChange[]): Promise<string> {
    if (this.busy) return '正在处理路由，请稍后重试。';
    const seen = new Set<string>();
    const files: RouteChange[] = [];
    const config: RouteChange[] = [];
    for (const c of changes) {
      const row = this.board.rows.find((r: RouteMember) => r.id === c.id);
      if (!row || seen.has(c.id) || !this.valid(row, c)) return '未提交：成员重复、只读或数值无效，请刷新后检查。';
      seen.add(c.id);
      if (matches(row, c)) continue;
      const change: RouteChange = { id: c.id, priority: c.priority, weight: c.weight };
      if (this.board.files.has(c.id)) files.push(change);
      else config.push(change);
    }
    const total = files.length + config.length;
    if (!total) return '没有需要保存的变更。';
    this.busy = true;
    let confirmed = 0;
    let attempted = 0;
    try {
      if (config.length && files.length) await this.latest();
      for (const c of files) {
        const ref = await this.checkFile(c, false);
        attempted++;
        await this.client.request('/credentials/fields', 'PATCH', JSON.stringify({name: ref.name, priority: c.priority, weight: c.weight}));
        await this.checkFile(c, true);
        confirmed++;
      }
      if (config.length) {
        const snap = await this.latest();
        const patch = configPatch(snap, this.board, config);
        attempted += config.length;
        await this.client.patchConfig(patch, snap.etag);
        const after = emptyBoard();
        readConfig(await this.client.configSnapshot(), after);
        for (const change of config) {
          const row = after.rows.find((r: RouteMember) => r.id === change.id);
          if (row && matches(row, change)) confirmed++;
        }
      }
    } catch { /* Never propagate upstream errors or configuration details into the UI. */ }
    finally {
      this.board = emptyBoard();
      this.etag = '';
      this.busy = false;
    }
    if (confirmed === total) return `已保存并核对 ${confirmed} 项。`;
    if (!attempted) return '未提交：配置或凭据冲突，或无法重新读取，请刷新后重试。';
    return `未全部确认：已核对 ${confirmed} 项，待确认 ${attempted - confirmed} 项，未提交 ${total - attempted} 项。请刷新核对后再试。`;
  }
}
