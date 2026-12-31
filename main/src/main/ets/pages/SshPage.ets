import { toolActivity } from '../model/ToolActivity';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { window } from '@kit.ArkUI';
import { AppUtil } from '@pura/harmony-utils';
import { WallpaperHost } from '../components/WallpaperHost';
import { PageHeader } from '../components/PageHeader';
import { GlassBackButton } from '../components/GlassBackButton';
import { SafeArea } from '../utils/SafeArea';
import { ToolLayout } from '../utils/ToolLayout';
import { Toast } from '../utils/Toast';
import { BackgroundServiceManager } from '../utils/BackgroundServiceManager';
import { SshConnect, SshStore } from '../ssh/SshStore';
import { SshSession } from '../ssh/SshSession';
import { SshHosts } from '../ssh/SshHosts';
import { SshTerminal } from '../ssh/SshTerminal';
import { SftpPanel } from '../ssh/SftpPanel';
import { SftpQueue, TransferItem } from '../ssh/SftpQueue';
import { EditorTab, RemoteEditor } from '../ssh/RemoteEditor';
import { SftpCrossCopy } from '../ssh/SftpCrossCopy';
import ssh from 'libsshterm.so';
import { BrowserChannel, FileReply, joinPath, unitSize } from '../ssh/SftpBrowser';

interface RelayProgress { done: number; total: number; }

const TERM_BG: string = '#0C121B';
const TERM_INK: string = '#E3EDF8';
const TERM_SUB: string = '#8FA3B9';
const TERM_ACCENT: string = '#7DD3FC';
let windowSequence: number = 0;
function pauseCross(ms: number): Promise<void> {
  return new Promise<void>((resolve) => { setTimeout(resolve, ms); });
}

@ComponentV2
struct SshChallenge {
  @Require @Param session: SshSession;
  @Require @Param question: number;
  @Local answerText: string = '';

  aboutToDisappear(): void { this.answerText = ''; }

