import { PreferencesUtil } from '@pura/harmony-utils';
import { JSON } from '@kit.ArkTS';
import { MediationAdDefaults } from '../constant/MediationAdDefaults';
import { SpKeys } from '../constant/SpKeys';

/** 聚合广告（mediation）六类广告位 ID 的持久化数据。 */
export interface MediationIds {
  splash: string;
  native: string;
  reward: string;
  banner: string;
  interstitial: string;
  roll: string;
}

/**
 * 聚合广告位 ID 的读写入口。
 *
 * 与 `AdsKitPreferences` 的区别只有“配置源”：
 *  - 本类的默认值来自 `MediationAdDefaults`（聚合位），不读取 ADS_KIT 那套键；
 *  - 键名统一 `mediation_*`，避免直连位与聚合位互相覆盖；
 *  - 同样支持“逗号 / 中文逗号 / 分号 / 空白”分隔的候选列表。
 */
export class MediationPreferences {
  /** 读取已保存的 ID；未保存或空值回退到 `MediationAdDefaults`。 */
  public static load(): MediationIds {
    const ids: MediationIds = MediationPreferences.defaultIds();
    ids.splash = MediationPreferences.read(SpKeys.MEDIATION_SPLASH_ID, ids.splash);
    ids.native = MediationPreferences.read(SpKeys.MEDIATION_NATIVE_ID, ids.native);
    ids.reward = MediationPreferences.read(SpKeys.MEDIATION_REWARD_ID, ids.reward);
    ids.banner = MediationPreferences.read(SpKeys.MEDIATION_BANNER_ID, ids.banner);
    ids.interstitial = MediationPreferences.read(SpKeys.MEDIATION_INTERSTITIAL_ID, ids.interstitial);
    ids.roll = MediationPreferences.read(SpKeys.MEDIATION_ROLL_ID, ids.roll);

    // JSON 快照只用于旧版本 / 导入数据：对应单项尚未覆盖时才生效。
    const jsonIds: MediationIds | null = MediationPreferences.readJson();
    if (jsonIds !== null) {
      if (!PreferencesUtil.getStringSync(SpKeys.MEDIATION_SPLASH_ID, '')) {
        ids.splash = MediationPreferences.nonEmpty(jsonIds.splash, ids.splash);
      }
      if (!PreferencesUtil.getStringSync(SpKeys.MEDIATION_NATIVE_ID, '')) {
        ids.native = MediationPreferences.nonEmpty(jsonIds.native, ids.native);
      }
      if (!PreferencesUtil.getStringSync(SpKeys.MEDIATION_REWARD_ID, '')) {
        ids.reward = MediationPreferences.nonEmpty(jsonIds.reward, ids.reward);
      }
      if (!PreferencesUtil.getStringSync(SpKeys.MEDIATION_BANNER_ID, '')) {
        ids.banner = MediationPreferences.nonEmpty(jsonIds.banner, ids.banner);
      }
      if (!PreferencesUtil.getStringSync(SpKeys.MEDIATION_INTERSTITIAL_ID, '')) {
        ids.interstitial = MediationPreferences.nonEmpty(jsonIds.interstitial, ids.interstitial);
      }
      if (!PreferencesUtil.getStringSync(SpKeys.MEDIATION_ROLL_ID, '')) {
        ids.roll = MediationPreferences.nonEmpty(jsonIds.roll, ids.roll);
      }
    }
    return ids;
  }

