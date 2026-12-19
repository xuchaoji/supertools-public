import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { PanelStore } from '../store/PanelStore';
import { PanelApi } from '../net/PanelApi';
import { PanelWebBridge } from '../web/PanelWebBridge';
import { mobileChatScript } from '../web/MobileChat';
import { NodeInfo } from '../model/PanelTypes';
import { Theme } from '../theme/Theme';

/**
 * ArkWeb container (Mod-WebBridge, docs/design.md §7.4).
 *
 * DSH authenticates browsers with a signed cookie minted only by `GET /?token=…`,
 * so the container performs that exchange itself: the launch token travels as a
 * one-shot query parameter, the 302 lands on the clean URL, and every later
 * navigation rides the cookie inside the WebView's own cookie store.
 *
 * Keep-alive: this is a plain component (not a router page) mounted once by Index and
 * hidden within one pairing revision. The WebView therefore keeps its login cookie, scroll
 * position and running page exactly like a browser tab — switching to the panel and
 * back no longer reloads DSH.
 */
@Component
export struct BrowseView {
  /** Whether Index currently shows the web surface; false = hidden but alive. */
  @Prop @Watch('onVisibleChange') visible: boolean = false;
  @Prop @Watch('onRevisionChange') revision: number = 0;
  private generation: number = 0;
  onClose: () => void = () => {};
  bindBack: (handler: () => void) => void = () => {};
  private home: string = '';

  private goHome(): void {
    if (this.ready) {
      try {
        // Use the clean node URL, never replay the launch token.
        this.controller.loadUrl(this.home);
        return;
      } catch {
        console.warn('[panel] web home unavailable');
      }
    }
    this.onClose();
  }

  private goBack(): void {
    if (this.ready) {
      try {
        const url: string = this.controller.getUrl();
        const path: string = url.split('#')[0].split('?')[0].replace(/\/+$/, '');
        // Stop at DSH rather than revisiting a redirect or a previous external site.
        if (path !== this.home && url.length > 0 && url !== 'about:blank') {
          if (this.controller.accessBackward()) {
            this.controller.backward();
          } else {
            this.goHome();
          }
          return;
        }
      } catch {
        console.warn('[panel] web history unavailable');
      }
    }
    this.onClose();
  }
  @State private active: boolean = false;
  private controller: webview.WebviewController = new webview.WebviewController();
  private store: PanelStore | null = null;
  private bridge: PanelWebBridge | null = null;
  @State private status: string = '准备中…';
  @State private ready: boolean = false;
  @State private target: string = '';
  @State private refreshing: boolean = false;
  @State private recoverable: boolean = false;

  aboutToAppear(): void {
    this.bindBack(() => this.goBack());
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.store = new PanelStore(context);
    if (this.visible) {
      this.onVisibleChange();
    }
  }

  aboutToDisappear(): void {
    this.generation++;
    this.bridge?.dispose();
    this.setSystemBars(true);
  }

  private onVisibleChange(): void {
    this.setSystemBars(!this.visible);
    if (this.visible && !this.active) {
      this.openNode();
    }
  }

  private resetWeb(): void {
    this.generation++;
    this.ready = false;
    this.refreshing = false;
    this.home = '';
    this.target = '';
    this.bridge?.dispose();
    this.bridge = null;
    this.controller = new webview.WebviewController();
  }

  private onRevisionChange(): void {
    this.resetWeb();
    this.active = false;
    this.recoverable = false;
    if (this.visible) {
      this.openNode();
    }
  }

  private openNode(): void {
    this.active = true;
    this.recoverable = false;
    this.status = '正在打开 DSH…';
    const generation: number = ++this.generation;
    this.prepare(generation).catch(() => {
      if (generation === this.generation) {
        this.status = '无法打开当前节点，请检查配对和网络';
        this.recoverable = true;
      }
    });
  }

