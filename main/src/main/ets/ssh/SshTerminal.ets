import { webview } from '@kit.ArkWeb';
import { pasteboard } from '@kit.BasicServicesKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { PreferencesUtil } from '@pura/harmony-utils';
import { common } from '@kit.AbilityKit';
import { allowedUrl, appearanceText, snippetsAt, saveTranscript } from './SshExtras';
import { Toast } from '../utils/Toast';

interface TerminalSettings {
  fontSize: number;
  collapsed: boolean;
  order: string[];
}

const SETTINGS_KEY = 'ssh.terminal.layout.v1';
const KEYS: string[] = ['Ctrl', 'Alt', 'Esc', 'Tab', '↑', '↓', '←', '→', '/', '-', '_', '|', '~', '$',
  'Home', 'End', 'PgUp', 'PgDn', 'Del', 'Enter', '选取', '复制', '粘贴', '回到底部'];

function checkedSettings(raw: string): string {
  if (typeof raw !== 'string' || raw.length > 1024) return '';
  const value = JSON.parse(raw) as TerminalSettings;
  if (!Number.isInteger(value.fontSize) || value.fontSize < 9 || value.fontSize > 26 ||
    typeof value.collapsed !== 'boolean' || !Array.isArray(value.order) || value.order.length !== KEYS.length ||
    !KEYS.every((key: string) => value.order.includes(key))) return '';
  const clean: TerminalSettings = { fontSize: value.fontSize, collapsed: value.collapsed, order: value.order };
  return JSON.stringify(clean);
}

class TerminalBridge {
  dir: string = '';
  request: (value: string, link: boolean) => void = () => {};

  appearance(): string {
    try { return appearanceText(PreferencesUtil.getStringSync('ssh.theme.v1', '{}')) || '{}'; }
    catch (_) { return '{}'; }
  }

  saveAppearance(raw: string): boolean {
    try {
      const clean = appearanceText(raw);
      if (!clean || !this.dir) return false;
      PreferencesUtil.putSync('ssh.theme.v1', clean);
      return true;
    } catch (_) { return false; }
  }

  snippets(): string {
    try { return snippetsAt(this.dir) || '[]'; } catch (_) { return '[]'; }
  }

  saveSnippets(raw: string): boolean {
    try { return snippetsAt(this.dir, raw) !== ''; } catch (_) { return false; }
  }

  openUrl(value: string): void { this.request(value, true); }
  exportText(value: string): void { this.request(value, false); }
  private copy: (value: string) => void;
  private send: (data: string) => void;
  private size: (cols: number, rows: number) => void;

  constructor(send: (data: string) => void, size: (cols: number, rows: number) => void, copy: (value: string) => void) {
    this.copy = copy;
    this.send = send;
    this.size = size;
  }

  copySelection(value: string): void {
    if (typeof value === 'string' && value.length > 0 && value.length <= 262144) this.copy(value);
  }

  settings(): string {
    try { return checkedSettings(PreferencesUtil.getStringSync(SETTINGS_KEY, '{}')) || '{}'; }
    catch (_) { return '{}'; }
  }

  saveSettings(raw: string): boolean {
    try {
      const clean = checkedSettings(raw);
      if (!clean) return false;
      PreferencesUtil.putSync(SETTINGS_KEY, clean);
      return true;
    } catch (_) { return false; }
  }

  input(data: string): void {
    if (typeof data === 'string' && data.length > 0 && data.length <= 65536) {
      this.send(data);
    }
  }

  resize(cols: number, rows: number): void {
    if (Number.isInteger(cols) && Number.isInteger(rows) && cols >= 2 && rows >= 1 && cols <= 4096 && rows <= 4096) {
      this.size(cols, rows);
    }
  }
}

/** One Web instance per mounted session. Output is a rolling window of seq:base64 blocks. */
@ComponentV2
export struct SshTerminal {
  @Param sessionId: number = 0;
  @Param output: string = '';
  @Param foreground: boolean = true;
  @Event onInput: (data: string) => void = () => {};
  @Event onResize: (cols: number, rows: number) => void = () => {};
  @Local private failed: boolean = false;
  private controller: webview.WebviewController = new webview.WebviewController();
  private mountedId: number = -1;
  private ready: boolean = false;
  private busy: boolean = false;
  private last: number = -1;
  private epoch: number = 0;
  private bridge: TerminalBridge = new TerminalBridge((data: string) => {
    if (this.mountedId === this.sessionId) {
      this.onInput(data);
    }
  }, (cols: number, rows: number) => {
    if (this.mountedId === this.sessionId) {
      this.onResize(cols, rows);
    }
  }, (value: string) => {
    if (this.mountedId === this.sessionId && this.foreground) this.copySelected(value);
  });

