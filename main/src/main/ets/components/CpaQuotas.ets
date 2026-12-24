import { CpaAction, CpaSearch } from './CpaControls';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { CpamcClient, CredentialRow } from '../utils/CpamcClient';
import { QuotaLine, resetHint } from '../utils/CpaQuota';
import { GlassCard } from './GlassCard';

interface Snapshot { id: string; lines: QuotaLine[]; note: string }

@Component
export struct CpaQuotas {
  client!: CpamcClient;
  @Prop rows: CredentialRow[] = [];
  @State private items: Snapshot[] = [];
  @State private current: string = '';
  @State private search: string = '';
  @State private page: number = 0;
  @State private progress: string = '';
  private generation: number = 0;

  @State private now: number = Date.now();
  private timer: number = -1;

  aboutToDisappear(): void {
    this.generation++;
    if (this.timer !== -1) clearInterval(this.timer);
    this.timer = -1;
  }

  private updateClock(): void {
    this.now = Date.now();
    const pending = this.items.some((item: Snapshot) => item.lines.some((line: QuotaLine) => line.reset > this.now));
    if (pending && this.timer === -1) {
      this.timer = setInterval(() => { this.updateClock(); }, 60000);
    } else if (!pending && this.timer !== -1) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private eligible(): CredentialRow[] {
    return this.rows.filter((r: CredentialRow) => !!r.index && !!r.quotaKind && !r.disabled);
  }

  private filtered(): CredentialRow[] {
    return this.eligible().filter((r: CredentialRow) => `${r.provider} ${r.name}`.toLowerCase().includes(this.search.trim().toLowerCase()));
  }

  private visible(): CredentialRow[] { return this.filtered().slice(this.page * 10, this.page * 10 + 10); }

  private quotaId(r: CredentialRow): string { return JSON.stringify([r.name, r.index]); }

  private snapshot(r: CredentialRow): Snapshot {
    return this.items.find((s: Snapshot) => s.id === this.quotaId(r)) || {id: this.quotaId(r), lines: [], note: '尚未查询'};
  }

  private async run(batch: CredentialRow[]): Promise<void> {
    if (this.current || !batch.length) return;
    const ticket = ++this.generation;
    for (let i = 0; i < batch.length; i++) {
      const row = batch[i];
      this.current = this.quotaId(row);
      this.progress = `${i + 1} / ${batch.length}`;
      const item: Snapshot = {id: this.current, lines: [], note: ''};
      try {
        item.lines = await this.client.quota(row);
        item.note = item.lines.length ? '更新于 ' + new Date().toTimeString().slice(0,8) : '未返回可量化的额度窗口';
      } catch (e) {
        const message = (e as Error).message;
        item.note = ['上游限流，请稍后重试', '上游未授权，请检查凭据及套餐', '上游查询失败'].includes(message) ? message : '查询失败，请检查管理服务、插件或网络';
      }
      if (ticket !== this.generation) return;
      this.items = [...this.items.filter((v: Snapshot) => v.id !== item.id), item];
      this.updateClock();
      if (item.note === '上游限流，请稍后重试') break;
    }
    this.current = '';
  }

  @Builder
  private card(row: CredentialRow, result: Snapshot) {
    GlassCard() {
      Column({space: 10}) {
        Row({space: 8}) {
          Column({space: 3}) {
            Text(row.provider).fontSize(13).fontColor($r('app.color.cpa_accent'))
            Text(row.name).fontSize(15).fontWeight(FontWeight.Medium).wordBreak(WordBreak.BREAK_ALL)
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          CpaAction({ label: this.current === this.quotaId(row) ? '查询中' : result.lines.length ? '刷新' : '查询',
            active: !this.current, onAction: () => this.run([row]) })
        }.width('100%')
        ForEach(result.lines, (line: QuotaLine) => {
          Column({space: 5}) {
            Row() {
              Text(line.title).fontSize(14).layoutWeight(1)
              Text(`剩余 ${line.remaining}%`).fontWeight(FontWeight.Bold).fontSize(14)
                .fontColor(line.remaining <= 10 ? $r('app.color.cpa_negative') : $r('app.color.cpa_positive'))
            }.width('100%')
            Progress({value: line.remaining, total: 100, type: ProgressType.Linear}).width('100%')
              .backgroundColor(ImmersiveStyles.inputBg()).color(line.remaining <= 10 ? $r('app.color.cpa_negative') : $r('app.color.cpa_positive')).style({strokeWidth: 7})
            if (line.reset > 0) {
              Text(resetHint(line.reset, this.now)).fontSize(13).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.cpa_accent'))
              Text(new Date(line.reset).toLocaleString()).fontSize(12).fontColor($r('app.color.cpa_secondary'))
            }
          }.alignItems(HorizontalAlign.Start)
        }, (v: QuotaLine, i: number) => `${i}:${JSON.stringify(v)}`)
        Text(result.note).fontSize(12).fontColor($r('app.color.cpa_secondary'))
      }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
    }
  }

  build() {
    Column({space: 12}) {
      GlassCard() {
        Column({ space: 12 }) {
          Row() {
            Text(`可查 ${this.eligible().length} / ${this.rows.length}`).fontSize(17).fontWeight(FontWeight.Bold).layoutWeight(1)
            if (this.current) {
              CpaAction({ label: `停止 ${this.progress}`, fontSize: 13,
                onAction: () => { this.generation++; this.current = ''; } })
            } else {
              CpaAction({ label: '刷新本页', primary: true, active: this.visible().length > 0,
                onAction: () => this.run(this.visible()) })
            }
          }.width('100%')
          Text('仅列出已启用且有索引的 Codex、Claude、Kimi 或额度插件凭据。按上游返回显示剩余比例，重置时间为本地时间。')
            .fontSize(13).lineHeight(20).fontColor($r('app.color.cpa_secondary'))
          CpaSearch({ hint: '搜索提供商、凭据名称', value: this.search, active: !this.current,
            onEdit: (s: string) => { this.search = s; this.page = 0; } })
        }.padding(16).width('100%').alignItems(HorizontalAlign.Start)
      }
      if (!this.visible().length) { Text('没有匹配的可查询凭据').padding(18).fontSize(14) }
      ForEach(this.visible(), (r: CredentialRow) => {
        this.card(r, this.snapshot(r))
      }, (r: CredentialRow) => JSON.stringify([this.quotaId(r), this.snapshot(r)]))
      if (this.filtered().length > 10) {
        Row() {
          CpaAction({ label: '上一页', active: !this.current && this.page > 0, onAction: () => { this.page--; } })
          Blank()
          Text(`${this.page + 1} / ${Math.ceil(this.filtered().length / 10)}`)
          Blank()
          CpaAction({ label: '下一页', active: !this.current && (this.page + 1) * 10 < this.filtered().length,
            onAction: () => { this.page++; } })
        }.width('100%').enabled(!this.current)
      }
    }.width('100%')
  }
}
