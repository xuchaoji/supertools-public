import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { display } from '@kit.ArkUI';
import { RecordViewModel } from '../viewmodel/RecordViewModel';
import { BackgroundServiceManager } from './BackgroundServiceManager';
import { Toast } from './Toast';

const TAG: string = 'MyAVScreenCapture';

@ObservedV2
export class MyAVScreenCapture {
  private static instance: MyAVScreenCapture;
  private screenCapture?: media.AVScreenCaptureRecorder;
  private path: string = '';
  private fileName: string = '';
  private file: fs.File | null = null;
  private session?: audio.AudioSessionManager;
  private cleanup?: Promise<void>;

  private constructor() {}

  public static getInstance(): MyAVScreenCapture {
    if (!MyAVScreenCapture.instance) {
      MyAVScreenCapture.instance = new MyAVScreenCapture();
    }
    return MyAVScreenCapture.instance;
  }

  public async startRecording(filesDir: string, useMic: boolean): Promise<void> {
    const vm = RecordViewModel.getInstance();
    if (vm.capturePending || this.screenCapture || this.cleanup) throw new Error('录屏任务未结束');
    vm.capturePending = true;
    vm.activeMic = useMic;
    try {
      const session = audio.getAudioManager().getSessionManager();
      await session.activateAudioSession({ concurrencyMode: audio.AudioConcurrencyMode.CONCURRENCY_DUCK_OTHERS });
      this.session = session;
      await BackgroundServiceManager.startRecordingTask();
      this.fileName = Date.now() + '.mp4';
      this.path = filesDir + '/' + this.fileName;
      this.file = fs.openSync(this.path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
      const recorder = await media.createAVScreenCaptureRecorder();
      this.screenCapture = recorder;
      recorder.on('stateChange', (code: media.AVScreenCaptureStateCode) => {
        if (this.screenCapture !== recorder) return;
        switch (code) {
          case media.AVScreenCaptureStateCode.SCREENCAPTURE_STATE_STARTED:
            vm.isInRecording = true;
            vm.capturePending = false;
            break;
          case media.AVScreenCaptureStateCode.SCREENCAPTURE_STATE_STOPPED_BY_USER:
          case media.AVScreenCaptureStateCode.SCREENCAPTURE_STATE_STOPPED_BY_USER_SWITCHES:
          case media.AVScreenCaptureStateCode.SCREENCAPTURE_STATE_INTERRUPTED_BY_OTHER:
          case media.AVScreenCaptureStateCode.SCREENCAPTURE_STATE_STOPPED_BY_CALL:
            this.finish(vm.isInRecording);
            break;
          case media.AVScreenCaptureStateCode.SCREENCAPTURE_STATE_CANCELED:
            this.finish(false);
            break;
          case media.AVScreenCaptureStateCode.SCREENCAPTURE_STATE_MIC_UNAVAILABLE:
          case media.AVScreenCaptureStateCode.SCREENCAPTURE_STATE_MIC_MUTED_BY_USER:
            vm.activeMic = false;
            break;
          case media.AVScreenCaptureStateCode.SCREENCAPTURE_STATE_MIC_UNMUTED_BY_USER:
            vm.activeMic = true;
            break;
        }
      });
      recorder.on('error', () => {
        if (this.screenCapture !== recorder) return;
        this.finish(false);
        Toast.show('录屏异常，已结束录制');
      });
      const displayInfo = display.getDefaultDisplaySync();
      const config: media.AVScreenCaptureRecordConfig = {
        frameWidth: displayInfo.width,
        frameHeight: displayInfo.height,
        fd: this.file.fd,
        videoBitrate: 30000000,
        audioSampleRate: 48000,
        audioChannelCount: 2,
        audioBitrate: 96000,
        displayId: 0,
        preset: vm.preset
      };
      await recorder.setMicEnabled(useMic);
      if (this.screenCapture !== recorder) return;
      await recorder.init(config);
      if (this.screenCapture === recorder) await recorder.startRecording();
    } catch (err) {
      if (vm.capturePending || this.screenCapture || this.cleanup) await this.finish(false);
      throw new Error((err as Error).message);
    }
  }

  public async stopRecording(): Promise<void> {
    const recorder = this.screenCapture;
    if (!recorder) return;
    await recorder.stopRecording();
    if (this.screenCapture === recorder) await this.finish(true);
    else if (this.cleanup) await this.cleanup;
  }

  // 系统胶囊、授权取消、失败及手动停止共用一次释放；先摘掉回调归属，防止旧事件影响下一轮。
  private finish(save: boolean): Promise<void> {
    if (this.cleanup) return this.cleanup;
    const vm = RecordViewModel.getInstance();
    const recorder = this.screenCapture;
    this.screenCapture = undefined;
    vm.capturePending = true;
    vm.isInRecording = false;
    vm.activeMic = false;
    this.cleanup = this.releaseResources(recorder, save).finally(() => {
      this.cleanup = undefined;
      vm.capturePending = false;
    });
    return this.cleanup;
  }

  private async releaseResources(recorder: media.AVScreenCaptureRecorder | undefined, save: boolean): Promise<void> {
    try {
      if (recorder) await recorder.release();
    } catch (_) {
      console.error(TAG, '录屏实例释放失败');
    }
    if (this.file) {
      try {
        fs.closeSync(this.file.fd);
      } catch (_) {
        console.error(TAG, '录屏文件关闭失败');
      }
      this.file = null;
      try {
        if (save) RecordViewModel.getInstance().addRecordTask(this.fileName, 'file://' + this.path);
        else if (fs.statSync(this.path).size === 0) fs.unlinkSync(this.path);
      } catch (_) {
        console.error(TAG, '录屏文件整理失败');
        if (save) Toast.show('录屏记录保存失败');
      }
    }
    try {
      if (this.session) await this.session.deactivateAudioSession();
    } catch (_) {
      console.error(TAG, '录屏音频会话释放失败');
    }
    this.session = undefined;
    await BackgroundServiceManager.stopRecordingTask();
  }
}