  build() {
    Column({ space: 14 }) {
      Text('服务器交互认证').fontSize(17).fontWeight(FontWeight.Bold).fontColor(TERM_INK)
      Text(`${this.session.target.user}@${this.session.target.host}:${this.session.target.port}`)
        .fontSize(13).fontColor(TERM_ACCENT).wordBreak(WordBreak.BREAK_ALL)
      Text('下方为服务器发来的问题。仅提交你确认需要的认证信息。').fontColor(TERM_SUB).fontSize(13)
      Text(this.session.prompt).fontColor(TERM_INK).fontSize(15).wordBreak(WordBreak.BREAK_ALL)
      TextInput({ text: this.answerText, placeholder: '输入本次回答，不会保存' })
        .type(this.session.echo ? InputType.Normal : InputType.Password).enableAutoFill(false)
        .maxLength(1024).backgroundColor(TERM_BG).fontColor(TERM_INK).placeholderColor(TERM_SUB)
        .onChange((text: string) => { this.answerText = text; })
      Row({ space: 12 }) {
        Button('取消').layoutWeight(1).backgroundColor('#25374B').onClick(() => {
          this.answerText = '';
          this.session.close('已取消交互认证');
        })
        Button('提交').layoutWeight(1).backgroundColor(TERM_ACCENT).fontColor(TERM_BG).onClick(() => {
          this.session.answer(this.question, this.answerText);
          this.answerText = '';
        })
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(18).borderRadius(18).backgroundColor('#111D2B')
  }
}

@Entry
@ComponentV2
struct SshPage {
  @Local sessions: SshSession[] = [];
  @Local active: number = -1;
  @Local private filesId: number = -1;
  @Local private filesBusy: boolean = false;
  private filesBack: (() => boolean) | null = null;
  private editorBack: (() => void) | null = null;
  @Local private editPath: string = '';
  @Local private tabs: EditorTab[] = [];
  @Local private wide: boolean = false;
  @Local private refreshToken: number = 0;
  @Local reconnect: SshConnect | null = null;
  private hostsBack: (() => boolean) | null = null;
  private timer: number = -1;
  @Local foreground: boolean = true;
  private owner: number = ++windowSequence;
  private transferring: boolean = false;

  private queues: Map<number, SftpQueue> = new Map<number, SftpQueue>();
  private folders: Map<number, string> = new Map<number, string>();
  private crossLength: number = 0;
  private crossCancelled: boolean = false;
  private interrupted: Map<string, TransferItem[]> = new Map<string, TransferItem[]>();
  @Local private crossSource: number = -1;
  @Local private crossPath: string = '';
  @Local private crossName: string = '';
  @Local private crossStatus: string = '';
  @Local private crossBusy: boolean = false;

  private transferKey(s: SshSession): string {
    return JSON.stringify([s.target.host.toLowerCase(), s.target.port.toString(), s.target.user, s.fingerprint]);
  }

  private releaseQueue(id: number): void {
    this.queues.get(id)?.close();
    this.queues.delete(id);
  }

  private drain(s: SshSession): void {
    const before = s.state;
    s.read();
    if (before === 'ready' && s.state === 'closed' && s.fingerprint) {
      const pending = this.queues.get(s.id)?.snapshot();
      if (pending && pending.length) {
        const key = this.transferKey(s);
        if (this.interrupted.size >= 4 && !this.interrupted.has(key)) {
          this.interrupted.delete(Array.from(this.interrupted.keys())[0]);
        }
        this.interrupted.set(key, pending);
      }
    }
    if (before !== 'closed' && s.state === 'closed') this.releaseQueue(s.id);
    if (before !== 'ready' && s.state === 'ready' && s.fingerprint) {
      const key = this.transferKey(s);
      const pending = this.interrupted.get(key);
      if (pending) {
        this.queues.get(s.id)?.restore(pending);
        this.interrupted.delete(key);
        Toast.show('有中断的文件任务，请在 SFTP 传输中心核对后继续');
      }
      if (s.target.hostId && this.queues.get(s.id)?.restorePersisted(JSON.stringify([s.target.hostId, key]))) {
        Toast.show('有上次未完成的文件任务，请进入传输中心核对');
      }
    }
    if (before !== 'ready' && s.state === 'ready' && s.target.hostId) {
      if (!s.target.proxyKind) {
        this.queues.get(s.id)?.allowIndependent(async (): Promise<SshSession> => {
          const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
          const store = await SshStore.open(ctx);
          const row = (await store.list()).find((host) => host.id === s.target.hostId && host.host === s.target.host &&
            host.user === s.target.user && host.port === s.target.port);
          if (!row || !row.parts || !s.fingerprint) throw new Error('独立传输需要已保存凭据的主机');
          const config = await store.savedConnection(row);
          if (s.state !== 'ready' || config.host !== s.target.host || config.port !== s.target.port || config.user !== s.target.user) {
            throw new Error('主机或会话状态变化');
          }
          config.filesOnly = true;
          return new SshSession(config, preferences.getPreferencesSync(ctx, { name: 'ssh_known_hosts_v1' }), s.fingerprint);
        });
      }
      SshStore.markConnected(this.getUIContext().getHostContext() as common.UIAbilityContext, s.target);
    }
  }

  onPageHide(): void {
    this.foreground = false;
    this.stopPolling();
    this.restartTimer();
    this.updateTransfer();
  }

  onPageShow(): void {
    this.foreground = true;
    this.stopPolling();
    this.sessions.forEach((s: SshSession) => this.drain(s));
    this.updateTransfer();
    this.restartTimer();
    if (this.active !== -1) this.applyTermBars(true);
  }

  private stopPolling(): void {
    clearInterval(this.timer);
    this.timer = -1;
  }

  private updateTransfer(): void {
    let ready = 0;
    let connected = false;
    for (const s of this.sessions) {
      if (s.state === 'ready') ready++;
      if (s.state !== 'closed') connected = true;
    }
    toolActivity.updateSsh(this.owner, ready);
    if (connected === this.transferring) return;
    this.transferring = connected;
    const ctx = connected ? this.getUIContext().getHostContext() as common.UIAbilityContext : null;
    BackgroundServiceManager.setSshActive(this.owner, ctx).then((ok: boolean) => {
      if (connected && !ok && this.transferring && this.foreground) {
        Toast.show('后台传输不可用，切到后台后连接可能中断');
      }
    });
  }
  private termWin: window.Window | null = null;
  private barsReady: boolean = false;
  private barsWantDark: boolean = false;
  private barSerial: number = 0;
  private origStatusColor: string = '';
  private origNavColor: string = '';
  private origStatusBg: string = '';
  private origNavBg: string = '';

  aboutToDisappear(): void {
    this.barSerial++;
    this.restoreBars();
    this.shutdown();
  }

  private shutdown(): void {
    this.stopPolling();
    this.interrupted.clear();
    this.sessions.forEach((s: SshSession) => {
      this.releaseQueue(s.id);
      s.close();
    });
    this.sessions = [];
    this.updateTransfer();
  }

  private restartTimer(): void {
    if (this.timer !== -1 || this.sessions.length === 0) return;
    this.timer = setInterval(() => {
      this.sessions.forEach((s: SshSession) => this.drain(s));
      if (this.filesId !== -1 && !this.sessions.some((s: SshSession) => s.id === this.filesId && s.state === 'ready')) {
        this.filesId = -1;
        this.filesBusy = false;
      }
      this.updateTransfer();
      if (this.sessions.every((s: SshSession) => s.state === 'closed')) {
        clearInterval(this.timer);
        this.timer = -1;
      }
    }, this.foreground ? 50 : 250);
  }

  private restoreBars(): void {
    if (!this.termWin || !this.barsReady) return;
    const win = this.termWin;
    const options: window.SystemBarProperties = {
      statusBarColor: this.origStatusBg,
      statusBarContentColor: this.origStatusColor,
      navigationBarColor: this.origNavBg,
      navigationBarContentColor: this.origNavColor
    };
    try {
      win.setWindowSystemBarProperties(options).catch(() => {});
    } catch (e) {
      // 窗口已关闭时无需恢复。
    }
  }

  private async applyTermBars(dark: boolean): Promise<void> {
    this.barsWantDark = dark;
    const serial = ++this.barSerial;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const win = this.termWin ?? await window.getLastWindow(ctx);
      if (serial !== this.barSerial) return;
      this.termWin = win;
      if (!this.barsReady) {
        const props = win.getWindowSystemBarProperties();
        this.origStatusColor = props.statusBarContentColor ?? '#000000';
        this.origNavColor = props.navigationBarContentColor ?? '#000000';
        this.origStatusBg = props.statusBarColor ?? '#00000000';
        this.origNavBg = props.navigationBarColor ?? '#00000000';
        this.barsReady = true;
      }
      if (dark) {
        await win.setWindowSystemBarProperties({
          statusBarColor: TERM_BG,
          statusBarContentColor: '#FFFFFF',
          navigationBarColor: TERM_BG,
          navigationBarContentColor: '#FFFFFF'
        });
      } else {
        await win.setWindowSystemBarProperties({
          statusBarColor: this.origStatusBg,
          statusBarContentColor: this.origStatusColor,
          navigationBarColor: this.origNavBg,
          navigationBarContentColor: this.origNavColor
        });
      }
    } catch (e) {
      // 系统栏颜色设置失败不影响终端操作。
    }
  }

  private leave(): void {
    this.barsWantDark = false;
    this.restoreBars();
    this.shutdown();
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (ctx.abilityInfo.name === 'SshAbility') {
      ctx.terminateSelf().catch(() => { Toast.show('无法关闭当前窗口'); });
    } else {
      this.getUIContext().getRouter().back();
    }
  }

  onBackPress(): boolean {
    this.back();
    return true;
  }

  private back(): void {
    if (this.crossSource !== -1) {
      if (this.crossBusy) Toast.show('跨会话传送进行中，请等待结束');
      else this.crossSource = -1;
      return;
    }
    if (this.editPath) {
      if (this.editorBack) this.editorBack();
      return;
    }
    if (this.filesBack && this.filesBack()) return;
    if (this.tabs.length) {
      Toast.show('请先打开暂存标签，保存或关闭后再离开');
      return;
    }
    if (this.filesId !== -1 || this.sessions.some((s: SshSession) => s.id === this.active && s.filesOnly && s.state === 'ready')) {
      if (this.filesBusy) {
        Toast.show('请等待 SFTP 操作完成');
        return;
      }
      if (this.sessions.some((s: SshSession) => s.id === this.active && s.filesOnly)) this.showHosts();
      else this.filesId = -1;
    } else if (this.active !== -1) {
      this.showHosts();
    } else if (this.hostsBack && this.hostsBack()) {
      this.reconnect = null;
      return;
    } else if (this.sessions.some((s: SshSession) => s.state !== 'closed')) {
      this.getUIContext().showAlertDialog({ title: '退出 SSH 终端？', message: '退出将断开本窗口的所有连接。',
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: { value: '断开并退出', action: () => this.leave() } });
    } else {
      this.leave();
    }
  }

  private showHosts(): void {
    this.filesBusy = false;
    this.filesId = -1;
    this.active = -1;
    this.applyTermBars(false);
  }

  private openSession(s: SshSession): void {
    this.filesId = s.filesOnly && s.state === 'ready' ? s.id : -1;
    this.active = s.id;
    this.reconnect = null;
    this.restartTimer();
    this.applyTermBars(true);
  }

  private connect(config: SshConnect): void {
    if (this.sessions.length >= 4) {
      Toast.show('最多保留四个会话，请先关闭一个标签');
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const pins = preferences.getPreferencesSync(ctx, { name: 'ssh_known_hosts_v1' });
      const item = new SshSession(config, pins);
      const queue = new SftpQueue(item.id);
      this.queues.set(item.id, queue);
      this.sessions = this.sessions.concat([item]);
      this.openSession(item);
    } catch (e) {
      Toast.show('无法读取本机主机指纹记录');
    }
  }

  private remove(s: SshSession, retry: boolean = false): void {
    if (this.tabs.length || this.editPath) {
      Toast.show('请先导出或关闭编辑标签');
      return;
    }
    this.releaseQueue(s.id);
    this.folders.delete(s.id);
    s.close();
    this.sessions = this.sessions.filter((other: SshSession) => other.id !== s.id);
    this.updateTransfer();
    this.reconnect = retry ? s.target : null;
    this.showHosts();
  }

  private confirm(s: SshSession): void {
    if (!s.previous) {
      s.trust();
      return;
    }
    this.getUIContext().showAlertDialog({ title: '替换已信任的主机指纹？',
      message: '变化可能表示连接被拦截。仅当你已从服务器管理员或控制台独立核实新指纹时继续。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '已核实，替换', action: () => { s.trust(); } } });
  }

  private stateColor(s: SshSession): string {
    if (s.state === 'ready') return '#5EEAD4';
    if (s.state === 'closed') return '#8193A8';
    return '#FBBF24';
  }

  private crossTargets(): SshSession[] {
    return this.sessions.filter((s: SshSession) => s.id !== this.crossSource && s.state === 'ready' &&
      !this.queues.get(s.id)?.running && !!this.folders.get(s.id));
  }

  private async runCross(source: SshSession, target: SshSession, destFolder: string): Promise<void> {
    this.crossCancelled = false;
    const destination = joinPath(destFolder, this.crossName);
    const staging = new TransferItem(destination, '', false).staging;
    const targetChannel = new BrowserChannel(target.id);
    let started = false;
    try {
      started = ssh.relay(source.id, target.id, this.crossPath, staging, this.crossLength);
      if (!started) throw new Error('会话正忙、充当跳板或已断开');
      let from = '';
      let to = '';
      while (!from || !to) {
        if (source.state !== 'ready' || target.state !== 'ready') this.crossCancelled = true;
        if (this.crossCancelled) {
          ssh.transferControl(source.id, 2);
          ssh.transferControl(target.id, 2);
        }
        if (!from) from = ssh.sftpPoll(source.id);
        if (!to) to = ssh.sftpPoll(target.id);
        if (from && to) break;
        const raw: string = ssh.transferStatus(target.id);
        if (raw) {
          const progress = JSON.parse(raw) as RelayProgress;
          this.crossStatus = this.crossCancelled ? '正在停止…' :
            `流式传送 ${unitSize(progress.done)} / ${unitSize(progress.total)} · ${Math.floor(progress.done * 100 / Math.max(1, progress.total))}%`;
        }
        await pauseCross(180);
      }
      const read = JSON.parse(from) as FileReply;
      const written = JSON.parse(to) as FileReply;
      if (this.crossCancelled || read.error || written.error || read.path !== this.crossPath || written.path !== staging) {
        throw new Error(read.error || written.error || '已取消或回执不匹配');
      }
      this.crossStatus = '正在提交目标文件…';
      await targetChannel.request('rename', staging, destination);
      this.crossStatus = `已完成：${target.target.user}@${target.target.host}:${destination}`;
      Toast.show('跨会话传送完成');
    } catch (e) {
      this.crossStatus = ((e as Error).message || '传送失败') + (started ? ` · 请检查目标临时文件 ${staging}` : '');
    } finally {
      targetChannel.close();
      this.crossBusy = false;
    }
  }

  private confirmCross(index: number): void {
    if (this.crossBusy) return;
    const source = this.sessions.find((s: SshSession) => s.id === this.crossSource);
    const target = this.crossTargets()[index];
    if (!source || !target || source.state !== 'ready' || target.state !== 'ready' ||
      this.queues.get(source.id)?.running || this.queues.get(target.id)?.running) {
      Toast.show('会话状态已变化，请重新选择'); return;
    }
    const destFolder = this.folders.get(target.id) || '';
    if (!destFolder) return;
    this.getUIContext().showAlertDialog({ title: '跨会话传送这个文件？',
      message: `来源：${source.target.user}@${source.target.host}:${this.crossPath}\n目标：${target.target.user}@${target.target.host}:${destFolder}/${this.crossName}\n经本机内存流式中转，不覆盖同名文件。请保持两边连接。`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '开始传送', action: () => {
        if (this.crossBusy || this.crossSource !== source.id || this.folders.get(target.id) !== destFolder) return;
        if (source.state !== 'ready' || target.state !== 'ready' || this.queues.get(source.id)?.running ||
          this.queues.get(target.id)?.running) return;
        this.crossStatus = '';
        this.crossBusy = true;
        this.runCross(source, target, destFolder);
      } }
    });
  }

  private stateText(s: SshSession): string {
    if (s.state === 'ready') return s.filesOnly ? 'SFTP' : '已连接';
    if (s.state === 'verify') return '待核对指纹';
    if (s.state === 'challenge') return '待验证';
    if (s.state === 'closed') return '已断开';
    if (s.state === 'auth' || s.state === 'saving') return '认证中';
    return '连接中';
  }

  @Builder
  darkButton(label: string, primary: boolean, action: () => void) {
    Button(label)
      .width('100%')
      .height(44)
      .fontSize(14)
      .fontWeight(FontWeight.Medium)
      .fontColor(primary ? '#07121D' : TERM_INK)
      .backgroundColor(primary ? TERM_ACCENT : '#1A293B')
      .border({ width: 1, color: primary ? TERM_ACCENT : '#2A3D53' })
      .borderRadius(13)
      .onClick(action)
  }

  @Builder
  hostChips() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.sessions, (s: SshSession, index: number) => {
          Button(`${index + 1} · ${s.filesOnly ? 'SFTP ' : ''}${(s.target.label || s.target.host).slice(0, 14)}${s.state === 'closed' ? ' ×' : ''}`)
            .height(32).fontSize(13).fontWeight(FontWeight.Medium)
            .fontColor($r('sys.color.font_primary'))
            .backgroundColor('rgba(255,255,255,0.52)')
            .border({ width: 1, color: 'rgba(255,255,255,0.62)' })
            .borderRadius(16).padding({ left: 13, right: 13 })
            .onClick(() => { this.openSession(s); })
        }, (s: SshSession, index: number) => `host:${s.id}:${index}`)
      }.padding({ left: 16, right: 16 })
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').height(44)
  }

  @Builder
  sessionChips() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.sessions, (s: SshSession, index: number) => {
          Button(`${index + 1} · ${(s.target.label || s.target.host).slice(0, 14)}`)
            .height(30).fontSize(12).fontWeight(FontWeight.Medium)
            .fontColor(this.active === s.id ? '#E0F2FE' : '#9DB2C8')
            .backgroundColor(this.active === s.id ? '#173A52' : '#131F2D')
            .border({ width: 1, color: this.active === s.id ? '#38BDF8' : '#223246' })
            .borderRadius(15).padding({ left: 12, right: 12 })
            .onClick(() => { this.openSession(s); })
        }, (s: SshSession, index: number) => `term:${s.id}:${index}`)
      }.padding({ left: 12, right: 12 })
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').height(38)
  }

  @Builder
  verifyCard(s: SshSession) {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Circle().width(9).height(9).fill(this.stateColor(s)).strokeWidth(0)
        Text(s.message).fontSize(16).fontWeight(FontWeight.Bold).fontColor(TERM_INK).layoutWeight(1)
      }.width('100%')
      Text(`${s.target.user}@${s.target.host}:${s.target.port}`)
        .fontSize(13).fontColor(TERM_SUB).width('100%').wordBreak(WordBreak.BREAK_ALL)
      if (s.previous) {
        Text('原指纹').fontSize(12).fontColor(TERM_SUB).width('100%')
        Text(s.previous).fontFamily('monospace').fontSize(13).fontColor('#9DB2C8')
          .width('100%').wordBreak(WordBreak.BREAK_ALL)
      }
      Text('服务器指纹').fontSize(12).fontColor(TERM_SUB).width('100%')
      Text(s.fingerprint).fontFamily('monospace').fontSize(14).fontColor(TERM_ACCENT)
        .width('100%').wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.InApp)
        .padding(12).backgroundColor('#0C1622').borderRadius(11)
        .border({ width: 1, color: '#1E334A' })
      Text('请通过可信渠道核对指纹。确认前不会向服务器发送登录凭据。')
        .fontSize(13).lineHeight(20).fontColor(TERM_SUB).width('100%')
      this.darkButton('取消连接', false, () => this.remove(s))
      this.darkButton(s.previous ? '核实并替换指纹' : '已核实，信任并连接', true, () => this.confirm(s))
    }.width('100%').padding(20).backgroundColor('#111D2B').borderRadius(20)
    .border({ width: 1, color: '#1F3146' })
  }

  @Builder
  sessionStatus(s: SshSession) {
    Scroll() {
      if (s.state === 'verify') {
        this.verifyCard(s)
      } else if (s.state === 'challenge') {
        Column() {
          if (this.foreground) {
            ForEach([s.challengeId], (id: number) => {
              SshChallenge({ session: s, question: id })
            }, (id: number) => `${s.id}:${id}`)
          }
        }.width('100%')
      } else {
        Column({ space: 14 }) {
          Row({ space: 10 }) {
            if (s.state !== 'closed') {
              LoadingProgress().width(24).height(24).color(TERM_ACCENT)
            }
            Text(s.message).fontSize(16).fontWeight(FontWeight.Medium).fontColor(TERM_INK).layoutWeight(1)
          }.width('100%')
          Text(`${s.target.user}@${s.target.host}:${s.target.port}`)
            .fontSize(13).fontColor(TERM_SUB).width('100%').wordBreak(WordBreak.BREAK_ALL)
          if (s.state === 'closed') {
            this.darkButton('重新连接', true, () => this.remove(s, true))
          }
        }.width('100%').padding(20).backgroundColor('#111D2B').borderRadius(20)
        .border({ width: 1, color: '#1F3146' })
      }
    }.layoutWeight(1).width('100%').align(Alignment.Top).padding({ left: 16, right: 16, top: 14 })
  }

  @Builder
  session(s: SshSession) {
    Column() {
      Row({ space: 8 }) {
        GlassBackButton({ diameter: 40, ink: TERM_INK, wallpaperSurface: false })
          .accessibilityText(!s.filesOnly && this.filesId === s.id ? '返回终端' : '返回主机列表')
          .onClick(() => { this.back(); })
        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Circle().width(7).height(7).fill(this.stateColor(s)).strokeWidth(0)
            Text(s.target.label || s.target.host).fontSize(15).fontWeight(FontWeight.Bold)
              .fontColor(TERM_INK).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            Text(this.stateText(s)).fontSize(11).fontColor(this.stateColor(s)).maxLines(1)
          }.width('100%')
          Text(`${s.target.user}@${s.target.host}:${s.target.port}`).fontSize(11).fontColor(TERM_SUB)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (!s.filesOnly && s.state === 'ready' && this.filesId !== s.id) {
          Button('SFTP').width(54).height(34).padding(0).fontSize(13).fontWeight(FontWeight.Medium)
            .fontColor(TERM_ACCENT).backgroundColor('#173A52').borderRadius(11)
            .onClick(() => {
              if (s.state === 'ready' && this.active === s.id) this.filesId = s.id;
            })
        }
        Button(s.state === 'ready' ? '断开' : '关闭')
          .width(58).height(34).padding(0).fontSize(13).fontWeight(FontWeight.Medium)
          .fontColor(TERM_INK).backgroundColor('#1A293B')
          .border({ width: 1, color: '#2A3D53' }).borderRadius(11)
          .onClick(() => {
            if (this.tabs.length) {
              Toast.show('请先处理暂存标签');
            } else if (s.state !== 'ready') {
              this.remove(s);
            } else {
              this.getUIContext().showAlertDialog({ title: '断开当前会话？',
                message: this.filesBusy || this.queues.get(s.id)?.running ? '文件传输将中断，可能留下不完整的文件。' : '远端前台任务可能中止。',
                primaryButton: { value: '取消', action: () => {} },
                secondaryButton: { value: '断开', action: () => this.remove(s) } });
            }
          })
      }.width('100%').height(52).padding({ left: 8, right: 10 })
      if (this.tabs.length) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.tabs, (tab: EditorTab) => {
              Button((tab.draft === tab.doc.text ? '' : '● ') + tab.path.slice(tab.path.lastIndexOf('/') + 1))
                .height(32).fontSize(13).backgroundColor('#173A52').fontColor(TERM_ACCENT)
                .enabled(!this.filesBusy && !this.queues.get(s.id)?.running)
                .onClick(() => { this.editPath = tab.path; })
            }, (tab: EditorTab) => tab.path)
          }.padding({ left: 10, right: 10 })
        }.scrollable(ScrollDirection.Horizontal).width('100%').height(38)
      }
      if (!this.tabs.length && this.sessions.length > 1 && this.filesId === -1 && !s.filesOnly) {
        this.sessionChips()
      }
      if (s.state === 'ready') {
        Row() {
          if (!s.filesOnly) {
            SshTerminal({ sessionId: s.id, output: s.output,
              foreground: this.foreground && !this.editPath && (this.wide || this.filesId !== s.id),
              onInput: (text: string) => { if (!this.editPath && (this.wide || this.filesId !== s.id)) s.send(text); },
              onResize: (cols: number, rows: number) => s.resize(cols, rows) })
              .layoutWeight(1).height('100%').visibility(!this.wide && this.filesId === s.id ? Visibility.None : Visibility.Visible)
          }
          if (s.filesOnly || this.filesId === s.id) {
            SftpPanel({ sessionId: s.id, filesOnly: s.filesOnly, refreshToken: this.refreshToken, queue: this.queues.get(s.id)!,
              server: `${s.target.user}@${s.target.host}:${s.target.port}`,
              onFolder: (folder: string) => { this.folders.set(s.id, folder); },
              crossCopy: (path: string, name: string, size: number) => {
                if (s.id !== this.active || this.filesBusy || this.queues.get(s.id)?.running) return;
                if (!Number.isSafeInteger(size) || size < 0) { Toast.show('无法确认文件大小'); return; }
                this.crossLength = size;
                this.crossSource = s.id;
                this.crossPath = path;
                this.crossName = name;
                this.crossStatus = '';
              },
              activePage: this.foreground && !this.editPath,
              insertPath: (path: string) => {
                if (s.filesOnly || /[\x00-\x1f\x7f-\x9f]/.test(path)) return;
                const quoted = "'" + path.split("'").join("'\\''") + "'";
                this.getUIContext().showAlertDialog({ title: '将路径发送至终端？',
                  message: `仅适用于 POSIX Shell 空白提示符。请确认当前未运行交互程序。不会发送回车。\n${quoted}`,
                  primaryButton: { value: '取消', action: () => {} },
                  secondaryButton: { value: '插入路径', action: () => {
                    if (s.state === 'ready' && this.active === s.id && this.filesId === s.id && !this.filesBusy) {
                      if (!this.wide && !this.tabs.length) this.filesId = -1;
                      s.send(quoted);
                    }
                  } }
                });
              },
              hostKey: s.target.hostId ? JSON.stringify([s.target.hostId, s.target.host.toLowerCase(),
                s.target.port.toString(), s.target.user, s.fingerprint]) : '',
              bindBack: (handler: (() => boolean) | null) => { this.filesBack = handler; },
              onEdit: (path: string) => {
                if (!this.filesBusy && !this.editPath && s.state === 'ready' && this.active === s.id) this.editPath = path;
              },
              onBusy: (busy: boolean) => { if (this.active === s.id) this.filesBusy = busy; },
              onExit: () => { if (this.active === s.id) this.back(); } })
              .layoutWeight(1).height('100%')
          }
        }.width('100%').layoutWeight(1)
      } else {
        this.sessionStatus(s)
      }
    }.width('100%').height('100%').backgroundColor(TERM_BG)
  }

  build() {
    Stack() {
      if (this.active === -1) {
        WallpaperHost({ fullScreen: true }) {
          Column() {
            PageHeader({ title: 'SSH 终端', subtitle: '本机直连 · 主机与会话',
              onBack: () => this.back() }).padding({ left: ToolLayout.edge, right: ToolLayout.edge, top: ToolLayout.top })
            if (this.sessions.length > 0) {
              this.hostChips()
            }
            SshHosts({ reconnect: this.reconnect,
              gateways: this.sessions.filter((g: SshSession) => g.state === 'ready' && !g.filesOnly && !g.target.jumpId &&
                !this.queues.get(g.id)?.running && !this.sessions.some((t: SshSession) => t.state !== 'closed' && t.target.jumpId === g.id)),
              onConnect: (config: SshConnect) => this.connect(config),
              bindBack: (handler: (() => boolean) | null) => { this.hostsBack = handler; } })
              .width('100%').layoutWeight(1)
          }.width('100%').height('100%').constraintSize({ maxWidth: 1100 })
          .padding({ top: `${AppUtil.getStatusBarHeight()}px`, bottom: SafeArea.bottom() })
        }
      } else {
        Column() {
          ForEach(this.sessions, (s: SshSession) => {
            if (s.id === this.active) {
              Stack() {
                Column() { this.session(s) }
                  .width('100%').height('100%').visibility(this.editPath ? Visibility.Hidden : Visibility.Visible)
                if (this.editPath) {
                  RemoteEditor({ sessionId: s.id, path: this.editPath, connected: s.state === 'ready', tabs: this.tabs,
                    draftScope: s.target.hostId && s.fingerprint ? JSON.stringify([s.target.hostId, this.transferKey(s)]) : '',
                    onPark: (tab: EditorTab) => {
                      const remaining = this.tabs.filter((t: EditorTab) => t.path !== this.editPath);
                      if (remaining.length >= 4) { Toast.show('最多暂存四个标签'); return; }
                      this.tabs = remaining.concat([tab]);
                      this.editPath = '';
                      this.refreshToken++;
                    },
                    bindBack: (handler: (() => void) | null) => { this.editorBack = handler; },
                    onExit: () => {
                      this.tabs = this.tabs.filter((t: EditorTab) => t.path !== this.editPath);
                      this.editPath = '';
                      this.refreshToken++;
                    } })
                    .width('100%').height('100%')
                }
              }.width('100%').height('100%')
            }
          }, (s: SshSession) => s.id.toString())
        }.width('100%').height('100%').constraintSize({ maxWidth: 1100 })
        .padding({ top: `${AppUtil.getStatusBarHeight()}px`, bottom: SafeArea.bottom() })
      }
      if (this.crossSource !== -1) {
        SftpCrossCopy({ source: this.sessions.find((s: SshSession) => s.id === this.crossSource)?.target.host || '',
          name: this.crossName || this.crossPath, busy: this.crossBusy, status: this.crossStatus,
          targets: this.crossTargets().map((s: SshSession) =>
            `${s.target.user}@${s.target.host}:${s.target.port}\n${this.folders.get(s.id) || ''}`),
          choose: (index: number) => this.confirmCross(index),
          cancel: () => { this.crossCancelled = true; },
          hide: () => { if (!this.crossBusy) this.crossSource = -1; } })
          .width('100%').height('100%')
      }
    }.width('100%').height('100%').backgroundColor(this.active === -1 ? Color.Transparent : TERM_BG)
      .onAreaChange((_old, area) => { this.wide = Number(area.width) >= 800; })
  }
}
