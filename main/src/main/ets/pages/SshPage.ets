import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { AppUtil } from '@pura/harmony-utils';
import { WallpaperHost } from '../components/WallpaperHost';
import { PageHeader } from '../components/PageHeader';
import { GlassButton } from '../components/GlassButton';
import { GlassCard } from '../components/GlassCard';
import { SafeArea } from '../utils/SafeArea';
import { ToolLayout } from '../utils/ToolLayout';
import { Toast } from '../utils/Toast';
import { SshConnect } from '../ssh/SshStore';
import { SshSession } from '../ssh/SshSession';
import { SshHosts } from '../ssh/SshHosts';
import { SshTerminal } from '../ssh/SshTerminal';

@Entry
@ComponentV2
struct SshPage {
  @Local sessions: SshSession[] = [];
  @Local active: number = -1;
  @Local reconnect: SshConnect | null = null;
  private timer: number = -1;

  aboutToDisappear(): void {
    this.shutdown();
  }

  private shutdown(): void {
    clearInterval(this.timer);
    this.timer = -1;
    this.sessions.forEach((s: SshSession) => s.close());
    this.sessions = [];
  }

  private leave(): void {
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
    if (this.active !== -1) {
      this.reconnect = null;
      this.active = -1;
    } else if (this.sessions.some((s: SshSession) => s.state !== 'closed')) {
      this.getUIContext().showAlertDialog({ title: '退出 SSH 终端？', message: '退出将断开本窗口的所有连接。',
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: { value: '断开并退出', action: () => this.leave() } });
    } else {
      this.leave();
    }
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
      this.sessions = this.sessions.concat([item]);
      this.active = item.id;
      this.reconnect = null;
      if (this.timer === -1) {
        this.timer = setInterval(() => {
          this.sessions.forEach((s: SshSession) => s.read());
          if (this.sessions.every((s: SshSession) => s.state === 'closed')) {
            clearInterval(this.timer);
            this.timer = -1;
          }
        }, 50);
      }
    } catch (e) {
      Toast.show('无法读取本机主机指纹记录');
    }
  }

  private remove(s: SshSession, retry: boolean = false): void {
    s.close();
    this.sessions = this.sessions.filter((other: SshSession) => other.id !== s.id);
    this.reconnect = retry ? s.target : null;
    this.active = -1;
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

  @Builder
  session(s: SshSession) {
    Column() {
      Row({ space: 8 }) {
        Text(`${s.target.user}@${s.target.host}:${s.target.port}`).fontSize(13).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1).fontColor($r('sys.color.font_primary'))
        GlassButton({ label: s.state === 'ready' ? '断开' : '关闭', onAction: () => {
          if (s.state !== 'ready') {
            this.remove(s);
          } else {
            this.getUIContext().showAlertDialog({ title: '断开当前会话？', message: '远端前台任务可能中止。',
              primaryButton: { value: '取消', action: () => {} },
              secondaryButton: { value: '断开', action: () => this.remove(s) } });
          }
        } })
      }.width('100%').padding({ left: 16, right: 12, bottom: 6 })
      if (s.state === 'ready') {
        SshTerminal({ sessionId: s.id, output: s.output,
          onInput: (text: string) => s.send(text),
          onResize: (cols: number, rows: number) => s.resize(cols, rows) })
          .width('100%').layoutWeight(1)
      } else {
        Scroll() {
          GlassCard() {
            Column({ space: ToolLayout.controlGap }) {
              Text(s.message).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('sys.color.font_primary'))
              if (s.state === 'verify') {
                Text(`${s.target.user}@${s.target.host}:${s.target.port}`).fontSize(15).wordBreak(WordBreak.BREAK_ALL)
                if (s.previous) {
                  Text('原指纹').fontWeight(FontWeight.Medium)
                  Text(s.previous).fontFamily('monospace').fontSize(14).wordBreak(WordBreak.BREAK_ALL)
                }
                Text('服务器指纹').fontWeight(FontWeight.Medium)
                Text(s.fingerprint).fontFamily('monospace').fontSize(14).wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.InApp)
                Text('请通过可信渠道核对指纹。确认前不会向服务器发送登录凭据。').fontSize(14)
                GlassButton({ label: '取消连接', fillWidth: true, onAction: () => this.remove(s) }).width('100%')
                GlassButton({ label: s.previous ? '核实并替换指纹…' : '已核实，信任并连接', fillWidth: true,
                  onAction: () => this.confirm(s) }).width('100%')
              } else if (s.state === 'closed') {
                GlassButton({ label: '重新连接', fillWidth: true, onAction: () => this.remove(s, true) }).width('100%')
              } else {
                LoadingProgress().width(32).height(32)
              }
            }.width('100%').alignItems(HorizontalAlign.Start).padding(ToolLayout.card)
          }
        }.layoutWeight(1).width('100%').align(Alignment.Top).padding(ToolLayout.edge)
      }
    }.layoutWeight(1).width('100%')
  }

  build() {
    Stack() {
      WallpaperHost({ fullScreen: true }) {
      Column() {
        PageHeader({ title: 'SSH 终端', subtitle: this.active === -1 ? '本机直连 · 主机与会话' : '返回主机列表可保留会话',
          onBack: () => this.back() }).padding({ left: ToolLayout.edge, right: ToolLayout.edge, top: ToolLayout.top })
        if (this.sessions.length > 0) {
          Scroll() {
            Row({ space: 8 }) {
              GlassButton({ label: '主机', onAction: () => { this.reconnect = null; this.active = -1; } })
              ForEach(this.sessions, (s: SshSession, index: number) => {
                Button(`${index + 1} · ${(s.target.label || s.target.host).slice(0, 12)}${s.state === 'closed' ? ' ×' : ''}`)
                  .fontSize(13).height(34).fontColor(this.active === s.id ? $r('sys.color.font_on_primary') : $r('sys.color.font_primary'))
                  .backgroundColor(this.active === s.id ? $r('sys.color.comp_background_emphasize') : $r('sys.color.comp_background_tertiary'))
                  .onClick(() => { this.active = s.id; })
              }, (s: SshSession, index: number) => `${s.id}:${index}`)
            }.padding({ left: 12, right: 12 })
          }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').height(48)
        }
        if (this.active === -1) {
          SshHosts({ reconnect: this.reconnect, onConnect: (config: SshConnect) => this.connect(config) })
            .width('100%').layoutWeight(1)
        } else {
          ForEach(this.sessions, (s: SshSession) => {
            if (s.id === this.active) {
              this.session(s)
            }
          }, (s: SshSession) => s.id.toString())
        }
      }.width('100%').height('100%').constraintSize({ maxWidth: 1100 })
      .padding({ top: `${AppUtil.getStatusBarHeight()}px`, bottom: SafeArea.bottom() })
      }
    }.width('100%').height('100%')
  }
}
