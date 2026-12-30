import { ScrollHeader } from '../utils/ScrollHeader';
import { GlassCard } from '../components/GlassCard';
import { LightSense } from '../utils/LightSense';
import { ToolLayout } from '../utils/ToolLayout';
import { HMRouter } from "@hadss/hmrouter";
import { PreferencesUtil } from "@pura/harmony-utils";
import { PageNames } from "../constant/PageNames";
import { SpKeys } from "../constant/SpKeys";
import { RecordModel } from "../model/RecordModel";
import { MyAVScreenCapture } from "../utils/MyAVScreenCapture";
import { RecordViewModel } from "../viewmodel/RecordViewModel";
import { RecordClipEditor } from '../widgets/RecordClipEditor';
import { RecordCard } from "../widgets/RecordCard";
import { WallpaperHost } from "../components/WallpaperHost";
import { PageHeader } from "../components/PageHeader";
import { SafeArea } from "../utils/SafeArea";
import { abilityAccessCtrl, common } from "@kit.AbilityKit";
import { Toast } from "../utils/Toast";

const TAG: string = 'ArkTSAVScreenCapture'
const START_RECORD_DELAY: number = 3;

@HMRouter({ pageUrl: PageNames.SCREEN_RECORD })
@ComponentV2
export struct ScreenRecordPage {
  @Local viewModel: RecordViewModel = RecordViewModel.getInstance();
  /** 页面出现时缓存底部安全区，避免 build 中同步查询窗口服务 */
  @Local safeBottom: string = '0px';
  @Local scrollHeader: ScrollHeader = new ScrollHeader();
  private bodyScroller: Scroller = new Scroller();
  @Local remaining: number = 0;
  private timer: number = -1;
  private countdownDone?: (ready: boolean) => void;
  private generation: number = 0;

  aboutToAppear(): void {
    this.safeBottom = SafeArea.bottom();
  }

  aboutToDisappear(): void {
    this.generation++;
    this.finishCountdown(false);
  }

  private micLabel(): string {
    if (this.remaining > 0 || this.viewModel.capturePending || this.viewModel.isInRecording) {
      return this.viewModel.activeMic ? '麦克风已开启' : '本次不录麦克风';
    }
    return this.viewModel.recordMic ? '录制时使用麦克风' : '麦克风已关闭';
  }

  @Local playing: string = '';
  @Local editing: string = '';

  @Builder
  clipSheet() {
    GlassCard({ fillHeight: true }) {
      RecordClipEditor({ uri: this.editing, close: () => this.editing = '' })
    }
  }

