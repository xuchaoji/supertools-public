import { absolute, BrowserChannel, isLink, joinPath, plain, validName } from './SftpBrowser';
import { fileIo as fs } from '@kit.CoreFileKit';

export interface SyncNode { path: string; dir: boolean; size: number; mtime: number; link: boolean; }
export interface SyncOp { kind: string; key: string; left: string; right: string; size: number; }
export interface SyncSource { root(path: string): Promise<SyncNode>; list(path: string): Promise<SyncNode[]>; }

export function equalTree(a: SyncNode[], b: SyncNode[]): boolean {
  return a.length === b.length && a.every((node: SyncNode, i: number) => node.path === b[i].path &&
    node.dir === b[i].dir && node.size === b[i].size && node.mtime === b[i].mtime && node.link === b[i].link);
}

function relative(root: string, path: string): string {
  if (!root || !path.startsWith(root === '/' ? '/' : root + '/')) throw new Error('同步路径不在根目录中');
  return root === '/' ? path.slice(1) : path.substring(root.length + 1);
}

export interface SyncBaseline { left: SyncNode[]; right: SyncNode[]; }

function unchanged(a: SyncNode, b: SyncNode): boolean {
  return a.dir === b.dir && a.link === b.link && a.size === b.size && a.mtime === b.mtime;
}

export function difference(left: SyncNode[], leftRoot: string, right: SyncNode[], rightRoot: string,
  baseline?: SyncBaseline): SyncOp[] {
  const oldL = new Map<string, SyncNode>();
  const oldR = new Map<string, SyncNode>();
  if (baseline) {
    for (const n of baseline.left) oldL.set(relative(leftRoot, n.path), n);
    for (const n of baseline.right) oldR.set(relative(rightRoot, n.path), n);
  }
  const l = new Map<string, SyncNode>(), r = new Map<string, SyncNode>();
  for (const n of left) { const k = relative(leftRoot, n.path); if (l.has(k)) throw new Error('重复本机路径'); l.set(k, n); }
  for (const n of right) { const k = relative(rightRoot, n.path); if (r.has(k)) throw new Error('重复远端路径'); r.set(k, n); }
  const ops: SyncOp[] = [];
  for (const key of Array.from(new Set<string>(Array.from(l.keys()).concat(Array.from(r.keys())))).sort()) {
    if (ops.length >= 2000) throw new Error('超过 2000 项差异，请缩小同步根目录');
    const a = l.get(key), b = r.get(key);
    const prevA = oldL.get(key), prevB = oldR.get(key);
    if (prevA && prevB && (!a || !b)) {
      ops.push({ kind: 'deleted', key: key, left: a?.path || '', right: b?.path || '', size: a?.size || b?.size || 0 });
      continue;
    }
    if (a && b) {
      if (a.dir !== b.dir || a.link || b.link) throw new Error('同步项类型或链接发生变化，请重选根目录');
      if (a.dir) continue;
      let kind = a.mtime === b.mtime ? 'conflict' : a.mtime > b.mtime ? 'upload' : 'download';
      if (prevA && prevB) {
        const lc = !unchanged(a, prevA), rc = !unchanged(b, prevB);
        if (!lc && !rc) continue;
        kind = lc && rc ? 'conflict' : lc ? 'upload' : 'download';
      } else if (a.size === b.size && a.mtime === b.mtime) continue;
      if (!a.mtime || !b.mtime) kind = 'conflict';
      ops.push({ kind: kind, key: key, left: a.path, right: b.path,
          size: kind === 'upload' ? a.size : b.size });
    } else if (a) ops.push({ kind: 'rightMissing', key: key, left: a.path, right: '', size: a.size });
    else if (b) ops.push({ kind: 'leftMissing', key: key, left: '', right: b.path, size: b.size });
  }
  return ops;
}

// Addition-only transfer safety: never include existing targets, changed files or links.
export function additions(local: SyncNode[], remote: SyncNode[], ops: SyncOp[]): SyncOp[] {
  const l = new Map<string, SyncNode>();
  for (const node of local) l.set(node.path, node);
  const r = new Set<string>();
  for (const node of remote) r.add(node.path);
  return ops.filter((op: SyncOp) => op.kind === 'rightMissing' && !r.has(op.left) &&
    !!l.get(op.left) && !l.get(op.left)!.link && l.get(op.left)!.size === op.size);
}

export function downloads(remote: SyncNode[], local: SyncNode[], ops: SyncOp[]): SyncOp[] {
  const r = new Map<string, SyncNode>();
  for (const node of remote) r.set(node.path, node);
  const l = new Set<string>();
  for (const node of local) l.add(node.path);
  return ops.filter((op: SyncOp) => op.kind === 'leftMissing' && !l.has(op.right) &&
    !!r.get(op.right) && !r.get(op.right)!.link && r.get(op.right)!.size === op.size);
}

