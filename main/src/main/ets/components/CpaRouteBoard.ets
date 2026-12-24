import { CpamcClient } from '../utils/CpamcClient';
import { RouteMember, RouteChange, RouteMembers } from '../utils/CpaRouteMembers';
import { GlassCard } from './GlassCard';

const PAGE_SIZE = 8;
const BLUE = '#246BFD';
const MUTED = $r('sys.color.font_secondary');
const INK = $r('sys.color.font_primary');

function weightLabel(value: number | null): string {
  return value === null ? '默认' : String(value);
}

// Missing = preserve the last draft; null = remove explicit weight, including zero.
function mergePlan(rows: RouteMember[], previous: RouteChange[], selection: string[],
  priority: number | undefined, weight: number | null | undefined): RouteChange[] {
  const old = new Map<string, RouteChange>();
  previous.forEach((c: RouteChange) => { old.set(c.id, c); });
  const plan: RouteChange[] = [];
  rows.forEach((row: RouteMember) => {
    const selected = selection.includes(row.id);
    const p = selected && priority !== undefined ? priority : old.get(row.id)?.priority;
    const w = selected && weight !== undefined ? weight : old.get(row.id)?.weight;
    const change: RouteChange = { id: row.id };
    if (row.canPriority && p !== undefined && p !== row.priority) change.priority = p;
    if (row.canWeight && w !== undefined && w !== row.weight) change.weight = w;
    if (change.priority !== undefined || change.weight !== undefined) plan.push(change);
  });
  return plan;
}

function difference(row: RouteMember, change: RouteChange): string {
  const pieces: string[] = [];
  if (change.priority !== undefined) pieces.push(`优先级 ${row.priority} → ${change.priority}`);
  if (change.weight !== undefined) pieces.push(`权重 ${weightLabel(row.weight)} → ${weightLabel(change.weight)}`);
  return pieces.join('   ·   ');
}

@Component
export struct CpaRouteBoard {
  client!: CpamcClient;
  onChanged: () => void = () => {};
  private service?: RouteMembers;
  private epoch: number = 0;
  @State private members: RouteMember[] = [];
  @State private families: string[] = [];
  @State private selected: string[] = [];
  @State private draft: RouteChange[] = [];
  @State private priority: string = '';
  @State private weight: string = '';
  @State private restore: boolean = false;
  @State private keyword: string = '';
  @State private family: string = '';
  @State private page: number = 0;
  @State private pending: boolean = false;
  @State private notice: string = '';
  @State private hint: string = '';
  @State private previewLimit: number = PAGE_SIZE;

  aboutToAppear(): void {
    this.service = new RouteMembers(this.client);
    this.reload();
  }

  aboutToDisappear(): void {
    this.epoch++;
    this.service = undefined;
  }

  private clearSelection(): void {
    this.priority = '';
    this.weight = '';
    this.restore = false;
    this.selected = [];
    this.hint = '';
  }

  private async reload(changes?: RouteChange[]): Promise<void> {
    const service = this.service;
    if (this.pending || !service) return;
    const ticket = ++this.epoch;
    this.pending = true;
    this.notice = '';
    let message = '';
    if (changes) {
      try {
        message = await service.apply(changes);
      } catch {
        message = '配置可能发生冲突，或有修改未确认。请核对回读值，勿直接重复提交。';
      }
      this.onChanged();
      if (ticket !== this.epoch) return;
    }
    this.clearSelection();
    this.draft = [];
    this.page = 0;
    this.previewLimit = PAGE_SIZE;
    try {
      const rows = await service.load();
      if (ticket !== this.epoch) return;
      this.members = rows.slice().sort((a: RouteMember, b: RouteMember) => b.priority - a.priority ||
        a.family.localeCompare(b.family) || a.group.localeCompare(b.group));
      const types = new Set<string>();
      rows.forEach((row: RouteMember) => { types.add(row.family); });
      this.families = Array.from(types.values());
      if (!types.has(this.family)) this.family = '';
      this.notice = message;
    } catch {
      if (ticket !== this.epoch) return;
      this.members = [];
      this.families = [];
      this.notice = (message ? message + '\n' : '') + '未能读取最新成员，请检查管理权限或网络后刷新。';
    } finally {
      if (ticket === this.epoch) this.pending = false;
    }
  }

