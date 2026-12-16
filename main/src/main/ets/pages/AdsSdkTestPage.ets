import { HMRouter } from '@hadss/hmrouter';
import { AdsTestTool, TestChannelFacade } from '@hw-ads/ads-sdk-test';
import { common } from '@kit.AbilityKit';
import { GlassCard } from '../components/GlassCard';
import { ToolScroll } from '../components/ToolScroll';
import { WallpaperHost } from '../components/WallpaperHost';
import { PageNames } from '../constant/PageNames';
import { SafeArea } from '../utils/SafeArea';
import { ToolLayout } from '../utils/ToolLayout';

// 跨页面保留本次运行的设置和请求状态，冷启动时不自动开启采集。
@ObservedV2
class AdsTestSession {
  @Trace hsp: boolean = false;
  @Trace service: boolean = false;
  @Trace mixed: boolean = false;

  get enabled(): boolean {
    return this.hsp || this.service;
  }

  get label(): string {
    if (!this.enabled) { return '已停用'; }
    return this.mixed && this.hsp !== this.service ? '部分启用' : '已启用';
  }

  @Trace busy: boolean = false;
  @Trace error: string = '';
}

const session = new AdsTestSession();

@HMRouter({ pageUrl: PageNames.ADS_SDK_TEST_PAGE })
@Entry
@ComponentV2
export struct AdsSdkTestPage {
  private readonly mode: AdsTestSession = session;
  private readonly safeBottom: string = SafeArea.bottom();

  private async changeMode(): Promise<void> {
    if (this.mode.busy) { return; }
    const enabled = !this.mode.enabled;
    this.mode.busy = true;
    this.mode.error = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const status = await TestChannelFacade.setTestModeBoth(context, enabled);
      this.mode.mixed = status.mode === 'MIXED';
      // aOk/bOk 表示本次操作成功，停用失败的通道保留原状态，允许重试。
      if (status.aOk) { this.mode.hsp = enabled; }
      if (status.bOk) { this.mode.service = enabled; }
      if (this.mode.enabled !== enabled) {
        this.mode.error = enabled ? '测试模式启用失败，请重试。' : '部分通道停用失败，请重试。';
      }
    } catch (err) {
      this.mode.error = `切换测试模式失败：${(err as Error).message}`;
    } finally {
      this.mode.busy = false;
    }
  }

  private openResults(): void {
    this.mode.error = '';
    try {
      AdsTestTool.start(this.getUIContext().getHostContext()!);
    } catch (err) {
      this.mode.error = `打开测试页面失败：${(err as Error).message}`;
    }
  }

  build(): void {
    Stack() {
      this.content()
    }.width('100%').height('100%')
  }

  @Builder
  content() {
    WallpaperHost() {
      ToolScroll({ safeBottom: this.safeBottom, title: '广告 SDK 自测', subtitle: '鲸鸿动能广告集成检测' }) {
        Column({ space: ToolLayout.gap }) {
          GlassCard() {
            Column({ space: ToolLayout.gap }) {
              Row() {
                Text('测试模式').fontSize(18).fontWeight(FontWeight.Medium)
                Blank()
                Text(this.mode.busy ? '切换中…' : this.mode.label).fontSize(14)
              }.width('100%')
              if (this.mode.enabled) {
                Text(`AdsService：${this.mode.service ? '已启用' : '未启用'}    HSP：${this.mode.hsp ? '已启用' : '未启用'}`)
                  .width('100%').fontSize(14)
              }
              Text(this.mode.enabled ?
                `请从工具箱的${this.mode.service ? '「AdsKit广告测试」' : ''}${this.mode.hsp ? '「Ads Hsp广告」' : ''}加载广告，再返回查看监测结果。` :
                '启用后可监测广告请求、填充、曝光和点击。测试结束后请停用测试模式。')
                .fontSize(14).lineHeight(22).width('100%')
              Button(this.mode.enabled ? '停用测试模式' : '启用测试模式')
                .width('100%').enabled(!this.mode.busy)
                .onClick(() => { this.changeMode(); })
              Button('拉起测试页面')
                .width('100%').enabled(!this.mode.busy)
                .onClick(() => { this.openResults(); })
              if (this.mode.error) {
                Text(this.mode.error).fontSize(14).fontColor($r('sys.color.ohos_id_color_warning'))
              }
            }.width('100%').padding(ToolLayout.card)
          }
        }.width('100%').padding(ToolLayout.scrollArea(0))
      }
    }
  }
}
