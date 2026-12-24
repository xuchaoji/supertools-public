import { CpamcClient } from '../utils/CpamcClient';

interface CpaMapping {
  upstream: string;
  alias: string;
  members: number;
  enabled: number;
}

interface CpaGroup {
  id: string;
  family: string;
  title: string;
  state: string;
  members: number;
  enabled: number;
  compatible: boolean;
  models: CpaMapping[];
}

// Only project display fields. Never attach the config or a member object to a view model.
function displayLabel(value: Object | undefined): string {
  if (typeof value !== 'string') return '';
  const name = value.trim();
  if (!name) return '';
  if (!/^[a-zA-Z0-9_\u4e00-\u9fff][a-zA-Z0-9_\u4e00-\u9fff .()+\-/]{0,95}$/.test(name) ||
    /\/\/|(?:^|[ /])(?:sk-|AIza|ghp_|eyJ|Bearer |token-|key-|api-key|authorization)|[a-z0-9_-]{32,}|\d{9,}|\.[a-z]{2,}(?:\/|$)/i.test(name)) {
    return '已隐藏';
  }
  return name;
}

function addMappings(table: Map<string, CpaMapping>, models: Object | undefined, enabled: boolean): void {
  if (!Array.isArray(models)) return;
  const seen = new Set<string>();
  for (const model of models as Object[]) {
    if (!model) continue;
    const fields = model as Record<string, Object>;
    const upstream = displayLabel(typeof model === 'string' ? model : fields['name']);
    if (!upstream) continue;
    const alias = typeof model === 'string' ? '' : displayLabel(fields['alias']);
    const id = upstream + '|' + alias;
    if (seen.has(id)) continue;
    seen.add(id);
    const entry: CpaMapping = table.get(id) ?? { upstream: upstream, alias: alias, members: 0, enabled: 0 };
    entry.members++;
    if (enabled) entry.enabled++;
    table.set(id, entry);
  }
}

// Mirrors CPAMC providers.ts / nativeDisabled.ts: an explicit [] clears inherited rules.
function projectGroup(group: Record<string, Object>, family: string, position: number): CpaGroup {
  const compatible = family === 'openai-compatibility';
  const entries = group['keys'] as Record<string, Object>[];
  if (!Array.isArray(entries)) throw new Error('Invalid group');
  const table = new Map<string, CpaMapping>();
  let enabled = 0;
  let state = '';
  if (compatible) {
    const off = group['disabled'] === true;
    enabled = off ? 0 : entries.length;
    state = off ? '已停用' : '已启用';
    addMappings(table, group['models'], !off);
  } else {
    for (const entry of entries) {
      if (!entry || typeof entry !== 'object') throw new Error('Invalid member');
      const rules = Array.isArray(entry['excluded-models']) ? entry['excluded-models'] : group['excluded-models'];
      const off = Array.isArray(rules) && (rules as Object[]).some((rule: Object): boolean => {
        return typeof rule === 'string' && rule.trim() === '*';
      });
      if (!off) enabled++;
      addMappings(table, Array.isArray(entry['models']) ? entry['models'] : group['models'], !off);
    }
    if (entries.length === 0) addMappings(table, group['models'], false);
    state = entries.length === 0 ? '无成员' : enabled === 0 ? '已停用' : enabled < entries.length ? '部分启用' : '已启用';
  }
  const name = displayLabel(group['name']);
  const kind = compatible ? 'OpenAI 兼容' : family === 'xai' ? 'xAI' : family.charAt(0).toUpperCase() + family.slice(1);
  return {
    id: `${family}-${position}`, family: kind, title: name && name !== '已隐藏' ? name : `${kind} #${position + 1}`,
    state: state, members: entries.length, enabled: enabled, compatible: compatible, models: Array.from(table.values())
  };
}

