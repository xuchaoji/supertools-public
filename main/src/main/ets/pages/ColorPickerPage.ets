import { HMRouter } from '@hadss/hmrouter';
import { image } from '@kit.ImageKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { PageNames } from '../constant/PageNames';
import { WallpaperHost } from '../components/WallpaperHost';
import { ToolScroll } from '../components/ToolScroll';
import { GlassCard } from '../components/GlassCard';
import { SafeArea } from '../utils/SafeArea';
import { Toast } from '../utils/Toast';
import { hexColor, hexHsv, hsvHex, normalizeHex } from '../utils/ColorMath';

@HMRouter({ pageUrl: PageNames.COLOR_PICKER })
@ComponentV2
export struct ColorPickerPage {
  @Local bottom: string = '0px';
  @Local photo: boolean = true;
  @Local text: string = '#4080FF';
  @Local result: string = '#4080FF';
  @Local hue: number = 220;
  @Local sat: number = 1;
  @Local value: number = 1;
  @Local bitmap: image.PixelMap | undefined = undefined;
  @Local busy: boolean = false;
  @Local x: number = -1;
  @Local y: number = 0;
  @Local panelWidth: number = 0;
  @Local panelHeight: number = 0;
  @Local zoom: number = 1;
  @Local picking: boolean = false;
  @Local shiftX: number = 0;
  @Local shiftY: number = 0;
  private span: number = 0;
  private focusX: number = 0;
  private focusY: number = 0;
  private alive: boolean = false;
  private pixels: Uint8Array = new Uint8Array(0);
  private cols: number = 0;
  private rows: number = 0;
  private stride: number = 0;

  aboutToAppear(): void {
    this.alive = true;
    this.bottom = SafeArea.bottom();
    this.applyHex(this.text);
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.bitmap?.release();
    this.bitmap = undefined;
    this.pixels = new Uint8Array(0);
  }

  private applyHex(input: string): void {
    this.text = input;
    const hex = normalizeHex(input);
    if (!hex) return;
    this.result = hex;
    const hsv = hexHsv(hex, this.hue);
    this.hue = hsv[0];
    this.sat = hsv[1];
    this.value = hsv[2];
    this.x = -1;
  }

  private setPalette(): void {
    this.result = hsvHex(this.hue, this.sat, this.value);
    this.text = this.result;
    this.x = -1;
  }

  private async pick(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    let file: fs.File | undefined = undefined;
    let source: image.ImageSource | undefined = undefined;
    let next: image.PixelMap | undefined = undefined;
    try {
      const selection = await new photoAccessHelper.PhotoViewPicker().select({
        MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: 1
      });
      if (!this.alive || !selection.photoUris.length) return;
      file = await fs.open(selection.photoUris[0], fs.OpenMode.READ_ONLY);
      source = image.createImageSource(file.fd);
      const size = (await source.getImageInfo()).size;
      const scale = Math.min(1, 4096 / Math.max(size.width, size.height), Math.sqrt(8000000 / (size.width * size.height)));
      next = await source.createPixelMap({
        desiredSize: { width: Math.max(1, Math.round(size.width * scale)), height: Math.max(1, Math.round(size.height * scale)) },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888
      });
      const info = await next.getImageInfo();
      if (info.pixelFormat !== image.PixelMapFormat.RGBA_8888) throw new Error('Unsupported format');
      const buffer = new ArrayBuffer(next.getPixelBytesNumber());
      await next.readPixelsToBuffer(buffer);
      if (!this.alive) return;
      this.cols = info.size.width;
      this.rows = info.size.height;
      this.stride = next.getBytesNumberPerRow();
      this.pixels = new Uint8Array(buffer);
      const old = this.bitmap;
      this.bitmap = next;
      next = undefined;
      old?.release();
      this.resetView();
      this.picking = false;
      this.x = -1;
      if (scale < 1) Toast.show('大图已缩放，按预览图取色');
    } catch (_) {
      if (this.alive) Toast.show('未能读取图片，请重新选择');
    } finally {
      next?.release();
      source?.release();
      if (file) {
        try { fs.closeSync(file); } catch (_) {}
      }
      this.busy = false;
    }
  }

  private sample(u: number, v: number): void {
    const col = Math.min(this.cols - 1, Math.floor(u * this.cols));
    const row = Math.min(this.rows - 1, Math.floor(v * this.rows));
    const i = row * this.stride + col * 4;
    // RGBA 预乘像素合成到与图片预览相同的白底。
    const white = 255 - this.pixels[i + 3];
    this.applyHex(hexColor(Math.min(255, this.pixels[i] + white), Math.min(255, this.pixels[i + 1] + white),
      Math.min(255, this.pixels[i + 2] + white)));
    this.x = u;
    this.y = v;
  }

