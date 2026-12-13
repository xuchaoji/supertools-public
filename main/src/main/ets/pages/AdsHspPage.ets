import { GlassCard } from '../components/GlassCard';
import { ToolLayout } from '../utils/ToolLayout';
import { HMRouter } from '@hadss/hmrouter';
import { common } from '@kit.AbilityKit';
import advertising, { AdComponent, AutoAdComponent } from '@hw-ads/ads';
import { PageNames } from '../constant/PageNames';
import { WallpaperHost } from '../components/WallpaperHost';
import { ToolScroll } from '../components/ToolScroll';
import { SafeArea } from '../utils/SafeArea';
import { AdsKitPreferences, AdsKitIds } from '../utils/AdsKitPreferences';

/** 单个候选广告位的加载超时：超时就换下一个（瀑布流）。 */
const SLOT_TIMEOUT_MS: number = 3000;

/**
 * Ads Hsp 广告测试页（六类广告位统一瀑布流）。
 *
 * 与之前的差别：每种广告形式都不再是「一个广告位，失败就结束」，而是一条**候选列表**：
 *  1. 输入框支持逗号分隔多个广告位（`id1,id2,id3`），顺序即兜底优先级；
 *  2. 「加载」按顺序逐个尝试：无填充 / 加载失败 / 超时（SLOT_TIMEOUT_MS）就换下一个；
 *  3. 第一个成功的位负责展示：开屏/原生 → AdComponent，横幅 → AutoAdComponent，
 *     激励/插屏/贴片 → showAd（系统全屏）；
 *  4. 输入框下方实时显示「实际请求顺序」，配置来自 `AdsKitPreferences.mergeIds()`
 *     （用户配置在前 + `AdsKitDefaults` 默认列表补后，去重保序），与 router 开屏同源。
 *
 * 全部失败时状态栏会列出每个位的失败原因，便于定位是哪个测试位挂了。
 */
@HMRouter({ pageUrl: PageNames.ADS_HSP_PAGE })
@Entry
@ComponentV2
export struct AdsHspPage {
  @Local splashId: string = '';
  @Local nativeId: string = '';
  @Local rewardId: string = '';
  @Local bannerId: string = '';
  @Local interstitialId: string = '';
  @Local rollId: string = '';
  @Local splashAds: advertising.Advertisement[] = [];
  @Local nativeAds: advertising.Advertisement[] = [];
  @Local rewardAds: advertising.Advertisement[] = [];
  @Local interstitialAds: advertising.Advertisement[] = [];
  /** 开屏广告是否正在用 AdComponent 叠层展示（开屏只能靠组件渲染，不能走 showAd） */
  @Local splashVisible: boolean = false;
  /** 横幅 AutoAdComponent 的瀑布流游标：onAdFail 时自动 +1 换下一个位 */
  @Local bannerSlot: number = 0;
  @Local splashStatus: string = '未加载';
  @Local nativeStatus: string = '未加载';
  @Local rewardStatus: string = '未加载';
  @Local bannerStatus: string = '待加载';
  @Local interstitialStatus: string = '未加载';
  @Local rollStatus: string = '未加载';
  @Local safeBottom: string = '0px';

