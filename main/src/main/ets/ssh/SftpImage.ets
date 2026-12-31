import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { BrowserChannel } from './SftpBrowser';

export function rasterHeader(bytes: Uint8Array): boolean {
  if (bytes.length < 12) return false;
  return (bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255) ||
    (bytes[0] === 137 && bytes[1] === 80 && bytes[2] === 78 && bytes[3] === 71 &&
      bytes[4] === 13 && bytes[5] === 10 && bytes[6] === 26 && bytes[7] === 10) ||
    (bytes[0] === 82 && bytes[1] === 73 && bytes[2] === 70 && bytes[3] === 70 &&
      bytes[8] === 87 && bytes[9] === 69 && bytes[10] === 66 && bytes[11] === 80);
}

export function rasterScale(width: number, height: number): number {
  if (!Number.isSafeInteger(width) || !Number.isSafeInteger(height) || width < 1 || height < 1 ||
    width * height > 16000000 || Math.max(width, height) > 12000) throw new Error('像素尺寸超过预览上限');
  return Math.min(1, 1600 / Math.max(width, height));
}

@ComponentV2
export struct SftpImage {
  @Require @Param channel: BrowserChannel;
  @Param path: string = '';
  @Event onExit: () => void = () => {};
  @Event onReading: (busy: boolean) => void = () => {};
  @Local private pixels: image.PixelMap | null = null;
  @Local private info: string = '读取图片…';
  @Local private busy: boolean = true;
  private mounted: boolean = false;
  private stop: boolean = false;

  aboutToAppear(): void {
    this.mounted = true;
    this.onReading(true);
    this.read();
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.stop = true;
    if (this.pixels) this.pixels.release().catch(() => {});
  }

  private async read(): Promise<void> {
    try {
      const entry = (await this.channel.request('stat', this.path)).meta;
      if (!Number.isSafeInteger(entry.size) || entry.size < 12 || entry.size > 4 * 1024 * 1024 ||
        (entry.mode & 0xf000) !== 0x8000) throw new Error('仅预览 4 MiB 以内的普通图片');
      const bytes = new Uint8Array(entry.size);
      let at = 0;
      while (at < bytes.length && !this.stop) {
        const part = await this.channel.request('range', this.path, String(at));
        if (this.stop) return;
        if (part.offset !== at || !part.data || part.meta.size !== entry.size || part.meta.mtime !== entry.mtime) {
          throw new Error('图片已变更，请重新打开');
        }
        const data = new util.Base64Helper().decodeSync(part.data);
        if (!data.length || data.length > bytes.length - at) throw new Error('无效的图片数据');
        bytes.set(data, at);
        at += data.length;
        if (!rasterHeader(bytes)) throw new Error('仅支持 PNG、JPEG 和 WebP');
        this.info = `读取中 ${Math.round(100 * at / bytes.length)}%`;
      }
      if (this.stop) return;
      const source = image.createImageSource(bytes.buffer);
      try {
        const size = (await source.getImageInfo(0)).size;
        const scale = rasterScale(size.width, size.height);
        if (this.stop) return;
        const map = await source.createPixelMap({ desiredSize: { width: Math.max(1, Math.round(size.width * scale)),
          height: Math.max(1, Math.round(size.height * scale)) } });
        if (this.stop) { await map.release(); return; }
        this.pixels = map;
        this.info = `${size.width} × ${size.height} · 只读预览`;
      } finally { await source.release(); }
    } catch (e) {
      if (this.mounted) this.info = (e as Error).message || '图片无法解码';
    } finally {
      if (this.mounted) {
        this.busy = false;
        this.onReading(false);
        if (this.stop) this.onExit();
      }
    }
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Button(this.busy ? '取消' : '返回').backgroundColor('#21374B').height(34).fontSize(14)
          .onClick(() => { if (this.busy) this.stop = true; else this.onExit(); })
        Text(this.path).fontColor('#EAF3FF').fontSize(14).layoutWeight(1).maxLines(2)
      }.width('100%')
      if (this.pixels) {
        Image(this.pixels).objectFit(ImageFit.Contain).width('100%').layoutWeight(1)
      } else { Blank() }
      Text(this.info).fontSize(13).fontColor('#B8D1E8').maxLines(3)
    }.width('100%').height('100%').backgroundColor('#0C121B').padding(12)
  }
}
