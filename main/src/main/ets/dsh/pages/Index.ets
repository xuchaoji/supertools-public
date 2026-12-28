import { GlassCard } from '../../components/GlassCard';
import { WallpaperHost } from '../../components/WallpaperHost';
import { common, Want } from '@kit.AbilityKit';
import { window, uiMaterial } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { ImportIntent, NodeInfo, PanelEvent, PanelEventPayload, PendingApproval, PetStatusInfo, SessionSummary, SnapshotProgress, SnapshotResponse } from '../model/PanelTypes';
import { PanelApi } from '../net/PanelApi';
import { StreamService } from '../domain/StreamService';
import { PanelTelemetry, TelemetryHub } from '../domain/TelemetryHub';
import { FloatPetPresenter } from '../presenter/FloatPetPresenter';
import { router } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { KeepAlivePresenter } from '../presenter/KeepAlivePresenter';
import { NotificationPresenter } from '../presenter/NotificationPresenter';
import { PanelStore } from '../store/PanelStore';
import { Theme } from '../theme/Theme';
import { BrowseView } from './Browse';
import { PetCanvas } from './PetCanvas';
import { scanBarcode, scanCore } from '@kit.ScanKit';

const MAX_LOG_LINES: number = 120;
const SESSION_PAGE: number = 20;

interface PanelJournal {
  sessionId: string;
  followed?: string;
  turn: number;
  step: number;
  status: string;
  updatedAt: number;
  cursor?: number;
  epoch?: string;
}

class LogEntry {
  id: number = 0;
  line: string = '';
}
/** Client-side approval TTL; the host settles at 120s, so allow a little slack. */
const GLASS_SIZE: number = 300;
const CARD_WIDTH: number = 1120;
const CARD_HEIGHT: number = 1460;
const APPROVAL_TTL_MS: number = 150_000;

/** An approval waiting for the user, kept minimal so it survives re-render cheaply. */
@Observed
class PendingApprovalView {
  approvalId: string = '';
  toolName: string = '';
  preview: string = '';
  sessionId: string = '';
  riskLevel: string = '';
  receivedAt: number = 0;
}

/** Per-session progress, so the floating ball never shows another session's turn. */
class SessionProgress {
  turn: number = 0;
  step: number = 0;
}

/** Local preview type so the list stays simple and cheap to re-render. */@Observed
class SessionRow {
  sessionId: string = '';
  title: string = '';
  running: boolean = false;
  steps: number = 0;
  updatedAt: number = 0;
}

@Entry
@Component
struct Index {
  @State private importUrl: string = '';
  @State private status: string = '未连接';
  @State private connected: boolean = false;
  @State private busy: boolean = false;
  @State private sessions: SessionRow[] = [];
  @State private sessionCount: number = 0;
  @State private activeNodeId: string = '';
  private allSessions: SessionRow[] = [];
  private events: LogEntry[] = [];
  @State private visibleLogs: LogEntry[] = [];
  @State private pausedLogs: boolean = false;
  private logSerial: number = 0;
  @State private activeSessionId: string = '';

  private store: PanelStore | null = null;
  private api: PanelApi | null = null;
  private stream: StreamService = StreamService.get();
  private hub: TelemetryHub = TelemetryHub.get();
  private pet: FloatPetPresenter | null = null;
  private keepAlive: KeepAlivePresenter | null = null;
  private notifier: NotificationPresenter | null = null;
  private notifiedApprovalId: string = '';
  private notifiedApprovals: string[] = [];
  private lastNotifyAt: number = 0;
  @State private petX: number = 0;
  @State private petY: number = 0;
  private petStartX: number = 0;
  private petStartY: number = 0;
  @State private inlinePet: boolean = false;
  @State private petVisible: boolean = false;
  private panelShown: boolean = false;
  private disposed: boolean = false;
  private streamLive: boolean = false;
  private authFailed: boolean = false;
  private quietPolls: number = 0;
  private journalTimer: number = -1;
  private journalKey: string = '';
  @StorageLink('pendingDecision') @Watch('consumePendingDecision') private pendingDecision: string = '';
  @StorageLink('pendingPetWeb') @Watch('consumePetWeb') private pendingPetWeb: boolean = false;
  @StorageProp('panelForeground') @Watch('consumePetWeb') private panelForeground: boolean = false;
  private petLaunchTimer: number = -1;
  private petLaunchSeq: number = 0;
  @State private webVisible: boolean = false;
  private petRestoreTried: boolean = false;
  private petFromHost: boolean = false;
  private petRefreshing: boolean = false;
  private petEpoch: number = 0;
  private lastPetDrive: string = '';
  private lastPetDriveText: string = '';
  private pendingPetDrive: string = '';
  private pendingPetDriveText: string = '';
  private petDriveState: string = 'idle';
  private lastPetDriveAt: number = 0;
  private petDriveTimer: number = -1;
  private petHeartbeatTimer: number = -1;
  private snapshotEpoch: number = 0;
  private snapshotSeq: number = 0;
  private snapshotSeen: boolean = false;
  private bootstrapTimer: number = -1;
  private bootstrapEpoch: number = 0;
  @State private keepAliveMode: string = '';
  @State private lastTurn: number = 0;
  @State private lastStep: number = 0;
  /**
   * SSE callbacks arrive on an http worker thread; touching `@State` from there
   * aborts the stream (error 2300023). Buffer there, flush on the UI thread.
   */
  private pendingLines: LogEntry[] = [];
  private logScroller: Scroller = new Scroller();
  @State private routeUrl: string = '';
  private primaryUrl: string = '';
  @State private linkHint: string = '';
  @State private webRevision: number = 0;
  private initializing: boolean = true;
  private nodeEpoch: number = 0;
  private needsResync: boolean = false;
  private resumeEpoch: string = '';
  private restoring: boolean = false;
  private lastJournalAt: number = 0;
  private keepAliveUserStopped: boolean = false;
  private lastSeq: number = 0;
  @State private activeTab: number = 0;
  @State private showTools: boolean = false;
  private tabsController: TabsController = new TabsController();
  /** Status-bar and navigation-bar heights for immersive avoid-area layouts. */
  @StorageProp('topInset') private topInset: number = 38;
  @StorageProp('bottomInset') private bottomInset: number = 16;
  @StorageLink('panel.dark') private darkMode: boolean = false;
  @State private rememberIds: string[] = [];
  @State private tick: number = 0;
  private tickTimer: number = -1;
  /** turn/step are per session; the ball follows exactly one session at a time. */
  private progress: Map<string, SessionProgress> = new Map();
  @State private followSession: string = '';
  @State private lastActivity: string = '';
  private pollTimer: number = -1;
  private snapshotBusy: boolean = false;
  private eventSessionId: string = '';
  private pendingTurn: number = 0;
  private pendingStep: number = 0;
  /** Approvals discovered on the http thread; flushed into @State on the UI thread. */
  private pendingApprovalQueue: PendingApprovalView[] = [];
  private resolvedApprovalQueue: string[] = [];
  @State private approvals: PendingApprovalView[] = [];
  private flushTimer: number = -1;
  /** SSE subscribes to all sessions until the user explicitly picks one. */
  private userPickedSession: boolean = false;

  aboutToAppear(): void {
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    if (context.abilityInfo.name === 'MainAbility') {
      this.darkMode = this.getUIContext().getMediaQuery().matchMediaSync('(dark-mode: true)').matches;
    }
    this.store = new PanelStore(context);
    this.disposed = false;
    this.pet = new FloatPetPresenter(context);
    this.inlinePet = this.pet.inline;
    // Dispatch from the floating window in the main page's UI context.
    const mainUI = this.getUIContext();
    this.pet.onDoubleTap(() => {
      mainUI.runScopedTask(() => {
        this.requestPetWeb();
      });
    });
    this.keepAlive = new KeepAlivePresenter(context);
    this.notifier = new NotificationPresenter(context);
    this.notifier.requestEnable().then((granted: boolean) => {
      this.appendLine(granted ? '通知已启用（L0 可用）' : '通知未启用：L0 兜底不可用');
    });
    this.stream.listen(
      (type: string, data: string) => {
        this.appendEvent(type, data);
      },
      (state: string, detail: string) => {
        this.onStreamStatus(state, detail);
      }
    );
    const pending: string = AppStorage.get<string>('pendingImportUrl') ?? '';
    if (pending.length > 0) {
      AppStorage.setOrCreate<string>('pendingImportUrl', '');
      this.importUrl = pending;
    }
    this.loadSaved(pending);
  }

  /** Page hidden == app went to background (onPageShow handles the return). */
  onPageHide(): void {
    this.panelShown = false;
    this.scheduleApprovalClock();
    this.startBackgroundPoll();
  }

  aboutToHide(): void {
    this.startBackgroundPoll();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.keepAlive?.stop();
    this.pet?.dispose();
    this.nodeEpoch++;
    this.panelShown = false;
    if (this.journalTimer !== -1) {
      clearTimeout(this.journalTimer);
      this.lastJournalAt = 0;
      this.publishTelemetry();
    }
    this.journalTimer = -1;
    this.cancelPetLaunch();
    this.petEpoch++;
    this.snapshotEpoch++;
    this.cancelBootstrap();
    this.stopBackgroundPoll();
    this.stopEvents();
    this.stream.listen(() => {}, () => {});
    if (this.petHeartbeatTimer !== -1) {
      clearInterval(this.petHeartbeatTimer);
      this.petHeartbeatTimer = -1;
    }
    if (this.petDriveTimer !== -1) {
      clearTimeout(this.petDriveTimer);
      this.petDriveTimer = -1;
    }
    if (this.flushTimer >= 0) {
      clearTimeout(this.flushTimer);
      this.flushTimer = -1;
    }
    if (this.tickTimer >= 0) {
      clearTimeout(this.tickTimer);
      this.tickTimer = -1;
    }
  }