  private confirm(write: boolean): void {
    if (this.pending || (write && !this.draft.length)) return;
    if (!write && !this.draft.length && !this.selected.length) {
      this.reload();
      return;
    }
    const ticket = this.epoch;
    const plan = this.draft.slice();
    this.getUIContext().showAlertDialog({
      title: write ? `提交 ${plan.length} 项路由修改？` : '放弃草稿并刷新？',
      message: write ? '所有分页的草稿都会提交，影响服务器后续请求。多个成员可能部分成功，请检查回读结果。' :
        '当前选择和未提交的修改将被清空，不会更改服务器。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: write ? '确认提交' : '刷新', action: () => {
        if (ticket === this.epoch) this.reload(write ? plan : undefined);
      } }
    });
  }

  private filtered(): RouteMember[] {
    const q = this.keyword.trim().toLowerCase();
    return this.members.filter((r: RouteMember) => (!this.family || this.family === r.family) &&
      (!q || `${r.title} ${r.group} ${r.family}`.toLowerCase().includes(q) ||
      r.models.some((model: string) => model.toLowerCase().includes(q))));
  }

  private visible(): RouteMember[] {
    return this.filtered().slice(this.page * PAGE_SIZE, (this.page + 1) * PAGE_SIZE);
  }

  private editable(): string[] {
    return this.visible().filter((r: RouteMember) => r.canWeight || r.canPriority).map((r: RouteMember) => r.id);
  }

  private applicable(isWeight: boolean): number {
    return this.members.filter((r: RouteMember) => this.selected.includes(r.id) && (isWeight ? r.canWeight : r.canPriority)).length;
  }

  private toggleRow(row: RouteMember): void {
    if (this.pending || !(row.canWeight || row.canPriority)) return;
    const next = this.selected.includes(row.id) ? this.selected.filter((s: string) => s !== row.id) : [...this.selected, row.id];
    this.clearSelection();
    this.selected = next;
    this.notice = '';
  }

  private stage(): void {
    const p = this.priority.trim();
    const w = this.weight.trim();
    if (p && !/^-?\d{1,5}$/.test(p)) {
      this.hint = '优先级请输入 −99999 至 99999 的整数。';
      return;
    }
    if (!this.restore && w && (!/^\d{1,7}$/.test(w) || Number(w) > 1000000)) {
      this.hint = '权重请输入 0 至 1000000 的整数。';
      return;
    }
    if (!p && !w && !this.restore) {
      this.hint = '请先填写要修改的值。';
      return;
    }
    this.draft = mergePlan(this.members, this.draft, this.selected,
      p ? Number(p) : undefined, this.restore ? null : w ? Number(w) : undefined);
    this.clearSelection();
    this.notice = this.draft.length ? '已加入草稿，尚未修改服务器。请在列表下方核对。' : '与当前配置一致，无待提交修改。';
  }

  private delta(r: RouteMember): string {
    const change = this.draft.find((c: RouteChange) => c.id === r.id);
    return change ? difference(r, change) : '';
  }

  private models(row: RouteMember): string {
    const q = this.keyword.trim().toLowerCase();
    const matching = row.models.filter((m: string) => m.toLowerCase().includes(q));
    const list = matching.length ? matching : row.models;
    return list.slice(0, 3).join('  ·  ') + (list.length > 3 ? `  +${list.length - 3}` : '');
  }

  @Builder
  private familyChip(name: string) {
    Text(name || '全部').fontSize(13).fontWeight(FontWeight.Medium).maxLines(1)
      .padding({left: 14, right: 14, top: 9, bottom: 9}).borderRadius(20)
      .fontColor(this.family === name ? Color.White : INK).backgroundColor(this.family === name ? BLUE : '#168397AC')
      .onClick(() => { this.family = name; this.page = 0; this.clearSelection(); })
  }

  @Builder
  private header() {
    GlassCard() {
      Column({space: 12}) {
        Row() {
          Text('成员调度').fontSize(19).fontWeight(FontWeight.Bold).fontColor(INK)
          Blank()
          if (this.pending) {
            LoadingProgress().width(24).height(24).color(BLUE)
          } else {
            Button('刷新成员').fontSize(14).buttonStyle(ButtonStyleMode.TEXTUAL).onClick(() => this.confirm(false))
          }
        }.width('100%')
        Text('优先级从高到低排列。加权轮询时，默认权重为 1，权重为 0 不参与分配。分组优先级适用于组内所有密钥。')
          .fontSize(13).lineHeight(20).fontColor(MUTED)
        if (this.notice) {
          Text(this.notice).fontSize(14).fontColor(INK).padding(12).width('100%').borderRadius(12).backgroundColor('#1F2882FF')
        }
        if (!this.pending && this.members.length) {
          Search({ placeholder: '搜索成员、分组或模型', value: this.keyword }).onChange((s: string) => {
            this.keyword = s; this.page = 0; this.clearSelection();
          })
          Scroll() {
            Row({space: 6}) {
              this.familyChip('')
              ForEach(this.families, (s: string) => { this.familyChip(s) }, (s: string) => s)
            }
          }.scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start).scrollBar(BarState.Off)
          Row() {
            Text(`${this.filtered().length} 项 · 已选 ${this.selected.length}`).fontSize(13).fontColor(MUTED).layoutWeight(1)
            Button(this.selected.length ? '清空选择' : '全选本页').buttonStyle(ButtonStyleMode.NORMAL).fontSize(13)
              .enabled(this.editable().length > 0).onClick(() => {
                if (this.selected.length) this.clearSelection();
                else this.selected = this.editable();
              })
          }.width('100%')
        }
      }.padding(16).width('100%').alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  private member(row: RouteMember) {
    Row({space: 10}) {
      Column({space: 5}) {
        Text(row.title).fontColor(INK).fontWeight(FontWeight.Medium).fontSize(15).wordBreak(WordBreak.BREAK_ALL)
        Text([row.family, row.group, row.disabled ? '已停用' : ''].filter((s: string) => !!s && s !== row.title).join(' · '))
          .fontColor(MUTED).fontSize(12).maxLines(2).textOverflow({overflow: TextOverflow.Ellipsis})
        if (row.models.length) {
          Text(this.models(row)).fontColor(MUTED).fontSize(12).maxLines(2).textOverflow({overflow: TextOverflow.Ellipsis})
        }
        if (this.delta(row)) {
          Text(this.delta(row)).fontSize(13).fontColor(INK).padding(6).borderRadius(8).backgroundColor('#2429BC9C')
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Column({space: 6}) {
        Text(row.canWeight ? `权重 ${weightLabel(row.weight)}` : row.canPriority ? '组优先级' : '只读').fontSize(12).fontColor(MUTED)
        if (row.canWeight || row.canPriority) {
          Text(this.selected.includes(row.id) ? '已选 ✓' : '选择').fontSize(13).fontWeight(FontWeight.Medium)
            .fontColor(this.selected.includes(row.id) ? Color.White : INK)
            .padding({left: 12, right: 12, top: 7, bottom: 7}).borderRadius(18)
            .backgroundColor(this.selected.includes(row.id) ? BLUE : '#1A246BFD')
        }
      }
    }.width('100%').padding(14).borderRadius(15).backgroundColor(this.selected.includes(row.id) ? '#11246BFD' : Color.Transparent)
      .onClick(() => this.toggleRow(row))
  }

  @Builder
  private editor() {
    GlassCard() {
      Column({space: 12}) {
        Text(`编辑所选 · ${this.selected.length} 项`).fontSize(17).fontWeight(FontWeight.Bold).fontColor(INK)
        Text('留空保留原值。仅修改可编辑字段，改变选择会重置输入。').fontSize(13).fontColor(MUTED)
        if (this.applicable(false)) {
          Text(`优先级 · ${this.applicable(false)} 项`).fontSize(14).fontColor(INK)
          TextInput({text: this.priority, placeholder: '−99999 至 99999'}).onChange((s: string) => { this.priority = s; })
        }
        if (this.applicable(true)) {
          Row() {
            Text(`权重 · ${this.applicable(true)} 项`).fontSize(14).fontColor(INK).layoutWeight(1)
            Text('恢复默认').fontSize(13).fontColor(MUTED)
            Toggle({type: ToggleType.Switch, isOn: this.restore}).selectedColor(BLUE)
              .onChange((v: boolean) => { this.restore = v; this.weight = ''; })
          }.width('100%')
          if (!this.restore) {
            TextInput({text: this.weight, placeholder: '0 至 1000000'}).type(InputType.Number).onChange((s: string) => { this.weight = s; })
          }
        }
        if (this.hint) { Text(this.hint).fontColor(INK).fontSize(13).padding(8).backgroundColor('#26F79824').borderRadius(8) }
        Button('加入草稿').backgroundColor(BLUE).width('100%').onClick(() => this.stage())
      }.padding(16).width('100%').alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  private preview() {
    GlassCard() {
      Column({space: 12}) {
        Text(`待提交 · ${this.draft.length} 项`).fontSize(17).fontWeight(FontWeight.Bold).fontColor(INK)
        Text('包括其他分页与筛选外的修改。离开路由页后草稿不保留。').fontColor(MUTED).fontSize(13)
        ForEach(this.members.filter((r: RouteMember) => !!this.delta(r)).slice(0, this.previewLimit), (r: RouteMember) => {
          Divider().opacity(0.45)
          Row() {
            Column({space: 5}) {
              Text(`${r.family} · ${r.group} · ${r.title}`).fontSize(14).fontColor(INK).wordBreak(WordBreak.BREAK_ALL)
              Text(this.delta(r)).fontColor(INK).fontWeight(FontWeight.Medium).fontSize(14)
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Button('撤销').fontSize(13).buttonStyle(ButtonStyleMode.TEXTUAL).onClick(() => {
              this.draft = this.draft.filter((c: RouteChange) => c.id !== r.id);
              this.notice = '';
            })
          }.width('100%')
        }, (r: RouteMember) => JSON.stringify([r.id, this.delta(r)]))
        if (this.draft.length > this.previewLimit) {
          Button('查看更多修改').buttonStyle(ButtonStyleMode.TEXTUAL).onClick(() => { this.previewLimit += PAGE_SIZE; })
        }
        if (this.selected.length) { Text('请先加入草稿或清空当前选择。').fontSize(13).fontColor(MUTED) }
        Button(`提交 ${this.draft.length} 项修改`).width('100%').backgroundColor(BLUE).enabled(!this.selected.length)
          .onClick(() => this.confirm(true))
      }.padding(16).width('100%').alignItems(HorizontalAlign.Start)
    }
  }

  build() {
    Column({space: 12}) {
      this.header()
      if (!this.pending) {
        if (this.visible().length) {
          GlassCard() {
            Column() {
              ForEach(this.visible(), (r: RouteMember, i: number) => {
                if (i === 0 || this.visible()[i - 1]?.priority !== r.priority) {
                  Row({space: 8}) {
                    Column().width(4).height(17).borderRadius(2).backgroundColor(BLUE)
                    Text(`优先级 ${r.priority}`).fontSize(14).fontWeight(FontWeight.Bold).fontColor(INK)
                    Blank()
                    Text('当前配置').fontSize(12).fontColor(MUTED)
                  }.width('100%').padding(12).borderRadius(12).backgroundColor('#15246BFD')
                } else {
                  Divider().opacity(0.4)
                }
                this.member(r)
              }, (r: RouteMember, i: number) => JSON.stringify([i, r.id, this.epoch]))
            }.width('100%').padding(6)
          }
          if (this.selected.length) { this.editor() }
          if (this.filtered().length > PAGE_SIZE) {
            Row() {
              Button('上一页').buttonStyle(ButtonStyleMode.NORMAL).enabled(this.page > 0)
                .onClick(() => { this.page--; this.clearSelection(); })
              Blank()
              Text(`${this.page + 1} / ${Math.ceil(this.filtered().length / PAGE_SIZE)}`).fontSize(14).fontColor(MUTED)
              Blank()
              Button('下一页').buttonStyle(ButtonStyleMode.NORMAL).enabled((this.page + 1) * PAGE_SIZE < this.filtered().length)
                .onClick(() => { this.page++; this.clearSelection(); })
            }.width('100%')
          }
        } else if (this.members.length || !this.notice) {
          Text(this.members.length ? '未找到匹配的成员' : '暂无可展示的路由成员').fontSize(14).fontColor(MUTED).padding(20)
        }
        if (this.draft.length) { this.preview() }
      }
    }.width('100%')
  }
}
