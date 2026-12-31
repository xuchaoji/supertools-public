import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';

export interface SshConnect {
  host: string;
  port: number;
  user: string;
  password: string; // Key passphrase when key is present.
  key: string;
  label: string;
  hostId?: string;
  filesOnly?: boolean; // Per connection, never stored in host records or the credential vault.
  proxyHost?: string;
  proxyPort?: number;
  proxyKind?: number;
  proxyUser?: string;
  proxyPassword?: string;
  jumpId?: number;
}

interface VaultRef {
  vault: string;
  parts: number;
}

export interface SshIdentity extends VaultRef {
  id: string;
  label: string;
  user: string;
  useKey: boolean;
}

export interface SshHost extends SshIdentity {
  host: string;
  port: number;
  group?: string;
  favorite?: boolean;
  lastConnected?: number;
  identityId?: string;
}

interface VaultRecord {
  identityId?: string;
  hostId?: string;
  host?: string;
  port?: number;
  user: string;
  useKey?: boolean;
  key?: string;
  password?: string;
}

const ID_PREFIX: string = 'identity:';
const MAX_KEY: number = 32768;
const CHUNK: number = 1000;
const MAX_PARTS: number = 48;

export function privateKeyText(raw: string): string {
  if (raw.length > MAX_KEY) return '';
  const key = raw.trim().replace(/\r\n?/g, '\n');
  const lines = key.split('\n');
  if (lines.length < 3 || !/^-----BEGIN ((OPENSSH|RSA|EC|DSA|ENCRYPTED) )?PRIVATE KEY-----$/.test(lines[0]) ||
    lines[lines.length - 1] !== lines[0].replace('BEGIN', 'END') || key.includes('\0')) return '';
  return key + '\n';
}

export async function pickPrivateKey(context: common.UIAbilityContext): Promise<string> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = 1;
  const uris = await new picker.DocumentViewPicker(context).select(options);
  if (!uris || !uris.length) return '';
  const file = await fs.open(uris[0], fs.OpenMode.READ_ONLY);
  try {
    const n = (await fs.stat(file.fd)).size;
    if (!Number.isSafeInteger(n) || n <= 0 || n > MAX_KEY) throw new Error('size');
    const data = new Uint8Array(n);
    try {
      if (await fs.read(file.fd, data.buffer) !== n) throw new Error('read');
      const key = privateKeyText(util.TextDecoder.create('utf-8', { fatal: true }).decodeWithStream(data));
      if (!key) throw new Error('format');
      return key;
    } finally {
      data.fill(0);
    }
  } finally {
    await fs.close(file);
  }
}

function selector(vault: string, index: number): asset.AssetMap {
  const fields: asset.AssetMap = new Map();
  fields.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto(`ssh.v1.${vault}.${index}`));
  return fields;
}