  build() {
    WallpaperHost() {
      Column({ space: ToolLayout.gap }) {
        if (!this.scrollHeader.hidden || this.viewModel.recordings.length === 0) {
          Column() {
            PageHeader({ title: '录屏', subtitle: '录制后保存在本地，可截取片段导出到图库' })
          }
          .width('100%')
          .transition(ScrollHeader.transition())
        }
        GlassCard() {
          Row({ space: 12 }) {
            Image(this.viewModel.isInRecording ? $r('app.media.stopRecord') : $r('app.media.startRecord'))
              .width(44).height(44)
            Column({ space: 5 }) {
              Text(this.remaining > 0 ? `${this.remaining} 秒后开始` : (this.viewModel.isInRecording ? '正在录制' : '屏幕录制'))
                .fontSize(18).fontWeight(FontWeight.Bold)
              Text(this.micLabel())
                .fontSize(13).fontColor($r('app.color.reading_secondary'))
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            if (this.remaining > 0) {
              Button('取消倒计时').fontSize(15).onClick(() => this.finishCountdown(false))
            } else {
              Button(this.viewModel.busy ? '处理中…' : (this.viewModel.isInRecording ? '停止录制' : '开始录制'))
                .fontSize(15).enabled(!this.viewModel.busy).onClick(() => this.toggleRecordAction())
            }
          }.width('100%').padding(ToolLayout.card)
        }
        Row() {
          Text('我的录屏').fontSize(18).fontWeight(FontWeight.Bold)
          Blank()
          Text(`${this.viewModel.recordings.length} 条`).fontSize(14).fontColor($r('app.color.reading_secondary'))
        }.width('100%')
        if (this.viewModel.recordings.length === 0) {
          Column({ space: 12 }) {
            Image($r('app.media.empty')).width(64).height(64)
            Text($r('app.string.empty_recording_list')).fontSize(18)
            Text('录制完成后，可在这里制作 GIF 和实况图').fontSize(14).fontColor($r('app.color.reading_secondary'))
          }.justifyContent(FlexAlign.Center).layoutWeight(1)
        } else {
          List({ space: ToolLayout.gap, scroller: this.bodyScroller }) {
            Repeat<RecordModel>(this.viewModel.recordings)
              .each((ri: RepeatItem<RecordModel>) => {
                ListItem() {
                  RecordCard({ record: ri.item, playing: this.playing === ri.item.filePath,
                    toggle: () => this.playing = this.playing === ri.item.filePath ? '' : ri.item.filePath,
                    editClip: () => {
                      this.playing = '';
                      this.editing = ri.item.filePath;
                    } })
                }
              }).key((item: RecordModel) => item.filePath).virtualScroll()
          }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
            .onDidScroll((dy: number, state: ScrollState) => {
              this.scrollHeader.update(this.getUIContext(), dy, state, this.bodyScroller.currentOffset().yOffset);
            })
            .onReachStart(() => this.scrollHeader.reset(this.getUIContext()))
        }
      }.width('100%').height('100%').padding(ToolLayout.fixedArea(this.safeBottom))
      .bindSheet(this.editing !== '', this.clipSheet(), {
        height: SheetSize.LARGE, showClose: false, dragBar: true,
        backgroundColor: LightSense.getLevel() > 0 ? Color.Transparent : $r('sys.color.background_secondary'),
        onDisappear: () => this.editing = ''
      })
    }
  }

  private async toggleRecordAction(): Promise<void> {
    if (this.viewModel.busy) return;
    const generation = this.generation;
    this.viewModel.transitioning = true;
    this.playing = '';
    try {
      if (!this.viewModel.isInRecording) {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        const wantMic = this.viewModel.recordMic;
        const useMic = wantMic && await this.allowMicrophone(context);
        if (generation !== this.generation) return;
        this.viewModel.activeMic = useMic;
        if (wantMic && !useMic) Toast.show('未获得麦克风权限，本次不录麦克风声音');
        const ready = await this.countdown();
        if (!ready || generation !== this.generation) return;
        await MyAVScreenCapture.getInstance().startRecording(context.filesDir, useMic);
      } else {
        await this.viewModel.stopRecordingTask();
      }
    } catch (err) {
      Toast.show('录制操作失败，请重试');
      console.error(TAG, JSON.stringify(err));
    } finally {
      if (!this.viewModel.isInRecording && !this.viewModel.capturePending) this.viewModel.activeMic = false;
      this.viewModel.transitioning = false;
    }
  }

  private async allowMicrophone(context: common.UIAbilityContext): Promise<boolean> {
    if (!PreferencesUtil.getBooleanSync(SpKeys.PRIVACY_AGREE)) return false;
    try {
      const manager = abilityAccessCtrl.createAtManager();
      const token = context.getApplicationContext().applicationInfo.accessTokenId;
      if (manager.checkAccessTokenSync(token, 'ohos.permission.MICROPHONE') ===
        abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) return true;
      const result = await manager.requestPermissionsFromUser(context, ['ohos.permission.MICROPHONE']);
      return result.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (_) {
      return false;
    }
  }

  private countdown(): Promise<boolean> {
    return new Promise<boolean>((resolve) => {
      this.countdownDone = resolve;
      this.remaining = START_RECORD_DELAY;
      this.timer = setInterval(() => {
        if (this.remaining <= 1) this.finishCountdown(true);
        else this.remaining--;
      }, 1000);
    });
  }

  private finishCountdown(ready: boolean): void {
    if (this.timer !== -1) clearInterval(this.timer);
    this.timer = -1;
    this.remaining = 0;
    const done = this.countdownDone;
    this.countdownDone = undefined;
    if (done) done(ready);
  }
}
