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
}

export interface SshHost {
  id: string;
  label: string;
  host: string;
  port: number;
  user: string;
  useKey: boolean;
  vault: string;
  parts: number;
}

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
async function storeSecret(row: SshHost, config: SshConnect): Promise<void> {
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

export async function savedConnection(row: SshHost): Promise<SshConnect> {
  if (!row.parts) throw new Error('missing');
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
    const saved = JSON.parse(util.TextDecoder.create('utf-8', { fatal: true })
      .decodeWithStream(bytes.subarray(0, size))) as SshConnect;
    // Never send a stored credential to a destination rewritten in Preferences.
    if (saved.host !== row.host || saved.port !== row.port || saved.user !== row.user ||
      typeof saved.key !== 'string' || typeof saved.password !== 'string' || (saved.key.length > 0) !== row.useKey) {
      throw new Error('mismatch');
    }
    saved.label = row.label;
    return saved;
  } finally {
    bytes.fill(0);
  }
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
      const row = JSON.parse(this.db.getSync(id, '') as string) as SshHost;
      if (row.id !== id || !Number.isInteger(row.parts) || row.parts < 0 || row.parts > MAX_PARTS ||
        typeof row.host !== 'string' || typeof row.user !== 'string' || typeof row.label !== 'string' ||
        typeof row.useKey !== 'boolean' || typeof row.vault !== 'string' || !Number.isInteger(row.port)) {
        throw new Error('invalid');
      }
      rows.push(row);
    }
    return rows.sort((a: SshHost, b: SshHost) => (a.label || a.host).localeCompare(b.label || b.host));
  }

  async save(old: SshHost | null, config: SshConnect, useKey: boolean, remember: boolean,
    keep: boolean): Promise<void> {
    // Explicit allowlist: never serialize the connection object to Preferences.
    const row: SshHost = { id: old ? old.id : util.generateRandomUUID(true), label: config.label,
      host: config.host, port: config.port, user: config.user, useKey: useKey, vault: '', parts: 0 };
    if (keep && old && remember && old.host === row.host && old.port === row.port && old.user === row.user &&
      old.useKey === useKey) {
      row.vault = old.vault;
      row.parts = old.parts;
    } else if (keep) {
      throw new Error('mismatch');
    }
    try {
      if (remember && !keep) await storeSecret(row, config);
      if (old && !keep) await erase(old.vault, old.parts);
      await this.db.put(row.id, JSON.stringify(row));
      await this.db.flush();
    } catch (_) {
      if (!keep) await erase(row.vault, row.parts);
      throw new Error('save');
    }
  }

  async remove(row: SshHost): Promise<void> {
    await erase(row.vault, row.parts);
    await this.db.delete(row.id);
    await this.db.flush();
  }
}
