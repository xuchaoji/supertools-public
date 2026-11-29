/**
 * 聚合广告（`@hw-ads/petal-ads-sdk`）的广告位默认配置。
 *
 * 与直连 AdsKit 的 `AdsKitDefaults` **分开维护**：
 *  - 直连位 ID（`@hw-ads/ads` 直接把请求打到华为 PPS）与聚合位 ID（媒体平台上创建的
 *    “聚合广告位”，由聚合配置决定各平台 AdSource）是两套 ID；
 *  - 把直连位塞进聚合 SDK，只会拿到 21800002（广告位无效 / 未配置聚合源），
 *    所以这里单列一份默认值，避免两套配置互相污染。
 *
 * 默认值放的是华为官方**测试位**，只用来把链路跑通（广告回调、竞价归因、各广告形式渲染）。
 * 上线时把这里的默认值换成媒体平台上的聚合位 ID，或在“聚合广告”测试页的输入框里覆盖
 * （覆盖值持久化在 `SpKeys.MEDIATION_*_ID`，读取入口是 `MediationPreferences`）。
 *
 * 每种形式都是一条**有序候选列表**：前一个无填充 / 加载失败 / 超时，自动尝试下一个，
 * 全部失败才算失败。列表首位 = 该类型的默认广告位。
 *
 * 注意：聚合 SDK 内部本身就有“端侧竞价 + 平台内瀑布流”，这里的候选列表只是
 * 媒体侧的最后一道兜底（例如某个聚合位正在灰度、或新位还没配置 AdSource）。
 */
export class MediationAdDefaults {
  /** 开屏（adType=1）候选聚合位。 */
  public static readonly SPLASH_AD_IDS: string[] = ['g3tl51sqih'];

  /** 原生（adType=3）候选聚合位。 */
  public static readonly NATIVE_AD_IDS: string[] = ['h8asowxwhq'];

  /** 激励（adType=7）候选聚合位。 */
  public static readonly REWARD_AD_IDS: string[] = ['j14rx3xtac'];

  /** 横幅（adType=8）候选聚合位。 */
  public static readonly BANNER_AD_IDS: string[] = ['h5xkz3mbr2'];

  /** 插屏（adType=12）候选聚合位。 */
  public static readonly INTERSTITIAL_AD_IDS: string[] = ['p540739a8w'];

  /** 贴片（adType=60）候选聚合位。 */
  public static readonly ROLL_AD_IDS: string[] = ['o2e960bnfz'];

  /** 按广告类型取默认候选列表（返回副本，调用方可安全修改）。 */
  public static idsOf(type: number): string[] {
    switch (type) {
      case 1:
        return MediationAdDefaults.SPLASH_AD_IDS.slice();
      case 3:
        return MediationAdDefaults.NATIVE_AD_IDS.slice();
      case 7:
        return MediationAdDefaults.REWARD_AD_IDS.slice();
      case 8:
        return MediationAdDefaults.BANNER_AD_IDS.slice();
      case 12:
        return MediationAdDefaults.INTERSTITIAL_AD_IDS.slice();
      case 60:
        return MediationAdDefaults.ROLL_AD_IDS.slice();
      default:
        return [];
    }
  }

  /** 按广告类型取首个默认广告位。 */
  public static getDefaultId(type: number): string {
    const ids: string[] = MediationAdDefaults.idsOf(type);
    return ids.length > 0 ? ids[0] : '';
  }
}