  aboutToAppear(): void {
    const ids: AdsKitIds = AdsKitPreferences.load();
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

  /**
   * 开屏广告状态监听：用成员字段保持对象稳定。
   * 若每次 build 现造一个新对象塞给 AdComponent，组件会重新注册监听，
   * 广告内部的关闭/跳转状态容易被打断。
   */
  private splashListener: advertising.AdInteractionListener = {
    onStatusChanged: (status: string, _ad: advertising.Advertisement, _data: string): void => {
      this.splashStatus = status;
      // onAdClose：倒计时结束 / 点跳过 / 从落地页返回；onAdFail：展示失败。两者都收起叠层
      if (status === 'onAdClose' || status === 'onAdFail') {
        this.splashVisible = false;
      }
    }
  };

  /** 把六个输入框一起落盘（拦截空列表导致的回退由 AdsKitPreferences 兜底）。 */
  private saveAll(): void {
    const ids: AdsKitIds = {
      splash: this.splashId,
      native: this.nativeId,
      reward: this.rewardId,
      banner: this.bannerId,
      interstitial: this.interstitialId,
      roll: this.rollId
    };
    AdsKitPreferences.save(ids);
  }

  // ===================== 瀑布流加载 =====================

  /** 加载入口：把输入框里的配置串展开成候选列表，逐个尝试。 */
  private load(type: number, raw: string): void {
    const ids: string[] = AdsKitPreferences.mergeIds(type, raw);
    if (ids.length === 0) {
      this.setStatus(type, '未配置广告位');
      return;
    }
    this.trySlot(type, ids, 0, []);
  }

  /** 尝试第 index 个候选位；失败/超时/空返回自动换下一个。 */
  private trySlot(type: number, ids: string[], index: number, failures: string[]): void {
    if (index >= ids.length) {
      this.setStatus(type, `瀑布流全部失败：${failures.join('；')}`);
      return;
    }
    const adId: string = ids[index];
    this.setStatus(type, `尝试 ${index + 1}/${ids.length}：${adId}`);

    let settled: boolean = false;
    /** 本槽位结束：记录原因并推进到下一个位（保证只推进一次）。 */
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

    const loader: advertising.AdLoader = new advertising.AdLoader(this.context());
    const listener: advertising.AdLoadListener = {
      onAdLoadFailure: (code: number, _message: string): void => {
        clearTimeout(guard);
        next(`失败(${code})`);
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
      loader.loadAd({ adId: adId, adType: type, adCount: 1 }, {}, listener);
    } catch (e) {
      clearTimeout(guard);
      next('请求异常');
    }
  }

  /** 某个候选位加载成功：记录广告并按类型展示。 */
  private onSlotLoaded(type: number, adId: string, ads: advertising.Advertisement[],
    index: number, total: number): void {
    const label: string = `已加载 ${ads.length} 条（第 ${index}/${total} 个位：${adId}）`;
    if (type === 1) {
      this.splashAds = ads;
      this.setStatus(1, label);
      this.presentSplash();
      return;
    }
    if (type === 3) {
      this.nativeAds = ads;
      this.setStatus(3, label);
      return;
    }
    if (type === 7) {
      this.rewardAds = ads;
      this.setStatus(7, label);
      this.show(ads, 7);
      return;
    }
    if (type === 12) {
      this.interstitialAds = ads;
      this.setStatus(12, label);
      this.show(ads, 12);
      return;
    }
    this.setStatus(type, label);
    this.show(ads, type);
  }

  /** 开屏：用 AdComponent 叠层展示，不走 showAd */
  private presentSplash(): void {
    if (this.splashAds.length === 0) {
      this.setStatus(1, '无广告可展示');
      return;
    }
    this.splashVisible = true;
  }

  /** 激励 / 插屏 / 贴片走系统全屏 showAd；开屏与原生由组件渲染。 */
  private show(ads: advertising.Advertisement[], type: number): void {
    if (type === 1) {
      this.presentSplash();
      return;
    }
    if (type === 3) {
      this.setStatus(3, '原生广告由 AdComponent 渲染');
      return;
    }
    if (ads.length === 0) return;
    try {
      advertising.showAd(ads[0], { mute: true }, this.context(), {
        onStatusChanged: (status: string, _ad: advertising.Advertisement, _data: string): void => {
          this.setStatus(type, status);
        }
      });
      this.setStatus(type, '已调用展示');
    } catch (e) {
      this.setStatus(type, '展示失败');
    }
  }

  private setStatus(type: number, status: string): void {
    if (type === 1) this.splashStatus = status;
    else if (type === 3) this.nativeStatus = status;
    else if (type === 7) this.rewardStatus = status;
    else if (type === 8) this.bannerStatus = status;
    else if (type === 12) this.interstitialStatus = status;
    else this.rollStatus = status;
  }

  // ===================== 输入 / 状态 =====================

  private assignId(type: number, value: string): void {
    if (type === 1) this.splashId = value;
    else if (type === 3) this.nativeId = value;
    else if (type === 7) this.rewardId = value;
    else if (type === 8) this.bannerId = value;
    else if (type === 12) this.interstitialId = value;
    else this.rollId = value;
  }

  private currentId(type: number): string {
    if (type === 1) return this.splashId;
    if (type === 3) return this.nativeId;
    if (type === 7) return this.rewardId;
    if (type === 8) return this.bannerId;
    if (type === 12) return this.interstitialId;
    return this.rollId;
  }

  private statusFor(type: number): string {
    if (type === 1) return this.splashStatus;
    if (type === 3) return this.nativeStatus;
    if (type === 7) return this.rewardStatus;
    if (type === 8) return this.bannerStatus;
    if (type === 12) return this.interstitialStatus;
    return this.rollStatus;
  }

  private currentAds(type: number): advertising.Advertisement[] {
    if (type === 1) return this.splashAds;
    if (type === 3) return this.nativeAds;
    if (type === 7) return this.rewardAds;
    if (type === 12) return this.interstitialAds;
    return [];
  }

  /** 广告位输入框：支持逗号分隔多候选位，并实时展示合并后的请求顺序。 */
  @Builder
  private idField(label: string, type: number): void {
    Column({ space: 6 }) {
      Text(label).fontSize(15).fontWeight(FontWeight.Bold);
      TextInput({ text: this.currentId(type), placeholder: '广告位 ID，多个用英文逗号分隔' })
        .width('100%').height(44)
        .onChange((v: string): void => {
          // 首帧绑定也会回调一次 onChange，值没变就不当作“用户改配置”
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
      Text(`实际请求顺序：${AdsKitPreferences.mergeIds(type, this.currentId(type)).join(' → ')}`)
        .fontSize(11)
        .fontColor($r('sys.color.font_secondary'));
    }.width('100%').alignItems(HorizontalAlign.Start);
  }

  @Builder
  private row(type: number): void {
    Row({ space: 8 }) {
      Button('加载').onClick((): void => this.load(type, this.currentId(type))).layoutWeight(1);
      Button('展示').enabled(this.currentAds(type).length > 0)
        .onClick((): void => this.show(this.currentAds(type), type)).layoutWeight(1);
      Text(this.statusFor(type)).fontSize(12).layoutWeight(1);
    }.width('100%');
  }

  /**
   * 横幅：AutoAdComponent 自己请求+轮播，所以瀑布流靠它的 onAdFail 推进——
   * 失败自动把 bannerSlot +1 换下一个候选位，全部失败才停在最后。
   */
  @Builder
  private banner(): void {
    if (this.bannerId.trim().length > 0 && this.bannerIds().length > 0) {
      AutoAdComponent({
        adParam: {
          adId: this.bannerIds()[Math.min(this.bannerSlot, this.bannerIds().length - 1)],
          adType: 8,
          adWidth: 360,
          adHeight: 57
        },
        adOptions: {},
        displayOptions: { mute: true, refreshTime: 30000 },
        interactionListener: {
          onStatusChanged: (status: string, _ad: advertising.Advertisement, _data: string): void => {
            this.bannerStatus = status;
            if (status === 'onAdFail') {
              this.advanceBanner();
            }
          }
        }
      }).width('100%').height(100);
    }
  }

  private bannerIds(): string[] {
    return AdsKitPreferences.mergeIds(8, this.bannerId);
  }

  private advanceBanner(): void {
    const ids: string[] = this.bannerIds();
    if (this.bannerSlot + 1 < ids.length) {
      this.bannerSlot += 1;
      this.bannerStatus = `换第 ${this.bannerSlot + 1}/${ids.length} 个位：${ids[this.bannerSlot]}`;
    } else {
      this.bannerStatus = '瀑布流全部失败';
    }
  }

  /**
   * 开屏广告叠层：AdComponent 铺满整页（官方开屏示例的写法）。
   * 加载成功即自动展示，广告自带倒计时/跳过；底部额外给一个测试用关闭入口，
   * 避免测试位不回调 onAdClose 时页面被一直盖住。
   */
  @Builder
  private splashLayer(): void {
    Stack({ alignContent: Alignment.Bottom }) {
      AdComponent({
        ads: [this.splashAds[0]],
        displayOptions: { mute: true },
        interactionListener: this.splashListener
      })
        .width('100%')
        .height('100%')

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
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#101018')
  }

  build(): void {
    Stack() {
      WallpaperHost() {
        ToolScroll({
          safeBottom: this.safeBottom,
          title: 'Ads Hsp广告', subtitle: 'HSP 广告瀑布流接入测试与广告位配置'
        }) {
          Column({ space: ToolLayout.gap }) {
            GlassCard() {
              Column({ space: ToolLayout.gap }) {
                this.idField('开屏广告位', 1);
                this.row(1);
                this.idField('原生广告位', 3);
                this.row(3);
                if (this.nativeAds.length > 0) {
                  AdComponent({
                    ads: [this.nativeAds[0]],
                    displayOptions: { mute: true },
                    interactionListener: {
                      onStatusChanged: (_status: string, _ad: advertising.Advertisement, _data: string): void => {}
                    }
                  }).width('100%').height(220);
                }
                this.idField('激励广告位', 7);
                this.row(7);
                this.idField('横幅广告位', 8);
                this.banner();
                Text(this.bannerStatus).fontSize(12);
                this.idField('插屏广告位', 12);
                this.row(12);
                this.idField('贴片广告位', 60);
                this.row(60);
              }.width('100%').padding(ToolLayout.card)
            }
          }.width('100%').padding(ToolLayout.scrollArea(0))
        }
      }

      if (this.splashVisible && this.splashAds.length > 0) {
        this.splashLayer()
      }
    }.width('100%').height('100%');
  }
}