  private resetView(): void {
    this.zoom = 1;
    this.shiftX = this.shiftY = 0;
    this.span = 0;
  }

  private fit(): number {
    return Math.min(this.panelWidth / this.cols, this.panelHeight / this.rows);
  }

  private moveView(level: number, cx: number, cy: number): void {
    const next = Math.max(1, Math.min(32, level));
    const ratio = next / this.zoom;
    // 允许边缘像素移到面板中心，且图片不会被拖出视野。
    const dx = this.cols * this.fit() * next / 2;
    const dy = this.rows * this.fit() * next / 2;
    this.shiftX = Math.max(-dx, Math.min(dx, cx + (this.shiftX - this.focusX) * ratio));
    this.shiftY = Math.max(-dy, Math.min(dy, cy + (this.shiftY - this.focusY) * ratio));
    this.zoom = next;
  }

  private stepZoom(factor: number): void {
    this.focusX = 0;
    this.focusY = 0;
    this.moveView(this.zoom * factor, 0, 0);
  }

  private touch(event: TouchEvent): void {
    if (!this.panelWidth || !this.panelHeight || (this.photo && !this.bitmap)) return;
    const points = event.touches;
    if (event.type === TouchType.Cancel || event.type === TouchType.Up || !points.length) {
      this.span = 0;
      if (points.length === 1) {
        this.focusX = points[0].x - this.panelWidth / 2;
        this.focusY = points[0].y - this.panelHeight / 2;
      }
      return;
    }
    if (this.photo && !this.picking) {
      const a = points[0];
      const b = points.length > 1 ? points[1] : a;
      const distance = points.length > 1 ? Math.max(1, Math.hypot(a.x - b.x, a.y - b.y)) : 0;
      const cx = (a.x + b.x - this.panelWidth) / 2;
      const cy = (a.y + b.y - this.panelHeight) / 2;
      if (event.type === TouchType.Move && (this.span > 0) === (distance > 0)) {
        this.moveView(distance > 0 ? this.zoom * distance / this.span : this.zoom, cx, cy);
      }
      this.span = distance;
      this.focusX = cx;
      this.focusY = cy;
      return;
    }
    if (points.length !== 1) return;
    const point = points[0];
    const u = this.photo ? 0.5 + (point.x - this.panelWidth / 2 - this.shiftX) / (this.cols * this.fit() * this.zoom) : point.x / this.panelWidth;
    const v = this.photo ? 0.5 + (point.y - this.panelHeight / 2 - this.shiftY) / (this.rows * this.fit() * this.zoom) : point.y / this.panelHeight;
    if (u < 0 || u > 1 || v < 0 || v > 1) return;
    if (this.photo) {
      this.sample(u, v);
    } else {
      this.sat = u;
      this.value = 1 - v;
      this.setPalette();
    }
  }