  /** 同步写入六个独立键 + JSON 快照；落盘前统一规范化（去重、去多余空白）。 */
  public static save(ids: MediationIds): void {
    PreferencesUtil.putSync(SpKeys.MEDIATION_SPLASH_ID, MediationPreferences.normalizeIds(ids.splash));
    PreferencesUtil.putSync(SpKeys.MEDIATION_NATIVE_ID, MediationPreferences.normalizeIds(ids.native));
    PreferencesUtil.putSync(SpKeys.MEDIATION_REWARD_ID, MediationPreferences.normalizeIds(ids.reward));
    PreferencesUtil.putSync(SpKeys.MEDIATION_BANNER_ID, MediationPreferences.normalizeIds(ids.banner));
    PreferencesUtil.putSync(SpKeys.MEDIATION_INTERSTITIAL_ID, MediationPreferences.normalizeIds(ids.interstitial));
    PreferencesUtil.putSync(SpKeys.MEDIATION_ROLL_ID, MediationPreferences.normalizeIds(ids.roll));
    const snapshot: MediationIds = {
      splash: MediationPreferences.normalizeIds(ids.splash),
      native: MediationPreferences.normalizeIds(ids.native),
      reward: MediationPreferences.normalizeIds(ids.reward),
      banner: MediationPreferences.normalizeIds(ids.banner),
      interstitial: MediationPreferences.normalizeIds(ids.interstitial),
      roll: MediationPreferences.normalizeIds(ids.roll)
    };
    PreferencesUtil.putSync(SpKeys.MEDIATION_IDS_JSON, JSON.stringify(snapshot));
  }

  /** 按广告类型取候选列表（用户配置在前 + 默认位补后，去重保序）。 */
  public static getIds(type: number): string[] {
    return MediationPreferences.mergeIds(type, MediationPreferences.rawOf(type));
  }

  /** 同 `getIds`，但入参由调用方给出（页面输入框实时值）。 */
  public static mergeIds(type: number, raw: string): string[] {
    const result: string[] = [];
    MediationPreferences.appendIds(result, MediationPreferences.parseIds(raw));
    MediationPreferences.appendIds(result, MediationAdDefaults.idsOf(type));
    return result;
  }

  /** 读取某类型的原始配置串（可能是 “id1,id2,id3”）。 */
  public static rawOf(type: number): string {
    const ids: MediationIds = MediationPreferences.load();
    switch (type) {
      case 1:
        return ids.splash;
      case 3:
        return ids.native;
      case 7:
        return ids.reward;
      case 8:
        return ids.banner;
      case 12:
        return ids.interstitial;
      case 60:
        return ids.roll;
      default:
        return '';
    }
  }

  /** 把“逗号 / 空白 / 分号”分隔的广告位串解析成去重保序的数组。 */
  public static parseIds(raw: string): string[] {
    const result: string[] = [];
    if (raw.length === 0) {
      return result;
    }
    const parts: string[] = raw.split(/[,，;；\s]+/);
    for (const part of parts) {
      const id: string = part.trim();
      if (id.length > 0 && result.indexOf(id) < 0) {
        result.push(id);
      }
    }
    return result;
  }

  /** 把多广告位串规范化成“逗号分隔、无重复”的存储形式。 */
  public static normalizeIds(raw: string): string {
    return MediationPreferences.parseIds(raw).join(',');
  }

  private static appendIds(target: string[], source: string[]): void {
    for (const id of source) {
      const normalized: string = id.trim();
      if (normalized.length > 0 && target.indexOf(normalized) < 0) {
        target.push(normalized);
      }
    }
  }

  private static defaultIds(): MediationIds {
    return {
      splash: MediationAdDefaults.getDefaultId(1),
      native: MediationAdDefaults.getDefaultId(3),
      reward: MediationAdDefaults.getDefaultId(7),
      banner: MediationAdDefaults.getDefaultId(8),
      interstitial: MediationAdDefaults.getDefaultId(12),
      roll: MediationAdDefaults.getDefaultId(60)
    };
  }

  private static read(key: string, fallback: string): string {
    return MediationPreferences.nonEmpty(PreferencesUtil.getStringSync(key, ''), fallback);
  }

  private static nonEmpty(value: string, fallback: string): string {
    const normalized: string = value.trim();
    return normalized.length > 0 ? normalized : fallback;
  }

  private static readJson(): MediationIds | null {
    try {
      const raw: string = PreferencesUtil.getStringSync(SpKeys.MEDIATION_IDS_JSON, '');
      if (raw.length === 0) {
        return null;
      }
      return JSON.parse(raw) as MediationIds;
    } catch (error) {
      return null;
    }
  }
}