async function erase(vault: string, parts: number): Promise<void> {
  for (let i = 0; i < parts; i++) {
    try {
      await asset.remove(selector(vault, i));
    } catch (e) {
      if ((e as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw new Error('vault');
    }
  }
}

// Split encoded bytes, not characters. Never expose partial credentials to the caller.
async function storeSecret(row: VaultRef, config: VaultRecord): Promise<void> {
  const bytes = new util.TextEncoder().encodeInto(JSON.stringify(config));
  row.vault = util.generateRandomUUID(true);
  try {
    if (bytes.length > CHUNK * MAX_PARTS) throw new Error('size');
    for (let offset = 0; offset < bytes.length; offset += CHUNK) {
      const fields = selector(row.vault, row.parts);
      fields.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
      fields.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
      const chunk = bytes.slice(offset, offset + CHUNK);
      try {
        fields.set(asset.Tag.SECRET, chunk);
        await asset.add(fields);
        row.parts++;
      } finally {
        chunk.fill(0);
      }
    }
  } finally {
    bytes.fill(0);
  }
}

async function readSecret(row: VaultRef): Promise<VaultRecord> {
  if (!Number.isInteger(row.parts) || row.parts <= 0 || row.parts > MAX_PARTS) throw new Error('missing');
  const bytes = new Uint8Array(row.parts * CHUNK);
  try {
    let size = 0;
    for (let i = 0; i < row.parts; i++) {
      const fields = selector(row.vault, i);
      fields.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const results = await asset.query(fields);
      if (results.length !== 1) throw new Error('missing');
      const chunk = results[0].get(asset.Tag.SECRET);
      if (!(chunk instanceof Uint8Array)) throw new Error('missing');
      try {
        bytes.set(chunk, size);
        size += chunk.length;
      } finally {
        chunk.fill(0);
      }
    }
    return JSON.parse(util.TextDecoder.create('utf-8', { fatal: true })
      .decodeWithStream(bytes.subarray(0, size))) as VaultRecord;
  } finally {
    bytes.fill(0);
  }
}

function sameTarget(row: SshHost, config: SshConnect): boolean {
  return row.host === config.host && row.port === config.port && row.user === config.user;
}

function checkRow(row: SshIdentity, id: string): void {
  if (row.id !== id || !Number.isInteger(row.parts) || row.parts < 0 || row.parts > MAX_PARTS ||
    typeof row.user !== 'string' || typeof row.label !== 'string' || typeof row.useKey !== 'boolean' ||
    typeof row.vault !== 'string' || (row.parts > 0 && !row.vault)) throw new Error('invalid');
}

function parseHost(raw: string, id: string): SshHost {
  const row = JSON.parse(raw) as SshHost;
  checkRow(row, id);
  if (id.startsWith(ID_PREFIX) || typeof row.host !== 'string' || !Number.isInteger(row.port) ||
    (row.group !== undefined && typeof row.group !== 'string') ||
    (row.favorite !== undefined && typeof row.favorite !== 'boolean') ||
    (row.lastConnected !== undefined && !Number.isSafeInteger(row.lastConnected)) ||
    (row.identityId !== undefined && typeof row.identityId !== 'string')) throw new Error('invalid');
  return row;
}

function connection(target: SshConnect, secret: VaultRecord, useKey: boolean): SshConnect {
  if (secret.user !== target.user || typeof secret.key !== 'string' || typeof secret.password !== 'string' ||
    (secret.key.length > 0) !== useKey) throw new Error('mismatch');
  return { host: target.host, port: target.port, user: target.user, hostId: target.hostId,
    label: target.label, key: secret.key, password: secret.password, filesOnly: target.filesOnly,
    proxyHost: target.proxyHost, proxyPort: target.proxyPort, proxyKind: target.proxyKind, jumpId: target.jumpId,
    proxyUser: target.proxyUser, proxyPassword: target.proxyPassword };
}

// Both windows share Preferences. Serialize read-modify-write operations, including ready callbacks.
let pending: Promise<void> = Promise.resolve();
function exclusive(action: () => Promise<void>): Promise<void> {
  const next = pending.then(action);
  pending = next.catch(() => {});
  return next;
}

export class SshStore {
  private db: preferences.Preferences;

  constructor(db: preferences.Preferences) {
    this.db = db;
  }

  static async open(context: common.UIAbilityContext): Promise<SshStore> {
    return new SshStore(await preferences.getPreferences(context, { name: 'ssh_hosts_v1' }));
  }

  async list(): Promise<SshHost[]> {
    const ids = Object.keys(await this.db.getAll());
    const rows: SshHost[] = [];
    for (const id of ids) {
      if (!id.startsWith(ID_PREFIX)) rows.push(parseHost(this.db.getSync(id, '') as string, id));
    }
    return rows.sort((a: SshHost, b: SshHost) => (a.label || a.host).localeCompare(b.label || b.host));
  }

  private identity(id: string): SshIdentity {
    const row = JSON.parse(this.db.getSync(ID_PREFIX + id, '') as string) as SshIdentity;
    checkRow(row, id);
    if (!row.parts) throw new Error('missing');
    return row;
  }

  async identities(): Promise<SshIdentity[]> {
    const ids = Object.keys(await this.db.getAll());
    return ids.filter((id: string) => id.startsWith(ID_PREFIX))
      .map((id: string) => this.identity(id.slice(ID_PREFIX.length)))
      .sort((a: SshIdentity, b: SshIdentity) => a.label.localeCompare(b.label));
  }

  private current(row: SshHost): SshHost {
    const latest = parseHost(this.db.getSync(row.id, '') as string, row.id);
    if (latest.vault !== row.vault || latest.identityId !== row.identityId || latest.user !== row.user ||
      latest.host !== row.host || latest.port !== row.port || latest.useKey !== row.useKey) throw new Error('stale');
    return latest;
  }

  private checkIdentity(row: SshIdentity): void {
    const latest = this.identity(row.id);
    if (latest.vault !== row.vault || latest.label !== row.label || latest.user !== row.user ||
      latest.useKey !== row.useKey || latest.parts !== row.parts) throw new Error('stale');
  }

  static async markConnected(context: common.UIAbilityContext, config: SshConnect): Promise<void> {
    const id = config.hostId;
    if (!id) return;
    const time = Date.now();
    try {
      const store = await SshStore.open(context);
      await exclusive(async () => {
        const row = parseHost(store.db.getSync(id, '') as string, id);
        if (!sameTarget(row, config) || (row.lastConnected || 0) >= time) return;
        row.lastConnected = time;
        await store.db.put(id, JSON.stringify(row));
        await store.db.flush();
      });
    } catch (_) {
      // A deleted host or an unavailable store must never interrupt a live session.
    }
  }

  async toggleFavorite(row: SshHost): Promise<void> {
    await exclusive(async () => {
      const latest = this.current(row);
      latest.favorite = !row.favorite;
      await this.db.put(latest.id, JSON.stringify(latest));
      await this.db.flush();
    });
  }

  // Called only after explicit target confirmation, or after verifying an Asset grant below.
  async useIdentity(row: SshIdentity, target: SshConnect): Promise<SshConnect> {
    this.checkIdentity(row);
    const secret = await readSecret(row);
    if (secret.host !== undefined || secret.identityId !== row.id || secret.useKey !== row.useKey ||
      secret.user !== row.user) throw new Error('mismatch');
    return connection(target, secret, row.useKey);
  }

  async savedConnection(row: SshHost): Promise<SshConnect> {
    const latest = this.current(row);
    const saved = await readSecret(latest);
    if (saved.host !== row.host || saved.port !== row.port || saved.user !== row.user ||
      saved.identityId !== row.identityId) throw new Error('mismatch');
    const target: SshConnect = { host: row.host, port: row.port, user: row.user, hostId: row.id,
      label: latest.label, key: '', password: '' };
    if (!row.identityId) return connection(target, saved, row.useKey);
    const identity = this.identity(row.identityId);
    if (saved.hostId !== row.id || saved.useKey !== row.useKey || identity.useKey !== row.useKey) {
      throw new Error('mismatch');
    }
    return this.useIdentity(identity, target);
  }

  private async replace(id: string, old: SshIdentity | null, row: SshIdentity, secret: VaultRecord | null): Promise<void> {
    const previous = this.db.getSync(id, '') as string;
    try {
      if (secret) await storeSecret(row, secret);
      await this.db.put(id, JSON.stringify(row));
      await this.db.flush();
    } catch (_) {
      if (previous) this.db.putSync(id, previous);
      else this.db.deleteSync(id);
      if (secret) await erase(row.vault, row.parts);
      throw new Error('save');
    }
    if (old && old.vault !== row.vault) await erase(old.vault, old.parts);
  }

  async saveIdentity(old: SshIdentity | null, label: string, user: string, useKey: boolean,
    key: string, password: string, keep: boolean): Promise<void> {
    await exclusive(async () => {
      if (old) this.checkIdentity(old);
      if (!label || !user || (old && (old.user !== user || old.useKey !== useKey)) || (keep && !old) ||
        (!keep && (useKey ? !privateKeyText(key) : !password || !!key))) throw new Error('invalid');
      const rows = await this.identities();
      if (rows.some((item: SshIdentity) => item.label === label && item.id !== old?.id)) throw new Error('duplicate');
      const row: SshIdentity = { id: old ? old.id : util.generateRandomUUID(true), label: label, user: user,
        useKey: useKey, vault: keep && old ? old.vault : '', parts: keep && old ? old.parts : 0 };
      const secret: VaultRecord = { identityId: row.id, user: user, useKey: useKey, key: key, password: password };
      await this.replace(ID_PREFIX + row.id, old, row, keep ? null : secret);
    });
  }

  async removeIdentity(row: SshIdentity): Promise<void> {
    await exclusive(async () => {
      this.checkIdentity(row);
      if ((await this.list()).some((host: SshHost) => host.identityId === row.id)) throw new Error('bound');
      await erase(row.vault, row.parts);
      await this.db.delete(ID_PREFIX + row.id);
      await this.db.flush();
    });
  }

  async save(old: SshHost | null, config: SshConnect, useKey: boolean, remember: boolean,
    keep: boolean, group: string = '', identity: SshIdentity | null = null): Promise<void> {
    await exclusive(async () => {
      const latest = old ? this.current(old) : null;
      const unchanged = latest !== null && sameTarget(latest, config);
      const row: SshHost = { id: old ? old.id : util.generateRandomUUID(true), label: config.label,
        host: config.host, port: config.port, user: config.user, useKey: useKey, vault: '', parts: 0,
        group: group, favorite: latest?.favorite || false, lastConnected: unchanged ? latest?.lastConnected : 0 };
      let secret: VaultRecord | null = null;
      if (identity) {
        this.checkIdentity(identity);
        if (identity.user !== row.user || identity.useKey !== useKey) throw new Error('mismatch');
        row.identityId = identity.id;
      }
      if (keep) {
        if (!latest || !unchanged || !remember || !latest.parts || latest.useKey !== useKey ||
          latest.identityId !== row.identityId) throw new Error('mismatch');
        row.vault = latest.vault;
        row.parts = latest.parts;
      } else if (identity) {
        // A host grant never contains the shared credential; editing Preferences cannot retarget it.
        secret = { hostId: row.id, identityId: identity.id, host: row.host, port: row.port, user: row.user, useKey: useKey };
      } else if (remember) {
        if (useKey ? !privateKeyText(config.key) : !config.password || !!config.key) throw new Error('invalid');
        secret = { host: row.host, port: row.port, user: row.user, key: config.key, password: config.password };
      }
      await this.replace(row.id, latest, row, secret);
    });
  }

  async remove(row: SshHost): Promise<void> {
    await exclusive(async () => {
      const latest = this.current(row);
      await erase(latest.vault, latest.parts);
      await this.db.delete(row.id);
      await this.db.flush();
    });
  }
}
