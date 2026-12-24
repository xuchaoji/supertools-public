import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { debugCreate, debugLoad, debugExpires, debugReset } from 'libhdc_z.so';

const CA = 'supertools.proxy.ca.v1';
const EXPORTED = 'supertools.proxy.public.v1';
export const RULES = 'supertools.proxy.rules.v1';

function selector(alias: string): asset.AssetMap {
  const q: asset.AssetMap = new Map();
  q.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto(alias));
  return q;
}

export async function readAsset(alias: string): Promise<Uint8Array> {
  const q = selector(alias);
  q.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  try {
    const rows = await asset.query(q);
    if (!rows.length) return new Uint8Array(0);
    const bytes = rows[0].get(asset.Tag.SECRET);
    if (!(bytes instanceof Uint8Array) || !bytes.length) throw new Error('安全存储数据异常');
    return bytes;
  } catch (e) {
    if ((e as BusinessError).code === asset.ErrorCode.NOT_FOUND) return new Uint8Array(0);
    throw new Error('无法读取安全存储，请解锁设备后重试');
  }
}

export async function putAsset(alias: string, bytes: Uint8Array, replace: boolean = true): Promise<void> {
  const q = selector(alias);
  q.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
  q.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
  if (replace) q.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  q.set(asset.Tag.SECRET, bytes);
  try {
    await asset.add(q);
  } catch (_) {
    throw new Error('无法写入安全存储，请解锁设备并检查可用空间');
  } finally {
    bytes.fill(0);
  }
}

export async function removeAsset(alias: string): Promise<void> {
  try { await asset.remove(selector(alias)); } catch (e) {
    if ((e as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw new Error('无法删除安全存储项');
  }
}

export class CertInfo {
  ready: boolean = false;
  exported: boolean = false;
  expires: number = 0;
  fingerprint: string = '';
  warning: string = '';
}

// Keep only public material between captures. Never regenerate on a read error.
export class DebugCert {
  info: CertInfo = new CertInfo();
  private der: ArrayBuffer = new ArrayBuffer(0);

  async load(active: boolean = false): Promise<void> {
    this.info = new CertInfo();
    this.der = new ArrayBuffer(0);
    debugReset();
    try {
      const raw = await readAsset(CA);
      if (!raw.length) return;
      const info = new CertInfo();
      try {
        if (raw.byteOffset || raw.byteLength !== raw.buffer.byteLength) throw new Error('证书数据异常');
        this.der = debugLoad(raw.buffer as ArrayBuffer);
        info.expires = debugExpires();
      } finally {
        raw.fill(0);
        if (!active) debugReset();
      }
      const md = cryptoFramework.createMd('SHA256');
      await md.update({ data: new Uint8Array(this.der) });
      const digest = (await md.digest()).data;
      const hex: string[] = [];
      digest.forEach((b: number) => hex.push(b.toString(16).padStart(2, '0').toUpperCase()));
      info.fingerprint = hex.join(':');
      const prior = await readAsset(EXPORTED);
      info.exported = digest.length === prior.length && digest.every((b: number, i: number) => b === prior[i]);
      info.ready = true;
      if (info.expires <= Date.now()) info.warning = '证书已过期，请更新并重新导出';
      else if (info.expires - Date.now() <= 30 * 86400000) info.warning = '证书将在 30 天内到期，请安排更新';
      this.info = info;
    } catch (_) {
      debugReset();
      this.info.warning = '证书读取失败，请解锁设备后重试，不会自动替换原证书';
      throw new Error(this.info.warning);
    }
  }

  async renew(): Promise<void> {
    await putAsset(CA, new Uint8Array(debugCreate()));
    await this.load();
  }

  async publicDer(): Promise<ArrayBuffer> {
    await this.load();
    if (!this.info.ready) {
      await putAsset(CA, new Uint8Array(debugCreate()), false);
      await this.load();
    }
    if (!this.info.ready || this.info.expires <= Date.now() || !this.der.byteLength) throw new Error('请更新 CA 后再导出');
    return this.der;
  }

  async markExported(): Promise<void> {
    const md = cryptoFramework.createMd('SHA256');
    await md.update({ data: new Uint8Array(this.der) });
    await putAsset(EXPORTED, (await md.digest()).data);
    this.info.exported = true;
  }

  async destroy(): Promise<void> {
    await removeAsset(CA);
    debugReset();
    this.der = new ArrayBuffer(0);
    this.info = new CertInfo();
    await removeAsset(EXPORTED);
  }
}