  /**
   * The node page writes the active node; pick it up without a restart.
   * @returns true when the connection was rebuilt for a different node.
   */
  private async syncActiveNode(): Promise<boolean> {
    if (this.store === null || this.disposed) return false;
    const epoch: number = ++this.nodeEpoch;
    try {
      const node: NodeInfo | undefined = await this.store.activeNode();
      if (epoch !== this.nodeEpoch) return true;
      if (node === undefined && this.activeNodeId.length === 0) return false;
      if (node !== undefined && node.id === this.activeNodeId && this.api !== null) return false;
      const previous: string = this.activeNodeId;
      this.stopBackgroundPoll();
      this.cancelBootstrap();
      this.stream.stop();
      this.api = null;
      this.petDriveState = 'idle';
      this.pendingPetDrive = '';
      this.pendingPetDriveText = '';
      this.authFailed = false;
      this.streamLive = false;
      this.needsResync = false;
      this.linkHint = '';
      this.connected = false;
      this.activeNodeId = node?.id ?? '';
      this.importUrl = node?.baseUrl ?? '';
      this.routeUrl = this.importUrl;
      this.primaryUrl = this.importUrl;
      this.webRevision++;
      this.sessions = [];
      this.allSessions = [];
      this.sessionCount = 0;
      this.approvals = [];
      this.pendingApprovalQueue = [];
      this.resolvedApprovalQueue = [];
      this.rememberIds = [];
      if (previous.length > 0) this.pendingDecision = '';
      this.syncApprovalNotification();
      this.scheduleApprovalClock();
      this.followSession = '';
      this.activeSessionId = '';
      this.userPickedSession = false;
      this.resetProgress();
      this.clearLogs();
      this.journalKey = '';
      this.lastJournalAt = 0;
      this.resumeEpoch = '';
      this.restoring = true;
      this.stream.setResumeSince(0);
      this.petEpoch++;
      if (this.petDriveTimer !== -1) clearTimeout(this.petDriveTimer);
      this.petDriveTimer = -1;
      if (node === undefined) {
        this.restoring = false;
        this.status = '请选择节点';
        await this.rebindPetToNode();
        return true;
      }
      this.status = `正在连接 ${node.name}…`;
      const api: PanelApi | null = await this.store.loadNodeApi(node);
      if (epoch !== this.nodeEpoch) return true;
      if (api === null) {
        this.restoring = false;
        this.status = '没有设备令牌，请重新配对';
        await this.rebindPetToNode();
        return true;
      }
      const session: string = await this.store.loadLastSession(node.id);
      if (epoch !== this.nodeEpoch) return true;
      this.activeSessionId = session;
      this.api = api;
      await this.restoreJournal();
      if (api !== this.api || this.disposed) return true;
      this.restoring = false;
      this.appendLine(`连接节点：${node.name}`);
      await this.refreshSessions();
      if (api !== this.api || this.disposed) return true;
      this.openEvents();
      this.startBackgroundPoll();
      if (previous.length > 0 && !this.authFailed) await this.rebindPetToNode();
      return true;
    } catch (error) {
      if (epoch === this.nodeEpoch) {
        this.restoring = false;
        this.status = `读取节点失败：${this.describe(error)}`;
      }
      return true;
    }
  }

  /**
   * Background catch-up: the OS may suspend the SSE socket, so while the page is
   * in the background we poll a tiny snapshot and keep ball/card/notification live.
   */
  private startBackgroundPoll(): void {
    if (this.disposed || this.panelShown || this.authFailed || this.pollTimer >= 0 || this.api === null) return;
    // A live stream carries approvals immediately. Keep a slow safety net for
    // suspended sockets; back off on repeated identical or unreachable snapshots.
    const delay: number = this.streamLive ? 30000 : Math.min(30000, 3000 * Math.pow(2, this.quietPolls));
    this.pollTimer = setTimeout(() => {
      this.pollTimer = -1;
      this.pollSnapshot().then(() => this.startBackgroundPoll());
    }, delay);
  }

  private stopBackgroundPoll(): void {
    if (this.pollTimer >= 0) clearTimeout(this.pollTimer);
    this.pollTimer = -1;
    this.quietPolls = 0;
  }

  private resetProgress(): void {
    this.snapshotEpoch++;
    this.snapshotSeq = 0;
    this.snapshotSeen = false;
    this.lastSeq = 0;
    this.pendingTurn = 0;
    this.pendingStep = 0;
    this.lastTurn = 0;
    this.lastStep = 0;
    this.lastActivity = '';
    this.progress.clear();
  }

  private async pollSnapshot(): Promise<void> {
    if (this.api === null || this.authFailed || this.disposed || this.snapshotBusy) {
      return;
    }
    const api: PanelApi = this.api;
    const epoch: number = this.snapshotEpoch;
    this.snapshotBusy = true;
    this.quietPolls = Math.min(4, this.quietPolls + 1);
    try {
      const snapshot: SnapshotResponse = await api.snapshot();
      if (!snapshot.ok || api !== this.api || epoch !== this.snapshotEpoch) {
        return;
      }
      if (typeof snapshot.seq === 'number') {
        if (snapshot.seq < Math.max(this.lastSeq, this.snapshotSeq)) {
          return;
        }
        if (snapshot.seq === this.snapshotSeq && this.snapshotSeen) return;
        this.snapshotSeen = true;
        this.quietPolls = 0;
        // Never advance the SSE cursor: approval events still need replaying.
        this.snapshotSeq = snapshot.seq;
      }
      let target: string = this.followSession;
      let newest: number = -1;
      for (const sid of Object.keys(snapshot.progress)) {
        const item: SnapshotProgress = snapshot.progress[sid];
        if (!this.userPickedSession && item.at >= newest) {
          newest = item.at;
          target = sid;
        }
        const cached: SessionProgress | undefined = this.progress.get(sid);
        const record: SessionProgress = new SessionProgress();
        record.turn = item.turn ?? cached?.turn ?? 0;
        record.step = item.step ?? (cached?.turn === record.turn ? cached.step : 0);
        if (cached === undefined || record.turn > cached.turn ||
          (record.turn === cached.turn && record.step >= cached.step)) {
          this.progress.set(sid, record);
        }
      }
      const saved: SessionProgress | undefined = this.progress.get(target);
      if (saved !== undefined) {
        this.followSession = target;
        this.pendingTurn = saved.turn;
        this.pendingStep = saved.step;
        this.lastTurn = saved.turn;
        this.lastStep = saved.step;
      }
      if (snapshot.latest !== null && (!this.userPickedSession || snapshot.latest.sessionId === target)) {
        this.lastActivity = snapshot.latest.text;
      }
      // Refresh the carriers without touching the UI list (page is hidden anyway).
      this.syncApprovalNotification();
      this.publishTelemetry();
    } catch {
      // Network blips are expected in the background; the next tick retries.
    } finally {
      this.snapshotBusy = false;
    }
  }
  onPageShow(): void {
    this.panelShown = true;
    this.scheduleApprovalClock();
    this.consumePetWeb();
    this.showLatestLogs();
    this.stopBackgroundPoll();
    this.snapshotEpoch++;
    // Restore the desktop pet once the bridge is ready: the pet must be created while
    // the app is foreground, and the overlay URL is only known after the node connect.
    if (!this.petRestoreTried) {
      this.restorePetIfNeeded();
    }
    // Coming back from the node page may mean a different host: rebuild first and
    // skip the old-node resync, otherwise the session list keeps the old host.
    if (this.initializing && this.activeNodeId.length === 0) return;
    this.syncActiveNode().then((switched: boolean) => {
      if (switched) {
        return;
      }
      if (this.api !== null && !this.authFailed && !this.disposed && !this.restoring) {
        this.appendLine('回到前台，重新同步');
        if (!this.streamLive) {
          this.stream.setResumeSince(this.lastSeq);
          this.stream.restart();
        }
        this.refreshSessions();
      }
    });
  }

  /** Human hint for the bridge's upstream error (docs §4.2). */
  private petErrorText(error: string | null | undefined): string {
    if (error === 'http_404') {
      return '宿主未安装/未加载 dsh-pet（404）';
    }
    if (error === undefined || error === null || error.length === 0) {
      return '未安装';
    }
    return error;
  }

  /**
   * Cold-start restore, deferred until the bridge is ready (api != null): the overlay
   * URL comes from `/api/panel/pet/status`, and the pet window must be created while
   * the app is foreground. Called from onPageShow and after a successful bootstrap.
   */
  private async restorePetIfNeeded(): Promise<void> {
    if (this.disposed || this.authFailed || this.petRestoreTried || this.pet === null || this.api === null) {
      return;
    }
    this.petRestoreTried = true;
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const enabled: boolean = await FloatPetPresenter.wasEnabled(context);
    if (!enabled) {
      return;
    }
    if (this.petVisible) {
      // It was rebuilt from the rawfile fallback before the bridge answered; upgrade it.
      await this.refreshPetOverlay();
      return;
    }
    await this.togglePet();
  }

  /** Renew in place. Late replies must never re-open a closed or switched window. */
  private async refreshPetOverlay(): Promise<void> {
    const api: PanelApi | null = this.api;
    const pet: FloatPetPresenter | null = this.pet;
    if (this.petRefreshing || !this.petVisible || pet === null || api === null) {
      return;
    }
    const epoch: number = this.petEpoch;
    this.petRefreshing = true;
    pet.deferRefresh();
    try {
      const info: PetStatusInfo = await api.petStatus();
      if (epoch !== this.petEpoch || api !== this.api || !this.petVisible || !pet.isRunning()) {
        return;
      }
      if (info.ok && info.available && typeof info.overlay === 'string' && info.overlay.length > 0) {
        pet.setOverlay(info.overlay);
        if (!this.petFromHost) {
          this.appendLine('桌宠已切换到宿主动画（dsh-pet）');
        }
        this.petFromHost = true;
      }
    } finally {
      this.petRefreshing = false;
    }
  }

  /**
   * Mirror the followed session's phase onto the desktop pet (bridge `/api/panel/pet/drive`):
   * dsh-pet's own workStatus is global across every session on the host, so without this the
   * pet reacts to whichever session happens to emit the newest event.
   */
  private syncPetDrive(type: string, payload: PanelEventPayload): void {
    if (this.api === null) {
      return;
    }
    let state: string = '';
    let text: string = '';
    if (type === 'turn/start') {
      state = 'thinking';
      text = '让我想想…';
    } else if (type === 'step/start') {
      // A step starts model generation, not a tool. Preserve the turn/start cue
      // even when both events arrive in the same throttling window.
      if (this.petDriveState === 'thinking') return;
      state = 'thinking';
    } else if (type === 'tool/call') {
      state = 'working';
      text = this.petToolLine(payload);
    } else if (type === 'tool/result') {
      state = 'working';
    } else if (type === 'approval/request' || type === 'approval/asked') {
      state = 'waiting';
      text = '这个操作要你点头';
    } else if (type === 'turn/end') {
      state = payload.ok === false || payload.outcome === 'error' ? 'error' : 'success';
      text = state === 'error' ? '这轮出错了' : '这轮搞定啦';
    }
    if (state.length === 0) {
      return;
    }
    this.petDriveState = state;
    this.queuePetDrive(state, text);
  }

  /**
   * Plain-language wording for one tool call ("正在看 README.md"), closer to the web UI's
   * status line than the tool's machine name. `payload.summary` is the host's short
   * description (title/command); when it is missing the tool name is used as-is.
   */
  private petToolLine(payload: PanelEventPayload): string {
    const tool: string = typeof payload.tool === 'string' ? payload.tool : '';
    const name: string = tool.toLowerCase();
    const summary: string = typeof payload.summary === 'string' ? payload.summary : '';
    let verb: string = '正在用';
    if (name.indexOf('read') >= 0 || name.indexOf('view') >= 0 || name.indexOf('cat') >= 0
      || name.indexOf('open') >= 0) {
      verb = '正在看';
    } else if (name.indexOf('edit') >= 0 || name.indexOf('write') >= 0 || name.indexOf('patch') >= 0) {
      verb = '正在改';
    } else if (name.indexOf('grep') >= 0 || name.indexOf('search') >= 0 || name.indexOf('glob') >= 0
      || name.indexOf('rg') >= 0) {
      verb = '正在翻';
    } else if (name.indexOf('bash') >= 0 || name.indexOf('shell') >= 0 || name.indexOf('exec') >= 0) {
      verb = '正在跑';
    } else if (name.indexOf('web') >= 0 || name.indexOf('fetch') >= 0 || name.indexOf('http') >= 0) {
      verb = '正在上网查';
    } else if (name.indexOf('todo') >= 0 || name.indexOf('plan') >= 0) {
      verb = '正在理流程';
    }
    let target: string = summary.length > 0 ? summary : tool;
    if (target.length > 24) {
      target = `${target.substring(0, 24)}…`;
    }
    return target.length === 0 ? '正在动手…' : `${verb} ${target}`;
  }

