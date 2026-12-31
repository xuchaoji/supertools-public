import { util } from '@kit.ArkTS';
import { BrowserChannel, unitSize } from './SftpBrowser';

export function hexDump(data: Uint8Array, offset: number): string {
  const lines: string[] = [];
  for (let i = 0; i < Math.min(4096, data.length); i += 8) {
    let row = (offset + i).toString(16).padStart(8, '0') + '  ';
    for (let j = i; j < Math.min(i + 8, data.length); j++) row += data[j].toString(16).padStart(2, '0') + ' ';
    lines.push(row);
  }
  return lines.join('\n');
}

export function previewLines(text: string, filter: string, tail: boolean): string[] {
  const query = filter.toLowerCase();
  const lines = text.replace(/\r\n?/g, '\n').split('\n');
  const result: string[] = [];
  for (let i = 0; i < lines.length; i++) {
    const line = lines[tail ? lines.length - 1 - i : i];
    if (!query || line.toLowerCase().includes(query)) {
      if (line.length <= 2048) result.push(line);
      else {
        const chunks: string[] = [];
        for (let at = 0; at < line.length;) {
          let end = Math.min(at + 2048, line.length);
          if (end < line.length && /[\ud800-\udbff]/.test(line[end - 1])) end--;
          chunks.push(line.slice(at, end));
          at = end;
        }
        result.push(...(tail ? chunks.reverse() : chunks));
      }
    }
    if (tail && result.length >= 400) break;
  }
  return tail ? result.slice(0, 400).reverse() : result;
}

export function tailRequest(previous: number, size: number, sameTime: boolean): string {
  if (!Number.isSafeInteger(size) || size < 0) throw new Error('无效的日志长度');
  if (previous === size && sameTime) return '';
  if (previous <= 0 || size <= previous || size - previous > 65536 - 128) return 'tail';
  return String(Math.max(0, previous - 128));
}

// Verify a short overlap before joining, so a replaced log never silently mixes unrelated windows.
export function mergeTail(old: Uint8Array, previous: number, incoming: Uint8Array,
  offset: number, size: number): Uint8Array | null {
  const overlap = previous - offset;
  if (overlap < 1 || overlap > old.length || incoming.length < overlap || offset + incoming.length !== size) return null;
  for (let i = 0; i < overlap; i++) if (old[old.length - overlap + i] !== incoming[i]) return null;
  const prefix = Math.min(65536 - incoming.length, old.length - overlap);
  if (prefix < 0) return null;
  const next = new Uint8Array(prefix + incoming.length);
  next.set(old.subarray(old.length - overlap - prefix, old.length - overlap));
  next.set(incoming, prefix);
  return next;
}

@ComponentV2
export struct SftpPreview {
  @Require @Param channel: BrowserChannel;
  @Param path: string = '';
  @Param activePage: boolean = true;
  @Event onExit: () => void = () => {};
  @Event onReading: (value: boolean) => void = () => {};
  @Local private tail: boolean = false;
  @Local private tailWaiting: boolean = false;
  @Local private paused: boolean = false;
  @Local private hex: boolean = false;
  @Local private reading: boolean = false;
  @Local private fileOffset: number = 0;
  @Local private fileSize: number = 0;
  @Local private query: string = '';
  @Local private error: string = '';
  @Local private lines: string[] = [];
  @Local private page: number = 0;
  @Local private more: boolean = false;
  private text: string = '';
  private lastTailSize: number = -1;
  private lastTailTime: number = 0;
  private bytes: Uint8Array = new Uint8Array(0);
  private alive: boolean = false;
  private timer: number = -1;
  private scroll: Scroller = new Scroller();

  aboutToAppear(): void {
    this.alive = true;
    this.tail = /\.log$/i.test(this.path);
    this.load(0);
    this.timer = setInterval(() => {
      if (this.alive && this.activePage && this.tail && !this.paused && !this.reading) this.load(0, false, true);
    }, 2500);
  }

  aboutToDisappear(): void {
    this.alive = false;
    if (this.timer !== -1) clearInterval(this.timer);
  }

  private renderLines(page: number = 0): void {
    const skip = this.tail ? Math.max(0, this.bytes.length - 4096) : 0;
    const view = this.hex ? hexDump(this.bytes.subarray(skip), this.fileOffset + skip) : this.text;
    const all = previewLines(view, this.query, this.tail && !this.hex);
    this.page = Math.max(0, Math.min(page, Math.ceil(all.length / 400) - 1));
    this.lines = all.slice(this.page * 400, (this.page + 1) * 400);
    this.more = (this.page + 1) * 400 < all.length;
    this.scroll.scrollEdge(this.tail && !this.hex ? Edge.Bottom : Edge.Top);
  }

