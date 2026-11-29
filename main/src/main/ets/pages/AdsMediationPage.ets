import { HMRouter } from '@hadss/hmrouter';
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { advertising, AdComponent, AutoAdComponent, adapterApi } from '@hw-ads/petal-ads-sdk';
import { PageNames } from '../constant/PageNames';
import { WallpaperHost } from '../components/WallpaperHost';
import { PageHeader } from '../components/PageHeader';
import { SafeArea } from '../utils/SafeArea';
import { MediationPreferences, MediationIds } from '../utils/MediationPreferences';

/** 单个候选聚合位的加载超时：超时就换下一个（媒体侧兜底瀑布流）。 */
const SLOT_TIMEOUT_MS: number = 4000;

/** 横幅期望尺寸（vp）：聚合 SDK 按这个尺寸要素材。 */
const BANNER_WIDTH_VP: number = 360;
const BANNER_HEIGHT_VP: number = 57;

/**
 * 聚合广告测试页（`@hw-ads/petal-ads-sdk`，当前只注册华为 HwAdAdapter）。
 *
 * 与 AdsKit / Ads Hsp 测试页的差异：
 *  1. 导包换成聚合包，`advertising` 是**命名导出**（不是 default）；
 *  2. 初始化必须带 `windowStage`（见 `MainAbility.onWindowStageCreate`），开屏强依赖；
 *  3. 激励 / 插屏的状态回调统一从 `AdInteractionListener`（interactListener）取，
 *     不订阅任何 PPS 公共事件；
 *  4. `AdComponent` / `AutoAdComponent` 的 `rollPlayState` 是必填项（聚合版无默认值）；
 *  5. 加载成功后可以从 `ad.mediationExt` 读到本次竞价的平台与 eCPM，页面直接展示，便于验证
 *     “请求 → 竞价 → 瀑布兜底 → 命中平台”这条链路。
 *
 * 六种广告形式对应的展示通道：
 *  - 开屏  → `AdComponent` 全屏叠层（依赖 init 传入的 windowStage）
 *  - 原生  → `AdComponent` 内联渲染
 *  - 激励  → `advertising.showAd` 系统全屏 + interactionListener 发奖
 *  - 插屏  → `advertising.showAd` 系统全屏 + interactionListener 关单
 *  - 横幅  → `AutoAdComponent`（自己请求 + 轮播，失败用 onAdFail 推进候选位）
 *  - 贴片  → `AdComponent` 内联渲染 + `rollPlayState` 播放/暂停
 *
 * 每种形式都支持“逗号分隔的多个聚合位”，顺序即兜底优先级。
 */
@HMRouter({ pageUrl: PageNames.ADS_MEDIATION_PAGE })
@Entry
@ComponentV2
export struct AdsMediationPage {
  @Local splashId: string = '';
  @Local nativeId: string = '';
  @Local rewardId: string = '';
  @Local bannerId: string = '';
  @Local interstitialId: string = '';
  @Local rollId: string = '';
  /** 流量分组自定义规则（JSON 字符串，键值均为字符串），空串表示不设置。 */
  @Local customRules: string = '';

  @Local splashAds: advertising.Advertisement[] = [];
  @Local nativeAds: advertising.Advertisement[] = [];
  @Local rollAds: advertising.Advertisement[] = [];
  /** 激励 / 插屏最近一次加载到的广告，供「再展示」按钮复用（全屏广告可重复展示）。 */
  @Local rewardAd: advertising.Advertisement | undefined = undefined;
  @Local interstitialAd: advertising.Advertisement | undefined = undefined;
  /** 开屏广告是否正在用 AdComponent 叠层展示（开屏只能靠组件渲染，不能走 showAd）。 */
  @Local splashVisible: boolean = false;
  /** 贴片播放状态：1=播放 2=暂停（聚合版 rollPlayState 必填）。 */
  @Local rollPlayState: number = 2;
  /** 横幅 AutoAdComponent 的候选位游标：onAdFail 时自动 +1 换下一个位。 */
  @Local bannerSlot: number = 0;