  /**
   * A different node is a different bridge (and possibly another dsh-pet): the pet window
   * still runs the OLD node's signed overlay URL, so it keeps the previous host's state
   * and ignores the switch. Re-query the new host and reload the overlay in place.
   */
  private async rebindPetToNode(): Promise<void> {
    const epoch: number = ++this.petEpoch;
    this.petDriveState = 'idle';
    this.pendingPetDrive = '';
    this.pendingPetDriveText = '';
    this.lastPetDrive = '';
    this.lastPetDriveText = '';
    if (this.pet === null || !this.petVisible) {
      return;
    }
    if (this.api === null) {
      await this.pet.hide();
      this.petVisible = false;
      return;
    }
    let overlayUrl: string = '';
    try {
      const petInfo: PetStatusInfo = await this.api.petStatus();
      if (petInfo.ok && petInfo.available && typeof petInfo.overlay === 'string'
        && petInfo.overlay.length > 0) {
        overlayUrl = petInfo.overlay;
      }
    } catch (error) {
      console.info(`[panel] pet rebind status failed: ${JSON.stringify(error)}`);
    }
    if (epoch !== this.petEpoch) {
      return;
    }
    this.petFromHost = overlayUrl.length > 0;
    const ok: boolean = await this.pet.show(overlayUrl);
    this.petVisible = ok;
    if (ok) {
      this.startPetHeartbeat();
      this.petDriveState = 'idle';
      this.queuePetDrive('idle');
    }
    this.appendLine(overlayUrl.length > 0 ? '桌宠已跟着切到新节点' : '新节点没有 dsh-pet，桌宠用本地动画');
    console.info(`[panel] pet rebind ok=${ok} host=${this.petFromHost}`);
  }

  /**
   * Keep the pet pinned to the followed session even while it is idle: without a
   * heartbeat the bridge drive entry expires (12s) and the overlay falls back to
   * dsh-pet's global workStatus, i.e. whatever other session on the host is busiest.
   */
  private startPetHeartbeat(): void {
    if (this.petHeartbeatTimer !== -1 || !this.petVisible || this.disposed || this.authFailed) {
      return;
    }
    this.petHeartbeatTimer = setInterval(() => {
      if (!this.petVisible || this.api === null || this.authFailed) {
        clearInterval(this.petHeartbeatTimer);
        this.petHeartbeatTimer = -1;
        return;
      }
      if (this.pet !== null && this.pet.needsRefresh()) {
        this.refreshPetOverlay();
      }
      if (Date.now() - this.lastPetDriveAt < 1000) {
        return;
      }
      const state: string = this.petDriveState.length === 0 ? 'idle' : this.petDriveState;
      this.lastPetDrive = state;
      this.lastPetDriveText = '';
      this.lastPetDriveAt = Date.now();
      this.api.petDrive(state).then((ok: boolean) => {
        console.info(`[panel] heartbeat drive ${state} ok=${ok}`);
        if (!ok) {
          console.info(`[panel] pet drive heartbeat rejected: ${state}`);
        }
      });
    }, 5000);
  }

  /**
   * Coalesce drive pushes: the host rate-limits `/api/panel/*` (429 RATE_LIMITED) and a
   * busy turn emits events every few ms. Keep only the newest phase and send at most
   * once per window; the overlay treats a drive entry as fresh for 12s.
   */
  private queuePetDrive(state: string, text: string = ''): void {
    if (this.petDriveTimer !== -1 && state === this.pendingPetDrive && text.length === 0) {
      // A fast tool/result should not erase its still-queued tool/call description.
      return;
    }
    this.pendingPetDrive = state;
    this.pendingPetDriveText = text;
    if (state === this.lastPetDrive && text === this.lastPetDriveText) {
      return;
    }
    const wait: number = Math.max(0, 800 - (Date.now() - this.lastPetDriveAt));
    if (this.petDriveTimer !== -1) {
      return;
    }
    if (wait === 0) {
      this.flushPetDrive();
      return;
    }
    this.petDriveTimer = setTimeout(() => {
      this.petDriveTimer = -1;
      this.flushPetDrive();
    }, wait);
  }

  private flushPetDrive(): void {
    const state: string = this.pendingPetDrive;
    const text: string = this.pendingPetDriveText;
    if (state.length === 0 || this.api === null || this.authFailed || !this.petVisible) {
      return;
    }
    if (state === this.lastPetDrive && text === this.lastPetDriveText) {
      return;
    }
    this.lastPetDrive = state;
    this.lastPetDriveText = text;
    this.lastPetDriveAt = Date.now();
    this.api.petDrive(state, text).then((ok: boolean) => {
      if (!ok) {
        console.info(`[panel] pet drive rejected: ${state}`);
      }
    });
  }

  private requestFlush(): void {
    if (this.disposed || this.flushTimer !== -1) return;
    this.flushTimer = setTimeout(() => {
      this.flushTimer = -1;
      this.flushPending();
    }, 250);
  }

  private scheduleApprovalClock(): void {
    if (this.tickTimer >= 0) clearTimeout(this.tickTimer);
    this.tickTimer = -1;
    if (this.disposed || this.approvals.length === 0) return;
    const now: number = Date.now();
    let delay: number = this.panelShown && !this.webVisible && this.activeTab === 0 ? 1000 : APPROVAL_TTL_MS;
    for (const item of this.approvals) {
      delay = Math.min(delay, item.receivedAt + APPROVAL_TTL_MS - now);
    }
    this.tickTimer = setTimeout(() => {
      this.tickTimer = -1;
      const at: number = Date.now();
      const current: PendingApprovalView[] = this.approvals.filter((item: PendingApprovalView) => at - item.receivedAt < APPROVAL_TTL_MS);
      if (current.length !== this.approvals.length) {
        this.approvals = current;
        this.syncApprovalNotification();
        this.requestFlush();
      }
      this.tick = at;
      this.scheduleApprovalClock();
    }, Math.max(1, delay));
  }

  private flushPending(): void {
    if (this.pendingTurn !== this.lastTurn || this.pendingStep !== this.lastStep) {
      this.lastTurn = this.pendingTurn;
      this.lastStep = this.pendingStep;
      if (this.followSession.length > 0) {
        const record: SessionProgress = new SessionProgress();
        record.turn = this.lastTurn;
        record.step = this.lastStep;
        this.progress.set(this.followSession, record);
      }
    }
    if (this.pendingApprovalQueue.length > 0 || this.resolvedApprovalQueue.length > 0) {
      const current: PendingApprovalView[] = this.approvals.slice();
      for (const view of this.pendingApprovalQueue) {
        if (!current.some((item) => item.approvalId === view.approvalId)) {
          current.push(view);
        }
      }
      const resolved: string[] = this.resolvedApprovalQueue;
      this.pendingApprovalQueue = [];
      this.resolvedApprovalQueue = [];
      const now: number = Date.now();
      // Local TTL: a card whose server-side queue entry is gone (host restart,
      // timeout) must not linger forever.
      this.approvals = current
        .filter((item) => now - item.receivedAt < APPROVAL_TTL_MS)
        .filter((item) => !resolved.includes(item.approvalId));
      // L0 fallback: whenever the floating carriers are not showing the approval,
      // the notification must carry it (and its Allow/Reject buttons).
      this.syncApprovalNotification();
      this.syncProgressNotification();
      this.scheduleApprovalClock();
    }
    this.publishTelemetry();
    if (this.pendingLines.length > 0) {
      this.events = this.events.concat(this.pendingLines).slice(-MAX_LOG_LINES);
      this.pendingLines = [];
      this.showLatestLogs();
    }
  }

  private ballText(): string {
    // The ball renders roughly a dozen characters, so progress goes first and the
    // session title is only a hint — otherwise the numbers never become visible.
    const title: string = this.ballTitle();
    if (this.lastTurn === 0 && this.lastStep === 0) {
      return title.length > 0 ? `${title} · 待命` : '待命';
    }
    const progress: string[] = [];
    if (this.lastTurn > 0) {
      progress.push(`T${this.lastTurn}`);
    }
    if (this.lastStep > 0) {
      progress.push(`S${this.lastStep}`);
    }
    const suffix: string = progress.join('·');
    return title.length > 0 ? `${suffix} · ${title}` : suffix;
  }

  /** Six characters of title is all the ball can afford next to the numbers. */
  private ballTitle(): string {
    const full: string = this.titleOf(this.followSession);
    return full.length > 6 ? full.substring(0, 6) : full;
  }

  private sessionLabel(): string {
    if (this.followSession.length === 0) {
      return '随时待命';
    }
    const title: string = this.shortTitle(this.followSession);
    return title.length > 0 ? title : this.followSession.substring(8, 16);
  }
  private shortTitle(sessionId: string): string {
    const full: string = this.titleOf(sessionId);
    return full.length > 12 ? `${full.substring(0, 11)}…` : full;
  }

  private titleOf(sessionId: string): string {
    if (sessionId.length === 0) {
      return '';
    }
    for (const row of this.allSessions) {
      if (row.sessionId === sessionId) {
        return row.title.length > 0 ? row.title : '';
      }
    }
    return '';
  }

  private activeTitle(): string {
    for (const row of this.allSessions) {
      if (row.sessionId === this.activeSessionId) {
        return row.title.length > 0 ? row.title : '(未命名)';
      }
    }
    return '';
  }

  /** Publish the current picture for the ArkWeb workspace (native → web handover). */
  private publishTelemetry(): void {
    const approval: PendingApprovalView | null = this.approvals.length > 0 ? this.approvals[0] : null;
    const state: PanelTelemetry = {
      connected: this.connected,
      sessionId: this.activeSessionId,
      title: this.activeTitle(),
      turn: this.lastTurn,
      step: this.lastStep,
      status: this.ballText(),
      approvalCount: this.approvals.length,
      approvalId: approval === null ? '' : approval.approvalId,
      approvalPreview: approval === null ? '' : approval.preview,
      updatedAt: Date.now()
    };
    this.hub.publish(state);
    this.saveJournalThrottled(state);
  }