  private async copySelected(value: string): Promise<void> {
    const epoch = this.epoch;
    let success = false;
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value));
      success = true;
    } catch (_) { /* Keep selection available for retry. */ }
    if (epoch !== this.epoch || !this.ready) return;
    try {
      await this.controller.runJavaScript(`window.sshCopied(${success})`);
    } catch (_) { /* Page was detached. */ }
  }

  aboutToAppear(): void {
    this.mountedId = this.sessionId;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.bridge.dir = ctx.filesDir;
    this.bridge.request = (value: string, link: boolean) => {
      if (!this.foreground || this.mountedId !== this.sessionId || typeof value !== 'string') return;
      if (link ? !allowedUrl(value) : (!value || value.length > 524288)) {
        Toast.show(link ? '仅支持安全格式的 HTTP / HTTPS 链接' : '内容为空或超出导出上限');
        return;
      }
      this.getUIContext().showAlertDialog({
        title: link ? '在外部应用中打开？' : '导出当前终端文本？',
        message: link ? value : '当前缓冲区可能包含敏感信息。确认后选择保存位置，文件为明文。',
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: { value: link ? '打开' : '选择位置', action: () => {
          if (!this.foreground || this.mountedId !== this.sessionId) return;
          if (link) {
            ctx.startAbility({ action: 'ohos.want.action.viewData', uri: value }).catch(() => Toast.show('无法打开链接'));
          } else {
            saveTranscript(ctx, value);
          }
        } }
      });
    };
  }

  aboutToDisappear(): void {
    this.bridge.dir = '';
    this.bridge.request = () => {};
    this.mountedId = -1;
    this.ready = false;
    this.epoch++;
    try {
      this.controller.deleteJavaScriptRegister('sshBridge');
    } catch {
      // Controller already detached.
    }
  }

  @Monitor('output', 'foreground')
  outputChanged(): void {
    this.flush();
  }

  private flush(): void {
    if (!this.foreground || !this.ready || this.busy || this.failed || this.mountedId !== this.sessionId || !this.output) {
      return;
    }
    // Only send unseen blocks. At most one script in flight; the next pass sees the latest window.
    const batch: string[] = [];
    let end: number = this.last;
    let length: number = 0;
    for (const item of this.output.split(',')) {
      const at: number = item.indexOf(':');
      const seq: number = Number(item.substring(0, at));
      if (at < 1 || !Number.isSafeInteger(seq) || seq <= end) {
        continue;
      }
      batch.push(item);
      length += item.length;
      end = seq;
      if (length >= 128 * 1024) {
        break;
      }
    }
    if (batch.length === 0) {
      return;
    }
    this.busy = true;
    const epoch: number = this.epoch;
    try {
      this.controller.runJavaScript(`window.sshWrite(${JSON.stringify(batch)})`, (error: BusinessError, result: string) => {
        if (epoch !== this.epoch) {
          return;
        }
        this.busy = false;
        if (error || Number(result) !== end) {
          this.failed = true;
          return;
        }
        this.last = end;
        this.flush();
      });
    } catch {
      this.busy = false;
      this.failed = true;
    }
  }

  build() {
    Stack() {
      Web({ src: 'resource://rawfile/ssh/index.html', controller: this.controller })
        .width('100%')
        .height('100%')
        .backgroundColor('#0C121B')
        .blockNetwork(true)
        .fileAccess(false)
        .domStorageAccess(false)
        .javaScriptAccess(true)
        .multiWindowAccess(false)
        .zoomAccess(false)
        .onLoadIntercept((event) => {
          const url = event.data.getRequestUrl();
          if (event.data.isMainFrame()) {
            return this.ready || url !== 'resource://rawfile/ssh/index.html';
          }
          return !/^resource:\/\/rawfile\/ssh\/(xterm\.js|addon-fit\.js|terminal\.js|xterm\.css|terminal\.css)$/.test(url);
        })
        .onControllerAttached(() => {
          try {
            this.controller.registerJavaScriptProxy(this.bridge, 'sshBridge', ['input', 'resize', 'settings', 'saveSettings',
              'copySelection', 'appearance', 'saveAppearance', 'snippets', 'saveSnippets', 'openUrl', 'exportText']);
          } catch {
            this.failed = true;
          }
        })
        .onPageEnd(() => {
          this.epoch++;
          this.last = -1;
          this.busy = false;
          this.ready = true;
          this.flush();
        })
        .onErrorReceive((event: OnErrorReceiveEvent) => {
          if (event.request.isMainFrame()) {
            this.failed = true;
          }
        })
      if (this.failed) {
        Text('终端加载失败，请重新打开会话').fontColor('#FFB8AA').fontSize(14).padding(12)
          .backgroundColor('#0C121B')
      }
    }.width('100%').height('100%').backgroundColor('#0C121B')
  }
}