  private confirmReload(home: boolean): void {
    this.refreshing = false;
    const generation: number = this.generation;
    this.getUIContext().showAlertDialog({
      title: home ? '回到 DSH 首页？' : '刷新网页？',
      message: 'DSH 会在本站按会话恢复已保存的文字草稿。未发送的附件和正在输入的内容可能丢失。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: home ? '回到首页' : '刷新', action: () => {
        if (!this.visible || !this.ready || generation !== this.generation) {
          return;
        }
        if (home) {
          this.goHome();
          return;
        }
        try {
          this.controller.refresh();
        } catch {
          this.getUIContext().getPromptAction().showToast({ message: '刷新失败，请稍后重试' });
        }
      } }
    });
  }

  /** The page is the product: hide the system bars while it owns the screen. */
  private setSystemBars(visible: boolean): void {
    try {
      window.getLastWindow(getContext(this)).then((win: window.Window) => {
        win.setWindowSystemBarEnable(visible ? ['status', 'navigation'] : []).catch(() => {});
      }).catch(() => {});
    } catch (error) {
      const businessError: BusinessError = error as BusinessError;
      this.status = `系统栏切换失败 ${businessError.code}`;
    }
  }

  private async prepare(generation: number): Promise<void> {
    const store: PanelStore | null = this.store;
    if (store === null) {
      return;
    }
    const node: NodeInfo | undefined = await store.activeNode();
    if (generation !== this.generation) {
      return;
    }
    if (node === undefined || !node.baseUrl) {
      this.status = '还没有节点，请先在主页面导入链接';
      return;
    }
    // Never mix the REST/SSE failover route with the Web origin or draft store.
    const home: string = node.baseUrl.replace(/\/+$/, '');
    const token: string = await store.loadDeviceTokenFor(node.id);
    if (generation !== this.generation) {
      return;
    }
    let startup: string = '';
    if (token.length > 0) {
      const api: PanelApi = new PanelApi(home);
      api.setDeviceToken(token);
      startup = await api.webToken();
      if (generation !== this.generation) {
        return;
      }
      this.bridge = new PanelWebBridge(api, (js: string) => {
        if (generation === this.generation) {
          this.runJs(js);
        }
      });
    }
    // A fresh launch token is ephemeral. Don't write it back over a new pairing.
    if (!startup) {
      startup = await store.loadStartupTokenFor(node.id);
    }
    if (generation !== this.generation) {
      return;
    }
    this.home = home;
    this.target = startup ? `${home}/?token=${encodeURIComponent(startup)}` : home;
    this.ready = true;
  }

  private runJs(script: string): void {
    try {
      // This ArkWeb requires the callback overload. Never echo page data to logs.
      this.controller.runJavaScript(script, (error: BusinessError, result: string) => {
        if (error) {
          console.warn('[panel] web enhancement unavailable');
        }
      });
    } catch {
      console.warn('[panel] web controller unavailable');
    }
  }

  @Builder
  private webPage(generation: number) {
    Refresh({ refreshing: $$this.refreshing }) {
      Web({ src: this.target, controller: this.controller })
        .darkMode(WebDarkMode.Auto)
        .forceDarkAccess(true)
        .javaScriptAccess(true)
        // DSH stores semantic drafts per Session. Do not mirror them into ArkTS.
        .domStorageAccess(true)
        .fileAccess(false)
        .imageAccess(true)
        .onlineImageAccess(true)
        .mixedMode(MixedMode.None)
        .zoomAccess(false)
        // Refresh participates in nested scrolling. Keep ArkUI's default keyboard
        // avoidance; forcing a second Web resize can displace the composer.
        .onControllerAttached(() => {
          if (generation === this.generation && this.bridge !== null) {
            try {
              this.controller.registerJavaScriptProxy(this.bridge, 'dshBridge', ['info', 'state', 'decide', 'abort', 'log']);
            } catch {
              console.warn('[panel] web bridge unavailable');
            }
          }
        })
        .onPageEnd((event: OnPageEndEvent) => {
          if (generation === this.generation && (event.url === this.home || event.url.startsWith(this.home + '/'))) {
            this.runJs(mobileChatScript(this.home));
          }
        })
        .onRenderExited(() => {
          if (generation === this.generation) {
            this.resetWeb();
            this.status = '网页进程已退出';
            this.recoverable = true;
          }
        })
        .onSslErrorEventReceive((event: OnSslErrorEventReceiveEvent) => {
          event.handler.handleCancel();
          if (generation === this.generation) {
            this.getUIContext().getPromptAction().showToast({ message: '证书校验失败，已停止加载' });
          }
        })
        .width('100%')
        .height('100%')
    }
    .onRefreshing(() => this.confirmReload(false))
    .width('100%')
    .height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(Theme.bg)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

      Column() {
        if (this.active && this.ready) {
          this.webPage(this.generation)
        } else if (this.active) {
          Column({ space: Theme.gap }) {
            Text(this.status).fontSize(16).fontColor(Theme.textPrimary)
            if (this.recoverable) {
              Text('重新打开后，请进入原会话查看 DSH 已保存的文字草稿。未发送的附件需要重新选择。')
                .fontSize(14).fontColor(Theme.textSecondary).textAlign(TextAlign.Center)
              Button('重新打开 DSH').backgroundColor(Theme.brand).fontColor(Theme.textOnBrand)
                .onClick(() => this.openNode())
            }
            Button('返回面板').backgroundColor(Theme.card).fontColor(Theme.textPrimary)
              .onClick(() => this.onClose())
          }
          .padding(Theme.pagePadding)
        }
      }
      .justifyContent(FlexAlign.Center)
      .width('100%')
      .height('100%')

      // Tap follows web history; long press escapes redirect loops.
      Row() {
        Text('‹')
          .fontSize(22)
          .fontColor(Theme.textPrimary)
          .fontWeight(FontWeight.Medium)
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(Theme.card)
      .border({ width: 1, color: Theme.border })
      .margin({ top: 64, right: 6 })
      .visibility(this.ready ? Visibility.Visible : Visibility.None)
      .accessibilityText('返回，长按回到 DSH 首页')
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ repeat: false }).onAction(() => this.confirmReload(true)),
        TapGesture().onAction(() => this.goBack())
      ))
    }
    .width('100%')
    .height('100%')
  }
}
