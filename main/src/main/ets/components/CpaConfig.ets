import { CpamcClient } from '../utils/CpamcClient';
import { GlassCard } from './GlassCard';

const ROUTING: string = 'routing';
const LOGS: string = 'logs';

interface SettingSpec {
  group: string;
  path: string;
  title: string;
  hint: string;
  values: string[];
  labels: string[];
}

// values are JSON scalars, not v0's { value: ... } wrapper.
const SETTINGS: SettingSpec[] = [
  { group: ROUTING, path: 'strategy', title: '分配策略',
    hint: '轮询均摊请求；加权轮询按凭据权重分配；优先填满会集中使用排在前面的凭据。',
    values: ['"round-robin"', '"weighted-round-robin"', '"fill-first"'], labels: ['轮询', '加权轮询', '优先填满'] },
  { group: ROUTING, path: 'session-affinity', title: '会话亲和',
    hint: '尽量让同一会话复用同一凭据，便于命中上游缓存。',
    values: ['false', 'true'], labels: ['关闭', '开启'] },
  { group: ROUTING, path: 'retry/request-retry', title: '额外重试轮数',
    hint: '首轮失败后追加的轮数。增加重试可能延长响应时间。',
    values: ['0', '1', '2', '3', '5'], labels: ['不追加', '1', '2', '3', '5'] },
  { group: ROUTING, path: 'retry/max-retry-credentials', title: '每轮凭据上限',
    hint: '限制每轮可尝试的不同凭据数量。不限时可使用所有可用凭据。',
    values: ['0', '1', '2', '3', '5'], labels: ['不限', '1', '2', '3', '5'] },
  { group: ROUTING, path: 'retry/max-retry-interval', title: '最长冷却等待',
    hint: '重试轮次之间最多等待多久。不等待不等于关闭重试。',
    values: ['0', '5', '15', '30', '60'], labels: ['不等待', '5 秒', '15 秒', '30 秒', '60 秒'] },
  { group: LOGS, path: 'logging-to-file', title: '写入日志文件',
    hint: '开启后将在服务器磁盘保留运行日志，请留意存储空间及文件访问权限。',
    values: ['false', 'true'], labels: ['关闭', '开启'] },
  { group: LOGS, path: 'request-log', title: '记录请求详情',
    hint: '请求与响应可能包含对话、凭据等敏感信息，仅建议排障时短期开启。',
    values: ['false', 'true'], labels: ['关闭', '开启'] }
];

function sectionData(group: string, config: Record<string, Object>): Object {
  const obs = config['observability'] as Record<string, Object>;
  const node = group === ROUTING ? config['routing'] : obs?.['logs'];
  if (node === undefined) return {} as Record<string, Object>;
  return node;
}

function settingPatch(spec: SettingSpec, encoded: string): Record<string, Object> {
  const path = spec.path.split('/');
  const leaf: Record<string, Object> = {};
  leaf[path[path.length - 1]] = JSON.parse(encoded) as Object;
  const result: Record<string, Object> = {};
  const nested: Record<string, Object> = {};
  if (spec.group === LOGS) {
    nested['logs'] = leaf;
    result['observability'] = nested;
  } else if (path.length === 2) {
    nested['retry'] = leaf;
    result['routing'] = nested;
  } else {
    result['routing'] = leaf;
  }
  return result;
}

function strategy(raw: string): string {
  const key = raw.trim().toLowerCase().replace(/[\s_-]/g, '');
  if (['wrr', 'weightedroundrobin'].includes(key)) return '"weighted-round-robin"';
  if (['ff', 'fillfirst'].includes(key)) return '"fill-first"';
  if (['rr', 'roundrobin', ''].includes(key)) return '"round-robin"';
  return 'invalid';
}

// Keep only the known scalar settings. Unknown strings and unexpected types are never rendered.
function projectSettings(group: string, reply: Object): string[] {
  if (!reply || typeof reply !== 'object' || Array.isArray(reply)) throw new Error('配置格式不符');
  const root = reply as Record<string, Object>;
  const retry = root['retry'] as Record<string, Object>;
  return SETTINGS.map((spec: SettingSpec): string => {
    if (spec.group !== group) return '';
    const path = spec.path.split('/');
    if (path.length > 1 && retry !== undefined && (!retry || typeof retry !== 'object' || Array.isArray(retry))) {
      return 'invalid';
    }
    const value = path.length === 1 ? root[path[0]] : retry?.[path[1]];
    if (spec.path === 'strategy' && typeof value === 'string') return strategy(value);
    if (value === undefined) return '';
    if (path.length > 1) return typeof value === 'number' && Number.isSafeInteger(value) ? `${value}` : 'invalid';
    if (typeof value !== 'string' && typeof value !== 'boolean') return 'invalid';
    const encoded = JSON.stringify(value);
    return spec.values.includes(encoded) ? encoded : 'invalid';
  });
}

