import { media } from '@kit.MediaKit';
import { Context } from '@kit.AbilityKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper as photos } from '@kit.MediaLibraryKit';
import { FFmpegManager, TaskCallback } from '@prq/ffmpeg-tools';

import { clipInputArgs, gifExportArgs, GifOptions } from './RecordGifPlan';
export { MAX_CLIP_MS, GIF_SIZES, GIF_RATES, GIF_COLORS, GifOptions } from './RecordGifPlan';

async function encode(args: string[], output: string): Promise<void> {
  await new Promise<void>((resolve, reject) => {
    const fail = () => reject(new Error('FFmpeg export failed'));
    const callback: TaskCallback = {
      onStart: () => {}, onProgress: () => {}, onSuccess: () => resolve(),
      onFailure: fail, onCancelled: fail, onTimeout: fail, onError: fail
    };
    FFmpegManager.getInstance().execute(['ffmpeg', '-y', ...args, output], 120000, callback);
  });
  if ((await fs.stat(output)).size === 0) {
    throw new Error('Empty export');
  }
}

// 由系统完成 AVC 编码；第三方硬编码器在部分设备上收不到 EOS。
async function transcodeMoving(src: string, dst: string): Promise<void> {
  const transcoder = await media.createAVTranscoder();
  let input: fs.File | undefined;
  let output: fs.File | undefined;
  let timer = -1;
  try {
    input = fs.openSync(src, fs.OpenMode.READ_ONLY);
    output = fs.openSync(dst, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    transcoder.fdSrc = { fd: input.fd, offset: 0, length: fs.statSync(src).size };
    transcoder.fdDst = output.fd;
    await transcoder.prepare({ fileFormat: media.ContainerFormatType.CFT_MPEG_4,
      videoCodec: media.CodecMimeType.VIDEO_AVC, videoBitrate: 6000000, audioBitrate: 96000 });
    await new Promise<void>((resolve, reject) => {
      transcoder.on('complete', () => resolve());
      transcoder.on('error', err => reject(new Error(err.message)));
      timer = setTimeout(() => reject(new Error('Moving photo transcode timed out')), 60000);
      transcoder.start().catch((err: Error) => reject(err));
    });
  } finally {
    clearTimeout(timer);
    try { await transcoder.release(); } finally {
      if (output) fs.closeSync(output);
      if (input) fs.closeSync(input);
    }
  }
}

// 先生成再通过 SaveButton 提交，避免长时间编码耗尽临时授权。
export class RecordExport {
  readonly imagePath: string;
  readonly videoPath: string;

  readonly moving: boolean;

  constructor(cacheDir: string, moving: boolean) {
    this.moving = moving;
    const base = `${cacheDir}/record_${Date.now()}`;
    this.imagePath = base + (moving ? '.jpg' : '.gif');
    this.videoPath = base + '.mp4';
  }

  fileSize: number = 0;

  async render(uri: string, start: number, end: number, options: GifOptions): Promise<void> {
    if (!this.moving) {
      await encode(gifExportArgs(uri, start, end, options), this.imagePath);
      this.fileSize = (await fs.stat(this.imagePath)).size;
      return;
    }
    const input = clipInputArgs(uri, start, end);
    const intermediate = this.videoPath + '.clip.mp4';
    try {
      await encode([...input, '-vf', 'fps=30,scale=1440:1440:force_original_aspect_ratio=decrease:force_divisible_by=2',
        '-c:v', 'mpeg4', '-q:v', '3', '-c:a', 'aac', '-b:a', '96k'], intermediate);
      await transcodeMoving(intermediate, this.videoPath);
    } finally {
      if (fs.accessSync(intermediate)) fs.unlinkSync(intermediate);
    }
    await encode(['-i', this.videoPath, '-frames:v', '1', '-q:v', '2'], this.imagePath);
  }

  async save(context: Context): Promise<void> {
    const request = photos.MediaAssetChangeRequest.createAssetRequest(context, photos.PhotoType.IMAGE,
      this.moving ? 'jpg' : 'gif', this.moving ? { subtype: photos.PhotoSubtype.MOVING_PHOTO } : {});
    request.addResource(photos.ResourceType.IMAGE_RESOURCE, fileUri.getUriFromPath(this.imagePath));
    if (this.moving) {
      request.addResource(photos.ResourceType.VIDEO_RESOURCE, fileUri.getUriFromPath(this.videoPath));
    }
    await photos.getPhotoAccessHelper(context).applyChanges(request);
  }

  dispose(): void {
    for (const path of [this.imagePath, this.videoPath]) {
      try {
        if (fs.accessSync(path)) fs.unlinkSync(path);
      } catch (err) {
        console.warn('RecordExport cleanup', JSON.stringify(err));
      }
    }
  }
}
