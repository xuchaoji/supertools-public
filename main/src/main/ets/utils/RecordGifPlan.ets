export const MAX_CLIP_MS = 9000;
export const GIF_SIZES: number[] = [540, 720, 1080, 1440, 0];
export const GIF_RATES: number[] = [10, 15, 20, 25, 30];
export const GIF_COLORS: number[] = [64, 128, 256];

export interface GifOptions {
  size: number;
  fps: number;
  colors: number;
}

function gifFilter(options: GifOptions, lengthMs: number): string {
  const size = options.size;
  if (!GIF_SIZES.includes(size) || !GIF_RATES.includes(options.fps) || !GIF_COLORS.includes(options.colors)) {
    throw new Error('Invalid GIF settings');
  }
  // 限制长边，不放大小尺寸原片；逐帧生成调色板，避免缓存整个高清片段。
  const scale = size === 0 ? '' : `scale='min(iw,${size})':'min(ih,${size})':` +
    'force_original_aspect_ratio=decrease:flags=lanczos,';
  const dither = options.colors === 256 ? 'sierra2_4a' : 'bayer';
  // 为 EOF 处的最后一帧补一个后继时间戳；trim 仍按所选结束时间截断。
  return `tpad=stop_mode=clone:stop=1,trim=duration=${lengthMs / 1000},fps=${options.fps},${scale}split[a][b];` +
    `[a]palettegen=stats_mode=single:max_colors=${options.colors}:reserve_transparent=0[p];` +
    `[b][p]paletteuse=new=1:dither=${dither}`;
}

export function clipInputArgs(uri: string, start: number, end: number): string[] {
  if (!(start >= 0 && end > start && end - start <= MAX_CLIP_MS)) {
    throw new Error('Invalid clip range');
  }
  return ['-ss', (start / 1000).toFixed(3), '-i', uri.replace('file://', ''),
    '-t', ((end - start) / 1000).toFixed(3)];
}

export function gifExportArgs(uri: string, start: number, end: number, options: GifOptions): string[] {
  return [...clipInputArgs(uri, start, end), '-an', '-vf', gifFilter(options, end - start), '-loop', '0'];
}