function displaySetting(spec: SettingSpec, encoded: string): string {
  if (!encoded) return spec.path === 'strategy' ? '默认 · 轮询' : '使用服务默认值';
  if (encoded === 'invalid') return '暂不支持';
  const slot = spec.values.indexOf(encoded);
  return slot >= 0 ? spec.labels[slot] : `${encoded}${spec.path === 'retry/max-retry-interval' ? ' 秒' : ''}`;
}

@Component
export struct CpaConfig {
  client!: CpamcClient;
  routeMode: boolean = false;
  openRoute: () => void = () => {};
  @State private editable: boolean = false;
  @State private routing: string[] = [];
  @State private logs: string[] = [];
  @State private busy: boolean = false;
  @State private notice: string = '';
  @State private failed: boolean = false;
  private generation: number = 0;

  aboutToAppear(): void {
    this.refresh();
  }

  aboutToDisappear(): void {
    this.generation++;
  }

  private async readGroup(client: CpamcClient, group: string): Promise<string[]> {
    const snapshot = await client.configSnapshot();
    return projectSettings(group, sectionData(group, snapshot.data));
  }

  private setGroup(group: string, values: string[]): void {
    if (group === ROUTING) this.routing = values;
    else this.logs = values;
  }

  private async refresh(): Promise<void> {
    const ticket = ++this.generation;
    const client = this.client;
    this.busy = true;
    this.notice = '';
    this.failed = false;
    const group = this.routeMode ? ROUTING : LOGS;
    this.editable = false;
    try {
      const snapshot = await client.configSnapshot();
      if (ticket !== this.generation || client !== this.client) return;
      this.setGroup(group, projectSettings(group, sectionData(group, snapshot.data)));
      this.editable = !!snapshot.etag;
      if (!this.editable) this.notice = '当前只读：未收到配置版本 ETag，请检查反向代理。';
    } catch (e) {
      if (ticket !== this.generation || client !== this.client) return;
      this.setGroup(group, []);
      this.failed = true;
      this.notice = (e as Error).message;
    }
    this.busy = false;
  }