export function updates(local: SyncNode[], remote: SyncNode[], ops: SyncOp[]): SyncOp[] {
  const l = new Map<string, SyncNode>(), r = new Map<string, SyncNode>();
  for (const node of local) l.set(node.path, node);
  for (const node of remote) r.set(node.path, node);
  return ops.filter((op: SyncOp): boolean => {
    const a = l.get(op.left), b = r.get(op.right);
    return op.kind === 'upload' && !!a && !!b && !a.link && !b.link &&
      !a.dir && !b.dir && a.size === op.size;
  });
}

export function pullUpdates(remote: SyncNode[], local: SyncNode[], ops: SyncOp[]): SyncOp[] {
  const r = new Map<string, SyncNode>(), l = new Map<string, SyncNode>();
  for (const node of remote) r.set(node.path, node);
  for (const node of local) l.set(node.path, node);
  return ops.filter((op: SyncOp): boolean => {
    const a = r.get(op.right), b = l.get(op.left);
    return op.kind === 'download' && !!a && !!b && !a.link && !b.link &&
      !a.dir && !b.dir && a.size === op.size;
  });
}

// Validate adapter output as well as requests. Never follow links or accept unrooted paths.
export async function tree(source: SyncSource, root: string): Promise<SyncNode[]> {
  if (!root || absolute(root) !== root || root === '/') throw new Error('请选用有效且有权限访问的根目录');
  const base = await source.root(root);
  if (base.path !== root || !base.dir || base.link) throw new Error('根目录类型无效或为链接');
  const result: SyncNode[] = [];
  let chars = 0;
  const pending: string[] = [root];
  const seen = new Set<string>([root]);
  while (pending.length) {
    const folder = pending.pop()!;
    for (const item of await source.list(folder)) {
      if (result.length >= 2000 || chars > 200000) throw new Error('同步项超过 2000 或路径过长');
      if (!validName(item.path.substring(item.path.lastIndexOf('/') + 1)) ||
        absolute(item.path) !== item.path || item.path.substring(0, item.path.lastIndexOf('/')) !== (folder === '/' ? '' : folder) ||
        seen.has(item.path) || !Number.isSafeInteger(item.size) || item.size < 0 || !Number.isFinite(item.mtime)) {
        throw new Error('扫描返回了不安全的同步项');
      }
      if (item.link) throw new Error('目录中有符号链接，请重选同步根目录');
      if (item.dir && item.path.length > 3800) throw new Error('目录路径过长');
      if (!item.dir && item.size > 9007199254740991) throw new Error('文件长度超过安全范围');
      chars += item.path.length;
      seen.add(item.path);
      result.push(item);
      if (item.dir) pending.push(item.path);
    }
  }
  return result;
}

// Read-only remote adapter. It rejects metadata gaps rather than guessing timestamps or sizes.
export class RemoteTreeSource implements SyncSource {
  private channel: BrowserChannel;
  constructor(channel: BrowserChannel) { this.channel = channel; }
  async root(path: string): Promise<SyncNode> {
    const meta = (await this.channel.request('stat', path)).meta;
    return { path: path, dir: (meta.mode & 0xf000) === 0x4000, size: meta.size, mtime: meta.mtime, link: isLink(meta) };
  }
  async list(path: string): Promise<SyncNode[]> {
    const reply = await this.channel.request('list', path);
    if (reply.path !== path || reply.skipped || !reply.entries.every((item): boolean => validName(item.name) &&
      Number.isSafeInteger(item.size) && item.size >= 0 && Number.isFinite(item.mtime) &&
      (item.dir ? (item.mode & 0xf000) === 0x4000 : (plain(item) || isLink(item))))) {
      throw new Error('远端目录路径、元数据或类型不完整，无法安全同步');
    }
    return reply.entries.map((item): SyncNode => ({ path: joinPath(path, item.name), dir: item.dir, size: item.size,
        mtime: item.mtime, link: isLink(item) }));
  }
}

// Paths come only from a user-granted FolderSelection URI. Never derive a parent URI or scan elsewhere.
export class LocalTreeSource implements SyncSource {
  private node(path: string, info: fs.Stat): SyncNode {
    if (info.isSymbolicLink()) return { path: path, dir: false, size: 0, mtime: 0, link: true };
    if (info.isDirectory()) return { path: path, dir: true, size: 0, mtime: info.mtime, link: false };
    if (!info.isFile()) throw new Error('本机包含不支持的特殊文件');
    return { path: path, dir: false, size: info.size, mtime: info.mtime, link: false };
  }

  async root(path: string): Promise<SyncNode> {
    return this.node(path, await fs.lstat(path));
  }

  async list(path: string): Promise<SyncNode[]> {
    const names = await fs.listFile(path, { recursion: false, listNum: 2001 });
    const nodes: SyncNode[] = [];
    for (const name of names) nodes.push(this.node(joinPath(path, name), await fs.lstat(joinPath(path, name))));
    return nodes;
  }
}
