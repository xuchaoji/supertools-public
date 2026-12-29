import { webview } from '@kit.ArkWeb';
import { BusinessError } from '@kit.BasicServicesKit';

class TerminalBridge {
  private send: (data: string) => void;
  private size: (cols: number, rows: number) => void;

  constructor(send: (data: string) => void, size: (cols: number, rows: number) => void) {
    this.send = send;
    this.size = size;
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
  });

  aboutToAppear(): void {
    this.mountedId = this.sessionId;
  }

  aboutToDisappear(): void {
    this.mountedId = -1;
    this.ready = false;
    this.epoch++;
    try {
      this.controller.deleteJavaScriptRegister('sshBridge');
    } catch {
      // Controller already detached.
    }
  }

  @Monitor('output')
  outputChanged(): void {
    this.flush();
  }

  private flush(): void {
    if (!this.ready || this.busy || this.failed || this.mountedId !== this.sessionId || !this.output) {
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
        .backgroundColor('#101620')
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
            this.controller.registerJavaScriptProxy(this.bridge, 'sshBridge', ['input', 'resize']);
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
          .backgroundColor('#101620')
      }
    }.width('100%').height('100%').backgroundColor('#101620')
  }
}
