/** Ads Kit 支持的广告形式。数值与华为 Ads Kit adType 定义一致。 */
export enum AdType {
  SPLASH = 1,
  NATIVE = 3,
  REWARD = 7,
  BANNER = 8,
  INTERSTITIAL = 12,
  ROLL = 60
}

/**
 * 华为 Ads Kit 官方测试广告位，仅用于调试，正式发布前请替换。
 *
 * ## 瀑布流配置（六种广告形式统一）
 *
 * 每种广告形式都有一条**有序候选列表**，顺序即兜底优先级：前一个无填充 / 加载失败 / 超时，
 * 自动尝试下一个，全部失败才算失败。
 *
 * - 列表首位 = 该类型的“默认广告位”，单值常量（`SPLASH_AD_ID` 等）与之一致；
 * - 默认值在这里维护，运行时可在 AdsKit / AdsHsp 测试页用“逗号分隔的多个 ID”覆盖，
 *   覆盖值持久化在 `SpKeys.AD_*_ID`，读取入口是 `AdsKitPreferences.getIds(type)`；
 * - 各消费方：
 *   - `RouterSplashPage` → `getIds(SPLASH)`（按顺序逐个尝试）
 *   - `AdsKitPage` / `AdsHspPage` → `getIds(type)`（测试页手动触发瀑布流）
 *   - `GameAdService` / `GameDemoPage` → `getIds(type)`（游戏侧瀑布流）
 *
 * 所以改广告位只需要改这里，或改测试页输入框；不用再动任何页面逻辑。
 */
export class AdsKitDefaults {
  /** 开屏候选位（首位 = 首选开屏位）。 */
  public static readonly SPLASH_AD_IDS: string[] = [
    'g3tl51sqih',
    'a6nfdbcp99',
    'h8v32virip',
    'u7w58nlimb',
    'f068vmywiu',
    'r145sz31dp'
  ];
  /** 原生候选位。 */
  public static readonly NATIVE_AD_IDS: string[] = [
    'h8asowxwhq',
    'k94abyn2z4',
    'o7dj7qsbvy',
    's7moc0jc6m'
  ];
  /** 激励候选位。 */
  public static readonly REWARD_AD_IDS: string[] = [
    'j14rx3xtac',
    'j2mh81xmqs'
  ];
  /** 横幅候选位。 */
  public static readonly BANNER_AD_IDS: string[] = [
    'h5xkz3mbr2',
    'f9enfij16h',
    'u8fqe1ru81'
  ];
  /** 插屏候选位。 */
  public static readonly INTERSTITIAL_AD_IDS: string[] = [
    'p540739a8w',
    'v1rknehtfa'
  ];
  /** 贴片候选位（官方只提供 1 个测试位）。 */
  public static readonly ROLL_AD_IDS: string[] = [
    'o2e960bnfz'
  ];

  /** 各类型默认广告位（= 对应列表首位）。 */
  public static readonly SPLASH_AD_ID: string = 'g3tl51sqih';
  public static readonly NATIVE_AD_ID: string = 'h8asowxwhq';
  public static readonly REWARD_AD_ID: string = 'j14rx3xtac';
  public static readonly BANNER_AD_ID: string = 'h5xkz3mbr2';
  public static readonly INTERSTITIAL_AD_ID: string = 'p540739a8w';
  public static readonly ROLL_AD_ID: string = 'o2e960bnfz';

  /** 按广告类型取默认候选列表（返回副本，调用方可安全修改）。 */
  public static idsOf(type: number): string[] {
    switch (type) {
      case AdType.SPLASH:
        return AdsKitDefaults.SPLASH_AD_IDS.slice();
      case AdType.NATIVE:
        return AdsKitDefaults.NATIVE_AD_IDS.slice();
      case AdType.REWARD:
        return AdsKitDefaults.REWARD_AD_IDS.slice();
      case AdType.BANNER:
        return AdsKitDefaults.BANNER_AD_IDS.slice();
      case AdType.INTERSTITIAL:
        return AdsKitDefaults.INTERSTITIAL_AD_IDS.slice();
      case AdType.ROLL:
        return AdsKitDefaults.ROLL_AD_IDS.slice();
      default:
        return [];
    }
  }

  /** 按广告类型取首个默认广告位。 */
  public static getDefaultId(type: AdType): string {
    const ids: string[] = AdsKitDefaults.idsOf(type);
    return ids.length > 0 ? ids[0] : '';
  }
}