  @Local splashStatus: string = '未加载';
  @Local nativeStatus: string = '未加载';
  @Local rewardStatus: string = '未加载';
  @Local bannerStatus: string = '待加载';
  @Local interstitialStatus: string = '未加载';
  @Local rollStatus: string = '未加载';
  /** 最近一次命中的聚合归因（平台 / eCPM / 聚合位），便于核对竞价结果。 */
  @Local attribution: string = '暂无竞价结果';
  @Local rewardGranted: boolean = false;
  @Local safeBottom: string = '0px';

  /** 展示参数保持稳定对象：每次 build 现造新对象会让组件反复重建渲染状态。 */
  private splashDisplayOptions: advertising.AdDisplayOptions = { mute: true };
  private nativeDisplayOptions: advertising.AdDisplayOptions = { mute: true };
  private rollDisplayOptions: advertising.AdDisplayOptions = { mute: true };
  private bannerDisplayOptions: advertising.AdDisplayOptions = { mute: true, refreshTime: 30000 };
  private requestOptions: advertising.AdOptions = {};

  aboutToAppear(): void {
    const ids: MediationIds = MediationPreferences.load();
    this.splashId = ids.splash;
    this.nativeId = ids.native;
    this.rewardId = ids.reward;
    this.bannerId = ids.banner;
    this.interstitialId = ids.interstitial;
    this.rollId = ids.roll;
    this.safeBottom = SafeArea.bottom();
  }

  private context(): common.UIAbilityContext {
    return getContext(this) as common.UIAbilityContext;
  }

  /** 开屏监听：onAdClose / onAdFail 都收起叠层。 */
  private splashListener: advertising.AdInteractionListener = {
    onStatusChanged: (status: string, _ad: advertising.Advertisement, data: string): void => {
      this.setStatus(1, this.withData(status, data));
      if (status === 'onAdClose' || status === 'onAdClosed' || status === 'onAdFail') {
        this.splashVisible = false;
      }
    }
  };

  /** 原生监听：只做日志，渲染由 AdComponent 负责。 */
  private nativeListener: advertising.AdInteractionListener = {
    onStatusChanged: (status: string, _ad: advertising.Advertisement, data: string): void => {
      this.setStatus(3, this.withData(status, data));
    }
  };

  /** 贴片监听：视频起止 / 完成 / 关闭都记录，播放状态同步到 rollPlayState。 */
  private rollListener: advertising.AdInteractionListener = {
    onStatusChanged: (status: string, _ad: advertising.Advertisement, data: string): void => {
      this.setStatus(60, this.withData(status, data));
      if (status === 'onVideoPlayBegin') {
        this.rollPlayState = 1;
      } else if (status === 'onVideoPlayEnd' || status === 'onAdClose') {
        this.rollPlayState = 2;
      }
    }
  };

  private withData(status: string, data: string): string {
    return data.length > 0 ? `${status} / ${data}` : status;
  }

  // ===================== 配置读写 =====================

  private saveAll(): void {
    const ids: MediationIds = {
      splash: this.splashId,
      native: this.nativeId,
      reward: this.rewardId,
      banner: this.bannerId,
      interstitial: this.interstitialId,
      roll: this.rollId
    };
    MediationPreferences.save(ids);
  }

  private assignId(type: number, value: string): void {
    if (type === 1) {
      this.splashId = value;
    } else if (type === 3) {
      this.nativeId = value;
    } else if (type === 7) {
      this.rewardId = value;
    } else if (type === 8) {
      this.bannerId = value;
    } else if (type === 12) {
      this.interstitialId = value;
    } else {
      this.rollId = value;
    }
  }

  private currentId(type: number): string {
    if (type === 1) {
      return this.splashId;
    }
    if (type === 3) {
      return this.nativeId;
    }
    if (type === 7) {
      return this.rewardId;
    }
    if (type === 8) {
      return this.bannerId;
    }
    if (type === 12) {
      return this.interstitialId;
    }
    return this.rollId;
  }

