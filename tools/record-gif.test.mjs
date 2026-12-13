// Host only: Node >= 22.18 + FFmpeg with lavfi, ffv1 and GIF filters.
// Run: node --test tools/record-gif.test.mjs (or set FFMPEG to an executable path).
import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdtempSync, mkdirSync, readFileSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const root = fileURLToPath(new URL('../.tmp/', import.meta.url));
mkdirSync(root, { recursive: true });
const dir = mkdtempSync(join(root, 'record gif '));
after(() => rmSync(dir, { recursive: true, force: true }));
// Only change the extension: Node strips erasable types and runs the exact ArkTS source.
const modulePath = join(dir, 'plan.mts');
copyFileSync(new URL('../main/src/main/ets/utils/RecordGifPlan.ets', import.meta.url), modulePath);
const { gifExportArgs } = await import(pathToFileURL(modulePath));
const ffmpeg = process.env.FFMPEG || 'ffmpeg';
function ff(args) {
  const result = spawnSync(ffmpeg, ['-nostdin', '-hide_banner', '-loglevel', 'error', '-y', ...args],
    { maxBuffer: 16 * 1024 * 1024, timeout: 60000 });
  if (result.error) throw result.error;
  assert.equal(result.status, 0, `${args.join(' ')}\n${result.stderr}`);
  return result.stdout;
}
let seq = 0;
function source(graph) {
  const file = join(dir, `${++seq}.mkv`);
  ff(['-f', 'lavfi', '-i', graph, '-c:v', 'ffv1', file]);
  return file;
}
function render(file, start, end, options) {
  const out = join(dir, `${++seq}.gif`);
  ff([...gifExportArgs(`file://${file}`, start, end, options), out]);
  const data = readFileSync(out);
  assert.match(data.toString('ascii', 0, 6), /^GIF8[79]a$/);
  return { out, width: data.readUInt16LE(6), height: data.readUInt16LE(8) };
}
const defaults = { size: 0, colors: 128, fps: 10 };

test('long-edge sizes, orientation, source size, and no upscaling', () => {
  const wide = source('testsrc2=s=1600x800:r=10:d=0.2');
  const tall = source('testsrc2=s=400x800:r=10:d=0.2');
  for (const [file, size, w, h] of [[wide, 540, 540, 270], [wide, 720, 720, 360],
    [wide, 1080, 1080, 540], [wide, 1440, 1440, 720], [wide, 0, 1600, 800],
    [tall, 540, 270, 540], [tall, 1080, 400, 800]]) {
    const { width, height } = render(file, 0, 200, { ...defaults, size });
    assert.deepEqual([width, height], [w, h], `size=${size} ${file}`);
  }
});

test('decoded first-frame colors follow 64/128/256 palette limits', () => {
  const file = source('testsrc=s=192x128:r=10:d=0.2');
  let previous = 32;
  for (const colors of [64, 128, 256]) {
    const { out } = render(file, 0, 200, { ...defaults, colors });
    const pixels = ff(['-i', out, '-frames:v', '1', '-pix_fmt', 'rgb24', '-f', 'rawvideo', '-']);
    assert.equal(pixels.length, 192 * 128 * 3);
    const palette = new Set();
    for (let i = 0; i < pixels.length; i += 3) palette.add(pixels.readUIntBE(i, 3));
    assert.ok(palette.size > previous && palette.size <= colors, `target=${colors} observed=${palette.size}`);
    previous = palette.size;
  }
});

// Inspect actual GIF packet timestamps and delays, without ffprobe or decoder frame duplication.
function timing(out) {
  const text = ff(['-i', out, '-map', '0:v:0', '-c', 'copy', '-f', 'framecrc', '-']).toString();
  const tb = text.match(/^#tb 0: (\d+)\/(\d+)/m);
  assert.ok(tb, text);
  const tick = 1000 * Number(tb[1]) / Number(tb[2]);
  return text.split(/\r?\n/).filter(l => /^0,/.test(l)).map(l => {
    const [, , pts, dur] = l.split(',').map(Number);
    return [pts * tick, dur * tick];
  });
}
test('all frame rates: frame count, cadence and playback duration', () => {
  const file = source('testsrc2=s=96x64:r=60:d=1.2');
  for (const fps of [10, 15, 20, 25, 30]) {
    const { out } = render(file, 100, 1100, { ...defaults, fps });
    const frames = timing(out);
    assert.equal(frames.length, fps, `fps=${fps}`);
    frames.forEach(([pts], i) => assert.ok(Math.abs(pts - 1000 * i / fps) <= 10, `fps=${fps} pts=${pts}`));
    const [last, delay] = frames.at(-1);
    assert.ok(Math.abs(last + delay - 1000) <= 10, `fps=${fps} duration=${last + delay}`);
  }
});

test('nonzero seek and exclusive end select the expected content; exact maximum and EOF', () => {
  const file = source("color=red:s=32x24:r=10:d=10,drawbox=color=blue:t=fill:enable='between(t,1,1.99)'");
  const { out } = render(file, 1000, 2000, defaults);
  const pixels = ff(['-i', out, '-fps_mode', 'passthrough', '-pix_fmt', 'rgb24', '-f', 'rawvideo', '-']);
  assert.equal(pixels.length, 32 * 24 * 3 * 10);
  for (let i = 0; i < pixels.length; i += 3) assert.ok(pixels[i + 2] > 220 && pixels[i] < 20, `not blue at ${i}`);
  assert.equal(timing(render(file, 1000, 10000, defaults).out).length, 90);
  assert.equal(timing(render(file, 9900, 10000, defaults).out).length, 1);
});

test('reject empty, reversed, negative, over-limit, nonfinite ranges and invalid settings', () => {
  for (const [s, e] of [[0, 0], [1, 0], [-1, 1], [500, 9501], [0, Infinity], [NaN, 1]]) {
    assert.throws(() => gifExportArgs('sample', s, e, defaults), /Invalid clip range/);
  }
  for (const invalid of [{ size: -1 }, { fps: 0 }, { colors: 255 }]) {
    assert.throws(() => gifExportArgs('sample', 0, 100, { ...defaults, ...invalid }), /Invalid GIF settings/);
  }
});
