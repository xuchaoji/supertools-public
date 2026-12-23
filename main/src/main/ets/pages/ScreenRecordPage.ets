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
import { abilityAccessCtrl, Permissions } from "@kit.AbilityKit";
import { BusinessError } from "@kit.BasicServicesKit";
import { audio } from "@kit.AudioKit";
import { BackgroundServiceManager } from "../utils/BackgroundServiceManager";
import { Toast } from "../utils/Toast";

const TAG: string = 'ArkTSAVScreenCapture'
const START_RECORD_DELAY: number = 3;
const permissions: Array<Permissions> = ['ohos.permission.MICROPHONE', 'ohos.permission.KEEP_BACKGROUND_RUNNING'];

@HMRouter({ pageUrl: PageNames.SCREEN_RECORD })
@ComponentV2
export struct ScreenRecordPage {
  @Local viewModel: RecordViewModel = RecordViewModel.getInstance();
  /** 页面出现时缓存底部安全区，避免 build 中同步查询窗口服务 */
  @Local safeBottom: string = '0px';
  @Local scrollHeader: ScrollHeader = new ScrollHeader();
  private bodyScroller: Scroller = new Scroller();
  private filesDir = this.getUIContext().getHostContext()?.filesDir;

  audioManager = audio.getAudioManager();
  audioSessionManager: audio.AudioSessionManager = this.audioManager.getSessionManager();
  strategy: audio.AudioSessionStrategy = { concurrencyMode: audio.AudioConcurrencyMode.CONCURRENCY_DUCK_OTHERS };

  aboutToAppear(): void {
    this.safeBottom = SafeArea.bottom();
    if (PreferencesUtil.getBooleanSync(SpKeys.PRIVACY_AGREE)) {
      this.requestPermissions();
    }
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
              Text(this.viewModel.isInRecording ? '正在录制' : '屏幕录制').fontSize(18).fontWeight(FontWeight.Bold)
              Text(this.viewModel.recordMic ? '麦克风已开启' : '麦克风已关闭')
                .fontSize(13).fontColor($r('sys.color.font_secondary'))
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Button(this.viewModel.transitioning ? '处理中…' : (this.viewModel.isInRecording ? '停止录制' : '开始录制'))
              .fontSize(15).enabled(!this.viewModel.transitioning).onClick(() => this.toggleRecordAction())
          }.width('100%').padding(ToolLayout.card)
        }
        Row() {
          Text('我的录屏').fontSize(18).fontWeight(FontWeight.Bold)
          Blank()
          Text(`${this.viewModel.recordings.length} 条`).fontSize(14).fontColor($r('sys.color.font_secondary'))
        }.width('100%')
        if (this.viewModel.recordings.length === 0) {
          Column({ space: 12 }) {
            Image($r('app.media.empty')).width(64).height(64)
            Text($r('app.string.empty_recording_list')).fontSize(18)
            Text('录制完成后，可在这里制作 GIF 和实况图').fontSize(14).fontColor($r('sys.color.font_secondary'))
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
        backgroundBlurStyle: BlurStyle.NONE, onDisappear: () => this.editing = ''
      })
    }
  }

  private async toggleRecordAction(): Promise<void> {
    if (this.viewModel.transitioning) return;
    this.viewModel.transitioning = true;
    this.playing = '';
    try {
      if (!this.viewModel.isInRecording) {
        Toast.show(`${START_RECORD_DELAY} 秒后开始录制`);
        await this.audioSessionManager.activateAudioSession(this.strategy);
        BackgroundServiceManager.startRecordingTask();
        await new Promise<void>(resolve => setTimeout(resolve, START_RECORD_DELAY * 1000));
        await MyAVScreenCapture.getInstance().startRecording(this.filesDir as string);
      } else {
        await this.viewModel.stopRecordingTask();
        await this.audioSessionManager.deactivateAudioSession();
      }
    } catch (err) {
      if (!this.viewModel.isInRecording) BackgroundServiceManager.stopRecordingTask();
      Toast.show('录制操作失败，请重试');
      console.error(TAG, JSON.stringify(err));
    } finally {
      this.viewModel.transitioning = false;
    }
  }

  private requestPermissions() {
    let atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
    atManager.requestPermissionsFromUser(this.getUIContext().getHostContext(), permissions).catch((err: BusinessError) => {
      console.error(TAG, 'Permission error', JSON.stringify(err));
    });
  }
}