  private setStatus(type: number, status: string): void {
    if (type === 1) {
      this.splashStatus = status;
    } else if (type === 3) {
      this.nativeStatus = status;
    } else if (type === 7) {
      this.rewardStatus = status;
    } else if (type === 8) {
      this.bannerStatus = status;
    } else if (type === 12) {
      this.interstitialStatus = status;
    } else {
      this.rollStatus = status;
    }
  }

  private statusFor(type: number): string {
    if (type === 1) {
      return this.splashStatus;
    }
    if (type === 3) {
      return this.nativeStatus;
    }
    if (type === 7) {
      return this.rewardStatus;
    }
    if (type === 8) {
      return this.bannerStatus;
    }
    if (type === 12) {
      return this.interstitialStatus;
    }
    return this.rollStatus;
  }

  private bannerIds(): string[] {
    return MediationPreferences.mergeIds(8, this.bannerId);
  }

  // ===================== 加载（聚合请求） =====================

  /** 请求参数：广告位 + 类型 + 聚合扩展（customRules 走端侧流量分组匹配）。 */
  private buildParams(adId: string, type: number): advertising.AdRequestParams {
    const params: advertising.AdRequestParams = {
      adId: adId,
      adType: type,
      adCount: 1
    };
    if (type === 8) {
      params.adWidth = BANNER_WIDTH_VP;
      params.adHeight = BANNER_HEIGHT_VP;
    }
    const rules: string = this.customRules.trim();
    if (rules.length > 0) {
      params.customRules = rules;
    }
    return params;
  }

  /** 加载入口：把输入框里的配置展开成候选列表，逐个尝试。 */
  private load(type: number): void {
    const ids: string[] = MediationPreferences.mergeIds(type, this.currentId(type));
    if (ids.length === 0) {
      this.setStatus(type, '未配置聚合位');
      return;
    }
    if (type === 7) {
      this.rewardGranted = false;
    }
    this.trySlot(type, ids, 0, []);
  }

  /** 尝试第 index 个候选位；失败 / 超时 / 空返回自动换下一个。 */
  private trySlot(type: number, ids: string[], index: number, failures: string[]): void {
    if (index >= ids.length) {
      this.setStatus(type, `聚合位全部失败：${failures.join('；')}`);
      this.attribution = '本次无竞价结果（全部候选位失败）';
      return;
    }
    const adId: string = ids[index];
    this.setStatus(type, `请求 ${index + 1}/${ids.length}：${adId}`);

    let settled: boolean = false;
    const next = (reason: string): void => {
      if (settled) {
        return;
      }
      settled = true;
      failures.push(`${adId} ${reason}`);
      this.trySlot(type, ids, index + 1, failures);
    };
    const guard: number = setTimeout(() => {
      next('超时');
    }, SLOT_TIMEOUT_MS);

    const listener: advertising.AdLoadListener = {
      onAdLoadFailure: (code: number, message: string): void => {
        clearTimeout(guard);
        next(`失败(${code} ${message})`);
      },
      onAdLoadSuccess: (ads: Array<advertising.Advertisement>): void => {
        clearTimeout(guard);
        if (settled) {
          return;
        }
        if (ads.length === 0) {
          next('返回为空');
          return;
        }
        settled = true;
        this.onSlotLoaded(type, adId, ads, index + 1, ids.length);
      }
    };
    try {
      const loader: advertising.AdLoader = new advertising.AdLoader(this.context());
      loader.loadAd(this.buildParams(adId, type), this.requestOptions, listener);
    } catch (e) {
      clearTimeout(guard);
      next('请求异常');
    }
  }

