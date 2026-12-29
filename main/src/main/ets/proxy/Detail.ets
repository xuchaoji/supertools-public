import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { GlassCard } from '../components/GlassCard';
import { GlassBackButton } from '../components/GlassBackButton';
import { GlassButton } from '../components/GlassButton';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { FramePreview, ProxySession } from './Models';
import { sanitize } from './Archive';
import { sizeText, timeText } from './PanelFeed';
import { BodyView, TreeLine, curlTemplate, originOf, saveResponse, testHeaders, METHODS, TYPES } from './DetailData';

const INK = $r('sys.color.font_primary');
const SUB = $r('sys.color.font_secondary');
const BLUE = $r('sys.color.font_emphasize');
const ACTIVE = $r('sys.color.comp_background_emphasize');
const WHITE = $r('sys.color.font_on_primary');
const BODY_HINTS: string[] = ['{"key": "value"}', '纯文本内容', 'key=value&key2=value2'];

@Component
struct DetailPill {
  @Prop label: string = '';
  @Prop active: boolean = false;
  onTap: () => void = () => {};

  build() {
    Text(this.label).fontSize(13).fontWeight(FontWeight.Medium).maxLines(1)
      .fontColor(this.active ? WHITE : INK).height(34).textAlign(TextAlign.Center)
      .padding({ left: 10, right: 10 }).backgroundColor(this.active ? ACTIVE : ImmersiveStyles.inputBg())
      .borderRadius(18).onClick(() => { this.onTap(); })
  }
}

@Component
export struct ProxyDetail {
  session: ProxySession = new ProxySession();
  onBack: () => void = () => {};
  onReplay: (s: ProxySession) => void = () => {};
  @State private current: ProxySession = new ProxySession();
  @State private editing: boolean = false;
  @State private sending: boolean = false;
  @State private address: string = '';
  @State private methodIndex: number = 0;
  @State private typeIndex: number = 0;
  @State private payload: string = '';
  @State private customHeaders: string = '';
  @State private isResponse: boolean = true;
  @State private headersOpen: boolean = false;
  @State private view: BodyView = new BodyView('', false, '');
  @State private treeRows: TreeLine[] = [];
  @State private mode: string = '原文';
  @State private page: number = 0;
  @State private imageFailed: boolean = false;
  private scrollCtl: Scroller = new Scroller();
  private activeRequest: http.HttpRequest | undefined = undefined;
  private alive: boolean = false;
  @State private framePage: number = 0;

  aboutToAppear(): void {
    this.alive = true;
    this.current = this.session;
    if (!this.current.url && !this.current.source) this.editing = true;
    else this.showSide(true);
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.activeRequest?.destroy();
    this.activeRequest = undefined;
  }

  private toast(message: string): void {
    this.getUIContext().getPromptAction().showToast({ message: message });
  }

  private showSide(response: boolean): void {
    const s = this.current;
    this.isResponse = response;
    this.imageFailed = false;
    this.view = response ? new BodyView(s.responseBody, s.responseBase64, s.responseHeaders) :
      new BodyView(s.requestBody, s.requestBase64, s.requestHeaders);
    this.treeRows = this.view.lines;
    this.headersOpen = !this.view.raw;
    this.mode = this.view.imageUri ? '图片' : (this.view.pretty ? '树' : '原文');
    this.page = 0;
  }

  private headers(): string {
    return this.isResponse ? this.current.responseHeaders : this.current.requestHeaders;
  }