  private async copy(): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.result));
      Toast.show('已复制颜色值');
    } catch (_) {
      Toast.show('复制失败');
    }
  }

  @Builder
  panel() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.photo) {
        if (this.bitmap) {
          Image(this.bitmap).width('100%').height('100%').objectFit(ImageFit.Contain).backgroundColor(Color.White)
            .interpolation(ImageInterpolation.None).scale({ x: this.zoom, y: this.zoom })
            .position({ x: this.shiftX, y: this.shiftY }).hitTestBehavior(HitTestMode.None)
        } else {
          Button('从相册选择图片').enabled(!this.busy).onClick(() => this.pick())
            .position({ x: '50%', y: '50%' }).translate({ x: '-50%', y: '-50%' })
        }
      } else {
        Column().width('100%').height('100%').linearGradient({ direction: GradientDirection.Right,
          colors: [['#FFFFFF', 0], [hsvHex(this.hue, 1, 1), 1]] })
        Column().width('100%').height('100%').linearGradient({ direction: GradientDirection.Bottom,
          colors: [['#00000000', 0], ['#FF000000', 1]] })
      }
      if (!this.photo || (this.picking && this.x >= 0)) {
        Column().width(20).height(20).borderRadius(10).border({ color: Color.White, width: 3 })
          .shadow({ radius: 3, color: '#AA000000' }).hitTestBehavior(HitTestMode.None)
          .position({
            x: this.photo ? this.panelWidth / 2 + this.shiftX + (this.x - 0.5) * this.cols * this.fit() * this.zoom : this.sat * this.panelWidth,
            y: this.photo ? this.panelHeight / 2 + this.shiftY + (this.y - 0.5) * this.rows * this.fit() * this.zoom : (1 - this.value) * this.panelHeight
          }).translate({ x: -10, y: -10 })
      }
    }.width('100%').height(240).backgroundColor('#10000000').clip(true).borderRadius(12)
    .onAreaChange((_: Area, area: Area) => {
      if (this.panelWidth !== Number(area.width) || this.panelHeight !== Number(area.height)) this.resetView();
      this.panelWidth = Number(area.width);
      this.panelHeight = Number(area.height);
    })
    .onTouch((e: TouchEvent) => this.touch(e))
    .priorityGesture(PanGesture({ distance: 1 }).onActionStart(() => {}))
  }

  build() {
    WallpaperHost() {
      ToolScroll({ safeBottom: this.bottom, maxWidth: 640, title: '取色器', subtitle: '输入 HEX 预览，或在图片和色盘上滑动取色' }) {
        Column({ space: 14 }) {
          GlassCard() {
            Column({ space: 10 }) {
              Row({ space: 10 }) {
                Column().width(56).height(56).backgroundColor(this.result).borderRadius(12)
                  .border({ width: 1, color: '#40777777' })
                TextInput({ text: this.text, placeholder: '#4080FF' }).layoutWeight(1).fontFamily('monospace')
                  .onChange((s: string) => this.applyHex(s))
                  .onSubmit(() => { if (normalizeHex(this.text)) this.text = this.result; })
                Button('复制').enabled(!!normalizeHex(this.text)).onClick(() => this.copy())
              }.width('100%')
              if (!normalizeHex(this.text)) {
                Text('请输入 3 或 6 位十六进制颜色，例如 #09F 或 #0099FF').fontSize(13).fontColor($r('sys.color.font_primary'))
              }
            }.width('100%')
          }
          GlassCard() {
            Column({ space: 14 }) {
              Row({ space: 12 }) {
                Button('图片取色').layoutWeight(1).opacity(this.photo ? 1 : 0.55).onClick(() => { this.photo = true; })
                Button('色盘选色').layoutWeight(1).opacity(this.photo ? 0.55 : 1).onClick(() => { this.photo = false; this.picking = false; })
              }.width('100%')
              this.panel()
              if (this.photo) {
                if (this.bitmap) {
                  Row({ space: 10 }) {
                    Button() {
                      Row({ space: 5 }) {
                        Image($r('app.media.picker_dropper')).width(20).height(20)
                        Text(this.picking ? '退出取色' : '吸管取色').fontSize(15).fontColor(Color.White)
                      }
                    }.layoutWeight(1).height(40).backgroundColor(this.picking ? '#08785D' : '#2866CE')
                    .onClick(() => { this.picking = !this.picking; this.span = 0; })
                    Button('更换图片').layoutWeight(1).enabled(!this.busy).onClick(() => this.pick())
                  }.width('100%')
                  Text(this.picking ? '点按或滑动取色 · 退出后可移动图片' : '单指移动 · 双指缩放').fontSize(13).fontColor($r('sys.color.font_secondary'))
                  if (!this.picking) {
                    Row({ space: 8 }) {
                      Button('−').width(44).enabled(this.zoom > 1).onClick(() => this.stepZoom(0.5))
                      Text(`${this.zoom.toFixed(1)}×`).fontSize(14).fontColor($r('sys.color.font_primary'))
                      Button('+').width(44).enabled(this.zoom < 32).onClick(() => this.stepZoom(2))
                      Button('复位').enabled(this.zoom > 1 || this.shiftX !== 0 || this.shiftY !== 0).onClick(() => this.resetView())
                    }
                  }
                }
              } else {
                Stack() {
                  Column().height(16).width('100%').borderRadius(8).linearGradient({ direction: GradientDirection.Right,
                    colors: [['#FF0000', 0], ['#FFFF00', 1/6], ['#00FF00', 2/6], ['#00FFFF', 3/6],
                      ['#0000FF', 4/6], ['#FF00FF', 5/6], ['#FF0000', 1]] })
                  Slider({ value: this.hue, min: 0, max: 360, step: 1 }).trackColor(Color.Transparent)
                    .selectedColor(Color.Transparent).blockColor(Color.White).onChange((h: number) => {
                      this.hue = h;
                      this.setPalette();
                    })
                }.width('100%')
              }
            }.width('100%')
          }
        }.width('100%')
      }
    }
  }
}