  private async load(position: number, last: boolean = false, poll: boolean = false): Promise<void> {
    if (!this.alive || this.reading) return;
    this.reading = true;
    this.onReading(true);
    try {
      // Poll metadata first when following a log. Avoid transferring the same tail window repeatedly.
      let request = this.tail ? 'tail' : String(position);
      if (poll && this.tail && this.lastTailSize >= 0) {
        const info = (await this.channel.request('stat', this.path)).meta;
        if (!this.alive) return;
        request = tailRequest(this.lastTailSize, info.size, info.mtime === this.lastTailTime);
        if (!request) {
          this.tailWaiting = true;
          return;
        }
      }
      let result = await this.channel.request('range', this.path, request);
      if (!this.alive) return;
      if (typeof result.data !== 'string' || result.data.length > 87384 || typeof result.offset !== 'number') {
        throw new Error('预览数据无效');
      }
      this.error = '';
      let data = result.data ? new util.Base64Helper().decodeSync(result.data) : new Uint8Array(0);
      if (this.tail && request !== 'tail') {
        const combined = mergeTail(this.bytes, this.lastTailSize, data, result.offset, result.meta.size);
        if (combined) data = combined;
        else {
          result = await this.channel.request('range', this.path, 'tail');
          if (!this.alive) return;
          if (typeof result.data !== 'string' || result.data.length > 87384) throw new Error('日志重新读取失败');
          data = result.data ? new util.Base64Helper().decodeSync(result.data) : new Uint8Array(0);
        }
      }
      this.bytes = data;
      this.fileOffset = this.tail ? result.meta.size - data.length : position;
      this.fileSize = result.meta.size;
      if (this.tail) {
        this.lastTailSize = result.meta.size;
        this.lastTailTime = result.meta.mtime;
        this.tailWaiting = false;
      }
      this.text = this.bytes.length ? util.TextDecoder.create('utf-8').decodeWithStream(this.bytes) : '';
      if (this.text.includes('\x00')) { this.hex = true; this.paused = true; }
      this.renderLines(last ? 99999 : 0);
    } catch (e) {
      if (this.alive) { this.error = (e as Error).message || '预览失败'; this.paused = true; }
    } finally {
      if (this.alive) { this.reading = false; this.onReading(false); }
    }
  }

  @Builder
  private action(title: string, click: () => void, available: boolean = true) {
    Button(title).fontSize(13).height(34).padding({ left: 10, right: 10 }).backgroundColor('#21374B')
      .enabled(available && !this.reading).onClick(click)
  }

  build() {
    Column({ space: 9 }) {
      Row({ space: 6 }) {
        this.action('返回', () => this.onExit())
        Text(this.path).fontColor('#EAF3FF').layoutWeight(1).maxLines(2).fontSize(14)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).copyOption(CopyOptions.LocalDevice)
        this.action(this.hex ? '文本' : 'HEX', () => { this.hex = !this.hex; this.renderLines(); })
      }.width('100%')
      Row({ space: 5 }) {
        this.action(this.tail ? '分页' : '跟踪末尾', () => { this.tail = !this.tail; this.paused = false; this.load(0); })
        if (this.tail) {
          this.action(this.paused ? '继续' : '暂停', () => { this.paused = !this.paused; if (!this.paused) this.load(0); })
        } else {
          this.action('上一页', () => {
            if (this.page) this.renderLines(this.page - 1);
            else this.load(Math.max(0, this.fileOffset - (this.hex ? 4096 : 65536)), true);
          }, this.page > 0 || this.fileOffset > 0)
          this.action('下一页', () => {
            if (this.more) this.renderLines(this.page + 1);
            else this.load(this.fileOffset + (this.hex ? 4096 : 65536));
          }, this.more || this.fileOffset + (this.hex ? 4096 : 65536) < this.fileSize)
        }
        this.action('刷新', () => this.load(this.fileOffset))
      }.width('100%')
      TextInput({ text: this.query, placeholder: '过滤当前窗口 · 最多显示 400 行' }).height(38).fontColor('#EAF3FF')
        .backgroundColor('#192737').onChange((s: string) => { this.query = s; this.renderLines(); })
      Text(this.error || `${unitSize(this.fileSize)} · 偏移 ${this.fileOffset} · ${this.tail ? (this.tailWaiting ? '等待新内容' : '跟踪末尾') : '只读预览'} · ${this.lines.length} 行`)
        .fontColor(this.error ? '#FFA3AC' : '#9CB0C8').fontSize(12).width('100%')
      List({ scroller: this.scroll }) {
        ForEach(this.lines, (line: string) => {
          ListItem() {
            Text(line || ' ').fontFamily('monospace').fontSize(13).width('100%').copyOption(CopyOptions.LocalDevice)
              .fontColor(/\b(error|fatal)\b/i.test(line) ? '#FFA3AC' : /\bwarn(ing)?\b/i.test(line) ? '#F9CE83' : '#D6E5F2')
          }
        }, (line: string, i: number) => `${i}:${line}`)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor('#0C121B').padding(10)
  }
}