  /** Cold-start journal: cheap enough to write every 5s, never on the hot path. */
  private saveJournalThrottled(state: PanelTelemetry): void {
    const now: number = Date.now();
    if (this.store === null || this.activeNodeId.length === 0 || this.restoring || this.api === null) return;
    if (now - this.lastJournalAt < 5000) {
      if (this.journalTimer < 0 && !this.disposed) {
        this.journalTimer = setTimeout(() => {
          this.journalTimer = -1;
          this.publishTelemetry();
        }, 5000 - (now - this.lastJournalAt));
      }
      return;
    }
    // Save the applied SSE sequence, never the snapshot high-water mark or an
    // approval preview. A host generation is mandatory for cold-start replay.
    const epoch: string = this.resumeEpoch;
    const record: PanelJournal = {
      sessionId: state.sessionId, followed: this.followSession,
      turn: state.turn, step: state.step, status: state.status, updatedAt: 0,
      cursor: epoch.length > 0 ? this.lastSeq : 0, epoch: epoch
    };
    const key: string = JSON.stringify(record);
    if (key === this.journalKey) return;
    this.journalKey = key;
    this.lastJournalAt = now;
    record.updatedAt = now;
    (this.store as PanelStore).saveJournal(JSON.stringify(record), this.activeNodeId);
  }

  private async restoreJournal(): Promise<void> {
    if (this.store === null) {
      return;
    }
    const nodeId: string = this.activeNodeId;
    const api: PanelApi | null = this.api;
    try {
      const raw: string = await (this.store as PanelStore).loadJournal(nodeId);
      if (this.disposed || api !== this.api || nodeId !== this.activeNodeId || raw.length === 0) return;
      const saved: PanelJournal = JSON.parse(raw) as PanelJournal;
      if (typeof saved.sessionId !== 'string' || !Number.isFinite(saved.step) || !Number.isFinite(saved.turn)) return;
      if (typeof saved.epoch === 'string' && /^[a-f0-9]{32}$/.test(saved.epoch) &&
        typeof saved.cursor === 'number' && Number.isSafeInteger(saved.cursor) && saved.cursor > 0) {
        this.resumeEpoch = saved.epoch;
        this.lastSeq = saved.cursor;
      }
      if (saved.followed) {
        const progress: SessionProgress = new SessionProgress();
        progress.turn = saved.turn;
        progress.step = saved.step;
        this.progress.set(saved.followed, progress);
      }
      this.pendingTurn = saved.turn;
      this.pendingStep = saved.step;
      this.lastTurn = saved.turn;
      this.lastStep = saved.step;
      if (this.activeSessionId.length === 0 && saved.sessionId.length > 0) {
        this.activeSessionId = saved.sessionId;
      }
      const ageMinutes: number = Math.max(0, Math.round((Date.now() - saved.updatedAt) / 60000));
      this.appendLine(`上次运行：${saved.status}（${ageMinutes} 分钟前）`);

    } catch {
      // Corrupt journal: ignore and continue.
    }
  }

  private async togglePet(): Promise<void> {
    const epoch: number = ++this.petEpoch;
    if (this.pet === null) {
      return;
    }
    if (this.petVisible) {
      await this.pet.hide();
      this.petVisible = false;
      this.appendLine('桌宠已关闭');
      return;
    }
    this.petX = this.petStartX = 0;
    this.petY = this.petStartY = 0;
    if (!this.inlinePet && !FloatPetPresenter.isSupported()) {
      this.appendLine('悬浮桌宠不可用：设备不支持 SessionManager');
      return;
    }
    // Ask the host bridge whether dsh-pet is installed; when it is, the overlay is
    // the bridge's signed page whose animations follow the real pet state. Otherwise
    // fall back to the bundled rawfile idle animation.
    let overlayUrl: string = '';
    if (this.api !== null) {
      try {
        const petInfo: PetStatusInfo = await this.api.petStatus();
        if (petInfo.ok && petInfo.available && typeof petInfo.overlay === 'string' && petInfo.overlay.length > 0) {
          overlayUrl = petInfo.overlay;
          const petCount: number = petInfo.meta === null || petInfo.meta === undefined ? 0 : petInfo.meta.pets.length;
          this.appendLine(`桌宠动画来自宿主（dsh-pet · ${petCount} 只）`);
        } else {
          this.appendLine(`宿主 dsh-pet 不可用（${this.petErrorText(petInfo.error)}），使用本地演示动画`);
          console.info(`[panel] pet unavailable: ${petInfo.error ?? 'unavailable'}`);
        }
      } catch (error) {
        this.appendLine('桌宠状态查询失败，使用本地演示动画');
        console.info(`[panel] petStatus threw: ${JSON.stringify(error)}`);
      }
    }
    if (epoch !== this.petEpoch) {
      return;
    }
    this.petFromHost = overlayUrl.length > 0;
    const ok: boolean = await this.pet.show(overlayUrl);
    this.petVisible = ok;
    if (ok) {
      // Pin the pet to the followed session from the first frame; events refine it.
      this.petDriveState = 'idle';
      this.queuePetDrive('idle');
      this.startPetHeartbeat();
    }
    this.appendLine(ok
      ? (this.inlinePet ? '面板桌宠已开启，双击打开网页' : '悬浮桌宠已开启：拖动本体移动，双击打开网页')
      : '悬浮桌宠启动失败：请检查悬浮窗授权及设备是否支持双浮窗（见 hilog）');
  }
  private cancelPetLaunch(): void {
    this.petLaunchSeq++;
    if (this.petLaunchTimer !== -1) {
      clearTimeout(this.petLaunchTimer);
      this.petLaunchTimer = -1;
    }
  }

  private consumePetWeb(): void {
    if (!this.pendingPetWeb || !this.panelShown || !this.panelForeground) return;
    this.cancelPetLaunch();
    this.pendingPetWeb = false;
    this.notifier?.cancel('pet-entry');
    this.showTools = false;
    const alreadyOpen: boolean = this.webVisible;
    this.openWebSurface();
    this.pet?.showHint(alreadyOpen ? '已在 DSH 网页' : '已打开 DSH 网页');
  }

  private requestPetWeb(): void {
    this.cancelPetLaunch();
    this.pendingPetWeb = true;
    if (this.panelShown && this.panelForeground) {
      this.consumePetWeb();
      return;
    }
    const seq: number = this.petLaunchSeq;
    // A successful startAbility promise is not proof of a foreground transition.
    this.petLaunchTimer = setTimeout(() => {
      console.warn('[panel] pet foreground confirmation timed out');
      this.notifyPetWeb(seq);
    }, 3000);
    this.restorePetPanel(seq);
  }

  private async restorePetPanel(seq: number): Promise<void> {
    // pendingPetWeb already carries the intent. Avoid a second onNewWant on restore.
    const restored: boolean = this.pet !== null &&
      await this.pet.restorePanel({ 'panelOpenWeb': true });
    if (!restored && seq === this.petLaunchSeq && this.pendingPetWeb) {
      await this.bringToFront(true, seq);
    }
  }

  private async notifyPetWeb(seq: number): Promise<void> {
    if (seq !== this.petLaunchSeq || !this.pendingPetWeb) return;
    this.cancelPetLaunch();
    const current: number = this.petLaunchSeq;
    const ok: boolean = this.notifier !== null &&
      await this.notifier.publishEntry('双击桌宠 · 点此打开 DSH 网页', true);
    if (current !== this.petLaunchSeq) {
      if (ok && !this.pendingPetWeb) this.notifier?.cancel('pet-entry');
      return;
    }
    this.pet?.showHint(ok ? '点通知打开网页' : '请打开 DSH 面板', 3500);
  }

