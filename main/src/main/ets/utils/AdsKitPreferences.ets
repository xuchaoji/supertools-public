import { PreferencesUtil } from '@pura/harmony-utils';
import { JSON } from '@kit.ArkTS';
import { AdType, AdsKitDefaults } from '../constant/AdType';
import { SpKeys } from '../constant/SpKeys';

/** 六类 Ads Kit 广告位 ID 的持久化数据。 */
export interface AdsKitIds {
  splash: string;
  native: string;
  reward: string;
  banner: string;
  interstitial: string;
  roll: string;
}

/** Ads Kit 广告位 ID 的默认值、读取及同步写入辅助。 */
export class AdsKitPreferences {
  /** 读取已保存的 ID；未保存或空值自动回退至官方测试 ID。 */
  public static load(): AdsKitIds {
    const ids: AdsKitIds = AdsKitPreferences.defaultIds();
    ids.splash = AdsKitPreferences.read(SpKeys.AD_SPLASH_ID, ids.splash);
    ids.native = AdsKitPreferences.read(SpKeys.AD_NATIVE_ID, ids.native);
    ids.reward = AdsKitPreferences.read(SpKeys.AD_REWARD_ID, ids.reward);
    ids.banner = AdsKitPreferences.read(SpKeys.AD_BANNER_ID, ids.banner);
    ids.interstitial = AdsKitPreferences.read(SpKeys.AD_INTERSTITIAL_ID, ids.interstitial);
    ids.roll = AdsKitPreferences.read(SpKeys.AD_ROLL_ID, ids.roll);

    // JSON 键可用于旧版本/导入数据；仅在对应单项尚未覆盖时读取。
    const jsonIds: AdsKitIds | null = AdsKitPreferences.readJson();
    if (jsonIds !== null) {
      if (!PreferencesUtil.getStringSync(SpKeys.AD_SPLASH_ID, '')) ids.splash = AdsKitPreferences.nonEmpty(jsonIds.splash, ids.splash);
      if (!PreferencesUtil.getStringSync(SpKeys.AD_NATIVE_ID, '')) ids.native = AdsKitPreferences.nonEmpty(jsonIds.native, ids.native);
      if (!PreferencesUtil.getStringSync(SpKeys.AD_REWARD_ID, '')) ids.reward = AdsKitPreferences.nonEmpty(jsonIds.reward, ids.reward);
      if (!PreferencesUtil.getStringSync(SpKeys.AD_BANNER_ID, '')) ids.banner = AdsKitPreferences.nonEmpty(jsonIds.banner, ids.banner);
      if (!PreferencesUtil.getStringSync(SpKeys.AD_INTERSTITIAL_ID, '')) ids.interstitial = AdsKitPreferences.nonEmpty(jsonIds.interstitial, ids.interstitial);
      if (!PreferencesUtil.getStringSync(SpKeys.AD_ROLL_ID, '')) ids.roll = AdsKitPreferences.nonEmpty(jsonIds.roll, ids.roll);
    }
    return ids;
  }

  /**
   * 同步写入六个独立键，并写入 JSON 快照，供导入/迁移使用。
   * 六类广告位都支持“逗号分隔的候选列表”，落盘前统一规范化（去重、无多余空白）。
   */
  public static save(ids: AdsKitIds): void {
    ids.splash = AdsKitPreferences.normalizeIds(ids.splash);
    ids.native = AdsKitPreferences.normalizeIds(ids.native);
    ids.reward = AdsKitPreferences.normalizeIds(ids.reward);
    ids.banner = AdsKitPreferences.normalizeIds(ids.banner);
    ids.interstitial = AdsKitPreferences.normalizeIds(ids.interstitial);
    ids.roll = AdsKitPreferences.normalizeIds(ids.roll);
    PreferencesUtil.putSync(SpKeys.AD_SPLASH_ID, ids.splash.trim());
    PreferencesUtil.putSync(SpKeys.AD_NATIVE_ID, ids.native.trim());
    PreferencesUtil.putSync(SpKeys.AD_REWARD_ID, ids.reward.trim());
    PreferencesUtil.putSync(SpKeys.AD_BANNER_ID, ids.banner.trim());
    PreferencesUtil.putSync(SpKeys.AD_INTERSTITIAL_ID, ids.interstitial.trim());
    PreferencesUtil.putSync(SpKeys.AD_ROLL_ID, ids.roll.trim());
    PreferencesUtil.putSync(SpKeys.ADS_KIT_IDS_JSON, JSON.stringify(ids));
  }

  /** 按广告类型读取单个广告位 ID（= 该类型候选列表的首位，供只需一条 ID 的场景使用）。 */
  public static getId(type: AdType): string {
    return AdsKitPreferences.firstId(AdsKitPreferences.rawOf(type));
  }

