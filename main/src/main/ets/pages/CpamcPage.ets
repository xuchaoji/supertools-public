import { toolActivity } from '../model/ToolActivity';
import { common } from '@kit.AbilityKit';
import { AppUtil, PreferencesUtil } from '@pura/harmony-utils';
import { mediaquery } from '@kit.ArkUI';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { WallpaperHost } from '../components/WallpaperHost';
import { GlassButton } from '../components/GlassButton';
import { GlassCard } from '../components/GlassCard';
import { GlassBackButton } from '../components/GlassBackButton';
import { CpaAction, CpaSearch } from '../components/CpaControls';
import { CpaConfig } from '../components/CpaConfig';
import { CpaRouteBoard } from '../components/CpaRouteBoard';
import { CpaLogs } from '../components/CpaLogs';
import { CpaProviders } from '../components/CpaProviders';
import { CpaQuotas } from '../components/CpaQuotas';
import { CpaVault } from '../utils/CpaVault';
import { SafeArea } from '../utils/SafeArea';
import { CpamcClient, cpamcBase, CredentialRow } from '../utils/CpamcClient';
import { resetHint } from '../utils/CpaQuota';

interface Pool { name: string; total: number; issues: number; cooling: number; disabled: number; active: number }
const FAVORITES = 'cpamc.endpoints.v1';
const SNAPSHOT_TTL_MS = 5 * 60000;
const BLUE = $r('app.color.cpa_accent');
const SUCCESS_MARK = $r('app.color.cpa_success_mark');
const FAILURE_MARK = $r('app.color.cpa_failure_mark');
const GREEN = $r('app.color.cpa_positive');
const RED = $r('app.color.cpa_negative');
const WARNING = $r('app.color.cpa_warning');
const MUTED = $r('app.color.cpa_secondary');
const COOLING_MARK = '#EEA538';

@Entry
@Component
struct CpamcPage {
  @State private address: string = '';
  @State private secret: string = '';
  @State private online: boolean = false;
  @State private busy: boolean = false;
  @State private warning: string = '';
  @State private rows: CredentialRow[] = [];
  @State private query: string = '';
  @State private filter: number = 0;
  @State private expanded: string = '';
  @State private modelText: string = '';
  @State private limit: number = 30;
  private client?: CpamcClient;
  @State private tab: number = 0;
  @State private saved: string[] = [];
  @State private remember: boolean = true;
  @State private hasKey: boolean = false;
  private selection: number = 0;
  @State private updated: string = '';
  @State private refreshFailed: boolean = false;
  @State private stale: boolean = false;
  private expiresAt: number = 0;
  private revision: number = 0;
  @State private delay: number = 0;
  @State private provider: string = '';
  @State private sortFailures: boolean = false;
  @State private detail: string = '';
  @State private priority: string = '';
  @State private preview: boolean = false;
  @State private pools: Pool[] = [];
  private scroll: Scroller = new Scroller();
  private routeDirty: boolean = false;
  @State private routePart: number = 0;
  @State private boardOpened: boolean = false;
  private routeCallback(active: CpamcClient): () => void {
    return () => {
      if (active !== this.client) return;
      this.routeDirty = true;
      this.revision++;
      this.checkSnapshot();
      if (this.tab < 2 && this.online && !this.busy) this.reload();
    };
  }
  private titles: string[] = ['总览', '凭据', '额度', '渠道', '路由', '日志', '设置'];
  private icons: Resource[] = [$r('app.media.cpa_home'), $r('app.media.cpa_keys'), $r('app.media.cpa_quota'), $r('app.media.cpa_cloud'),
    $r('app.media.cpa_route'), $r('app.media.cpa_logs'), $r('app.media.cpa_config')];

  @State private isDark: boolean = false;
  private themeMq: mediaquery.MediaQueryListener | null = null;
  @State private now: number = Date.now();
  private clock: number = -1;
  private activityOwner: number = toolActivity.nextWindow();

  aboutToAppear(): void {
    try {
      this.themeMq = this.getUIContext().getMediaQuery().matchMediaSync('(dark-mode: true)');
      this.isDark = this.themeMq.matches;
      this.themeMq.on('change', (event: mediaquery.MediaQueryResult) => { this.isDark = event.matches; });
    } catch { this.isDark = false; }
    this.clock = setInterval(() => { this.checkSnapshot(); }, 60000);
    try {
      const list = JSON.parse(PreferencesUtil.getStringSync(FAVORITES, '[]')) as string[];
      if (Array.isArray(list)) this.saved = list.filter((s: string) => typeof s === 'string' && !!s && cpamcBase(s) === s).slice(0, 8);
    } catch { this.saved = []; }
    if (this.saved.length) this.selectBase(this.saved[0]);
  }

  onPageShow(): void {
    this.checkSnapshot();
  }