  /** 某个候选位加载成功：记录广告、更新归因并按类型展示。 */
  private onSlotLoaded(type: number, adId: string, ads: advertising.Advertisement[],
    index: number, total: number): void {
    this.attribution = this.describeAttribution(ads[0]);
    const label: string = `已加载 ${ads.length} 条（${index}/${total} 位：${adId}）`;
    if (type === 1) {
      this.splashAds = ads;
      this.setStatus(1, label);
      this.splashVisible = true;
      return;
    }
    if (type === 3) {
      this.nativeAds = ads;
      this.setStatus(3, label);
      return;
    }
    if (type === 60) {
      this.rollAds = ads;
      this.rollPlayState = 2;
      this.setStatus(60, label);
      return;
    }
    this.setStatus(type, label);
    // 激励 / 插屏：系统全屏展示，状态全从 interactionListener 取
    if (type === 7) {
      this.rewardAd = ads[0];
    } else if (type === 12) {
      this.interstitialAd = ads[0];
    }
    this.showFullScreen(ads[0], type);
  }

  /**
   * 激励 / 插屏走 `advertising.showAd`（4 参：ad, options, context, interactionListener）。
   * 激励发奖只在 `onAdReward` 里做一次，保证幂等。
   */
  private showFullScreen(ad: advertising.Advertisement, type: number): void {
    const listener: advertising.AdInteractionListener = {
      onStatusChanged: (status: string, _shown: advertising.Advertisement, data: string): void => {
        this.setStatus(type, this.withData(status, data));
        if (type === 7 && status === 'onAdReward') {
          this.grantReward();
        }
      }
    };
    try {
      advertising.showAd(ad, { mute: true }, this.context(), listener);
      this.setStatus(type, '已调用展示');
    } catch (e) {
      this.setStatus(type, '展示异常');
    }
  }

  /** 激励达成：幂等发奖（同一广告位同一次展示只发一次）。 */
  private grantReward(): void {
    if (this.rewardGranted) {
      return;
    }
    this.rewardGranted = true;
    promptAction.showToast({ message: '激励达成（onAdReward）→ 发奖一次', duration: 1500 });
  }

  /** 横幅：AutoAdComponent 自己请求 + 轮播，onAdFail 自动推进到下一个候选位。 */
  private advanceBanner(): void {
    const ids: string[] = this.bannerIds();
    if (this.bannerSlot + 1 < ids.length) {
      this.bannerSlot += 1;
      this.bannerStatus = `换第 ${this.bannerSlot + 1}/${ids.length} 个位：${ids[this.bannerSlot]}`;
    } else {
      this.bannerStatus = '横幅候选位全部失败';
    }
  }

  /** 从 `mediationExt` 还原竞价归因：命中平台、eCPM、聚合位 ID。 */
  private describeAttribution(ad: advertising.Advertisement): string {
    // MediationExtension 未从 advertising 命名空间导出，这里用推断类型直接读字段。
    const ext = ad.mediationExt;
    if (ext === undefined) {
      return '本次广告无 mediationExt（按华为直连兜底处理）';
    }
    try {
      const ecpm: string = ext.ecpm.toFixed(2);
      const medSlot: string = ext.medSlotId !== undefined ? ext.medSlotId : '-';
      return `命中 platform=${this.platformName(ext.platform)} ecpm=${ecpm} 聚合位=${medSlot}`;
    } catch (e) {
      // 个别平台的 wrapper 可能缺字段，归因失败不影响展示
      return '聚合归因字段缺失（不影响广告展示）';
    }
  }

  private platformName(platform: number): string {
    if (platform === adapterApi.AdPlatformIds.HW) {
      return 'HW(华为)';
    }
    if (platform === adapterApi.AdPlatformIds.CSJ) {
      return 'CSJ(穿山甲)';
    }
    if (platform === adapterApi.AdPlatformIds.YLH) {
      return 'GDT(优量汇)';
    }
    if (platform === adapterApi.AdPlatformIds.KS) {
      return 'KS(快手)';
    }
    return `${platform}`;
  }

  // ===================== UI =====================

