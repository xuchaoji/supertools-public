import { media } from '@kit.MediaKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { GIF_COLORS, GIF_RATES, GIF_SIZES, MAX_CLIP_MS, RecordExport } from '../utils/RecordExport';
import { Toast } from '../utils/Toast';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';

function timestamp(ms: number): string {
  return `${Math.floor(ms / 60000)}:${((ms % 60000) / 1000).toFixed(1).padStart(4, '0')}`;
}

// 直接读取响应式选中值，避免 ForEach 复用按钮时保留旧的 Builder 参数。
@ComponentV2
struct GifOptionRow {
  @Require @Param label: string;
  @Require @Param choices: number[];
  @Require @Param selected: number;
  @Event onSelect: (value: number) => void = () => {};

  build() {
    Row({ space: 8 }) {
      Text(this.label).width(44).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
      Row({ space: 2 }) {
        ForEach(this.choices, (option: number) => {
          Button(option === 0 ? '原图' : `${option}`, { type: ButtonType.Normal })
            .layoutWeight(1).height(36).padding(0).borderRadius(10)
            .fontSize(14).labelStyle({ minFontSize: 10, maxFontSize: 14, maxLines: 1 })
            .fontWeight(this.selected === option ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(this.selected === option ? Color.White : $r('sys.color.font_secondary'))
            .backgroundColor(this.selected === option ? $r('sys.color.comp_background_emphasize') : Color.Transparent)
            .accessibilityText(`${this.label} ${option === 0 ? '原图' : option}`)
            .accessibilitySelected(this.selected === option)
            .animation({ duration: 150, curve: Curve.EaseOut })
            .onClick(() => this.onSelect(option))
        }, (option: number) => option.toString())
      }.layoutWeight(1).padding(4).borderRadius(14)
      .backgroundColor(ImmersiveStyles.inputBg())
    }.width('100%')
  }
}

@ComponentV2
export struct RecordClipEditor {
  @Param @Require uri: string;
  @Event close: () => void = () => {};
  @Local duration: number = 0;
  @Local start: number = 0;
  @Local end: number = 0;
  @Local moving: boolean = false;
  @Local gifSize: number = 1080;
  @Local fps: number = 20;
  @Local colors: number = 256;
  @Local busy: string = '';
  @Local result: RecordExport | undefined = undefined;
  private player: VideoController = new VideoController();
  private disposed: boolean = false;

  aboutToAppear(): void {
    this.loadDuration().catch(() => {
      if (!this.disposed) Toast.show('读取录屏失败，请检查文件');
    });
  }

  aboutToDisappear(): void {
    this.disposed = true;
    if (!this.busy) this.result?.dispose();
  }

  private async loadDuration(): Promise<void> {
    const file = await fs.open(this.uri.replace('file://', ''), fs.OpenMode.READ_ONLY);
    try {
      const reader = await media.createAVMetadataExtractor();
      try {
        reader.fdSrc = { fd: file.fd };
        const ms = Number((await reader.fetchMetadata()).duration);
        if (!(ms > 0)) throw new Error('Missing duration');
        if (this.disposed) return;
        this.duration = ms;
        this.end = Math.min(ms, 3000);
      } finally {
        await reader.release();
      }
    } finally {
      fs.closeSync(file);
    }
  }

  private async render(): Promise<void> {
    const context = this.getUIContext().getHostContext();
    if (!context || this.busy || !this.duration) return;
    this.player.pause();
    this.busy = '正在生成…';
    const clip = new RecordExport(context.cacheDir, this.moving);
    try {
      await clip.render(this.uri, this.start, this.end, { size: this.gifSize, fps: this.fps, colors: this.colors });
      if (this.disposed) clip.dispose();
      else this.result = clip;
    } catch (err) {
      clip.dispose();
      console.error('RecordClipEditor render', JSON.stringify(err));
      if (!this.disposed) Toast.show('生成失败，请缩短片段后重试');
    } finally {
      this.busy = '';
    }
  }

  private async save(): Promise<void> {
    const context = this.getUIContext().getHostContext();
    const clip = this.result;
    if (!context || !clip || this.busy) return;
    this.busy = '正在保存…';
    try {
      await clip.save(context);
      Toast.show(`${clip.moving ? '实况图' : 'GIF'} 已保存到图库`);
      if (!this.disposed) this.close();
    } catch (err) {
      console.error('RecordClipEditor save', JSON.stringify(err));
      if (!this.disposed) Toast.show('保存失败，请重试');
    } finally {
      this.busy = '';
      if (this.disposed) clip.dispose();
    }
  }

  @Builder
  rangeRow(isStart: boolean) {
    Row() {
      Text(isStart ? '起点' : '终点').fontSize(14)
      Slider({ min: isStart ? 0 : this.start + Math.min(200, this.duration),
        max: isStart ? Math.max(0, this.duration - 200) : Math.min(this.duration, this.start + MAX_CLIP_MS),
        value: isStart ? this.start : this.end, step: 100 })
        .layoutWeight(1)
        .onChange((value: number) => {
          if (isStart) {
            const length = Math.max(200, this.end - this.start);
            this.start = Math.min(value, this.duration - 200);
            this.end = Math.min(this.duration, this.start + length);
          } else {
            this.end = Math.min(this.duration, this.start + MAX_CLIP_MS, value);
          }
          this.player.pause();
          this.player.setCurrentTime((isStart ? this.start : this.end) / 1000, SeekMode.Accurate);
        })
      Text(timestamp(isStart ? this.start : this.end)).fontSize(14).fontWeight(FontWeight.Medium)
    }.height(44)
  }

