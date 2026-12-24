import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { cpamcBase } from './CpamcClient';

/** Device-only management keys. Never fall back to Preferences or cache plaintext. */
export class CpaVault {
  private static async selector(base: string): Promise<asset.AssetMap> {
    const address = cpamcBase(base);
    if (!address) throw new Error('无效的管理地址');
    // Use the entire normalized endpoint (including proxy prefix) in a fixed 32-byte alias.
    const md = cryptoFramework.createMd('SHA256');
    await md.update({ data: new util.TextEncoder().encodeInto(`supertools.cpamc.v1\n${address}`) });
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, (await md.digest()).data);
    return query;
  }

  static async load(base: string): Promise<string> {
    const query = await CpaVault.selector(base);
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    let rows: asset.AssetMap[];
    try {
      rows = await asset.query(query);
    } catch (e) {
      if ((e as BusinessError).code === asset.ErrorCode.NOT_FOUND) return '';
      throw new Error('系统安全存储操作失败');
    }
    if (rows.length === 0) return '';
    const secret = rows[0].get(asset.Tag.SECRET);
    if (!(secret instanceof Uint8Array) || !secret.length) throw new Error('安全存储数据异常');
    try {
      return util.TextDecoder.create('utf-8', { fatal: true, ignoreBOM: true }).decodeWithStream(secret);
    } finally {
      secret.fill(0);
    }
  }

  static async save(base: string, key: string): Promise<void> {
    if (!key.length) throw new Error('管理密钥不能为空');
    const fields = await CpaVault.selector(base);
    fields.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
    fields.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    fields.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    const secret = new util.TextEncoder().encodeInto(key);
    try {
      fields.set(asset.Tag.SECRET, secret);
      await asset.add(fields);
    } finally {
      secret.fill(0);
    }
  }

  static async remove(base: string): Promise<void> {
    const query = await CpaVault.selector(base);
    try {
      await asset.remove(query);
    } catch (e) {
      if ((e as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw new Error('系统安全存储操作失败');
    }
  }
}