  private publishActivity(): void {
    if (!this.online || this.preview) return;
    let issues = 0;
    let cooling = 0;
    let active = 0;
    this.pools.forEach((p: Pool) => {
      issues += p.issues;
      cooling += p.cooling;
      active += p.active;
    });
    toolActivity.updateCpa(this.activityOwner, {
      issues: issues, cooling: cooling, active: active, stale: this.stale, failed: this.refreshFailed
    });
  }

  // 复用页面时钟，仅在过期时更新首页，不轮询服务器。操作前再按真实时间核对。
  private checkSnapshot(): void {
    if (!this.online) return;
    this.now = Date.now();
    if (!this.preview && !this.stale && (this.routeDirty || this.now >= this.expiresAt)) {
      this.stale = true;
      this.publishActivity();
    }
  }

  private canChange(): boolean {
    this.checkSnapshot();
    return !!this.client && this.online && !this.preview && !this.busy && !this.stale && !this.refreshFailed;
  }

  private async selectBase(s: string): Promise<void> {
    const ticket = ++this.selection;
    this.address = s;
    this.secret = '';
    this.warning = '';
    this.hasKey = false;
    if (!this.saved.includes(s)) return;
    try {
      const present = !!(await CpaVault.load(s));
      if (ticket === this.selection) this.hasKey = present;
    } catch {
      if (ticket === this.selection) this.warning = '安全存储暂不可用，请解锁设备后重试或手动输入。';
    }
  }