  @Builder
  formatButton(moving: boolean) {
    Button(moving ? '实况图' : 'GIF 动图')
      .layoutWeight(1).height(36).fontSize(15)
      .buttonStyle(this.moving === moving ? ButtonStyleMode.EMPHASIZED : ButtonStyleMode.NORMAL)
      .backgroundColor(this.moving === moving ? $r('sys.color.comp_background_emphasize') : ImmersiveStyles.inputBg())
      .onClick(() => this.moving = moving)
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row() {
          Text(this.result ? '预览导出效果' : '截取片段').fontSize(20).fontWeight(FontWeight.Bold)
          Blank()
          Button('关闭').buttonStyle(ButtonStyleMode.TEXTUAL).onClick(() => this.close())
        }.width('100%')
        if (this.result) {
          if (this.moving) {
            Video({ src: 'file://' + this.result.videoPath }).autoPlay(true).loop(true)
              .height(260).width('100%').objectFit(ImageFit.Contain)
          } else {
            Image('file://' + this.result.imagePath).height(260).width('100%').objectFit(ImageFit.Contain)
            Text(`${this.gifSize ? '长边 ≤ ' + this.gifSize + ' px' : '原分辨率'} · ${this.fps} FPS · ${this.colors} 色`)
              .fontSize(14)
            Text(this.result.fileSize >= 1048576 ? `${(this.result.fileSize / 1048576).toFixed(2)} MB` :
              `${(this.result.fileSize / 1024).toFixed(1)} KB`).fontSize(16).fontWeight(FontWeight.Medium)
          }
        } else {
          Video({ src: this.uri, controller: this.player }).controls(true)
            .height(230).width('100%').objectFit(ImageFit.Contain)
          Column({ space: 8 }) {
            Row({ space: 10 }) {
              this.formatButton(false)
              this.formatButton(true)
            }
            if (this.duration > 200) {
              this.rangeRow(true)
              if (this.duration - this.start > 200) {
                this.rangeRow(false)
              } else {
                Text(`终点  ${timestamp(this.end)}`).fontSize(14).height(44)
              }
            }
            if (!this.moving) {
              Row() {
                Text('GIF 参数').fontSize(15).fontWeight(FontWeight.Bold)
                Blank()
                Text(`${this.gifSize ? this.gifSize + ' px' : '原图'} · ${this.fps} FPS · ${this.colors} 色`)
                  .fontSize(13).fontColor($r('sys.color.font_secondary'))
              }.width('100%').margin({ top: 4, bottom: 2 })
              GifOptionRow({ label: '长边', choices: GIF_SIZES, selected: this.gifSize,
                onSelect: (v: number) => { this.gifSize = v } })
              GifOptionRow({ label: '帧率', choices: GIF_RATES, selected: this.fps,
                onSelect: (v: number) => { this.fps = v } })
              GifOptionRow({ label: '色数', choices: GIF_COLORS, selected: this.colors,
                onSelect: (v: number) => { this.colors = v } })
              if (this.gifSize === 0 || this.gifSize > 1080 || this.fps > 20) {
                Text('高分辨率或高帧率会增加生成时间和文件大小').fontSize(12)
                  .fontColor($r('sys.color.font_secondary'))
              }
            }
          }.enabled(!this.busy)
        }
        Text(`已选 ${((this.end - this.start) / 1000).toFixed(1)} 秒 · ${this.moving ? '首帧封面，保留原声' : '循环播放，无声音'}`)
          .fontColor($r('sys.color.font_secondary')).fontSize(14)
        if (this.busy) {
          Text(this.busy).height(44)
        } else if (this.result) {
          Row({ space: 16 }) {
            Button('重新截取').buttonStyle(ButtonStyleMode.NORMAL).backgroundColor(ImmersiveStyles.inputBg()).onClick(() => {
              this.result?.dispose();
              this.result = undefined;
            })
            SaveButton({ icon: SaveIconStyle.FULL_FILLED, text: SaveDescription.SAVE_TO_GALLERY,
              buttonType: ButtonType.Capsule })
              .height(44).onClick((event, result) => {
                if (result === SaveButtonOnClickResult.SUCCESS) this.save();
                else Toast.show('未获得图库保存权限');
              })
          }
        } else {
          Button(this.moving ? '生成实况图' : '生成 GIF').width('100%').height(44)
            .enabled(this.end > this.start).onClick(() => this.render())
          Text('移动起点定位片段，调整终点改变时长，最长 9 秒')
            .fontSize(12).fontColor($r('sys.color.font_secondary'))
        }
      }.width('100%').padding({ left: 20, right: 20, bottom: 36 })
    }
  }
}