function projectConfig(config: Object): CpaGroup[] {
  const api = (config as Record<string, Object>)['api-keys'] as Record<string, Object>;
  if (api === undefined) return [];
  if (!api || typeof api !== 'object' || Array.isArray(api)) throw new Error('Invalid config');
  const groups: CpaGroup[] = [];
  const families: string[] = ['openai-compatibility', 'codex', 'claude', 'gemini', 'interactions', 'vertex', 'xai', 'meta'];
  for (const family of families) {
    const source = api[family] as Record<string, Object>[];
    if (source === undefined) continue;
    if (!Array.isArray(source)) throw new Error('Invalid family');
    source.forEach((group: Record<string, Object>, i: number) => {
      groups.push(projectGroup(group, family, i));
    });
  }
  return groups;
}

@Component
export struct CpaProviders {
  client!: CpamcClient;
  @State private groups: CpaGroup[] = [];
  @State private loading: boolean = false;
  @State private failed: boolean = false;
  @State private search: string = '';
  @State private expanded: string = '';
  @State private groupLimit: number = 20;
  @State private modelLimit: number = 24;
  @State private restricted: boolean = false;
  private sequence: number = 0;

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    this.sequence++;
  }

  private async load(): Promise<void> {
    const seq = ++this.sequence;
    this.loading = true;
    this.failed = false;
    this.expanded = '';
    this.groups = [];
    this.groupLimit = 20;
    try {
      const rows = projectConfig(await this.client.request('/config'));
      if (seq === this.sequence) this.groups = rows;
    } catch {
      if (seq === this.sequence) this.failed = true;
    } finally {
      if (seq === this.sequence) this.loading = false;
    }
  }

  private matches(group: CpaGroup): CpaMapping[] {
    const q = this.search.trim().toLowerCase();
    if (!q || `${group.title} ${group.family}`.toLowerCase().includes(q)) return group.models;
    return group.models.filter((item: CpaMapping) => `${item.upstream} ${item.alias}`.toLowerCase().includes(q));
  }

  private visible(): CpaGroup[] {
    const q = this.search.trim().toLowerCase();
    return this.groups.filter((group: CpaGroup) => {
      if (this.restricted && group.state === '已启用') return false;
      return !q || `${group.title} ${group.family}`.toLowerCase().includes(q) || this.matches(group).length > 0;
    });
  }

  @Builder
  private mapping(item: CpaMapping, group: CpaGroup) {
    Column({ space: 5 }) {
      Text(item.alias || item.upstream).fontSize(15).fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary')).wordBreak(WordBreak.BREAK_ALL)
      if (item.alias && item.alias !== item.upstream) {
        Text('上游  ' + item.upstream).fontSize(13).wordBreak(WordBreak.BREAK_ALL).fontColor($r('sys.color.font_secondary'))
      }
      if (!group.compatible && group.members > 0) {
        Text(`关联 ${item.members} 个成员 · 其中 ${item.enabled} 个已启用`).fontSize(12)
          .fontColor($r('sys.color.font_secondary'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(12).borderRadius(12).backgroundColor('#0C246BFD')
  }

  @Builder
  private groupCard(group: CpaGroup) {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Column({ space: 6 }) {
          Text(group.title).fontSize(17).fontWeight(FontWeight.Medium).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor($r('sys.color.font_primary'))
          Text(`${group.family} · ${group.members} 个成员 · ${group.models.length} 条映射`)
            .fontColor($r('sys.color.font_secondary')).fontSize(13)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Text(group.state).fontSize(12).fontWeight(FontWeight.Medium)
          .fontColor(group.state === '已启用' ? '#246BFD' : $r('sys.color.font_secondary'))
          .padding({ left: 9, right: 9, top: 5, bottom: 5 }).backgroundColor('#14246BFD').borderRadius(14)
      }.width('100%')
      Button(this.expanded === group.id ? '收起详情' : '查看模型映射').buttonStyle(ButtonStyleMode.TEXTUAL)
        .fontColor('#246BFD').fontSize(14).height(36).width('100%').backgroundColor('#10246BFD')
        .onClick(() => {
          this.expanded = this.expanded === group.id ? '' : group.id;
          this.modelLimit = 24;
        })
      if (this.expanded === group.id) {
        if (!group.compatible) {
          Text(group.members ? `启用 ${group.enabled} · 停用 ${group.members - group.enabled} · 已合并成员映射` : '以下为分组默认配置')
            .fontSize(13).fontColor($r('sys.color.font_secondary'))
        }
        if (!group.models.length) {
          Text('未显式配置模型映射，不代表没有可用模型。').fontSize(14).fontColor($r('sys.color.font_secondary'))
        } else {
          ForEach(this.matches(group).slice(0, this.modelLimit), (item: CpaMapping) => {
            this.mapping(item, group)
          }, (item: CpaMapping) => `${item.upstream}|${item.alias}|${item.members}|${item.enabled}`)
          if (this.matches(group).length > this.modelLimit) {
            Button('查看更多模型').fontColor('#246BFD').buttonStyle(ButtonStyleMode.TEXTUAL)
              .onClick(() => { this.modelLimit += 24; })
          }
        }
      }
    }.alignItems(HorizontalAlign.Start).padding(16).width('100%').borderRadius(18)
    .backgroundColor($r('sys.color.comp_background_primary'))
  }

  build() {
    Column({ space: 16 }) {
      Column({ space: 12 }) {
        Row() {
          Text('服务商与映射').fontSize(19).fontWeight(FontWeight.Bold).fontColor($r('sys.color.font_primary'))
          Blank()
          if (this.loading) {
            LoadingProgress().width(24).height(24).color('#246BFD')
          } else {
            Button(this.failed ? '重试' : '刷新').buttonStyle(ButtonStyleMode.TEXTUAL).fontColor('#246BFD')
              .onClick(() => this.load())
          }
        }.width('100%')
        if (this.failed) {
          Text('读取配置失败，请检查管理权限与网络后重试。').fontSize(14).fontColor($r('sys.color.font_secondary'))
        } else if (!this.loading && this.groups.length === 0) {
          Text('未配置 API 服务商分组，OAuth 账户请在凭据中查看。').fontSize(14).fontColor($r('sys.color.font_secondary'))
        } else if (!this.loading) {
          Text('仅反映 API 分组的配置状态，不代表实时连通性或额度。').fontSize(13)
            .fontColor($r('sys.color.font_secondary')).lineHeight(20)
          Search({ placeholder: '搜索服务商、上游模型或别名', value: this.search })
            .onChange((value: string) => { this.search = value; this.modelLimit = 24; this.groupLimit = 20; })
          Row({ space: 8 }) {
            Text(`显示 ${this.visible().length} / ${this.groups.length} 组`).fontSize(13).fontColor($r('sys.color.font_secondary'))
            Blank()
            Text('仅看停用或不完整').fontSize(13).fontColor($r('sys.color.font_primary'))
            Toggle({ type: ToggleType.Switch, isOn: this.restricted }).selectedColor('#246BFD')
              .onChange((value: boolean) => { this.restricted = value; this.groupLimit = 20; })
          }.width('100%')
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(18)
      .backgroundColor($r('sys.color.comp_background_primary'))
      if (this.groups.length && !this.visible().length) {
        Text('没有匹配的分组').fontSize(14).fontColor($r('sys.color.font_secondary')).padding(16)
      }
      ForEach(this.visible().slice(0, this.groupLimit), (group: CpaGroup) => {
        this.groupCard(group)
      }, (group: CpaGroup) => `${this.sequence}-${group.id}`)
      if (this.visible().length > this.groupLimit) {
        Button('加载更多分组').buttonStyle(ButtonStyleMode.TEXTUAL).fontColor('#246BFD')
          .onClick(() => { this.groupLimit += 20; })
      }
    }.width('100%')
  }
}