  /**
   * 按广告类型读取**候选列表**（顺序即瀑布流兜底优先级）。
   *
   * 合并规则：
   *  1. 用户配置（`SpKeys.AD_*_ID`，支持逗号/空白/分号分隔的多个 ID）排在前面，先被尝试；
   *  2. 再补 `AdsKitDefaults.idsOf(type)` 里用户没写到的默认位，保证仍有兜底；
   *  3. 去重保序，空串丢弃。
   */
  public static getIds(type: number): string[] {
    return AdsKitPreferences.mergeIds(type, AdsKitPreferences.rawOf(type));
  }

  /** 同 `getIds`，但入参由调用方给出（页面里可直接喂输入框实时值，UI 展示顺序随输入联动）。 */
  public static mergeIds(type: number, raw: string): string[] {
    const result: string[] = [];
    AdsKitPreferences.appendIds(result, AdsKitPreferences.parseIds(raw));
    AdsKitPreferences.appendIds(result, AdsKitDefaults.idsOf(type));
    return result;
  }

  /** 读取某类型广告位的原始配置串（可能是 “id1,id2,id3”）。 */
  public static rawOf(type: number): string {
    const ids: AdsKitIds = AdsKitPreferences.load();
    switch (type) {
      case AdType.SPLASH: return ids.splash;
      case AdType.NATIVE: return ids.native;
      case AdType.REWARD: return ids.reward;
      case AdType.BANNER: return ids.banner;
      case AdType.INTERSTITIAL: return ids.interstitial;
      case AdType.ROLL: return ids.roll;
      default: return '';
    }
  }

  /** 按广告类型读取对应的持久化键（测试页写配置用）。 */
  public static keyOf(type: number): string {
    switch (type) {
      case AdType.SPLASH: return SpKeys.AD_SPLASH_ID;
      case AdType.NATIVE: return SpKeys.AD_NATIVE_ID;
      case AdType.REWARD: return SpKeys.AD_REWARD_ID;
      case AdType.BANNER: return SpKeys.AD_BANNER_ID;
      case AdType.INTERSTITIAL: return SpKeys.AD_INTERSTITIAL_ID;
      case AdType.ROLL: return SpKeys.AD_ROLL_ID;
      default: return '';
    }
  }

  /**
   * 开屏广告位候选列表（顺序即兜底优先级）——router 开屏页的唯一读取入口。
   *
   * 合并规则：
   *  1. 用户配置（SpKeys.AD_SPLASH_ID，支持逗号/空白分隔的多个 ID）排在前面，先被尝试；
   *  2. 再补 `AdsKitDefaults.SPLASH_AD_IDS` 里用户没写到的默认位，保证仍有兜底；
   *  3. 去重保序，空串丢弃。
   */
  /** 开屏候选列表（RouterSplashPage 的读取入口，等价于 getIds(AdType.SPLASH)）。 */
  public static getSplashIds(): string[] {
    return AdsKitPreferences.getIds(AdType.SPLASH);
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

  /** 取配置串里的第一个广告位 ID（测试页“加载”与游戏开屏都用它）。 */
  public static firstId(raw: string): string {
    const ids: string[] = AdsKitPreferences.parseIds(raw);
    return ids.length > 0 ? ids[0] : raw.trim();
  }

  /** 把多广告位串规范化成“逗号分隔、无重复”的存储形式。 */
  public static normalizeIds(raw: string): string {
    return AdsKitPreferences.parseIds(raw).join(',');
  }

  private static appendIds(target: string[], source: string[]): void {
    for (const id of source) {
      const normalized: string = id.trim();
      if (normalized.length > 0 && target.indexOf(normalized) < 0) {
        target.push(normalized);
      }
    }
  }

  private static defaultIds(): AdsKitIds {
    return {
      splash: AdsKitDefaults.SPLASH_AD_ID,
      native: AdsKitDefaults.NATIVE_AD_ID,
      reward: AdsKitDefaults.REWARD_AD_ID,
      banner: AdsKitDefaults.BANNER_AD_ID,
      interstitial: AdsKitDefaults.INTERSTITIAL_AD_ID,
      roll: AdsKitDefaults.ROLL_AD_ID
    };
  }

  private static read(key: string, fallback: string): string {
    return AdsKitPreferences.nonEmpty(PreferencesUtil.getStringSync(key, ''), fallback);
  }

  private static nonEmpty(value: string, fallback: string): string {
    const normalized: string = value.trim();
    return normalized.length > 0 ? normalized : fallback;
  }

  private static readJson(): AdsKitIds | null {
    try {
      const raw: string = PreferencesUtil.getStringSync(SpKeys.ADS_KIT_IDS_JSON, '');
      if (raw.length === 0) return null;
      const parsed: AdsKitIds = JSON.parse(raw) as AdsKitIds;
      return parsed;
    } catch (error) {
      return null;
    }
  }
}
