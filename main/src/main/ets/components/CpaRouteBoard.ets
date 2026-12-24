import { mediaquery } from '@kit.ArkUI';
import { CpaAction, CpaSearch } from './CpaControls';
import { LightSense } from '../utils/LightSense';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { CpamcClient } from '../utils/CpamcClient';
import { RouteMember, RouteChange, RouteMembers } from '../utils/CpaRouteMembers';
import { GlassCard } from './GlassCard';
import { SafeArea } from '../utils/SafeArea';

const PAGE_SIZE = 8;
const BLUE = $r('app.color.cpa_accent');
const MUTED = $r('app.color.cpa_secondary');
const INK = $r('sys.color.font_primary');

function weightLabel(value: number | null): string {
  return value === null ? '默认 (1)' : String(value);
}

// Reference only: compare configuration, not live availability or actual request counts.
function shareHint(rows: RouteMember[], row: RouteMember, priority: number, weight: number): string {
  if (row.disabled || !row.canWeight) return '';
  const peers = rows.filter((r: RouteMember) => r.id !== row.id && r.canWeight && !r.disabled &&
    r.family === row.family && r.group === row.group && r.priority === priority);
  const total = peers.reduce((sum: number, r: RouteMember) => sum + (r.weight ?? 1), weight);
  if (!total) return '本组同层权重总和为 0，无法估算。';
  if (!peers.length) return '本组同层无其他可比较成员。';
  return `组内参考占比 ${(weight * 100 / total).toFixed(1)}%  ·  ${weight} / ${total}`;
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
  @State private batch: boolean = false;
  @State private sheet: string = '';
  @State private focusId: string = '';
  private editScroll: Scroller = new Scroller();
  @State private isDark: boolean = false;
  private themeMq: mediaquery.MediaQueryListener | null = null;

  aboutToAppear(): void {
    this.themeMq = this.getUIContext().getMediaQuery().matchMediaSync('(dark-mode: true)');
    this.isDark = this.themeMq.matches;
    this.themeMq.on('change', (event: mediaquery.MediaQueryResult) => { this.isDark = event.matches; });
    this.service = new RouteMembers(this.client);
    this.reload();
  }

  aboutToDisappear(): void {
    this.themeMq?.off('change');
    this.themeMq = null;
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
    this.batch = false;
    this.sheet = '';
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
      if (message) this.getUIContext().getPromptAction().showToast({message: message});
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
    if (!this.batch) {
      this.clearSelection();
      this.selected = [row.id];
      this.focusId = row.id;
      this.priority = row.canPriority ? String(row.priority) : '';
      this.restore = row.canWeight && row.weight === null;
      this.weight = row.canWeight && row.weight !== null ? String(row.weight) : '';
      this.sheet = 'edit';
      return;
    }
    const next = this.selected.includes(row.id) ? this.selected.filter((s: string) => s !== row.id) : [...this.selected, row.id];
    this.clearSelection();
    this.selected = next;
    this.notice = '';
  }

  private dismiss(): void {
    this.sheet = '';
    this.focusId = '';
    this.hint = '';
    if (!this.batch) this.clearSelection();
  }

  private openBatch(): void {
    this.focusId = '';
    this.hint = '';
    this.sheet = 'edit';
  }

  private changeMode(): void {
    if (this.pending) return;
    if (this.draft.length) {
      this.sheet = 'preview';
      return;
    }
    this.clearSelection();
    this.batch = !this.batch;
    this.notice = '';
  }

  private step(isWeight: boolean, amount: number): void {
    const value = Number(isWeight ? this.weight || '1' : this.priority || '0');
    const next = (Number.isSafeInteger(value) ? value : 0) + amount;
    if (isWeight) {
      this.restore = false;
      this.weight = String(Math.min(1000000, Math.max(0, next)));
    } else this.priority = String(Math.min(99999, Math.max(-99999, next)));
    this.hint = '';
  }

  private focused(): RouteMember | undefined {
    return this.members.find((r: RouteMember) => r.id === this.focusId);
  }

  private share(): string {
    const row = this.focused();
    if (!row || this.batch) return '';
    const priority = this.priority.trim() ? Number(this.priority) : row.priority;
    const weight = this.restore ? 1 : this.weight.trim() ? Number(this.weight) : row.weight ?? 1;
    if (!Number.isSafeInteger(priority) || !Number.isSafeInteger(weight) || weight < 0 || weight > 1000000) return '';
    return shareHint(this.members, row, priority, weight);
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
    const plan = mergePlan(this.members, this.draft, this.selected,
      p ? Number(p) : undefined, this.restore ? null : w ? Number(w) : undefined);
    if (!this.batch) {
      const row = this.focused();
      if (!row || !plan.length) {
        this.hint = '与当前配置一致，无需保存。';
        return;
      }
      if (plan.length !== 1 || plan[0].id !== row.id || this.pending) return;
      this.dismiss();
      this.reload(plan);
      return;
    }
    this.draft = plan;
    this.clearSelection();
    this.sheet = this.draft.length ? 'preview' : '';
    this.editScroll.scrollEdge(Edge.Top);
    this.notice = this.draft.length ? '草稿未提交，可继续选择其他成员。' : '与当前配置一致，无待提交修改。';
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
    CpaAction({ label: name || '全部', selected: this.family === name, fontSize: 13,
      onAction: () => { this.family = name; this.page = 0; this.clearSelection(); } })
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
            CpaAction({ label: '刷新成员', onAction: () => this.confirm(false) })
          }
        }.width('100%')
        Text('优先级从高到低排列。加权轮询时，默认权重为 1，权重为 0 不参与分配。分组优先级适用于组内所有密钥。')
          .fontSize(13).lineHeight(20).fontColor(MUTED)
        if (this.notice) {
          Text(this.notice).fontSize(14).fontColor(INK).padding(12).width('100%').borderRadius(12).backgroundColor('#1F2882FF')
        }
        if (!this.pending && this.members.length) {
          CpaSearch({ hint: '搜索成员、分组或模型', value: this.keyword,
            onEdit: (s: string) => { this.keyword = s; this.page = 0; this.clearSelection(); } })
          Scroll() {
            Row({space: 6}) {
              this.familyChip('')
              ForEach(this.families, (s: string) => { this.familyChip(s) }, (s: string) => s)
            }
          }.scrollable(ScrollDirection.Horizontal).width('100%').align(Alignment.Start).scrollBar(BarState.Off)
          Row({space: 6}) {
            Text(`${this.filtered().length} 项`).fontSize(13).fontColor(MUTED).layoutWeight(1)
            if (this.batch) {
              CpaAction({ label: this.selected.length ? '清空选择' : '全选本页', fontSize: 13,
                active: this.editable().length > 0, onAction: () => {
                  if (this.selected.length) this.clearSelection();
                  else this.selected = this.editable();
                } })
            }
            CpaAction({ label: this.batch ? this.draft.length ? `核对 ${this.draft.length} 项` : '退出多选' : '批量编辑',
              fontSize: 13, onAction: () => this.changeMode() })
          }.width('100%')
          if (this.batch && this.selected.length) {
            CpaAction({ label: `编辑已选 ${this.selected.length} 项`, wide: true, primary: true, onAction: () => this.openBatch() })
          }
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
          Text(!this.batch ? '编辑' : this.selected.includes(row.id) ? '已选 ✓' : '选择').fontSize(13).fontWeight(FontWeight.Medium)
            .fontColor(this.selected.includes(row.id) ? Color.White : BLUE)
            .padding({left: 12, right: 12, top: 7, bottom: 7}).borderRadius(18)
            .backgroundColor(this.selected.includes(row.id) ? $r('sys.color.comp_background_emphasize') : ImmersiveStyles.inputBg())
        }
      }
    }.width('100%').padding(14).borderRadius(15).backgroundColor(this.selected.includes(row.id) ? ImmersiveStyles.tabSelectedBg(this.isDark) : Color.Transparent)
      .onClick(() => this.toggleRow(row))
    if (this.batch && this.selected.length && this.selected[this.selected.length - 1] === row.id) {
      CpaAction({ label: `编辑已选 ${this.selected.length} 项`, wide: true, primary: true, onAction: () => this.openBatch() })
    }
  }

  @Builder
  private stepper(isWeight: boolean) {
    Row({space: 10}) {
      CpaAction({ label: '−', wide: true, tall: 44, fontSize: 22, onAction: () => this.step(isWeight, -1) })
        .width(44).accessibilityText(isWeight ? '减小权重' : '降低优先级')
      TextInput({text: isWeight ? this.weight : this.priority,
        placeholder: isWeight && this.restore ? '默认 1' : this.batch ? '保持原值' : '输入整数'})
        .type(isWeight ? InputType.Number : InputType.Normal).layoutWeight(1).height(48)
        .backgroundColor($r('app.color.reading_input')).fontColor(INK).placeholderColor(MUTED)
        .borderRadius(ImmersiveStyles.inputRadius())
        .border({ width: ImmersiveStyles.cardRimWidth(), color: ImmersiveStyles.inputRim(this.isDark) })
        .fontSize(19).textAlign(TextAlign.Center).onChange((s: string) => {
          if (isWeight) { this.weight = s; this.restore = false; }
          else this.priority = s;
          this.hint = '';
        })
      CpaAction({ label: '+', wide: true, tall: 44, fontSize: 22, onAction: () => this.step(isWeight, 1) })
        .width(44).accessibilityText(isWeight ? '增大权重' : '提高优先级')
    }.width('100%')
  }

  @Builder
  private editor() {
    Column({space: 12}) {
      if (!this.batch) {
        Text(this.focused()?.title || '').fontSize(18).fontWeight(FontWeight.Bold).fontColor(INK)
        Text(`${this.focused()?.family} · 当前优先级 ${this.focused()?.priority}` +
          (this.applicable(true) ? ` · 权重 ${weightLabel(this.focused()?.weight ?? null)}` : ' · 分组设置'))
          .fontSize(13).fontColor(MUTED)
      } else {
        Text(`编辑所选 · ${this.selected.length} 项`).fontSize(17).fontWeight(FontWeight.Bold).fontColor(INK)
        Text('留空保留原值，只修改适用的成员。').fontSize(13).fontColor(MUTED)
      }
      if (this.applicable(false)) {
        Text(this.batch ? `优先级 · ${this.applicable(false)} 项` : '优先级 · 数值越大越优先').fontSize(14).fontColor(INK)
        this.stepper(false)
      }
      if (this.applicable(true)) {
        Row() {
          Text(this.batch ? `权重 · ${this.applicable(true)} 项` : '权重').fontSize(14).fontColor(INK).layoutWeight(1)
          CpaAction({ label: this.restore ? '已选默认值' : '恢复默认', selected: this.restore,
            onAction: () => { this.restore = !this.restore; this.weight = ''; this.hint = ''; } })
        }.width('100%')
        this.stepper(true)
        Row({space: 6}) {
          ForEach(['0', '1', '2', '5', '10'], (n: string) => {
            CpaAction({ label: n, wide: true, selected: !this.restore && this.weight === n,
              onAction: () => { this.restore = false; this.weight = n; this.hint = ''; } }).layoutWeight(1)
          })
        }.width('100%')
        if (this.share()) {
          Text(this.share()).fontSize(16).fontWeight(FontWeight.Medium).fontColor(BLUE)
          Text('按同提供商、同组、同优先级的可编辑启用成员估算。仅加权轮询时参考，未计模型、冷却及会话亲和。')
            .fontSize(12).lineHeight(18).fontColor(MUTED)
        }
        if (!this.restore && this.weight.trim() && Number(this.weight) === 0) {
          Text('权重为 0 不等于恢复默认，请核对后再保存。').fontColor($r('app.color.cpa_warning')).fontSize(13)
        }
      }
      if (this.hint) { Text(this.hint).fontColor(INK).fontSize(13).padding(8).backgroundColor('#26F79824').borderRadius(8) }
      CpaAction({ label: this.batch ? '加入草稿并预览' : '保存到服务器', wide: true, primary: true,
        tall: 46, active: !this.pending, onAction: () => this.stage() })
    }.padding(16).width('100%').alignItems(HorizontalAlign.Start)
      .borderRadius(ImmersiveStyles.cardRadius()).backgroundColor($r('app.color.cpa_surface'))
  }

  @Builder
  private preview() {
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
          CpaAction({ label: '撤销', fontSize: 13, onAction: () => {
            this.draft = this.draft.filter((c: RouteChange) => c.id !== r.id);
            if (!this.draft.length) this.dismiss();
            this.notice = '';
          } })
        }.width('100%')
      }, (r: RouteMember) => JSON.stringify([r.id, this.delta(r)]))
      if (this.draft.length > this.previewLimit) {
        CpaAction({ label: '查看更多修改', onAction: () => { this.previewLimit += PAGE_SIZE; } })
      }
      if (this.selected.length) { Text('请先加入草稿或清空当前选择。').fontSize(13).fontColor(MUTED) }
      CpaAction({ label: `提交 ${this.draft.length} 项修改`, wide: true, primary: true, tall: 44,
        active: !this.selected.length, onAction: () => this.confirm(true) })
    }.padding(16).width('100%').alignItems(HorizontalAlign.Start)
      .borderRadius(ImmersiveStyles.cardRadius()).backgroundColor($r('app.color.cpa_surface'))
  }

  private sheetOptions(): SheetOptions {
    const level = LightSense.getLevel();
    const options: SheetOptions = {
      height: SheetSize.LARGE, showClose: false, dragBar: true,
      onDisappear: () => this.dismiss()
    };
    const material = LightSense.sheetMaterial(level);
    if (material !== undefined) {
      options.systemMaterial = material;
    } else if (level > LightSense.LEVEL_OFF) {
      options.backgroundColor = ImmersiveStyles.tabBarBase(this.isDark);
      options.blurStyle = ImmersiveStyles.tabBarBlurStyle();
    } else {
      options.backgroundColor = $r('sys.color.background_secondary');
    }
    return options;
  }

  @Builder
  private editSheet() {
    Column({space: 8}) {
      Row() {
        Text(this.sheet === 'preview' ? '核对修改' : this.batch ? '批量编辑' : '编辑路由').fontSize(20).fontWeight(FontWeight.Bold)
        Blank()
        CpaAction({ label: this.sheet === 'preview' ? '继续选择' : '取消', onAction: () => this.dismiss() })
      }.width('100%').padding({top: 16, left: 18, right: 18})
      Scroll(this.editScroll) {
        Column() {
          if (this.sheet === 'preview') { this.preview() }
          else if (this.sheet === 'edit') { this.editor() }
        }.width('100%').padding(14)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%').padding({bottom: SafeArea.bottom()})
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
          if (this.filtered().length > PAGE_SIZE) {
            Row() {
              CpaAction({ label: '上一页', active: this.page > 0,
                onAction: () => { this.page--; this.clearSelection(); } })
              Blank()
              Text(`${this.page + 1} / ${Math.ceil(this.filtered().length / PAGE_SIZE)}`).fontSize(14).fontColor(MUTED)
              Blank()
              CpaAction({ label: '下一页', active: (this.page + 1) * PAGE_SIZE < this.filtered().length,
                onAction: () => { this.page++; this.clearSelection(); } })
            }.width('100%')
          }
        } else if (this.members.length || !this.notice) {
          Text(this.members.length ? '未找到匹配的成员' : '暂无可展示的路由成员').fontSize(14).fontColor(MUTED).padding(20)
        }
        if (this.draft.length) {
          CpaAction({ label: `核对 ${this.draft.length} 项修改`, primary: true, wide: true, onAction: () => { this.sheet = 'preview'; } })
        }
      }
    }.width('100%')
    .bindSheet(this.sheet !== '', this.editSheet(), this.sheetOptions())
  }
}