  private async forget(s: string): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      await CpaVault.remove(s);
      this.save(this.saved.filter((x: string) => x !== s));
      if (this.address === s) await this.selectBase(this.saved[0] || '');
    } catch { this.warning = '未能删除安全存储中的密钥，请重试。'; }
    finally { this.busy = false; }
  }

  private save(list: string[]): void {
    try {
      PreferencesUtil.putSync(FAVORITES, JSON.stringify(list));
      this.saved = list;
    } catch { this.warning = '地址未能保存，请检查本地存储。'; }
  }

  private navigate(index: number): void {
    if (index === 4 && this.tab !== 4) {
      this.routePart = 0;
      this.boardOpened = false;
    }
    this.tab = index;
    this.scroll.scrollEdge(Edge.Top);
    if (this.routeDirty && index < 2 && this.online && !this.preview && !this.busy) this.reload();
  }

  private inspectPool(name: string, status: number): void {
    this.query = '';
    this.provider = name;
    this.filter = status;
    this.limit = 30;
    this.navigate(1);
  }

  private summarize(data: CredentialRow[]): void {
    const groups = new Map<string, Pool>();
    data.forEach((r: CredentialRow) => {
      const group: Pool = groups.get(r.provider) ||
        { name: r.provider, total: 0, active: 0, disabled: 0, issues: 0, cooling: 0 };
      group.total++;
      if (r.disabled) group.disabled++;
      else if (r.quotaBlocked) group.cooling++;
      else if (r.issue) group.issues++;
      else if (r.status === 'active') group.active++;
      groups.set(r.provider, group);
    });
    this.pools = Array.from(groups.values()).sort((a: Pool, b: Pool) =>
      (b.issues + b.cooling) - (a.issues + a.cooling) || b.total - a.total);
    this.rows = data;
  }

  private demo(): void {
    this.secret = '';
    this.warning = '';
    this.preview = true;
    const data: CredentialRow[] = [];
    const providers = ['Codex', 'Gemini', 'Claude'];
    for (let i = 0; i < 9; i++) {
      data.push({name: `示例节点 0${i + 1}`, provider: providers[i % 3], index: String(i),
        disabled: i === 8, issue: i === 3, status: i === 3 ? 'error' : i === 8 ? 'disabled' : 'active',
        quotaBlocked: i === 2, retryAt: i === 2 ? Date.now() + 21600000 : 0, requiresSignIn: false,
        success: 180 - i * 13, failed: i === 3 ? 32 : 1, recent: [1,1,0,1,1,1,2,1,1,1,1,0,1,1,1,1,1,1,1,i === 3 ? -1 : 1] });
    }
    this.summarize(data);
    this.online = true;
    this.navigate(0);
  }

  aboutToDisappear(): void {
    this.themeMq?.off('change');
    this.themeMq = null;
    if (this.clock !== -1) clearInterval(this.clock);
    this.clock = -1;
    this.disconnect();
  }

  private goBack(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (ctx.abilityInfo.name === 'CpamcAbility') {
      ctx.terminateSelf().catch(() => { this.getUIContext().getRouter().back(); });
    } else {
      this.getUIContext().getRouter().back();
    }
  }

  private disconnect(): void {
    toolActivity.updateCpa(this.activityOwner, null);
    this.revision++;
    this.expiresAt = 0;
    this.updated = '';
    this.refreshFailed = false;
    this.stale = false;
    this.selection++;
    const previous = this.client;
    this.client = undefined;
    this.busy = false;
    this.online = false;
    this.secret = '';
    this.warning = '';
    this.summarize([]);
    this.preview = false;
    this.tab = 0;
    this.routeDirty = false;
    this.detail = '';
    this.provider = '';
    this.sortFailures = false;
    this.filter = 0;
    this.query = '';
    this.expanded = '';
    this.modelText = '';
    previous?.close();
  }

  private async reload(change?: CredentialRow, operation: string = 'toggle', value: number = 0): Promise<void> {
    if (this.busy || this.preview || (change && !this.canChange())) return;
    let loginKey = '';
    if (!this.client) {
      const base = cpamcBase(this.address);
      loginKey = this.secret.trim();
      if (base && !loginKey && this.hasKey && this.saved.includes(base)) {
        const ticket = ++this.selection;
        this.busy = true;
        try { loginKey = await CpaVault.load(base); } catch { loginKey = ''; }
        if (ticket !== this.selection) return;
        this.busy = false;
      }
      if (!base || !/^[!-~]+$/.test(loginKey)) {
        this.warning = '请输入 HTTPS 地址或本机隧道地址，并填写管理密钥。';
        return;
      }
      this.address = base;
      this.client = new CpamcClient(base, loginKey);
      this.secret = '';
    }
    const active = this.client;
    this.busy = true;
    this.warning = '';
    this.expanded = '';
    this.modelText = '';
    try {
      if (change) {
        if (operation === 'renew') await active.renew(change);
        else if (operation === 'priority') await active.setPriority(change, value);
        else await active.toggle(change);
      }
      if (this.client !== active) return;
      const start = Date.now();
      const revision = this.revision;
      const data = await active.list();
      if (this.client !== active) return;
      if (revision !== this.revision) throw new Error('路由已变更，请重新刷新凭据。');
      this.now = Date.now();
      this.delay = this.now - start;
      this.expiresAt = this.now + SNAPSHOT_TTL_MS;
      // 仅等待将来的恢复点，服务端若仍返回旧时间，不能让新快照永久只读。
      data.forEach((row: CredentialRow) => {
        if (row.quotaBlocked && row.retryAt > this.now) this.expiresAt = Math.min(this.expiresAt, row.retryAt);
      });
      this.revision++;
      this.refreshFailed = false;
      this.stale = false;
      this.routeDirty = false;
      this.updated = new Date(this.now).toTimeString().slice(0, 8);
      this.summarize(data);
      this.detail = '';
      if (!this.online && this.remember) {
        if (this.saved.length >= 8 && !this.saved.includes(this.address)) {
          this.warning = '已连接，收藏已满。请先移除一个实例再保存新登录。';
        } else {
          const base = this.address;
          this.save([base, ...this.saved.filter((s: string) => s !== base)]);
          if (this.saved.includes(base)) {
            try {
              await CpaVault.save(base, loginKey);
              if (this.client === active) this.hasKey = true;
            } catch {
              if (this.client === active) this.warning = '已连接，但系统未能保存密钥。请解锁设备后重试。';
            }
            if (this.client !== active) return;
          }
        }
      }
      if (!this.online) this.navigate(0);
      this.online = true;
      this.publishActivity();
      if (change) this.getUIContext().getPromptAction().showToast({message: '已提交并重新读取凭据'});
      this.limit = 30;
    } catch (e) {
      if (this.client !== active) return;
      if (!this.online) this.disconnect();
      else {
        // 写入结果可能已生效；保留最后一次成功快照，只有重新读回后才允许继续修改。
        this.refreshFailed = true;
        this.publishActivity();
      }
      this.warning = (e as Error).message;
    } finally {
      if (this.client === active) this.busy = false;
    }
  }

  private async showModels(row: CredentialRow): Promise<void> {
    const active = this.client;
    if (!active || this.busy) return;
    const id = JSON.stringify([row.name, row.index]);
    if (this.expanded === id) {
      this.expanded = '';
      return;
    }
    this.warning = '';
    this.busy = true;
    try {
      const ids = await active.models(row.name);
      if (this.client !== active) return;
      this.modelText = ids.length ? ids.join('\n') : '暂无已注册模型';
      this.expanded = id;
    } catch (e) {
      if (this.client === active) this.warning = (e as Error).message;
    } finally {
      if (this.client === active) this.busy = false;
    }
  }

  private confirmChange(row: CredentialRow, operation: string = 'toggle'): void {
    if (!this.canChange()) return;
    const revision = this.revision;
    const value = Number(this.priority);
    if (operation === 'priority' && !/^-?\d{1,5}$/.test(this.priority)) {
      this.getUIContext().getPromptAction().showToast({message: '优先级应为 1 至 5 位整数'});
      return;
    }
    const action = operation === 'priority' ? `设置优先级为 ${value}` : operation === 'renew' ? '刷新授权' : row.disabled ? '启用' : '停用';
    const active = this.client;
    this.getUIContext().showAlertDialog({
      title: `${action}？`, message: `${this.address}\n${row.name}\n此操作会修改服务器上的凭据或请求分配。`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: action, action: () => {
        if (active && active === this.client && revision === this.revision) this.reload(row, operation, value);
      } }
    });
  }

  private async openPanel(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      await context.startAbility({ action: 'ohos.want.action.viewData', uri: this.address + '/management.html' });
    } catch {
      this.warning = '未能启动浏览器。';
    }
  }

  private filtered(): CredentialRow[] {
    const q = this.query.trim().toLowerCase();
    const list = this.rows.filter((r: CredentialRow) => (!this.provider || r.provider === this.provider) &&
      (this.filter === 0 || (this.filter === 1 ? r.issue : this.filter === 2 ? r.disabled :
        this.filter === 3 ? r.status === 'active' && !r.issue && !r.disabled && !r.quotaBlocked : r.quotaBlocked)) &&
      `${r.name} ${r.provider}`.toLowerCase().includes(q));
    return this.sortFailures ? list.sort((a: CredentialRow, b: CredentialRow) => b.failed - a.failed) : list;
  }

  private success(): number {
    return this.rows.reduce((sum: number, r: CredentialRow) => sum + r.success, 0);
  }

  private failed(): number {
    return this.rows.reduce((sum: number, r: CredentialRow) => sum + r.failed, 0);
  }

  private rate(): string {
    const n = this.success() + this.failed();
    return n ? `${(this.success() * 100 / n).toFixed(1)}%` : '—';
  }

  private rowKey(row: CredentialRow): string {
    return JSON.stringify([row.name, row.index]);
  }

  private statusLabel(row: CredentialRow): string {
    if (row.disabled) return '停用';
    if (row.quotaBlocked) return row.retryAt > 0 && row.retryAt <= this.now ? '待刷新' : '额度冷却';
    if (row.issue) return '异常';
    return row.status === 'active' ? '活跃' : row.status;
  }

  private statusColor(row: CredentialRow): ResourceColor {
    if (row.disabled) return MUTED;
    if (row.quotaBlocked) return WARNING;
    if (row.issue) return RED;
    return row.status === 'active' ? GREEN : BLUE;
  }

  private coolingHint(row: CredentialRow): string {
    if (!row.quotaBlocked) return '';
    if (row.retryAt <= 0) return '额度已用尽，等待服务端释放额度';
    if (row.retryAt <= this.now) return '已到额度恢复时间，点右上角刷新凭据';
    const local = new Date(row.retryAt).toLocaleString();
    return `额度已用尽 · ${resetHint(row.retryAt, this.now)}（${local} 恢复）`;
  }

  @Styles
  private inputSurface() {
    .backgroundColor(ImmersiveStyles.inputBg())
    .backdropBlur(ImmersiveStyles.inputBlur())
    .borderRadius(ImmersiveStyles.inputRadius())
    .border({ width: ImmersiveStyles.cardRimWidth(), color: ImmersiveStyles.inputRim(this.isDark) })
  }

  @Builder
  private badge(text: string, color: ResourceColor) {
    Text(text).fontSize(12).fontWeight(FontWeight.Medium).fontColor(color).padding({left: 10, right: 10, top: 5, bottom: 5})
      .backgroundColor(text.includes('活跃') ? $r('app.color.cpa_success_chip') :
        text.includes('异常') ? $r('app.color.cpa_failure_chip') :
        text.includes('冷却') || text.includes('待刷新') ? $r('app.color.cpa_warning_chip') :
        $r('app.color.cpa_surface')).borderRadius(12)
  }

  @Builder
  private login() {
    Stack({alignContent: Alignment.Start}) {
      Row() {
        Blank()
        Stack() {
          ForEach([190, 146, 102], (size: number) => {
            Circle().width(size).height(size).stroke('#32FFFFFF').strokeWidth(1).fill('#0AFFFFFF')
          })
          Image($r('app.media.cpa_brand')).width(68).height(68)
        }.translate({ x: 24 })
      }.width('100%')
      Column({space: 8}) {
        Text('CLIProxyAPI   /   v8').fontSize(13).fontColor('#CCEAFF').letterSpacing(1)
        Text('管理中心').fontSize(30).fontWeight(FontWeight.Bold).fontColor(Color.White)
        Text('节点状态 · 流量 · 路由').fontSize(13).fontColor('#DEF3FF')
      }.alignItems(HorizontalAlign.Start).padding(20)
    }.width('100%').height(154).linearGradient({angle: 128, colors: [['#12306F', 0], ['#194397', 0.65], ['#07516A', 1]]})
    .borderRadius(24).clip(true)
    GlassCard() {
      Column({space: 12}) {
        Row() {
          Text('连接实例').fontSize(19).fontWeight(FontWeight.Bold)
          Blank()
          CpaAction({ label: '本机隧道', inset: 12, tall: 34,
            onAction: () => { this.selectBase('http://127.0.0.1:8317'); } })
        }.width('100%')
        Text('服务地址').fontSize(13).fontColor(MUTED)
        TextInput({placeholder: 'https://example.com', text: this.address}).height(48)
          .inputSurface().fontColor($r('sys.color.font_primary')).placeholderColor(MUTED)
          .onChange((s: string) => { this.selectBase(s); })
        Text('管理密钥').fontSize(13).fontColor(MUTED)
        TextInput({placeholder: this.hasKey ? '已安全保存 · 输入新密钥可替换' : 'Management Key，非客户端 API Key', text: this.secret}).height(48)
          .inputSurface().fontColor($r('sys.color.font_primary')).placeholderColor(MUTED)
          .type(InputType.Password).enableAutoFill(false).onChange((s: string) => { this.secret = s; })
          .onSubmit(() => this.reload())
        Row() {
          Text('在此设备记住地址和管理密钥').fontSize(14).layoutWeight(1)
          Toggle({type: ToggleType.Switch, isOn: this.remember}).onChange((v: boolean) => { this.remember = v; })
        }.width('100%')
        Text('登录成功后保存至系统安全存储。关闭仅本次不保存；移除实例会一并删除密钥。').fontSize(12).fontColor(MUTED)
        CpaAction({ label: this.hasKey && !this.secret ? '使用已保存密钥连接' : '连接管理中心',
          wide: true, tall: 48, primary: true,
          onAction: () => { this.reload(); } }).width('100%')
        Text('仅连接可信 HTTPS 实例。本机模式需提前建立 SSH 隧道。').fontSize(12).fontColor(MUTED).lineHeight(18)
      }.width('100%').padding(18).alignItems(HorizontalAlign.Start).enabled(!this.busy)
    }
    if (this.saved.length) {
      GlassCard() {
        Column({space: 8}) {
          Text('收藏的实例').fontSize(16).fontWeight(FontWeight.Bold)
          ForEach(this.saved, (s: string) => {
            Row() {
              Text(s).fontSize(14).layoutWeight(1).padding({top: 10,bottom: 10}).onClick(() => {
                this.selectBase(s); this.scroll.scrollEdge(Edge.Top);
              })
              GlassButton({ label: '移除', fontSize: 13, padX: 12, btnHeight: 34, textColor: RED,
                onAction: () => { this.getUIContext().showAlertDialog({title: '移除地址和已保存密钥？', message: s,
                  primaryButton: {value: '取消', action: () => {}}, secondaryButton: {value: '移除', action: () => { this.forget(s); }} }); } })
            }
          })
        }.padding(16).width('100%').alignItems(HorizontalAlign.Start).enabled(!this.busy)
      }
    }
    CpaAction({ label: '无需密钥 · 预览示例数据', inset: 16, active: !this.busy, onAction: () => { this.demo(); } })
  }

  @Builder
  private metric(title: string, n: number, color: ResourceColor, id: number) {
    Column({space: 6}) {
      Text(`${n}`).fontSize(24).fontWeight(FontWeight.Bold).fontColor(color)
      Text(title).fontSize(12).fontColor(MUTED)
    }.layoutWeight(1).padding({top: 16, bottom: 16}).onClick(() => this.inspectPool('', id))
  }

  @Builder
  private overview() {
    Column({space: 16}) {
      Row({space: 8}) {
        Circle().width(8).height(8).fill(this.refreshFailed || this.stale ? COOLING_MARK : '#65F0CA')
        Text(this.preview ? '示例数据 · 未连接' : this.address).fontSize(14).fontColor(Color.White).layoutWeight(1)
          .maxLines(1).textOverflow({overflow: TextOverflow.Ellipsis})
        if (!this.preview) {
          Text(`${this.delay} ms`).fontColor('#BDEAFF').fontSize(13)
        }
      }.width('100%')
      Row() {
        Column({space: 5}) {
          Text('凭据累计请求').fontColor('#BDDBFF').fontSize(13)
          Text(this.success() + this.failed() ? `${this.success() + this.failed()}` : '—').fontColor(Color.White)
            .fontSize(34).fontWeight(FontWeight.Bold).maxLines(1).minFontSize(18)
          Text(`成功 ${this.success()}   /   失败 ${this.failed()}`).fontColor('#E4F6FF').fontSize(13)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Stack() {
          Progress({value: this.success(), total: Math.max(1, this.success() + this.failed()), type: ProgressType.Ring})
            .width(98).height(98).color('#68F6D2').backgroundColor('#36FFFFFF').style({strokeWidth: 7})
          Column({space: 2}) {
            Text(this.rate()).fontSize(18).fontWeight(FontWeight.Bold).fontColor(Color.White)
            Text('成功率').fontSize(11).fontColor('#D0E4FF')
          }
        }
      }.width('100%')
      Text(this.preview ? '仅供预览，不会请求服务器' : `凭据列表更新于 ${this.updated}   ·   ${this.pools.length} 个提供商`)
        .fontSize(12).fontColor('#BFDEFF')
    }.alignItems(HorizontalAlign.Start).width('100%').padding(19).borderRadius(24)
      .linearGradient({angle: 125, colors: [['#132957', 0], ['#1C4288', 0.65], ['#10465C', 1]]})
    GlassCard() {
      Row() {
        this.metric('全部凭据', this.rows.length, BLUE, 0)
        this.metric('活跃', this.rows.filter((r: CredentialRow) =>
          r.status === 'active' && !r.disabled && !r.issue && !r.quotaBlocked).length, GREEN, 3)
        this.metric('额度冷却', this.rows.filter((r: CredentialRow) => r.quotaBlocked).length, WARNING, 4)
        this.metric('需检查', this.rows.filter((r: CredentialRow) => r.issue).length, RED, 1)
        this.metric('已停用', this.rows.filter((r: CredentialRow) => r.disabled).length, MUTED, 2)
      }.width('100%')
    }
    GlassCard() {
      Column({space: 16}) {
        Row() {
          Text('提供商分布').fontSize(18).fontWeight(FontWeight.Bold)
          Blank()
          Text('活跃 / 总数').fontSize(12).fontColor(MUTED)
        }.width('100%')
        if (!this.pools.length) {
          Text('暂无凭据，接入提供商后将在此展示。').fontColor(MUTED).fontSize(14)
        }
        ForEach(this.pools, (pool: Pool) => {
          Column({space: 9}) {
            Row({space: 8}) {
              Text(pool.name).fontSize(15).fontWeight(FontWeight.Medium).layoutWeight(1)
              if (pool.cooling) { this.badge(`${pool.cooling} 冷却`, WARNING) }
              if (pool.issues) { this.badge(`${pool.issues} 异常`, RED) }
              Text(`${pool.active} / ${pool.total}   ›`).fontSize(14).fontColor(MUTED)
            }.width('100%')
            Row() {
              if (pool.active) { Blank().layoutWeight(pool.active).backgroundColor(SUCCESS_MARK).height(6) }
              if (pool.cooling) { Blank().layoutWeight(pool.cooling).backgroundColor(COOLING_MARK).height(6) }
              if (pool.issues) { Blank().layoutWeight(pool.issues).backgroundColor(FAILURE_MARK).height(6) }
              if (pool.total > pool.active + pool.issues + pool.cooling) {
                Blank().layoutWeight(pool.total - pool.active - pool.issues - pool.cooling).backgroundColor('#4492A4BC').height(6)
              }
            }.width('100%').height(6).borderRadius(3).clip(true)
          }.onClick(() => this.inspectPool(pool.name, 0))
        }, (p: Pool) => JSON.stringify(p))
      }.padding(18).width('100%').alignItems(HorizontalAlign.Start)
    }
    if (!this.preview) {
      CpaAction({ label: '在浏览器打开官方面板 · 单独登录', inset: 16, onAction: () => { this.openPanel(); } })
    }
  }

  // 缩短已知格式的展示名称；请求、筛选和详情始终使用原始文件名。
  private credentialTitle(row: CredentialRow): string {
    const name = row.name.replace(/\.json$/i, '');
    const account = name.replace(/^codex-([a-f0-9]{8,}-)?/i, '');
    if (row.provider.toLowerCase() !== 'codex' || !account.includes('@')) return name || row.name;
    return account.replace(/-(plus|pro|free|team|business|enterprise)$/i, '');
  }

  @Builder
  private credential(row: CredentialRow) {
    GlassCard() {
      Column({space: 12}) {
        Row({space: 10}) {
          Text(row.provider.slice(0, 1).toUpperCase()).fontColor(BLUE).backgroundColor('#16246BFD').borderRadius(13)
            .fontSize(19).fontWeight(FontWeight.Bold).width(42).height(42).textAlign(TextAlign.Center)
          Column({space: 3}) {
            Text(this.credentialTitle(row)).fontSize(15).lineHeight(21).wordBreak(WordBreak.BREAK_ALL)
              .width('100%').fontWeight(FontWeight.Medium)
            Text(row.provider).fontSize(12).fontColor(MUTED)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          this.badge(this.statusLabel(row), this.statusColor(row))
        }.width('100%')
        if (row.recent.length) {
          Row({space: 3}) {
            ForEach(row.recent, (v: number) => {
              Blank().layoutWeight(1).height(12).borderRadius(3)
                .backgroundColor(v === 1 ? SUCCESS_MARK : v === -1 ? FAILURE_MARK : v === 2 ? '#EEA538' : '#448699AA')
            }, (v: number, i: number) => `${i}:${v}`)
          }.width('100%').height(12)
        }
        Row() {
          Text(`成功 ${row.success}    失败 ${row.failed}`).fontSize(13).fontColor(MUTED).layoutWeight(1)
          Text(this.detail === this.rowKey(row) ? '收起  ↑' : '详情  ↓').fontSize(14).fontColor(BLUE)
        }.width('100%').padding({bottom: 3})
        if (row.quotaBlocked) {
          Text(this.coolingHint(row)).fontSize(12).lineHeight(18).fontColor(WARNING).width('100%')
        }
        if (this.detail === this.rowKey(row)) {
          Divider()
          if (row.recent.length) {
            Text('近期请求从左到右：绿 成功 · 橙 混合 · 红 失败 · 灰 空闲').fontSize(12).fontColor(MUTED)
          }
          Text(row.name).fontSize(14).wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.InApp)
          if (!this.preview) {
            Row({space: 6}) {
              CpaAction({ label: '模型', wide: true, onAction: () => { this.showModels(row); } }).layoutWeight(1)
              CpaAction({ label: '刷新授权', wide: true,
                onAction: () => { this.confirmChange(row, 'renew'); } }).layoutWeight(1.4)
              GlassButton({ label: row.disabled ? '启用' : '停用', fillWidth: true, textColor: row.disabled ? GREEN : RED,
                onAction: () => { this.confirmChange(row); } }).layoutWeight(1)
            }.width('100%').enabled(!this.busy && !this.refreshFailed && !this.stale)
            if (this.expanded === this.rowKey(row)) {
              Text(this.modelText).fontSize(14).lineHeight(23).copyOption(CopyOptions.InApp)
            }
            if (this.rows.filter((r: CredentialRow) => r.name === row.name).length === 1) {
              Row({space: 8}) {
                Text('优先级').fontSize(14).fontColor(MUTED)
                TextInput({text: this.priority, placeholder: '未指定'}).layoutWeight(1).maxLength(6)
                  .inputSurface().fontColor($r('sys.color.font_primary')).placeholderColor(MUTED)
                  .onChange((v: string) => { this.priority = v; })
                CpaAction({ label: '应用', inset: 12, onAction: () => { this.confirmChange(row, 'priority'); } })
              }.enabled(!this.busy && !this.refreshFailed && !this.stale)
            }
          }
        }
      }.alignItems(HorizontalAlign.Start).width('100%').padding(16).onClick(() => {
        if (this.busy) return;
        this.detail = this.detail === this.rowKey(row) ? '' : this.rowKey(row);
        this.priority = row.priority === undefined ? '' : String(row.priority);
        this.expanded = '';
      })
    }
  }

  @Builder
  private credentials() {
    Row({space: 6}) {
      ForEach(['全部', '异常', '停用', '活跃', '冷却'], (label: string, i: number) => {
        CpaAction({ label: label, selected: this.filter === i, wide: true, tall: 36,
          onAction: () => { this.filter = i; this.limit = 30; } }).layoutWeight(1)
      })
    }.width('100%')
    Row() {
      Text(`${this.filtered().length} 项`).fontSize(14).fontColor(MUTED)
      if (this.provider) {
        CpaAction({ label: this.provider + ' ×', inset: 8, fontSize: 13, tall: 34, onAction: () => { this.provider = ''; } })
      }
      Blank()
      CpaAction({ label: this.sortFailures ? '失败数 ↓' : '默认排序', inset: 10, fontSize: 13, tall: 34,
        onAction: () => { this.sortFailures = !this.sortFailures; } })
    }.width('100%')
    if (!this.filtered().length) {
      Text('没有匹配的凭据').fontColor(MUTED).padding(24)
    }
    ForEach(this.filtered().slice(0, this.limit), (row: CredentialRow) => {
      this.credential(row)
    }, (row: CredentialRow, i: number) => JSON.stringify([i, row]))
    if (this.filtered().length > this.limit) {
      CpaAction({ label: '加载更多', inset: 16, onAction: () => { this.limit += 30; } })
    }
  }

  @Builder
  private navigation() {
    GlassCard() {
      Row() {
        ForEach(this.titles, (title: string, i: number) => {
          Column({space: 4}) {
            Image(this.icons[i]).width(22).height(22).fillColor(this.tab === i ? $r('app.color.cpa_accent') : MUTED)
            Text(title).fontSize(12).fontWeight(FontWeight.Bold).fontColor(this.tab === i ? $r('app.color.cpa_accent') : MUTED)
          }.layoutWeight(1).height(54).justifyContent(FlexAlign.Center).borderRadius(18)
            .backgroundColor(this.tab === i ? ImmersiveStyles.tabSelectedBg(this.isDark) : Color.Transparent)
            .onClick(() => { if (!this.busy) this.navigate(i); })
        })
      }.width('100%').padding(5)
    }
  }

  build() {
    Stack() {
      WallpaperHost({ fullScreen: true }) {
        this.pageContent()
      }
    }.width('100%').height('100%')
  }

  @Builder
  private pageContent() {
    Column() {
      Column() {
        GlassCard() {
          Row({space: 10}) {
            GlassBackButton({ icon: $r('app.media.cpa_back'), iconSize: 22 })
              .accessibilityText('返回').onClick(() => { this.goBack(); })
            Text(this.online ? (this.tab === 4 ? '路由策略' : this.titles[this.tab]) : 'CPAMC').fontSize(22).fontWeight(FontWeight.Bold)
            Blank()
            if (this.busy) {
              LoadingProgress().width(24).height(24)
            } else if (this.online && !this.preview && this.tab < 2) {
              Image($r('app.media.cpa_refresh')).width(38).height(38).padding(8).fillColor(BLUE)
                .accessibilityText('刷新凭据').onClick(() => this.reload())
            }
            if (this.online || this.busy) {
              CpaAction({ label: this.preview ? '退出示例' : this.online ? '断开' : '取消', inset: 12, tall: 36,
                onAction: () => { this.disconnect(); } })
            }
          }.width('100%').padding({left: 8, right: 12, top: 6, bottom: 6})
        }
      }.width('100%').constraintSize({maxWidth: 680}).padding({left: 12, right: 12, top: 6})
      if (this.online && !this.preview && this.tab < 3 && (this.refreshFailed || this.stale)) {
        GlassCard() {
          Text(`${this.refreshFailed ? '刷新失败，状态待核对' : '凭据待刷新'} · 当前为 ${this.updated} 快照，点击刷新后再修改`)
            .width('100%').fontSize(14).padding(12).backgroundColor('#28FF9400')
            .enabled(!this.busy).onClick(() => { this.reload(); })
        }
      }
      if (this.warning) {
        GlassCard() {
          Text(this.warning).width('100%').fontSize(14).padding(12).backgroundColor('#28FF9400')
            .onClick(() => { this.warning = ''; })
        }
      }
      if (this.online && this.tab === 1) {
        Column() {
          CpaSearch({ hint: '查找凭据或提供商', value: this.query, onEdit: (v: string) => {
            this.query = v;
            this.limit = 30;
            this.scroll.scrollEdge(Edge.Top);
          } })
        }.width('100%').constraintSize({maxWidth: 680}).padding({left: 16, right: 16, top: 12})
      }
      Scroll(this.scroll) {
        Column({space: 14}) {
          if (!this.online) {
            this.login()
          } else if (this.tab === 0) {
            this.overview()
          } else if (this.tab === 1) {
            this.credentials()
          } else if (this.preview) {
            Text('此分区需要连接实际实例。示例模式只提供总览与凭据预览。').fontColor(MUTED).padding(24)
            CpaAction({ label: '连接自己的实例', inset: 16, onAction: () => { this.disconnect(); } })
          } else if (this.tab === 2) {
            CpaQuotas({client: this.client!, rows: this.rows})
          } else if (this.tab === 3) {
            CpaProviders({client: this.client!})
          } else if (this.tab === 4) {
            Row({space: 4}) {
              ForEach(['全局策略', '成员与权重'], (label: string, i: number) => {
                CpaAction({ label: label, selected: this.routePart === i, wide: true, tall: 40, fontSize: 15,
                  onAction: () => {
                    this.routePart = i;
                    if (i === 1) this.boardOpened = true;
                    this.scroll.scrollEdge(Edge.Top);
                  } }).layoutWeight(1)
              })
            }.width('100%')
            Column() {
              CpaConfig({client: this.client!, routeMode: true})
            }.width('100%').visibility(this.routePart === 0 ? Visibility.Visible : Visibility.None)
            if (this.boardOpened) {
              Column() {
                CpaRouteBoard({client: this.client!, onChanged: this.routeCallback(this.client!)})
              }.width('100%').visibility(this.routePart === 1 ? Visibility.Visible : Visibility.None)
            }
          } else if (this.tab === 5) {
            CpaLogs({client: this.client!})
          } else {
            CpaConfig({client: this.client!, openRoute: () => { this.navigate(4); }})
          }
        }.width('100%').constraintSize({maxWidth: 680}).padding(16)
      }.align(Alignment.Top).width('100%').layoutWeight(1).clip(true)
      if (this.online) {
        Column() { this.navigation() }.width('100%').constraintSize({maxWidth: 680}).padding({left: 12, right: 12, bottom: 8})
      }
    }.width('100%').height('100%').backgroundColor(Color.Transparent)
      .padding({top: `${AppUtil.getStatusBarHeight()}px`, bottom: SafeArea.bottom()})
  }
}
