import { CpaAction, CpaSearch } from './CpaControls';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { GlassCard } from './GlassCard';
import { CpamcClient } from '../utils/CpamcClient';

interface LogReply {
  lines?: string[];
}

interface LogSummary {
  time: string;
  level: string;
  status: number;
  method: string;
  route: string;
  duration: string;
}

// Only these fixed labels can originate from a URL. Never return a URL segment, ID or query.
function routeGroup(path: string): string {
  if (/^\/v8\/management(?:[/?"]|$)/.test(path)) return '管理接口';
  if (/^\/v1\/chat\/completions[?"/]/.test(path)) return 'Chat Completions';
  if (/^\/v1\/responses[?"/]/.test(path)) return 'Responses';
  if (/^\/v1\/messages[?"/]/.test(path)) return 'Messages';
  if (/^\/v1\/images\//.test(path)) return '图像';
  if (/^\/v1\/models[?"/]/.test(path)) return '模型列表';
  if (/^\/v1beta\/models\//.test(path)) return 'Gemini';
  if (/^\/v1\/embeddings[?"/]/.test(path)) return '向量';
  return '其他请求';
}

// CLIProxyAPI LogFormatter + GinLogFormatter. Unknown continuations are deliberately skipped.
function summarizeLog(line: string): LogSummary | undefined {
  if (typeof line !== 'string') return undefined;
  const prefix = line.slice(0, 512);
  const head = /^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\] \[[^\]\r\n]{0,96}\] \[(info|warn|error|debug|trace|fatal|panic) *\] (?:\[[^\]\r\n]{1,100}\] )?/.exec(prefix);
  if (!head) return undefined;
  const message = prefix.slice(head[0].length);
  const req = /^([1-5]\d\d) *\| *((?:\d{1,5}h)?(?:\d{1,2}m)?\d{1,6}(?:\.\d{1,9})?(?:ns|µs|ms|s)) *\|[^|\r\n]{0,96}\| *(GET|POST|PUT|PATCH|DELETE|OPTIONS|HEAD|CONNECT|TRACE) +"/.exec(message);
  return {
    time: head[1], level: head[2].toUpperCase(), status: req ? Number(req[1]) : 0,
    method: req ? req[3] : '', route: req ? routeGroup(message.slice(req[0].length)) : '服务事件',
    duration: req ? req[2] : ''
  };
}

function projectLogs(data: LogReply): LogSummary[] {
  if (!Array.isArray(data.lines)) throw new Error('日志格式不支持');
  const items: LogSummary[] = [];
  for (let i = data.lines.length - 1; i >= Math.max(0, data.lines.length - 300); i--) {
    const item = summarizeLog(data.lines[i]);
    if (item) items.push(item);
  }
  return items;
}

function isAlert(item: LogSummary): boolean {
  return item.status >= 400 || ['WARN', 'ERROR', 'PANIC', 'FATAL'].includes(item.level);
}

@Component
export struct CpaLogs {
  client!: CpamcClient;
  @State private items: LogSummary[] = [];
  @State private pending: boolean = false;
  @State private failure: boolean = false;
  @State private keyword: string = '';
  @State private selected: number = 0;
  @State private visibleCount: number = 20;
  @State private received: number = 0;
  private generation: number = 0;

  aboutToAppear(): void {
    this.refresh();
  }

  aboutToDisappear(): void {
    this.generation++;
    this.pending = false;
    this.items = [];
    this.keyword = '';
  }

  private async refresh(): Promise<void> {
    if (this.pending) return;
    const current = ++this.generation;
    this.pending = true;
    this.failure = false;
    try {
      const reply = await this.client.request('/observability/logs?limit=300') as LogReply;
      if (current !== this.generation) return;
      this.items = projectLogs(reply);
      this.received = reply.lines ? Math.min(reply.lines.length, 300) : 0;
      this.visibleCount = 20;
    } catch {
      if (current !== this.generation) return;
      this.items = [];
      this.received = 0;
      this.failure = true;
    } finally {
      if (current === this.generation) this.pending = false;
    }
  }

  private matches(item: LogSummary, id: number): boolean {
    if (id === 1) return item.status >= 200 && item.status < 300;
    if (id === 2) return item.status >= 400 && item.status < 500;
    if (id === 3) return item.status >= 500;
    if (id === 4) return isAlert(item);
    if (id === 5) return item.status > 0;
    return true;
  }

  private filtered(): LogSummary[] {
    const q = this.keyword.trim().toLowerCase();
    return this.items.filter((item: LogSummary) => this.matches(item, this.selected) &&
      `${item.time} ${item.level} ${item.status || ''} ${item.method} ${item.route} ${item.duration}`.toLowerCase().includes(q));
  }

  @Builder
  private counter(label: string, id: number) {
    Column({ space: 4 }) {
      Text(`${this.items.filter((row: LogSummary) => this.matches(row, id)).length}`)
        .fontSize(20).fontWeight(FontWeight.Bold)
        .fontColor(this.selected === id ? Color.White : $r('sys.color.font_primary'))
      Text(label).fontSize(12).fontColor(this.selected === id ? Color.White : $r('sys.color.font_secondary'))
    }.layoutWeight(1).padding({ top: 10, bottom: 10 }).borderRadius(12)
    .backgroundColor(this.selected === id ? $r('sys.color.comp_background_emphasize') : ImmersiveStyles.inputBg())
    .onClick(() => { this.selected = id; this.visibleCount = 20; })
  }

  @Builder
  private entry(item: LogSummary) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(item.status ? `${item.status}` : item.level).fontSize(14).fontWeight(FontWeight.Bold)
          .fontColor(isAlert(item) ? $r('sys.color.font_primary') : $r('sys.color.font_emphasize'))
          .padding({ top: 4, bottom: 4, left: 8, right: 8 }).borderRadius(8)
          .backgroundColor(isAlert(item) ? '#34FF9500' : '#15246BFD')
        Text(item.status ? `${item.method} · ${item.route}` : item.route)
          .layoutWeight(1).fontSize(14).fontColor($r('sys.color.font_primary'))
        if (item.duration) {
          Text(item.duration).fontSize(13).fontColor($r('sys.color.font_secondary'))
        }
      }.width('100%')
      Text(item.status ? `${item.time}  ·  ${item.level}` : item.time)
        .fontSize(12).fontColor($r('sys.color.font_secondary'))
    }.alignItems(HorizontalAlign.Start).width('100%').padding({ top: 12, bottom: 12 })
  }

  build() {
    GlassCard() {
      Column({ space: 14 }) {
        Row() {
          Text('日志诊断').fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('sys.color.font_primary'))
          Blank()
          if (this.pending) {
            LoadingProgress().width(24).height(24).color($r('sys.color.font_emphasize'))
          } else {
            CpaAction({ label: this.failure ? '重试' : '刷新', onAction: () => this.refresh() })
          }
        }.width('100%')
        if (this.failure) {
          Text('无法读取日志，请检查管理权限、连接及服务端是否已开启文件日志。')
            .fontSize(14).lineHeight(21).fontColor($r('sys.color.font_primary'))
        } else if (this.items.length > 0) {
          Text(`最近 ${this.received} 行中识别 ${this.items.length} 条，按服务器时间倒序。统计仅含本次样本。`)
            .fontSize(13).fontColor($r('sys.color.font_secondary'))
          Row({ space: 8 }) {
            this.counter('全部', 0)
            this.counter('请求', 5)
            this.counter('告警', 4)
          }.width('100%')
          Row({ space: 8 }) {
            this.counter('2xx', 1)
            this.counter('4xx', 2)
            this.counter('5xx', 3)
          }.width('100%')
          CpaSearch({ hint: '状态码、级别、时间或接口分类', value: this.keyword,
            onEdit: (value: string) => { this.keyword = value; this.visibleCount = 20; } })
          Text(`匹配 ${this.filtered().length} 条`).fontSize(13).fontColor($r('sys.color.font_secondary'))
          Column() {
            ForEach(this.filtered().slice(0, this.visibleCount), (item: LogSummary) => {
              Divider()
              this.entry(item)
            }, (item: LogSummary, index: number) => `${index}:${JSON.stringify(item)}`)
          }.width('100%')
          if (this.filtered().length > this.visibleCount) {
            CpaAction({ label: '显示更多', wide: true, onAction: () => { this.visibleCount += 20; } })
          }
        } else if (!this.pending) {
          Text(this.received ? '未识别出标准日志格式，已隐藏原文。' : '暂无日志，请确认服务端已启用文件日志。')
            .fontSize(14).fontColor($r('sys.color.font_secondary'))
        }
        Text('仅读取最近 300 行，显示分类摘要，不展示原文、地址、参数或请求标识。')
          .fontSize(12).lineHeight(18).fontColor($r('sys.color.font_secondary'))
      }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
    }
  }
}