  /** 广告位输入框：支持逗号分隔多候选位，并实时展示合并后的请求顺序。 */
  @Builder
  private idField(label: string, type: number): void {
    Column({ space: 6 }) {
      Text(label).fontSize(16).fontWeight(FontWeight.Bold);
      TextInput({ text: this.currentId(type), placeholder: '聚合位 ID，多个用英文逗号分隔' })
        .width('100%')
        .height(44)
        .onChange((v: string): void => {
          if (v === this.currentId(type)) {
            return;
          }
          this.assignId(type, v);
          this.saveAll();
          if (type === 8) {
            this.bannerSlot = 0;
          }
          this.setStatus(type, '配置已更新');
        });
      Text(`实际请求顺序：${MediationPreferences.mergeIds(type, this.currentId(type)).join(' → ')}`)
        .fontSize(11)
        .fontColor('#8A8A8A');
    }
    .width('100%');
  }

  @Builder
  private actionRow(type: number, showLabel: string): void {
    Row({ space: 8 }) {
      Button('加载').onClick((): void => this.load(type)).layoutWeight(1);
      Button(showLabel)
        .onClick((): void => this.onShowClick(type))
        .layoutWeight(1);
      Text(this.statusFor(type)).fontSize(11).layoutWeight(1.4);
    }
    .width('100%');
  }

  private onShowClick(type: number): void {
    if (type === 1) {
      if (this.splashAds.length === 0) {
        this.setStatus(1, '先加载开屏广告');
        return;
      }
      this.splashVisible = true;
      return;
    }
    if (type === 3) {
      this.setStatus(3, this.nativeAds.length > 0 ? '原生由 AdComponent 渲染' : '先加载原生广告');
      return;
    }
    if (type === 60) {
      if (this.rollAds.length === 0) {
        this.setStatus(60, '先加载贴片广告');
        return;
      }
      this.rollPlayState = this.rollPlayState === 1 ? 2 : 1;
      this.setStatus(60, this.rollPlayState === 1 ? '贴片播放' : '贴片暂停');
      return;
    }
    if (type === 7) {
      if (this.rewardAd === undefined) {
        this.setStatus(7, '先加载激励广告');
        return;
      }
      this.rewardGranted = false;
      this.showFullScreen(this.rewardAd, 7);
      return;
    }
    if (type === 12) {
      if (this.interstitialAd === undefined) {
        this.setStatus(12, '先加载插屏广告');
        return;
      }
      this.showFullScreen(this.interstitialAd, 12);
      return;
    }
    this.setStatus(type, '请先加载广告');
  }

  /** 横幅：AutoAdComponent 自己请求 + 轮播。 */
  @Builder
  private banner(): void {
    if (this.bannerIds().length > 0) {
      AutoAdComponent({
        adParam: {
          adId: this.bannerIds()[Math.min(this.bannerSlot, this.bannerIds().length - 1)],
          adType: 8,
          adWidth: BANNER_WIDTH_VP,
          adHeight: BANNER_HEIGHT_VP
        },
        adOptions: this.requestOptions,
        displayOptions: this.bannerDisplayOptions,
        interactionListener: {
          onStatusChanged: (status: string, _ad: advertising.Advertisement, data: string): void => {
            this.bannerStatus = this.withData(status, data);
            if (status === 'onAdFail') {
              this.advanceBanner();
            }
          }
        },
        rollPlayState: 2
      })
        .width('100%')
        .height(100);
    }
  }