  private confirm(spec: SettingSpec, index: number, before: string, next: string): void {
    if (!this.editable || this.busy || before === next || before === 'invalid' || !spec.values.includes(next)) return;
    const ticket = this.generation;
    const client = this.client;
    this.getUIContext().showAlertDialog({
      title: `修改${spec.title}？`,
      message: `${displaySetting(spec, before)} → ${displaySetting(spec, next)}\n\n${spec.hint}\n此修改将影响整台服务器。`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '确认修改', action: () => {
        if (!this.busy && ticket === this.generation && client === this.client) this.save(spec, index, before, next);
      } }
    });
  }

  private async save(spec: SettingSpec, index: number, before: string, next: string): Promise<void> {
    const ticket = ++this.generation;
    const client = this.client;
    this.busy = true;
    this.notice = '';
    this.failed = false;
    let sent = false;
    try {
      const snapshot = await client.configSnapshot();
      const latest = projectSettings(spec.group, sectionData(spec.group, snapshot.data));
      if (ticket !== this.generation || client !== this.client) return;
      if (latest[index] !== before) {
        this.setGroup(spec.group, latest);
        this.failed = true;
        this.notice = `${spec.title}已被其他操作更改，已刷新，请重新确认。`;
        return;
      }
      sent = true;
      await client.patchConfig(settingPatch(spec, next), snapshot.etag);
      if (ticket !== this.generation || client !== this.client) return;
      const verified = await this.readGroup(client, spec.group);
      if (ticket !== this.generation || client !== this.client) return;
      this.setGroup(spec.group, verified);
      this.failed = verified[index] !== next;
      this.notice = this.failed ? '回读结果与预期不一致，请核对服务器配置。' : `${spec.title}已更新并核对`;
    } catch (e) {
      if (ticket !== this.generation || client !== this.client) return;
      this.failed = true;
      this.editable = false;
      this.notice = (sent ? '请刷新核对。' : '未提交修改。') + (e as Error).message;
    } finally {
      if (ticket === this.generation && client === this.client) this.busy = false;
    }
  }

  @Builder
  private field(spec: SettingSpec, index: number, current: string) {
    Column({ space: 8 }) {
      Divider().opacity(0.55)
      Row({ space: 8 }) {
        Text(spec.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('sys.color.font_primary')).layoutWeight(1)
        Text(displaySetting(spec, current)).fontSize(13).fontColor($r('sys.color.font_secondary'))
      }.width('100%').margin({ top: 5 })
      Text(spec.hint).fontSize(13).lineHeight(20).fontColor($r('sys.color.font_secondary'))
      if (spec.path === 'strategy') {
        ForEach(spec.values, (value: string, slot: number) => {
          Row({space: 12}) {
            Column({space: 4}) {
              Text(spec.labels[slot]).fontSize(16).fontWeight(FontWeight.Medium)
              Text(['依次轮换同优先级的可用凭据', '按权重分担请求，可在成员面板调节', '优先使用排在前面的可用凭据'][slot])
                .fontSize(13).fontColor($r('sys.color.font_secondary')).lineHeight(19)
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            if (value === current || (!current && slot === 0)) {
              Text('当前').fontColor('#246BFD').fontSize(13).fontWeight(FontWeight.Bold)
            }
          }.width('100%').padding(14).borderRadius(14)
            .backgroundColor(value === current || (!current && slot === 0) ? '#20246BFD' : '#118797AB')
            .enabled(this.editable && !this.busy && current !== 'invalid')
            .onClick(() => this.confirm(spec, index, current, value))
        }, (value: string) => value)
      } else if (current !== 'invalid') {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(spec.values, (value: string, slot: number) => {
            Button(spec.labels[slot]).fontSize(14).constraintSize({ minHeight: 36 })
              .padding({ left: 14, right: 14 }).margin({ right: 7, top: 4, bottom: 2 })
              .fontColor(value === current ? Color.White : $r('sys.color.font_primary'))
              .backgroundColor(value === current ? '#246BFD' : '#18246BFD')
              .onClick(() => this.confirm(spec, index, current, value))
          }, (value: string) => value)
        }.width('100%').enabled(!this.busy && this.editable)
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
  }

  @Builder
  private section(title: string, group: string, values: string[]) {
    Column({ space: 14 }) {
      Text(title).fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('sys.color.font_primary'))
      if (values.length) {
        ForEach(SETTINGS, (spec: SettingSpec, i: number) => {
          if (spec.group === group) {
            this.field(spec, i, values[i])
          }
        }, (spec: SettingSpec, i: number) => `${spec.path}:${values[i]}`)
      } else if (!this.busy) {
        Text('此分区未配置或暂时无法读取，请检查服务版本和访问权限。')
          .fontSize(14).lineHeight(21).fontColor($r('sys.color.font_secondary'))
        Button('重新读取').buttonStyle(ButtonStyleMode.TEXTUAL).fontSize(14).onClick(() => this.refresh())
      } else {
        LoadingProgress().width(22).height(22).color('#246BFD')
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(18)
    .backgroundColor($r('sys.color.comp_background_primary'))
  }

  build() {
    Column({ space: 16 }) {
      Row({ space: 10 }) {
        Column({ space: 5 }) {
          Text(this.routeMode ? '全局调度' : '服务设置').fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('sys.color.font_primary'))
          Text('逐项确认修改，保存后自动核对').fontSize(13).fontColor($r('sys.color.font_secondary'))
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        if (this.busy) {
          LoadingProgress().width(24).height(24).color('#246BFD')
        } else {
          Button('刷新').backgroundColor('#246BFD').fontColor(Color.White).fontSize(14).onClick(() => this.refresh())
        }
      }.width('100%')
      if (this.notice) {
        Text(this.notice).fontSize(14).fontColor($r('sys.color.font_primary')).width('100%').padding(14)
          .borderRadius(14).backgroundColor(this.failed ? '#24E58A00' : '#20246BFD')
      }
      if (this.routeMode) {
        GlassCard() { this.section('策略与重试', ROUTING, this.routing) }
      } else {
        Button('路由策略与成员权重   ›').width('100%').buttonStyle(ButtonStyleMode.NORMAL).onClick(() => this.openRoute())
        GlassCard() { this.section('日志记录', LOGS, this.logs) }
      }
    }.width('100%')
  }
}