  private async copyCurl(): Promise<void> {
    const command = curlTemplate(sanitize(this.current));
    if (!command) {
      this.toast('此会话无法生成 HTTP 模板');
      return;
    }
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, command));
      if (this.alive) this.toast('已复制脱敏模板，不含查询参数、认证头和正文');
    } catch {
      if (this.alive) this.toast('复制失败，请检查剪贴板');
    }
  }

  private startEdit(): void {
    this.customHeaders = '';
    this.address = originOf(this.current.url);
    const index = METHODS.findIndex((m: http.RequestMethod) => m === this.current.method);
    this.methodIndex = Math.max(index, 0);
    this.typeIndex = 0;
    this.payload = '';
    this.editing = true;
    this.scrollCtl.scrollEdge(Edge.Top);
  }

  private hasPayload(): boolean {
    return METHODS[this.methodIndex] === http.RequestMethod.POST || METHODS[this.methodIndex] === http.RequestMethod.PUT;
  }

  private confirmSend(): void {
    if (this.sending || !this.alive) return;
    const url = this.address.trim();
    const origin = originOf(url);
    if (!origin) {
      this.toast('请填写有效 HTTP(S) 地址，不要包含用户凭据、空格或片段');
      return;
    }
    const method = METHODS[this.methodIndex];
    const body = this.hasPayload() ? this.payload : '';
    const type = TYPES[this.typeIndex];
    let headers: Record<string, string> = {};
    try {
      headers = testHeaders(this.customHeaders);
    } catch (e) {
      this.toast((e as Error).message);
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '确认向自有测试接口发送？',
      message: `${method}  ${origin}\n测试头 ${Object.keys(headers).length} 项 · 正文 ${sizeText(new util.TextEncoder().encodeInto(body).length)} · 不跟随重定向\n` +
        '请求可能修改或删除数据。请核对完整地址和内容，确认你有权操作，且未填写任何凭据。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '确认发送', action: () => {
        if (this.alive && this.editing && !this.sending) this.sendOnce(url, method, type, body, headers);
      } }
    });
  }

  private async sendOnce(url: string, method: http.RequestMethod, type: string, body: string,
    headers: Record<string, string>): Promise<void> {
    if (deviceInfo.sdkApiVersion < 23) return;
    this.sending = true;
    const s = new ProxySession();
    s.source = '重发';
    s.url = url;
    s.method = method;
    s.requestBody = body;
    s.uploaded = new util.TextEncoder().encodeInto(body).length;
    try {
      const options: http.HttpRequestOptions = {
        method: method, usingCache: false, usingProxy: false, maxRedirects: 0,
        connectTimeout: 8000, readTimeout: 15000, maxLimit: 2097152,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      };
      if (method === http.RequestMethod.POST || method === http.RequestMethod.PUT) {
        headers['Content-Type'] = type;
        options.extraData = body;
      }
      if (Object.keys(headers).length) {
        options.header = headers;
        s.requestHeaders = Object.keys(headers).map((name: string) => `${name}: ${headers[name]}`).join('\r\n');
      }
      // A fresh handle uses no automatic cookie sharing. Never clone captured request options.
      this.activeRequest = http.createHttp();
      const result = await this.activeRequest.request(url, options);
      if (this.alive) saveResponse(s, result);
    } catch {
      s.error = '发送失败，请检查地址、网络、证书或响应大小（上限 2 MB）。';
    } finally {
      this.activeRequest?.destroy();
      this.activeRequest = undefined;
    }
    if (!this.alive) return;
    s.duration = Math.max(0, Date.now() - s.time);
    this.sending = false;
    this.customHeaders = '';
    this.payload = '';
    this.address = '';
    this.editing = false;
    this.current = sanitize(s);
    this.showSide(true);
    this.scrollCtl.scrollEdge(Edge.Top);
    this.onReplay(this.current);
  }

  @Builder
  private metric(name: string, value: string) {
    Column({ space: 3 }) {
      Text(name).fontSize(12).fontColor(SUB)
      Text(value).fontSize(15).fontWeight(FontWeight.Medium).fontColor(INK).maxLines(1)
        .minFontSize(10).maxFontSize(15)
    }.width('32%')
  }

  @Builder
  private phase(label: string, value: number) {
    if (value >= 0) {
      Row({ space: 8 }) {
        Text(label).fontSize(12).fontColor(SUB).width(86)
        Progress({ value: Math.min(value, this.current.duration), total: Math.max(1, this.current.duration),
          type: ProgressType.Linear }).layoutWeight(1).color(BLUE)
        Text(`${value} ms`).fontSize(12).fontColor(INK)
      }.width('100%')
    }
  }

  @Builder
  private framesCard() {
    GlassCard() {
      Column({ space: 10 }) {
        Text(`WebSocket · HAR 快照 · ${this.current.frames.length} 帧`)
          .fontSize(16).fontWeight(FontWeight.Medium).fontColor(INK).width('100%')
        ForEach(this.current.frames.slice(this.framePage * 8, this.framePage * 8 + 8), (f: FramePreview) => {
          Column({ space: 6 }) {
            Text(`${f.outgoing ? '↑ 发送' : '↓ 接收'} · ${timeText(f.at)} · opcode ${f.opcode}`)
              .fontSize(12).fontColor(BLUE).width('100%')
            this.codeBlock(f.opcode === 1 ? (f.text || '空文本') : '非文本帧，仅显示元数据')
          }.padding(10).width('100%').backgroundColor(ImmersiveStyles.inputBg()).borderRadius(12)
        }, (f: FramePreview, i: number) => `${this.framePage}-${i}-${f.at}`)
        if (this.current.frames.length > 8) {
          Row({ space: 8 }) {
            DetailPill({ label: '上一页', active: false, onTap: () => { this.framePage = Math.max(0, this.framePage - 1); } })
            Text(`${this.framePage + 1} / ${Math.ceil(this.current.frames.length / 8)}`).fontSize(13)
            DetailPill({ label: '下一页', active: false, onTap: () => {
              if ((this.framePage + 1) * 8 < this.current.frames.length) this.framePage++;
            } })
          }
        }
      }.width('100%').padding(14)
    }
  }

  @Builder
  private summaryCard() {
    GlassCard() {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Text(this.current.method).fontSize(15).fontWeight(FontWeight.Bold).fontColor(BLUE).maxLines(1)
          Text(this.current.status ? String(this.current.status) : '—').fontWeight(FontWeight.Bold)
            .fontSize(15).fontColor(this.current.status >= 400 ? '#D94844' : INK)
          Blank()
          Text(`${this.current.source} · ${timeText(this.current.time)}`).fontSize(11).fontColor(SUB).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '60%' })
        }.width('100%')
        Text(this.current.url || this.current.host || '地址已隐藏').fontSize(14).lineHeight(21).fontColor(INK)
          .wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.InApp).width('100%')
        Row() {
          this.metric('总耗时', `${this.current.duration} ms`)
          this.metric('上传', sizeText(this.current.uploaded))
          this.metric('下载', sizeText(this.current.downloaded))
        }.width('100%').justifyContent(FlexAlign.SpaceBetween).backgroundColor(ImmersiveStyles.inputBg())
        .padding({ top: 10, bottom: 10 }).borderRadius(14)
        if (this.current.protocol) {
          Text(`协议 · ${this.current.protocol}`).fontSize(13).fontColor(SUB).width('100%')
        }
        this.phase('地址解析', this.current.dnsMs)
        this.phase('建立连接', this.current.connectMs)
        this.phase(this.current.source === 'HAR' ? '等待响应' : '发起至响应头', this.current.waitMs)
        this.phase('接收响应', this.current.receiveMs)
        if (this.current.error) {
          Text(this.current.error).fontColor('#D94844').fontSize(13).width('100%')
        }
        if (this.current.method === 'CONNECT') {
          Text('HTTPS 隧道仅显示连接信息，无法查看加密内容。').fontSize(13).fontColor(SUB).width('100%')
        } else if (this.current.protocol !== 'WS' && this.current.protocol !== 'WSS' && !this.current.frames.length) {
          Row() {
            GlassButton({ label: '复制脱敏 cURL', fontSize: 13, fillWidth: true, onAction: () => { this.copyCurl(); } }).width('49%')
            GlassButton({ label: '编辑重发', fontSize: 13, fillWidth: true, bgColor: ACTIVE, textColor: WHITE, strokeWidth: 0,
              onAction: () => { this.startEdit(); } }).width('49%')
          }.width('100%').justifyContent(FlexAlign.SpaceBetween)
        }
      }.width('100%').padding(14)
    }
  }

  @Builder
  private codeBlock(value: string) {
    Text(value).width('100%').fontSize(12).lineHeight(19).fontColor(INK).fontFamily('monospace')
      .copyOption(CopyOptions.InApp).wordBreak(WordBreak.BREAK_ALL)
  }

  @Builder
  private tree() {
    ForEach(this.treeRows, (line: TreeLine) => {
      Row({ space: 5 }) {
        Text(line.branch ? (line.open ? '▾' : '▸') : '·').fontSize(14).fontColor(SUB)
        Text(line.label).fontSize(13).fontColor(BLUE).maxLines(3).constraintSize({ maxWidth: '45%' })
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(line.value).fontSize(13).fontColor(INK).layoutWeight(1).wordBreak(WordBreak.BREAK_ALL)
      }.width('100%').padding({ left: line.level * 10 }).constraintSize({ minHeight: 26 })
      .onClick(() => {
        if (!line.branch) return;
        this.view.toggle(line.index);
        this.treeRows = this.view.lines;
      })
    }, (line: TreeLine) => `${line.index}:${line.open}:${line.label}:${line.value}`)
    if (this.view.limited) {
      Text('树形展示已达上限，请切换至格式化查看。').fontSize(12).fontColor(SUB)
    }
  }

  private pageCount(): number {
    if (this.mode === 'Hex') return Math.ceil(this.view.bytes.length / 512);
    const text = this.mode === '格式化' ? this.view.pretty : this.view.raw;
    return Math.ceil(text.length / 4096);
  }

  private pageText(): string {
    if (this.mode === 'Hex') return this.view.hex(this.page);
    const text = this.mode === '格式化' ? this.view.pretty : this.view.raw;
    return text.slice(this.page * 4096, (this.page + 1) * 4096);
  }

  @Builder
  private bodyContent() {
    if (!this.view.raw) {
      Text('没有可预览的正文').fontSize(13).fontColor(SUB).padding(16)
    } else {
      Scroll() {
        Row({ space: 6 }) {
          if (this.view.imageUri) {
            DetailPill({ label: '图片', active: this.mode === '图片', onTap: () => { this.mode = '图片'; this.page = 0; } })
          }
          if (this.view.pretty) {
            DetailPill({ label: '树', active: this.mode === '树', onTap: () => { this.mode = '树'; this.page = 0; } })
            DetailPill({ label: '格式化', active: this.mode === '格式化', onTap: () => { this.mode = '格式化'; this.page = 0; } })
          }
          DetailPill({ label: '原文', active: this.mode === '原文', onTap: () => { this.mode = '原文'; this.page = 0; } })
          if (this.view.bytes.length) {
            DetailPill({ label: 'Hex', active: this.mode === 'Hex', onTap: () => { this.mode = 'Hex'; this.page = 0; } })
          }
        }
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
      if (this.mode === '图片') {
        if (this.imageFailed) {
          Text('图片不完整或格式不支持').fontSize(13).fontColor(SUB)
        } else {
          Image(this.view.imageUri).width('100%').height(240).objectFit(ImageFit.Contain)
            .onError(() => { this.imageFailed = true; })
        }
      } else if (this.mode === '树') {
        this.tree()
      } else {
        if (this.pageCount() > 1) {
          Row() {
            Text('上一页').fontColor(this.page ? BLUE : SUB).onClick(() => { if (this.page) this.page--; })
            Text(`${this.page + 1} / ${this.pageCount()}`).fontSize(12).fontColor(SUB)
            Text('下一页').fontColor(this.page + 1 < this.pageCount() ? BLUE : SUB)
              .onClick(() => { if (this.page + 1 < this.pageCount()) this.page++; })
          }.width('100%').height(36).justifyContent(FlexAlign.SpaceBetween)
        }
        this.codeBlock(this.pageText())
      }
    }
  }

  @Builder
  private messageCard() {
    GlassCard() {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          DetailPill({ label: '请求', active: !this.isResponse, onTap: () => { this.showSide(false); } })
          DetailPill({ label: '响应', active: this.isResponse, onTap: () => { this.showSide(true); } })
          Blank()
          Text(this.current.truncated ? '预览已截断或省略' : '脱敏预览').fontSize(11).fontColor(SUB)
        }.width('100%')
        Row() {
          Text(this.isResponse ? '响应头' : '请求头').fontSize(15).fontWeight(FontWeight.Medium).fontColor(INK)
          Blank()
          Text(this.headersOpen ? '收起  ▴' : '展开  ▾').fontSize(13).fontColor(BLUE)
        }.width('100%').height(36).onClick(() => { this.headersOpen = !this.headersOpen; })
        if (this.headersOpen) {
          this.codeBlock(this.headers() || '无可见头部')
        }
        Divider()
        Text('正文').fontSize(15).fontWeight(FontWeight.Medium).fontColor(INK).width('100%')
        this.bodyContent()
      }.width('100%').padding(14)
    }
  }

  @Builder
  private editor() {
    GlassCard() {
      Column({ space: 14 }) {
        Text('仅限自有测试接口').fontSize(17).fontWeight(FontWeight.Medium).fontColor(INK).width('100%')
        Text('仅预填站点和支持的方法。请手填路径和测试数据，不继承查询参数、凭据、请求头或正文。')
          .fontSize(13).lineHeight(20).fontColor(SUB).width('100%')
        Scroll() {
          Row({ space: 6 }) {
            ForEach(METHODS, (method: http.RequestMethod, i: number) => {
              DetailPill({ label: method, active: this.methodIndex === i, onTap: () => { this.methodIndex = i; } })
            }, (method: http.RequestMethod, i: number) => `${method}:${this.methodIndex === i}`)
          }
        }.scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start)
        TextArea({ text: this.address, placeholder: 'https://example.com/api/test' })
          .fontSize(14).fontColor(INK).padding(12).width('100%').height(90).maxLength(4096)
          .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(ImmersiveStyles.inputRadius())
          .onChange((value: string) => { this.address = value; })
        Text('可选测试头 · 每行一项，仅支持 Accept、Accept-Language、Cache-Control、If-None-Match、If-Modified-Since、X-Request-ID、X-Test-*，勿填凭据。')
          .fontSize(12).lineHeight(18).fontColor(SUB).width('100%')
        TextArea({ text: this.customHeaders, placeholder: 'Accept: application/json\nX-Test-Case: preview' })
          .fontSize(14).fontColor(INK).padding(12).width('100%').height(96).maxLength(4096)
          .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(ImmersiveStyles.inputRadius())
          .onChange((value: string) => { this.customHeaders = value; })
        if (this.hasPayload()) {
          Row({ space: 6 }) {
            Text('正文').fontSize(14).fontColor(SUB)
            DetailPill({ label: 'JSON', active: this.typeIndex === 0, onTap: () => { this.typeIndex = 0; } })
            DetailPill({ label: '文本', active: this.typeIndex === 1, onTap: () => { this.typeIndex = 1; } })
            DetailPill({ label: '表单', active: this.typeIndex === 2, onTap: () => { this.typeIndex = 2; } })
          }.width('100%')
          TextArea({ text: this.payload, placeholder: BODY_HINTS[this.typeIndex] }).width('100%').height(180)
            .fontSize(14).fontColor(INK).padding(12).maxLength(16384)
            .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(ImmersiveStyles.inputRadius())
            .onChange((value: string) => { this.payload = value; })
        }
        if (deviceInfo.sdkApiVersion < 23) {
          Text('当前系统不能禁用自动重定向，发送需 API 23 或更高版本。').fontSize(13).fontColor(SUB)
        } else {
          GlassButton({ label: this.sending ? '正在发送…' : '核对并发送', bgColor: ACTIVE, textColor: WHITE,
            strokeWidth: 0, fillWidth: true, isEnabled: !this.sending && !!this.address.trim(),
            onAction: () => { this.confirmSend(); } }).width('100%')
        }
      }.padding(16).width('100%').enabled(!this.sending)
    }
  }

  build() {
    Column() {
      Row() {
        GlassBackButton({ diameter: 44, ink: BLUE }).accessibilityText('返回').onClick(() => {
          if (this.editing && !this.sending && this.current.url) {
            this.editing = false;
            this.payload = '';
            this.address = '';
          } else this.onBack();
        })
        Blank()
        Text(this.editing ? (this.current.url ? '编辑重发' : '接口调试') : '会话详情')
          .fontSize(18).fontColor(INK).fontWeight(FontWeight.Bold)
        Blank()
        Blank().width(44)
      }.width('100%').height(54).padding({ left: 16, right: 16 })
      Scroll(this.scrollCtl) {
        Column({ space: 12 }) {
          if (this.editing) {
            this.editor()
          } else {
            this.summaryCard()
            if (this.current.frames.length > 0) {
              this.framesCard()
            }
            if (this.current.method !== 'CONNECT') {
              this.messageCard()
            }
          }
        }.width('100%').padding({ left: 12, right: 12, bottom: 28 })
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Auto)
    }.width('100%').height('100%')
  }
}