  private async bringToFront(web: boolean = false, seq: number = 0): Promise<void> {
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const want: Want = {
        bundleName: context.abilityInfo.bundleName,
        abilityName: context.abilityInfo.name
      };
      if (web) {
        want.parameters = { 'panelOpenWeb': true };
      }
      await context.startAbility(want);
      return;
    } catch (error) {
      const businessError: BusinessError = error as BusinessError;
      hilog.warn(0x0001, 'panel', 'bringToFront blocked: %{public}s', String(businessError.code));
    }
    if (web) {
      await this.notifyPetWeb(seq);
    }
  }
  private syncApprovalNotification(): void {
    if (this.notifier === null) {
      return;
    }
    for (const stale of this.notifiedApprovals.slice()) {
      if (!this.approvals.some((pending) => pending.approvalId === stale)) {
        this.notifier.cancel(stale);
        this.notifiedApprovals.splice(this.notifiedApprovals.indexOf(stale), 1);
      }
    }
    if (this.approvals.length === 0) {
      this.notifiedApprovalId = '';
      return;
    }
    const item: PendingApprovalView = this.approvals[0];
    if (item.approvalId === this.notifiedApprovalId) {
      return;
    }
    this.notifiedApprovalId = item.approvalId;
    this.notifiedApprovals.push(item.approvalId);
    this.notifier.publishApproval(item.approvalId, item.toolName, item.preview);
    this.appendLine(`已推送审批通知：${item.approvalId}`);
  }

  private syncProgressNotification(): void {
    if (this.notifier === null) {
      return;
    }
    const now: number = Date.now();
    if (now - this.lastNotifyAt < 30000) {
      return;
    }
    this.lastNotifyAt = now;
    this.notifier.publishProgress('session', {
      title: `DSH · ${this.connected ? '已连接' : '未连接'}`,
      text: this.ballText()
    });
  }

  /** Notification buttons relaunch the ability with `panelDecision` parameters. */
  private consumePendingDecision(): void {
    const raw: string = this.pendingDecision;
    if (this.disposed || this.api === null || !this.connected || raw.length === 0) {
      return;
    }
    this.pendingDecision = '';
    const parts: string[] = raw.split('|');
    if (parts.length !== 2 || parts[0].length === 0 || !this.approvals.some((entry: PendingApprovalView) => entry.approvalId === parts[0])) {
      return;
    }
    const view: PendingApprovalView = new PendingApprovalView();
    view.approvalId = parts[0];
    view.receivedAt = Date.now();
    this.appendLine(`通知栏决策：${parts[0]} → ${parts[1]}`);
    this.decide(view, parts[1]);
  }

  private async toggleKeepAlive(): Promise<void> {
    if (this.keepAlive === null) {
      return;
    }
    if (this.keepAlive.isRunning()) {
      await this.keepAlive.stop();
      this.keepAliveUserStopped = true;
      this.keepAliveMode = '';
      this.appendLine('保活已停止');
      return;
    }
    const mode: string = await this.keepAlive.start();
    this.keepAliveUserStopped = false;
    this.keepAliveMode = this.keepAlive.isRunning() ? mode : '';
    this.appendLine(this.keepAlive.isRunning() ? `保活已启动：${mode}` : `保活失败：${mode}`);
  }

  private async loadSaved(pendingImport: string = ''): Promise<void> {
    try {
      if (pendingImport.length > 0) await this.connect();
      if (this.api === null) await this.syncActiveNode();
    } finally {
      this.initializing = false;
    }
  }

  /** `https://host/?token=...`, `dsh://connect?endpoint=…&token=…`, or a bare token. */
  private parseIntent(raw: string): ImportIntent | null {
    const text: string = raw.trim();
    if (text.length === 0) {
      return null;
    }
    if (text.startsWith('dsh://')) {
      const endpointMatch: RegExpMatchArray | null = text.match(/[?&]endpoint=([^&]+)/);
      const tokenMatch: RegExpMatchArray | null = text.match(/[?&]token=([A-Za-z0-9._~+/=-]+)/);
      if (endpointMatch === null || tokenMatch === null) {
        return null;
      }
      const endpoint: string = decodeURIComponent(endpointMatch[1]).replace(/\/+$/, '');
      return { baseUrl: endpoint, startupToken: tokenMatch[1] };
    }
    const tokenMatch: RegExpMatchArray | null = text.match(/[?&]token=([A-Za-z0-9._~+/=-]+)/);
    const startupToken: string = tokenMatch === null ? text : tokenMatch[1];
    let baseUrl: string = '';
    if (text.startsWith('http://') || text.startsWith('https://')) {
      const cut: number = text.indexOf('?');
      baseUrl = cut < 0 ? text : text.substring(0, cut);
    } else if (!text.includes('://') && text.includes('.')) {
      baseUrl = `https://${text}`;
    }
    if (baseUrl.length === 0) {
      return null;
    }
    return { baseUrl: baseUrl.replace(/\/+$/, ''), startupToken: startupToken };
  }

  /** Scan the QR printed by dsh web and import it straight away. */
  private async scanImport(): Promise<void> {
    try {
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.QR_CODE, scanCore.ScanType.ALL],
        enableMultiMode: false,
        enableAlbum: true
      };
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const result = await scanBarcode.startScanForResult(context, options);
      if (result.originalValue.length > 0) {
        this.importUrl = result.originalValue;
        await this.connect();
      }
    } catch (error) {
      this.appendLine(`扫码取消或失败：${this.describe(error)}`);
    }
  }
  private async connect(): Promise<void> {
    if (this.store === null || this.busy) {
      return;
    }
    if (this.api !== null && !this.importUrl.includes('?') && (this.importUrl === this.routeUrl || this.importUrl === this.primaryUrl)) {
      this.retryConnection();
      return;
    }
    let intent: ImportIntent | null = null;
    try {
      intent = this.parseIntent(this.importUrl);
    } catch {
      this.status = '配对链接格式有误';
      return;
    }
    if (intent === null) {
      this.status = '链接无效：需要一个 https://host/?token=… 形式的地址，或直接粘贴 token';
      return;
    }
    this.busy = true;
    this.status = '正在配对…';
    try {
      const api: PanelApi = new PanelApi(intent.baseUrl);
      const pair = await api.pairWithToken(intent.startupToken, 'HarmonyOS Phone');
      if (!pair.ok || pair.deviceToken === undefined) {
        this.status = `配对失败：${pair.code ?? 'UNKNOWN'}`;
        return;
      }
      if (this.disposed) return;
      await this.store.savePairedNode(intent.baseUrl, intent.startupToken, pair);
      await this.syncActiveNode();
    } catch (error) {
      this.status = `配对异常：${this.describe(error)}`;
    } finally {
      this.busy = false;
    }
  }

  private cancelBootstrap(): void {
    this.bootstrapEpoch++;
    if (this.bootstrapTimer !== -1) {
      clearTimeout(this.bootstrapTimer);
      this.bootstrapTimer = -1;
    }
  }

  private async refreshSessions(attempt: number = 0): Promise<void> {
    if (this.api === null || this.authFailed || this.disposed) {
      return;
    }
    this.cancelBootstrap();
    const epoch: number = this.bootstrapEpoch;
    const api: PanelApi = this.api;
    try {
      const bootstrap = await api.bootstrap();
      if (api !== this.api || epoch !== this.bootstrapEpoch) {
        return;
      }
      if (!bootstrap.ok) {
        this.status = `bootstrap 失败：${bootstrap.code ?? 'UNKNOWN'}`;
        // Startup can trip the host's per-device rate limit; retry briefly instead of
        // flipping the whole panel to offline (which also strands the pet overlay).
        if ((bootstrap.code ?? '') === 'RATE_LIMITED' && attempt < 3) {
          this.bootstrapTimer = setTimeout(() => {
            this.bootstrapTimer = -1;
            if (api === this.api && epoch === this.bootstrapEpoch) {
              this.refreshSessions(attempt + 1);
            }
          }, 1500 * (attempt + 1));
        }
        return;
      }
      const list: SessionRow[] = [];
      const source: SessionSummary[] = bootstrap.sessions ?? [];
      for (const item of source) {
        const row: SessionRow = new SessionRow();
        row.sessionId = item.sessionId;
        row.title = item.title ?? '(未命名)';
        row.running = item.running;
        row.steps = item.sessionStats?.steps ?? 0;
        row.updatedAt = item.updatedAt ?? 0;
        list.push(row);
      }
      list.sort((a: SessionRow, b: SessionRow) => b.updatedAt - a.updatedAt);
      this.allSessions = list;
      this.sessions = list.slice(0, Math.max(SESSION_PAGE, this.sessions.length));
      this.sessionCount = list.length;
      this.connected = !this.authFailed && this.linkHint.length === 0;
      this.restorePetIfNeeded();
      this.startPetHeartbeat();
      // The host is the authority on pending approvals: drop local cards it no
      // longer knows about (timeout, host restart, decided elsewhere).
      const pending: PendingApprovalView[] = [];
      const serverPending: PendingApproval[] = bootstrap.pendingApprovals ?? [];
      for (const item of serverPending) {
        const view: PendingApprovalView = new PendingApprovalView();
        view.approvalId = item.approvalId;
        view.toolName = item.toolName;
        view.preview = item.preview;
        view.sessionId = item.sessionId;
        view.receivedAt = Date.now();
        pending.push(view);
      }
      // Prefer the session the user last touched; otherwise the freshest one.
      if (this.followSession.length === 0) {
        const preferred: string = this.activeSessionId.length > 0
          ? this.activeSessionId
          : (this.sessions.length > 0 ? this.sessions[0].sessionId : '');
        this.followSession = preferred;
        const saved: SessionProgress | undefined = this.progress.get(preferred);
        this.lastTurn = saved === undefined ? 0 : saved.turn;
        this.lastStep = saved === undefined ? 0 : saved.step;
        this.pendingTurn = this.lastTurn;
        this.pendingStep = this.lastStep;
      }
      this.approvals = pending;
      this.scheduleApprovalClock();
      this.syncApprovalNotification();
      this.consumePendingDecision();
      this.requestFlush();
      const version: string = bootstrap.host?.dshVersion ?? '';
      this.status = this.linkHint || (version.length > 0 ? `已连接 · ${version} · ${list.length} 个会话` : `已连接 · ${list.length} 个会话`);
    } catch (error) {
      if (api !== this.api || epoch !== this.bootstrapEpoch) return;
      this.status = `同步失败：${this.describe(error)}`;
    }
  }

  private openEvents(): void {
    if (this.api === null || this.disposed || this.authFailed) {
      this.appendLine('! 未连接，无法订阅事件');
      return;
    }
    const scope: string = this.userPickedSession ? this.activeSessionId : '';
    this.appendLine(`SSE 订阅中… (${scope.length === 0 ? '全部会话' : scope})`);
    this.streamLive = false;
    this.stream.startApi(this.api, scope, this.lastSeq > 0 ? `${this.lastSeq}` : '', this.resumeEpoch);
  }

  private onStreamStatus(state: string, detail: string): void {
    if (this.disposed || this.api === null) return;
    if (state === 'route-changed') {
      this.routeUrl = this.api.getBaseUrl();
      this.needsResync = true;
      this.appendLine('已切换到同一节点的已验证线路');
      return;
    }
    if (state === 'connected') {
      const reconcile: boolean = this.needsResync || !this.connected;
      const epoch: string = this.stream.epoch();
      if (this.resumeEpoch && epoch && epoch !== this.resumeEpoch) this.resetProgress();
      this.resumeEpoch = epoch;
      this.streamLive = true;
      this.connected = true;
      this.needsResync = false;
      this.linkHint = '';
      this.restorePetIfNeeded();
      if (reconcile) {
        this.refreshSessions();
        this.pollSnapshot();
        this.refreshPetOverlay();
      }
    } else if (state === 'reconnecting' || state === 'offline' || state === 'network-restored' || state === 'auth-failed') {
      const wasLive: boolean = this.streamLive;
      this.streamLive = false;
      this.connected = false;
      this.authFailed = state === 'auth-failed';
      this.needsResync = true;
      this.linkHint = this.authFailed ? '授权失效，请重新配对' :
        (state === 'offline' ? '网络已断开' : (state === 'network-restored' ? '网络恢复，正在连接' : '连接中断，正在重试'));
      this.status = this.linkHint;
      this.appendLine(this.linkHint);
      if (wasLive || this.authFailed) this.stopBackgroundPoll();
      if (this.authFailed) {
        this.cancelBootstrap();
        this.approvals = [];
        this.pendingApprovalQueue = [];
        this.syncApprovalNotification();
        this.scheduleApprovalClock();
      }
    } else {
      return;
    }
    this.startBackgroundPoll();
    this.requestFlush();
  }

  private retryConnection(): void {
    if (this.api === null) {
      router.pushUrl({ url: 'dsh/pages/Nodes' });
      return;
    }
    if (this.authFailed) {
      router.pushUrl({ url: 'dsh/pages/Nodes' });
      return;
    }
    this.streamLive = false;
    this.connected = false;
    this.needsResync = true;
    this.linkHint = '正在重新连接';
    this.openEvents();
  }

  /** Show the persistent DSH web surface (mounted once, hidden instead of destroyed). */
  private openWebSurface(): void {
    console.info(`[panel] open web surface`);
    this.webVisible = true;
    this.scheduleApprovalClock();
  }

  private webBack: () => void = () => { this.webVisible = false; };

  /** Share the web chip's history handling with system back. */
  onBackPress(): boolean {
    console.info(`[panel] back webVisible=${this.webVisible}`);
    if (this.webVisible) {
      this.webBack();
      return true;
    }
    return false;
  }

  private stopEvents(): void {
    this.stream.stop();
  }

  private appendEvent(type: string, data: string): void {
    if (type === 'panel/reset') {
      this.resetProgress();
      this.resumeEpoch = this.stream.epoch();
      this.pendingApprovalQueue = [];
      this.resolvedApprovalQueue = [];
      this.approvals = [];
      this.rememberIds = [];
      this.scheduleApprovalClock();
      this.syncApprovalNotification();
      this.refreshSessions();
      this.requestFlush();
      return;
    }
    let behindSnapshot: boolean = false;
    let payload: PanelEventPayload = {};
    this.eventSessionId = '';
    try {
      const parsed: PanelEvent = JSON.parse(data) as PanelEvent;
      payload = parsed.payload ?? {};
      this.eventSessionId = parsed.sessionId ?? '';
      // Resume replays the host ring; the envelope seq is the de-duplicator
      // (payload.seq belongs to the DSH record and is usually null).
      const envelopeSeq: number = Number(parsed.seq ?? 0);
      if (envelopeSeq > 0) {
        if (envelopeSeq <= this.lastSeq) {
          return;
        }
        this.lastSeq = envelopeSeq;
        behindSnapshot = envelopeSeq <= this.snapshotSeq;
      }
      if (type === 'approval/request' || type === 'approval/asked') {
        const view: PendingApprovalView = new PendingApprovalView();
        view.approvalId = payload.approvalId ?? '';
        view.toolName = payload.toolName ?? payload.tool ?? 'tool';
        view.preview = payload.preview ?? payload.reason ?? '';
        view.riskLevel = payload.riskLevel ?? '';
        view.sessionId = parsed.sessionId;
        view.receivedAt = Date.now();
        if (view.approvalId.length > 0) {
          this.pendingApprovalQueue.push(view);
        }
      } else if (type === 'approval/resolved' || type === 'approval/decided') {
        const id: string = payload.approvalId ?? '';
        if (id.length > 0) {
          this.resolvedApprovalQueue.push(id);
        }
      }
    } catch {
      // Keep the raw line when the frame is not JSON.
    }
    if (behindSnapshot && (type === 'turn/start' || type === 'step/start' || type === 'step/end')) {
      return;
    }
    const parts: string[] = [type];
    const sid: string = this.eventSessionId;
    if (sid.length > 0 && this.followSession.length === 0) {
      this.followSession = sid;
    }
    // A fresh session takes over the ball unless the user pinned another one.
    if (type === 'session/created' && sid.length > 0 && !this.userPickedSession && sid !== this.followSession) {
      this.followSession = sid;
      this.pendingTurn = 0;
      this.pendingStep = 0;
    }
    // Work in progress anywhere becomes "the" followed session: a floating ball
    // stuck on an idle session is useless. An explicit tap still wins.
    const running: boolean = typeof payload.turn === 'number' || typeof payload.step === 'number';
    if (running && sid.length > 0 && !this.userPickedSession && sid !== this.followSession) {
      this.followSession = sid;
      const cached: SessionProgress | undefined = this.progress.get(sid);
      this.pendingTurn = cached === undefined ? 0 : cached.turn;
      this.pendingStep = cached === undefined ? 0 : cached.step;
      this.lastTurn = this.pendingTurn;
      this.lastStep = this.pendingStep;
    }
    const follows: boolean = sid.length === 0 || sid === this.followSession;
    if (follows) {
      this.syncPetDrive(type, payload);
    }
    if (typeof payload.turn === 'number') {
      parts.push(`turn ${payload.turn}`);
      if (follows) {
        if (payload.turn !== this.pendingTurn) {
          this.pendingStep = 0;
        }
        this.pendingTurn = payload.turn;
      }
    }
    if (typeof payload.step === 'number') {
      parts.push(`step ${payload.step}`);
      if (follows) {
        this.pendingStep = payload.step;
      }
    }
    if (payload.tool !== undefined) {
      parts.push(`${payload.tool}`);
    }
    if (payload.preview !== undefined) {
      parts.push(payload.preview);
    } else if (payload.summary !== undefined) {
      parts.push(payload.summary);
    }
    if (payload.tokens !== undefined) {
      parts.push(`${payload.tokens} tok`);
    }
    if (payload.outcome !== undefined) {
      parts.push(`→ ${payload.outcome}`);
    }
    const summary: string = parts.join(' · ');
    // The float card shows the newest activity, so keep it separate from the log.
    if (follows && !behindSnapshot) {
      this.lastActivity = summary.length > 90 ? `${summary.substring(0, 88)}…` : summary;
    }
    this.appendLine(summary);
  }

  private appendLine(line: string): void {
    if (this.disposed) return;
    const entry: LogEntry = new LogEntry();
    entry.id = ++this.logSerial;
    entry.line = `${new Date().toLocaleTimeString()}  ${line.length > 1024 ? line.substring(0, 1024) + '…' : line}`;
    if (this.pendingLines.length >= MAX_LOG_LINES) this.pendingLines.shift();
    this.pendingLines.push(entry);
    this.requestFlush();
  }

  private showLatestLogs(): void {
    if (this.pausedLogs || !this.panelShown || this.webVisible || this.activeTab !== 2) return;
    this.visibleLogs = this.events;
    if (this.visibleLogs.length > 0) {
      try {
        this.logScroller.scrollToIndex(this.visibleLogs.length - 1, false, ScrollAlign.END);
      } catch {
        // Initial tab attachment uses initialIndex instead.
      }
    }
  }

  private clearLogs(): void {
    this.pendingLines = [];
    this.events = [];
    this.visibleLogs = [];
    this.pausedLogs = false;
    this.requestFlush();
  }

  private async abortActive(): Promise<void> {
    if (this.api === null || this.activeSessionId.length === 0) {
      this.status = '没有选中的会话';
      return;
    }
    try {
      const result = await this.api.abort(this.activeSessionId);
      this.appendLine(result.ok ? `已请求停止 ${this.activeSessionId}` : `停止失败 ${result.code ?? ''}`);
    } catch (error) {
      this.appendLine(`停止异常：${this.describe(error)}`);
    }
  }

  private async decide(item: PendingApprovalView, decision: string): Promise<void> {
    if (this.api === null || this.disposed || this.authFailed) {
      return;
    }
    try {
      const api: PanelApi = this.api;
      const result = await api.confirm(item.approvalId, decision, this.isRemembered(item.approvalId));
      if (this.api !== api || this.disposed) return;
      this.appendLine(result.ok ? `审批 ${item.approvalId} → ${decision}` : `审批失败：${result.code ?? 'UNKNOWN'}`);
      if (result.ok) this.resolvedApprovalQueue.push(item.approvalId);
    } catch (error) {
      this.appendLine(`审批异常：${this.describe(error)}`);
    }
  }

  private selectSession(row: SessionRow): void {
    this.activeSessionId = row.sessionId;
    this.userPickedSession = true;
    // Follow the picked session: its own counters, never the previous one's.
    this.followSession = row.sessionId;
    // The pet switches to the newly followed session immediately (idle until events).
    this.petDriveState = 'idle';
    this.queuePetDrive('idle');
    const saved: SessionProgress | undefined = this.progress.get(row.sessionId);
    this.pendingTurn = saved === undefined ? 0 : saved.turn;
    this.pendingStep = saved === undefined ? 0 : saved.step;
    this.lastTurn = this.pendingTurn;
    this.lastStep = this.pendingStep;
    this.publishTelemetry();
    if (this.store !== null) {
      this.store.saveLastSession(row.sessionId, this.activeNodeId);
    }
    this.clearLogs();
    this.openEvents();
    this.status = `已选中：${row.title}`;
  }

  private describe(error: Object): string {
    const businessError: BusinessError = error as BusinessError;
    if (businessError.code !== undefined) {
      return `${businessError.code}: ${businessError.message}`;
    }
    return `${error}`;
  }


  // ── presentation helpers ────────────────────────────────────────────────

  private riskColor(level: string): ResourceColor {
    if (level === 'CRITICAL' || level === 'HIGH') {
      return Theme.danger;
    }
    if (level === 'MEDIUM') {
      return Theme.warning;
    }
    return Theme.success;
  }

  private riskSoft(level: string): ResourceColor {
    if (level === 'CRITICAL' || level === 'HIGH') {
      return Theme.dangerSoft;
    }
    if (level === 'MEDIUM') {
      return Theme.warningSoft;
    }
    return Theme.successSoft;
  }

  private riskLabel(level: string): string {
    if (level === 'CRITICAL') {
      return '极高风险';
    }
    if (level === 'HIGH') {
      return '高风险';
    }
    if (level === 'MEDIUM') {
      return '中风险';
    }
    if (level === 'LOW') {
      return '低风险';
    }
    return '待确认';
  }

  private remainingSeconds(item: PendingApprovalView): number {
    const deadline: number = item.receivedAt + APPROVAL_TTL_MS;
    const left: number = Math.floor((deadline - Math.max(this.tick, Date.now())) / 1000);
    return left > 0 ? left : 0;
  }

  private isRemembered(id: string): boolean {
    return this.rememberIds.indexOf(id) >= 0;
  }

  private toggleRemember(id: string): void {
    const index: number = this.rememberIds.indexOf(id);
    if (index >= 0) {
      this.rememberIds.splice(index, 1);
    } else {
      this.rememberIds.push(id);
    }
    // Touch state so the checkbox repaints.
    this.rememberIds = this.rememberIds.slice();
  }

  private statusDotColor(): ResourceColor {
    if (!this.connected) {
      return Theme.textTertiary;
    }
    return this.keepAliveMode.length > 0 ? Theme.success : Theme.brand;
  }

  // ── UI ──────────────────────────────────────────────────────────────────

  @Builder
  private Header() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Column({ space: 3 }) {
          Text('DSH 面板')
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.textPrimary)
          Text(this.linkHint.length > 0 ? this.linkHint : (this.connected ? `${this.sessionCount} 个会话 · 已连接` : '未连接到服务'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontSize(12)
            .fontColor(Theme.textSecondary)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row({ space: 6 }) {
          Circle({ width: 7, height: 7 }).fill(this.statusDotColor())
          Text(this.keepAliveMode.length > 0 ? '保活中' : (this.connected ? '在线' : '离线'))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.connected ? Theme.textPrimary : Theme.textSecondary)
        }
        .padding({ left: 10, right: 12, top: 6, bottom: 6 })
        .borderRadius(Theme.radiusPill)
        .backgroundColor(this.darkMode ? 'rgba(255, 255, 255, 0.08)' : 'rgba(255, 255, 255, 0.55)')
        .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
        .border({ width: 0.5, color: this.darkMode ? 'rgba(255, 255, 255, 0.15)' : 'rgba(255, 255, 255, 0.9)' })
      }
      .width('100%')

      Row({ space: 8 }) {
        Row({ space: 6 }) {
          Text('🔗')
            .fontSize(12)
          Text(this.routeUrl.length > 0 ? this.shortNode(this.routeUrl) : '未绑定节点 · 点击快速配置')
            .fontSize(12)
            .fontColor(this.importUrl.length > 0 ? Theme.textSecondary : Theme.brand)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text('›')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.textTertiary)
        }
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .borderRadius(Theme.radiusPill)
        .backgroundColor(this.darkMode ? 'rgba(255, 255, 255, 0.08)' : 'rgba(255, 255, 255, 0.55)')
        .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
        .border({ width: 0.5, color: this.darkMode ? 'rgba(255, 255, 255, 0.15)' : 'rgba(255, 255, 255, 0.9)' })
        .layoutWeight(1)
        .onClick(() => {
          router.pushUrl({ url: 'dsh/pages/Nodes' });
        })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: Theme.pagePadding, right: Theme.pagePadding, top: 14, bottom: 8 })
  }

  private shortNode(url: string): string {
    // The import field may hold either a deep link or a plain endpoint.
    const marker: number = url.indexOf('endpoint=');
    if (marker >= 0) {
      const value: string = decodeURIComponent(url.substring(marker + 9).split('&')[0]);
      return this.shortNode(value);
    }
    const stripped: string = url.replace('dsh://', '').replace('https://', '').replace('http://', '');
    const cut: number = stripped.indexOf('/');
    return cut > 0 ? stripped.substring(0, cut) : stripped;
  }

  @Builder
  private StatusCard() {
    Column({ space: 14 }) {
      Row({ space: 8 }) {
        Column({ space: 4 }) {
          Text(this.lastTurn > 0 ? `Turn ${this.lastTurn}` : '待命中')
            .fontSize(28)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.textOnBrand)
          Text(this.activeSessionId.length > 0 ? this.sessionLabel() : 'DSH 引擎已就绪 · 等待会话交互')
            .fontSize(12)
            .fontColor(Theme.textOnBrandDim)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(this.lastStep > 0 ? `Step ${this.lastStep}` : (this.activeSessionId.length > 0 ? '运行中' : 'IDLE 空闲'))
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.textOnBrand)
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor('rgba(255, 255, 255, 0.22)')
          .borderRadius(Theme.radiusPill)
          .border({ width: 0.5, color: 'rgba(255, 255, 255, 0.45)' })
      }
      .width('100%')

      if (this.approvals.length > 0) {
        Row({ space: 6 }) {
          Circle({ width: 6, height: 6 }).fill(Theme.warning)
          Text(`${this.approvals.length} 项指令等待审批确认`)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.textOnBrand)
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor('rgba(0, 0, 0, 0.18)')
        .borderRadius(8)
      }
    }
    .width('100%')
    .padding(20)
    .borderRadius(20)
    .linearGradient({
      angle: 135,
      colors: [[Theme.heroFrom, 0.0], [Theme.heroTo, 1.0]]
    })
    .border({ width: 0.8, color: 'rgba(255, 255, 255, 0.35)' })
    .shadow({ radius: 20, color: 'rgba(15, 65, 185, 0.25)', offsetX: 0, offsetY: 8 })
  }

  @Builder
  private QuickActions() {
    Row({ space: 10 }) {
      this.ActionPill('保活', this.keepAliveMode.length > 0, Theme.success, (): void => {
        this.toggleKeepAlive();
      })
      this.ActionPill('网页', false, Theme.brand, (): void => {
        this.openWebSurface();
      })
    }
    .width('100%')
  }

  /** A tile with a coloured dot: reads as a status + toggle, not a bare button. */
  @Builder
  private ActionPill(label: string, active: boolean, accent: ResourceColor, action: () => void) {
    Column({ space: 6 }) {
      Circle({ width: 10, height: 10 }).fill(active ? accent : Theme.divider)
      Text(label)
        .fontSize(12)
        .fontWeight(active ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(active ? Theme.textPrimary : Theme.textSecondary)
    }
    .height(60)
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.darkMode ? 'rgba(255, 255, 255, 0.08)' : 'rgba(255, 255, 255, 0.65)')
    .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
    .borderRadius(14)
    .border({ width: 0.5, color: active ? accent : (this.darkMode ? 'rgba(255, 255, 255, 0.15)' : 'rgba(255, 255, 255, 0.85)') })
    .shadow({ radius: 8, color: '#0A000000', offsetY: 2 })
    .systemMaterial(new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
      interactive: true,
      lightEffect: { color: active ? accent : Theme.brand }
    }))
    .onClick(action)
  }

  @Builder
  private ApprovalCardView(item: PendingApprovalView) {
    GlassCard({ wallpaperSurface: false }) {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text(this.riskLabel(item.riskLevel))
            .fontSize(11)
            .fontColor(this.riskColor(item.riskLevel))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor(this.riskSoft(item.riskLevel))
            .borderRadius(8)
          Text(item.toolName)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.textPrimary)
            .layoutWeight(1)
          Text(`${this.remainingSeconds(item)}s`)
            .fontSize(12)
            .fontColor(this.remainingSeconds(item) < 30 ? Theme.danger : Theme.textTertiary)
        }
        .width('100%')

        Text(item.preview.length === 0 ? '(无命令详情)' : item.preview)
          .fontSize(12)
          .fontFamily('monospace')
          .fontColor(Theme.textPrimary)
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .padding(10)
          .backgroundColor(Theme.cardAlt)
          .borderRadius(10)

        Row({ space: 6 }) {
          Toggle({ type: ToggleType.Checkbox, isOn: this.isRemembered(item.approvalId) })
            .onChange(() => {
              this.toggleRemember(item.approvalId);
            })
            .width(20)
            .height(20)
          Text('记住这个选择')
            .fontSize(12)
            .fontColor(Theme.textSecondary)
          Blank()
          Text('拒绝')
            .fontSize(13)
            .fontColor(Theme.danger)
            .height(34)
            .padding({ left: 18, right: 18 })
            .backgroundColor(Theme.dangerSoft)
            .borderRadius(10)
            .onClick(() => {
              this.decide(item, 'REJECT');
            })
          Text('允许')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.textOnBrand)
            .height(34)
            .padding({ left: 20, right: 20 })
            .backgroundColor(Theme.brand)
            .borderRadius(10)
            .onClick(() => {
              this.decide(item, 'APPROVE');
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(14)
      .borderRadius(Theme.radiusCard)
      .border({ width: 1, color: this.riskSoft(item.riskLevel) })
    }
  }

  @Builder
  private SectionTitle(text: string, trailing: string) {
    Row({ space: 8 }) {
      Rect()
        .width(3)
        .height(13)
        .radius(2)
        .fill(Theme.brand)
      Text(text)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.textPrimary)
      Blank()
      if (trailing.length > 0) {
        Text(trailing)
          .fontSize(12)
          .fontColor(Theme.textTertiary)
      }
    }
    .width('100%')
    .padding({ top: 6, bottom: 2 })
  }

  @Builder
  private OverviewTab() {
    Scroll() {
      Column({ space: Theme.gap }) {
        this.StatusCard()

        if (this.approvals.length > 0) {
          this.SectionTitle('待审批', `${this.approvals.length} 项`)
          ForEach(this.approvals, (item: PendingApprovalView) => {
            this.ApprovalCardView(item)
          }, (item: PendingApprovalView) => `${item.approvalId}-${item.receivedAt}`)
        }

        this.SectionTitle('运行信息', '')
        GlassCard({ wallpaperSurface: false }) {
          Column({ space: 0 }) {
            this.InfoLineNode()
            Divider().color(Theme.divider).strokeWidth(1)
            this.InfoLineKeepAlive()
            Divider().color(Theme.divider).strokeWidth(1)
            this.InfoLineStatus()
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 4, bottom: 4 })
          .borderRadius(Theme.radiusCard)
        }
      }
      .width('100%')
      .padding({ left: Theme.pagePadding, right: Theme.pagePadding, bottom: 84 + this.bottomInset })
    }
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .width('100%')
    .layoutWeight(1)
  }

  /** Each row reads one state field directly, so updates repaint immediately. */
  @Builder
  private InfoRowView(label: string) {
    Text(label)
      .fontSize(13)
      .fontColor(Theme.textSecondary)
      .width(58)
  }

  @Builder
  private InfoLineNode() {
    Row({ space: 10 }) {
      this.InfoRowView('节点')
      Text(this.routeUrl.length > 0 ? this.shortNode(this.routeUrl) : '—')
        .fontSize(13)
        .fontColor(Theme.textPrimary)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ top: 9, bottom: 9 })
  }

  @Builder
  private InfoLineKeepAlive() {
    Row({ space: 10 }) {
      this.InfoRowView('保活')
      Text(this.keepAliveMode.length > 0 ? this.keepAliveMode : '未开启')
        .fontSize(13)
        .fontColor(this.keepAliveMode.length > 0 ? Theme.success : Theme.textSecondary)
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ top: 9, bottom: 9 })
  }

  @Builder
  private InfoLineStatus() {
    Row({ space: 10 }) {
      this.InfoRowView('状态')
      Text(this.status)
        .fontSize(13)
        .fontColor(this.connected ? Theme.textPrimary : Theme.textSecondary)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ top: 9, bottom: 9 })
  }

  @Builder
  private SessionsTab() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        TextInput({ text: this.importUrl, placeholder: '粘贴配对链接' })
          .onChange((value: string) => {
            this.importUrl = value;
          })
          .height(40)
          .fontSize(13)
          .layoutWeight(1)
        Text('导入')
          .fontSize(13)
          .fontColor(Theme.brand)
          .height(40)
          .padding({ left: 14, right: 14 })
          .backgroundColor(Theme.brandSoft)
          .borderRadius(12)
          .onClick(() => {
            this.connect();
          })
        Text('扫码')
          .fontSize(13)
          .fontColor(Theme.brand)
          .height(40)
          .padding({ left: 14, right: 14 })
          .backgroundColor(Theme.brandSoft)
          .borderRadius(12)
          .onClick(() => {
            this.scanImport();
          })
      }
      .width('100%')
      .padding({ left: Theme.pagePadding, right: Theme.pagePadding })

      List({ space: 8 }) {
        ForEach(this.sessions, (row: SessionRow) => {
          ListItem() {
            GlassCard({ wallpaperSurface: false }) {
              Row({ space: 12 }) {
                Circle({ width: 8, height: 8 })
                  .fill(row.running ? Theme.success : Theme.divider)
                  .margin({ top: 6 })
                Column({ space: 4 }) {
                  Text(row.title.length > 0 ? row.title : '(未命名)')
                    .fontSize(15)
                    .fontColor(Theme.textPrimary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`${row.running ? '运行中' : '已暂停或结束'} · ${row.steps} 步`)
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    .fontSize(11)
                    .fontColor(Theme.textTertiary)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                if (row.sessionId === this.followSession) {
                  Text('跟随中')
                    .fontSize(10)
                    .fontColor(Theme.brand)
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .backgroundColor(Theme.brandSoft)
                    .borderRadius(8)
                }
                Text('网页')
                  .height(44)
                  .fontSize(13)
                  .fontColor(Theme.textSecondary)
                  .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                  .backgroundColor(Theme.cardAlt)
                  .borderRadius(8)
                  .onClick(() => {
                    this.openWebSurface();
                  })
              }
              .width('100%')
              .padding(14)
              .borderRadius(Theme.radiusCard)
            }
          }
          .onClick(() => {
            this.selectSession(row);
          })
        }, (row: SessionRow) => `${row.sessionId}:${row.running}:${row.steps}:${row.title}`)
        if (this.sessions.length < this.sessionCount) {
          ListItem() {
            Text(`加载更多 · 已显示 ${this.sessions.length} / ${this.sessionCount}`)
              .fontSize(14).fontColor(Theme.brand).height(48).width('100%').textAlign(TextAlign.Center)
              .onClick(() => {
                this.sessions = this.allSessions.slice(0, this.sessions.length + SESSION_PAGE);
              })
          }
        } else if (this.sessions.length === 0) {
          ListItem() {
            Text(this.connected ? '还没有会话' : '请先扫码配对或选择已保存的节点')
              .fontSize(14).fontColor(Theme.textSecondary).width('100%').padding(16).textAlign(TextAlign.Center)
          }
        }
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: Theme.pagePadding, right: Theme.pagePadding, bottom: 84 + this.bottomInset })
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .padding({ top: 8 })
  }

  @Builder
  private LogsTab() {
    Column({ space: 8 }) {
      Row() {
        Text('实时事件')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.textPrimary)
        Blank()
        Text(this.pausedLogs ? '回到最新' : '暂停跟随')
          .fontSize(13).fontColor(Theme.brand).height(44).padding({ left: 12, right: 12 })
          .onClick(() => {
            this.pausedLogs = !this.pausedLogs;
            this.showLatestLogs();
          })
        Text('清空')
          .height(44).padding({ left: 8, right: 8 })
          .fontSize(13)
          .fontColor(Theme.textSecondary)
          .onClick(() => {
            this.clearLogs();
          })
      }
      .width('100%')
      .padding({ left: Theme.pagePadding, right: Theme.pagePadding })

      Column() {
        GlassCard({ fillHeight: true, wallpaperSurface: false }) {
          List({ scroller: this.logScroller, space: 6, initialIndex: Math.max(0, this.visibleLogs.length - 1) }) {
            ForEach(this.visibleLogs, (entry: LogEntry) => {
              ListItem() {
                Text(entry.line)
                  .fontSize(12)
                  .fontFamily('monospace')
                  .fontColor(Theme.textSecondary)
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
            }, (entry: LogEntry) => `${entry.id}`)
          }
          .cachedCount(4)
          .onWillScroll((offset: number, state: ScrollState, source: ScrollSource) => {
            if (offset < 0 && state === ScrollState.Scroll && source === ScrollSource.DRAG) this.pausedLogs = true;
          })
          .height('100%').width('100%')
          .padding(12)
          .borderRadius(Theme.radiusCard)
          .scrollBar(BarState.Off)
        }
      }.layoutWeight(1).padding({ left: Theme.pagePadding, right: Theme.pagePadding })
    }
    .width('100%')
    .height('100%')
    .padding({ top: 8, bottom: 84 + this.bottomInset })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      // Full-bleed backdrop: it extends under the status/navigation bars, so the
      // window reads as one immersive surface instead of a white-framed box.
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 160,
          colors: this.darkMode ?
            [['#161A21', 0.0], ['#0F1217', 0.45], ['#141924', 0.8], ['#1A2438', 1.0]] :
            [['#F8FAFF', 0.0], ['#EEF3FA', 0.35], ['#E0EBFB', 0.75], ['#D0E2FF', 1.0]]
        })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

      Stack() {
        WallpaperHost({ fullScreen: true, transparentFallback: true }) {
          Column().width('100%').height('100%')
        }
      }.width('100%').height('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .hitTestBehavior(HitTestMode.None)

      Column() {
        this.Header()

        // 官方组件适配标准：横向 Tabs + barPosition(BarPosition.End) + barOverlap(true) + barFloatingStyle
        Tabs({ barPosition: BarPosition.End, index: this.activeTab, controller: this.tabsController }) {
          TabContent() {
            this.OverviewTab()
          }.tabBar(this.BottomItem('概览', 0))

          TabContent() {
            this.SessionsTab()
          }.tabBar(this.BottomItem('会话', 1))

          TabContent() {
            this.LogsTab()
          }.tabBar(this.BottomItem('日志', 2))

          TabContent() {
            this.ToolsTab()
          }.tabBar(this.BottomItem('更多', 3))
        }
        .vertical(false)
        .barPosition(BarPosition.End)
        .barOverlap(true)
        .barFloatingStyle({
          barBottomMargin: Math.max(16, this.bottomInset + 8),
          adaptToHandedness: true,
          systemMaterial: new uiMaterial.ImmersiveMaterial({
            style: uiMaterial.ImmersiveStyle.THIN,
            interactive: true,
            applyShadow: true,
            lightEffect: { color: Color.White }
          })
        })
        .onContentWillChange((_currentIndex: number, comingIndex: number): boolean => {
          if (comingIndex === 3) {
            this.showTools = true;
            return false;
          }
          return true;
        })
        .onTabBarClick((index: number) => {
          if (index === 3) {
            this.showTools = true;
          }
        })
        .onChange((index: number) => {
          if (index !== 3) {
            this.activeTab = index;
            this.scheduleApprovalClock();
            this.showLatestLogs();
          }
          if (index === 1 && !this.initializing && !this.restoring) {
            this.syncActiveNode();
          }
        })
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .alignItems(HorizontalAlign.Start)
      // Keep the content clear of the status bar while the backdrop goes under it.
      .padding({ top: this.topInset })
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])

      // Persistent DSH web tab: mounted once, then only hidden. Going back to the panel
      // no longer destroys the WebView, so DSH keeps its cookie, scroll and running page.
      BrowseView({
        visible: this.webVisible,
        revision: this.webRevision,
        bindBack: (handler: () => void) => {
          this.webBack = handler;
        },
        onClose: () => {
          this.webVisible = false;
          this.scheduleApprovalClock();
          this.showLatestLogs();
        }
      })
        .width('100%')
        .height('100%')
        .visibility(this.webVisible ? Visibility.Visible : Visibility.None)

      if (this.inlinePet && this.petVisible && !this.webVisible) {
        Stack() {
          PetCanvas().hitTestBehavior(HitTestMode.None)
        }
        .width(148).height(182)
        .position({ right: 4, bottom: this.bottomInset + 70 })
        .gesture(GestureGroup(GestureMode.Exclusive,
          TapGesture({ count: 2 }).onAction(() => { this.requestPetWeb(); }),
          PanGesture().onActionUpdate((event: GestureEvent) => {
            this.petX = this.petStartX + event.offsetX;
            this.petY = this.petStartY + event.offsetY;
          }).onActionEnd(() => {
            this.petStartX = this.petX;
            this.petStartY = this.petY;
          })
        ))
        .translate({ x: this.petX, y: this.petY })
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showTools, this.ToolSheetBuilder(), {
      height: (this.activeSessionId.length > 0 ? 310 : 242) + this.bottomInset,
      dragBar: true,
      showClose: false,
      backgroundColor: Color.Transparent,
      systemMaterial: new uiMaterial.ImmersiveMaterial({
        style: uiMaterial.ImmersiveStyle.THICK
      }),
      onDisappear: () => {
        this.showTools = false;
      }
    })
  }

  @Builder
  private ToolsTab() {
    Scroll() {
      Column({ space: 16 }) {
        this.ToolSheetBuilder()
      }
      .width('100%')
      .padding({ left: Theme.pagePadding, right: Theme.pagePadding, top: 12, bottom: 84 + this.bottomInset })
    }
    .scrollBar(BarState.Off)
    .width('100%')
    .height('100%')
  }

  /**
   * 官方规范要求：设置悬浮材质后，不建议再为 TabBar 或 Item 设置背景色或背景模糊，
   * 避免遮挡材质效果。直接保持通透，由 Tabs 悬浮底板承载完整沉浸光感与液态玻璃折射。
   */
  @Builder
  private BottomItem(label: string, index: number) {
    Column({ space: 3 }) {
      Circle({ width: 6, height: 6 })
        .fill(this.activeTab === index ? Theme.brand : Theme.divider)
      Text(label)
        .fontSize(11)
        .fontWeight(this.activeTab === index ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.activeTab === index ? Theme.brand : Theme.textSecondary)
    }
    .width('100%')
    .height(52)
    .justifyContent(FlexAlign.Center)
  }

  /** Sheet-style tools panel: official native bindSheet with Immersive Light Sense. */
  @Builder
  private ToolSheetBuilder() {
    Column({ space: 14 }) {
      Row() {
        Column({ space: 2 }) {
          Text('快捷工具箱')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.textPrimary)
          Text('服务控制与快捷工具')
            .fontSize(11)
            .fontColor(Theme.textTertiary)
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        Row() {
          Text('✕')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.textSecondary)
        }
        .width(28)
        .height(28)
        .borderRadius(14)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.darkMode ? 'rgba(255, 255, 255, 0.1)' : 'rgba(0, 0, 0, 0.05)')
        .onClick(() => {
          this.showTools = false;
        })
      }
      .width('100%')

      Row({ space: 10 }) {
        this.ToolTile(
          '🔄',
          '重新连接',
          this.connected ? '已连接' : '点击重试',
          this.connected,
          Theme.brand,
          (): void => {
            this.showTools = false;
            this.retryConnection();
          }
        )
        this.ToolTile(
          '🌐',
          '节点管理',
          this.importUrl.length > 0 ? '已绑定' : '未绑定',
          this.importUrl.length > 0,
          Theme.brand,
          (): void => {
            this.showTools = false;
            router.pushUrl({ url: 'dsh/pages/Nodes' });
          }
        )
        this.ToolTile(
          '🧭',
          '控制网页',
          '浏览器',
          false,
          Theme.brand,
          (): void => {
            this.showTools = false;
            this.openWebSurface();
          }
        )
      }
      .width('100%')

      Row({ space: 10 }) {
        this.ToolTile(
          '⚡',
          '后台保活',
          this.keepAliveMode.length > 0 ? '运行中' : '已停止',
          this.keepAliveMode.length > 0,
          Theme.success,
          (): void => {
            this.showTools = false;
            this.toggleKeepAlive();
          }
        )
        this.ToolTile(
          '🐟',
          this.inlinePet ? '面板桌宠' : '悬浮桌宠',
          this.petVisible ? '双击打开网页' : '未开启',
          this.petVisible,
          Theme.brand,
          (): void => {
            this.showTools = false;
            this.togglePet();
          }
        )
      }
      .width('100%')

      if (this.activeSessionId.length > 0) {
        Row({ space: 8 }) {
          Text('⏹')
            .fontSize(14)
            .fontColor(Theme.danger)
          Text('停止当前运行任务')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.danger)
        }
        .justifyContent(FlexAlign.Center)
        .height(44)
        .width('100%')
        .backgroundColor(Theme.dangerSoft)
        .borderRadius(14)
        .onClick(() => {
          this.showTools = false;
          this.abortActive();
        })
      }
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 10, bottom: Math.max(16, this.bottomInset + 4) })
  }

  @Builder
  private ToolTile(
    icon: string,
    label: string,
    statusText: string,
    active: boolean,
    accentColor: ResourceColor,
    action: () => void
  ) {
    Column({ space: 3 }) {
      Row({ space: 4 }) {
        Text(icon)
          .fontSize(15)
        Blank()
        Circle({ width: 6, height: 6 })
          .fill(active ? accentColor : Theme.divider)
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 8 })

      Blank()

      Column({ space: 2 }) {
        Text(label)
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor(active ? accentColor : Theme.textPrimary)
          .maxLines(1)
        Text(statusText)
          .fontSize(10)
          .fontColor(Theme.textTertiary)
          .maxLines(1)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 10, right: 10, bottom: 8 })
    }
    .height(68)
    .layoutWeight(1)
    .borderRadius(14)
    .backgroundColor(active ?
      (this.darkMode ? 'rgba(76, 141, 255, 0.18)' : 'rgba(76, 141, 255, 0.10)') :
      (this.darkMode ? 'rgba(255, 255, 255, 0.05)' : 'rgba(255, 255, 255, 0.70)'))
    .backgroundBlurStyle(BlurStyle.Thin)
    .border({
      width: 0.8,
      color: active ? accentColor : (this.darkMode ? 'rgba(255, 255, 255, 0.12)' : 'rgba(255, 255, 255, 0.85)')
    })
    .shadow({
      radius: 8,
      color: active ? 'rgba(76, 141, 255, 0.12)' : 'rgba(0, 0, 0, 0.03)',
      offsetY: 2
    })
    .onClick(action)
  }
}
