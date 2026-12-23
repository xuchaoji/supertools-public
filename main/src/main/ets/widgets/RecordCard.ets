import { DateUtil, DialogAction, DialogUtil } from '@pura/harmony-utils';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { photoAccessHelper as photos } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { RecordModel } from '../model/RecordModel';
import { RecordViewModel } from '../viewmodel/RecordViewModel';
import { Toast } from '../utils/Toast';
import { GlassCard } from '../components/GlassCard';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';

@ComponentV2
export struct RecordCard {
  @Param @Require record: RecordModel;
  @Param playing: boolean = false;
  @Event toggle: () => void = () => {};
  @Event editClip: () => void = () => {};
  @Local cover: image.PixelMap | undefined = undefined;
  @Local saving: boolean = false;
  private generation: number = 0;

  aboutToAppear(): void {
    this.refresh();
  }

  aboutToDisappear(): void {
    this.generation++;
    this.cover?.release();
    this.cover = undefined;
  }

  @Monitor('record.filePath')
  refresh(): void {
    this.cover?.release();
    this.cover = undefined;
    this.loadCover(++this.generation).catch(() => console.warn('RecordCard: thumbnail unavailable'));
  }

  private async loadCover(generation: number): Promise<void> {
    const file = await fs.open(this.record.filePath.replace('file://', ''), fs.OpenMode.READ_ONLY);
    try {
      const generator = await media.createAVImageGenerator();
      try {
        generator.fdSrc = { fd: file.fd };
        const frame = await generator.fetchFrameByTime(0, media.AVImageQueryOptions.AV_IMAGE_QUERY_CLOSEST_SYNC,
          { width: 180, height: 180 });
        if (generation === this.generation) this.cover = frame;
        else frame.release();
      } finally {
        await generator.release();
      }
    } finally {
      fs.closeSync(file);
    }
  }

  private async saveOriginal(): Promise<void> {
    const context = this.getUIContext().getHostContext();
    if (!context || this.saving) return;
    this.saving = true;
    try {
      const path = this.record.filePath.replace('file://', '');
      const request = photos.MediaAssetChangeRequest.createAssetRequest(context, photos.PhotoType.VIDEO, 'mp4');
      request.addResource(photos.ResourceType.VIDEO_RESOURCE, fileUri.getUriFromPath(path));
      await photos.getPhotoAccessHelper(context).applyChanges(request);
      Toast.show('原视频已保存到图库');
    } catch (err) {
      Toast.show('原视频保存失败');
    } finally {
      this.saving = false;
    }
  }

  private confirmDelete(): void {
    const uri = this.record.filePath;
    DialogUtil.showPrimaryDialog({
      message: '删除这条本地录屏？已保存到图库的文件会保留。',
      primaryButton: '取消', secondaryButton: '删除',
      onAction: (action) => {
        if (action === DialogAction.TWO) {
          RecordViewModel.getInstance().removeRecord(uri)
            .then(() => Toast.show('已删除')).catch(() => Toast.show('删除失败'));
        }
      }
    });
  }

  build() {
    GlassCard() {
      this.recordContent()
    }
  }

  @Builder
  recordContent() {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        Stack() {
          Image(this.cover ?? $r('app.media.image')).width(60).height(60).objectFit(ImageFit.Cover)
          Text(this.playing ? '收起' : '播放').fontSize(12).fontColor(Color.White)
            .backgroundColor('#99000000').borderRadius(12).padding({ left: 8, right: 8, top: 3, bottom: 3 })
        }.borderRadius(12).clip(true)
        Column({ space: 6 }) {
          Text(DateUtil.getFormatDateStr(new Date(Number(this.record.fineName.replace('.mp4', '')))))
            .fontSize(16).fontWeight(FontWeight.Medium)
          Text('MP4  ·  本地录屏').fontSize(13).fontColor($r('sys.color.font_secondary'))
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button('删除').buttonStyle(ButtonStyleMode.TEXTUAL).fontColor($r('sys.color.font_secondary'))
          .fontSize(14).enabled(!this.saving).onClick(() => this.confirmDelete())
      }.width('100%').onClick(() => this.toggle())
      if (this.playing) {
        Video({ src: this.record.filePath }).width('100%').height(240).controls(true).autoPlay(true)
          .objectFit(ImageFit.Contain).onError(() => Toast.show('录屏播放失败'))
      }
      Row({ space: 10 }) {
        SaveButton({ icon: SaveIconStyle.FULL_FILLED, text: SaveDescription.SAVE_TO_GALLERY,
          buttonType: ButtonType.Capsule })
          .height(38).fontSize(14).onClick((event, result) => {
            if (result === SaveButtonOnClickResult.SUCCESS) this.saveOriginal();
            else Toast.show('未获得图库保存权限');
          })
        Button('截取 GIF / 实况图').height(38).fontSize(14).layoutWeight(1)
          .buttonStyle(ButtonStyleMode.NORMAL).backgroundColor(ImmersiveStyles.inputBg())
          .onClick(() => this.editClip())
      }.width('100%')
    }.padding(14).width('100%')
  }
}
