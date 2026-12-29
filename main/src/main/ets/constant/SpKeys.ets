export class SpKeys {
  public static readonly PRIVACY_AGREE: string = 'privacy_agree';
  public static readonly ENABLE_SCAN_PARSE: string = 'enable_scan_parse';
  public static readonly ENABLE_HDC_VISIBLE: string = 'enable_hdc_visible';
  public static readonly FLOAT_CLOCK_ON: string = 'float_clock_on';
  public static readonly CPU_STRESS_ON: string = 'cpu_stress_on';
  public static readonly WEB_SERVER_ON: string = 'web_server_on';
  /** Web 服务单次上传/下载上限（MB），默认 200MB。 */
  public static readonly WEB_SERVER_MAX_TRANSFER_MB: string = 'web_server_max_transfer_mb';
  public static readonly AUTO_START_ENABLED: string = 'auto_start_enabled';
  public static readonly TOOL_SIZES: string = 'tool_sizes';
  public static readonly TOOL_COLUMNS: string = 'tool_columns';
  public static readonly TOOL_ORDER: string = 'tool_order';
  public static readonly TAB_GRIP_ENABLED: string = 'tab_grip_enabled';
  public static readonly HDC_DEBUG_LOG: string = 'hdc_debug_log';
  public static readonly WALLPAPER_PATH: string = 'wallpaper_path';
  /** 壁纸模糊度（0~100，0=不模糊） */
  public static readonly WALLPAPER_BLUR: string = 'wallpaper_blur';
  public static readonly READING_LEVEL: string = 'wallpaper_reading_level';
  /** 全局光感档位（0=关闭 1=柔和 2=标准 3=精致） */
  public static readonly LIGHT_SENSE: string = 'light_sense';
  /** 二维码生成历史（JSON 数组，[QrHistoryItem]） */
  public static readonly QR_HISTORY: string = 'qr_history';
  /** H5 页面打开历史（JSON 数组，[LinkHistoryItem]） */
  public static readonly H5_HISTORY: string = 'h5_history';
  /** App Linking 解析/拉起历史（JSON 数组，[LinkHistoryItem]） */
  public static readonly APP_LINKING_HISTORY: string = 'app_linking_history';
  /** App Linking 拉起方式：true=openLink（App Linking/深链官方入口），false=startAbility(viewData) */
  public static readonly APP_LINK_LAUNCH_MODE: string = 'app_link_launch_mode';
  /** HDC 调试页终端输出字号（number，9~24，默认 13） */
  public static readonly HDC_TERM_FONT_SIZE: string = 'hdc_term_font_size';
  /** Ads Kit 开屏广告位 ID。 */
  public static readonly AD_SPLASH_ID: string = 'ad_splash_id';
  /** Ads Kit 原生广告位 ID。 */
  public static readonly AD_NATIVE_ID: string = 'ad_native_id';
  /** Ads Kit 激励广告位 ID。 */
  public static readonly AD_REWARD_ID: string = 'ad_reward_id';
  /** Ads Kit 横幅广告位 ID。 */
  public static readonly AD_BANNER_ID: string = 'ad_banner_id';
  /** Ads Kit 插屏广告位 ID。 */
  public static readonly AD_INTERSTITIAL_ID: string = 'ad_interstitial_id';
  /** Ads Kit 贴片广告位 ID。 */
  public static readonly AD_ROLL_ID: string = 'ad_roll_id';
  /** Ads Kit 六类广告位 ID 的 JSON 备份/导入键。 */
  public static readonly ADS_KIT_IDS_JSON: string = 'ads_kit_ids_json';
  /** H5 页面打开入口是否已通过底部 Tab 组合点击解锁（默认隐藏）。 */
  public static readonly ENABLE_H5_VISIBLE: string = 'enable_h5_visible';
  /** AdsKit 测试入口是否已通过底部 Tab 组合点击解锁。 */
  public static readonly ENABLE_ADS_KIT_VISIBLE: string = 'enable_ads_kit_visible';
  /** Router 测试入口是否已通过底部 Tab 组合点击解锁（默认隐藏）。 */
  public static readonly ENABLE_ROUTER_DEMO_VISIBLE: string = 'enable_router_demo_visible';
  /** 模拟游戏入口是否已通过底部 Tab 组合点击解锁（默认隐藏）。 */
  public static readonly ENABLE_GAME_DEMO_VISIBLE: string = 'enable_game_demo_visible';
  /** 独立记录 CPAMC 解锁状态，不继承旧版其他开发者入口的显示状态。 */
  public static readonly ENABLE_CPAMC_VISIBLE: string = 'enable_cpamc_visible';
  /** SSH 终端仅在开发者分组解锁且用户单独开启后显示。 */
  public static readonly ENABLE_SSH_VISIBLE: string = 'enable_ssh_visible';
  /** 开发者入口显隐策略版本：升级时一次性重置历史解锁标记，之后仍可用底部 Tab 组合点击重新解锁。 */
  public static readonly DEV_ENTRY_VISIBILITY_VERSION: string = 'dev_entry_visibility_version';
}