  /** 开屏叠层：AdComponent 铺满整页，底部留一个测试用关闭入口。 */
  @Builder
  private splashLayer(): void {
    Stack({ alignContent: Alignment.Bottom }) {
      AdComponent({
        ads: [this.splashAds[0]],
        displayOptions: this.splashDisplayOptions,
        interactionListener: this.splashListener,
        rollPlayState: 2
      })
        .width('100%')
        .height('100%');

      Text('关闭开屏（测试）')
        .fontSize(13)
        .fontColor(Color.White)
        .padding({ left: 16, right: 16, top: 8, bottom: 8 })
        .borderRadius(18)
        .backgroundColor('rgba(0, 0, 0, 0.55)')
        .margin({ bottom: 28 })
        .onClick((): void => {
          this.splashVisible = false;
          this.setStatus(1, '已手动关闭');
        });
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#101018');
  }

  @Builder
  private sectionTitle(title: string, hint: string): void {
    Column({ space: 2 }) {
      Text(title).fontSize(14).fontWeight(FontWeight.Bold).fontColor('#2B2B2B');
      Text(hint).fontSize(11).fontColor('#8A8A8A');
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%');
  }

  build(): void {
    Stack() {
      WallpaperHost() {
        Scroll() {
          Column({ space: 14 }) {
            PageHeader({ title: '聚合广告', subtitle: 'petal-ads-sdk（当前仅华为 HwAdAdapter）' })
              .margin({ top: 12 });

            Column({ space: 16 }) {
              this.sectionTitle('竞价归因', 'ad.mediationExt：命中平台 / eCPM / 聚合位');
              Text(this.attribution).fontSize(11).fontColor('#4A4A4A');

              this.sectionTitle('流量分组（可选）', 'customRules：JSON 键值对，键值均为字符串');
              TextInput({ text: this.customRules, placeholder: '{"gender":"1","level":"VIP"}' })
                .width('100%')
                .height(44)
                .onChange((v: string): void => {
                  this.customRules = v;
                });

              Divider();

              this.sectionTitle('开屏（AdComponent）', 'adType=1 · 依赖 init 传入的 windowStage');
              this.idField('开屏聚合位', 1);
              this.actionRow(1, '展示');

              Divider();

              this.sectionTitle('原生（AdComponent）', 'adType=3 · 组件内联渲染');
              this.idField('原生聚合位', 3);
              this.actionRow(3, '查看状态');
              if (this.nativeAds.length > 0) {
                AdComponent({
                  ads: [this.nativeAds[0]],
                  displayOptions: this.nativeDisplayOptions,
                  interactionListener: this.nativeListener,
                  rollPlayState: 2
                })
                  .width('100%')
                  .height(240);
              }

              Divider();

              this.sectionTitle('激励（showAd + interactionListener）', 'adType=7 · onAdReward 幂等发奖');
              this.idField('激励聚合位', 7);
              this.actionRow(7, '再展示');

              Divider();

              this.sectionTitle('插屏（showAd + interactionListener）', 'adType=12');
              this.idField('插屏聚合位', 12);
              this.actionRow(12, '再展示');

              Divider();

              this.sectionTitle('横幅（AutoAdComponent）', 'adType=8 · 自动请求与轮播');
              this.idField('横幅聚合位', 8);
              this.banner();
              Text(this.bannerStatus).fontSize(11).fontColor('#4A4A4A');

              Divider();

              this.sectionTitle('贴片（AdComponent + rollPlayState）', 'adType=60 · 播放/暂停由 rollPlayState 驱动');
              this.idField('贴片聚合位', 60);
              this.actionRow(60, '播放/暂停');
              if (this.rollAds.length > 0) {
                AdComponent({
                  ads: [this.rollAds[0]],
                  displayOptions: this.rollDisplayOptions,
                  interactionListener: this.rollListener,
                  rollPlayState: this.rollPlayState
                })
                  .width('100%')
                  .height(220);
              }

              Text('说明：聚合位需在媒体平台创建并配置 AdSource；未配置时 loadAd 返回 21800002/21800003。' +
                '当前只注册了华为适配器（HwAdAdapter 由 SDK 内部注册），第三方 adapter 未接入。')
                .fontSize(11)
                .fontColor('#8A8A8A');
            }
            .padding(16)
            .backgroundColor('rgba(255,255,255,0.78)')
            .borderRadius(18)
            .margin({ left: 12, right: 12, bottom: this.safeBottom });
          }
          .width('100%')
          .padding({ bottom: 20 });
        }
        .scrollBar(BarState.Auto);
      }

      if (this.splashVisible && this.splashAds.length > 0) {
        this.splashLayer();
      }
    }
    .width('100%')
    .height('100%');
  }
}
