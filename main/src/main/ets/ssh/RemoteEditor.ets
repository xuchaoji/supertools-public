import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import ssh from 'libsshterm.so';
import { compareText, DiffLine } from './SftpDiff';
import { EDIT_LIMIT, EditText, parseEdit, editBytes, editDigest, openEditFile, readEditBytes, writeEditBytes } from './RemoteEditText';
import { DraftRecord, readDraft, writeDraft, forgetDraft } from './RemoteDraft';

const PAGE: string = 'resource://rawfile/ssh/editor/index.html';
const CHUNK: number = 32768;

export interface EditorTab {
  path: string;
  doc: EditText;
  draft: string;
  digest: string;
}

interface EditReply {
  error: string;
  path: string;
  digest: string;
  conflict: boolean;
}

class EditBridge {
  changed: (value: boolean) => void = () => {};
  request: () => void = () => {};

  dirty(value: boolean): void {
    if (typeof value === 'boolean') this.changed(value);
  }

  save(): void {
    this.request();
  }
}

function literal(value: string): string {
  return JSON.stringify(value).replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');
}

function validTarget(path: string): boolean {
  if (!path.startsWith('/') || path.length > 4096 || /[\\\x00-\x1f\x7f-\x9f\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff\ufffd]/.test(path)) return false;
  return path.slice(1).split('/').every((p: string) => p.length > 0 && p.length <= 255 && p.trim() === p && p !== '.' && p !== '..');
}

@ComponentV2
export struct RemoteEditor {
  @Param sessionId: number = -1;
  @Param path: string = '';
  @Param connected: boolean = false;
  @Event onExit: () => void = () => {};
  @Param tabs: EditorTab[] = [];
  @Event onPark: (tab: EditorTab) => void = () => {};
  @Event bindBack: (handler: (() => void) | null) => void = () => {};
  @Local private current: string = '';
  @Local private changed: boolean = false;
  @Local private loaded: boolean = false;
  @Local private busy: boolean = false;
  @Local private copying: boolean = false;
  @Local private destination: string = '';
  @Local private note: string = '正在加载编辑器…';
  @Local private failed: boolean = false;
  @Local private format: string = '';
  @Local private diff: DiffLine[] = [];
  @Local private againstRemote: boolean = false;
  private fileId: number = -1;
  private mounted: boolean = false;
  private pageReady: boolean = false;
  private digest: string = '';
  private doc: EditText = { text: '', bom: false, ending: '\n', mixed: null };
  private bridge: EditBridge = new EditBridge();
  private controller: webview.WebviewController = new webview.WebviewController();

  @Param draftScope: string = '';
  @Local private savedDraft: DraftRecord | null = null;
  @Local private autoDraft: boolean = false;
  private draftTimer: number = -1;
  private lastText: string | null = null;
  private draftBusy: boolean = false;

  private async persistDraft(leave: boolean = false): Promise<void> {
    if (!this.mounted || !this.loaded || this.busy || !this.changed || !this.autoDraft || this.draftBusy) return;
    this.draftBusy = true;
    const path = this.current;
    const digest = this.digest;
    try {
      const text = await this.snapshot();
      if (!this.mounted || !this.autoDraft || this.busy || !this.changed || (!leave && text === this.lastText) ||
        this.current !== path || this.digest !== digest) return;
      await writeDraft(this.context().cacheDir, this.draftScope, path, digest, text);
      this.lastText = text;
      this.status('本机草稿已暂存 · 未上传');
      if (leave && this.mounted && Number(await this.run('Number(window.getDoc()===window.__editCache)')) === 1) this.onExit();
    } catch (_) { this.status('草稿未写入，请导出备份', true); }
    finally {
      if (this.mounted) this.run('delete window.__editCache;true').catch(() => {});
      this.draftBusy = false;
    }
  }

  private toggleDraft(): void {
    if (this.draftBusy || this.busy) return;
    if (this.autoDraft || this.savedDraft) {
      this.autoDraft = false;
      this.lastText = null;
      this.savedDraft = null;
      this.forget(this.current);
      return;
    }
    this.getUIContext().showAlertDialog({ title: '开启本机草稿？',
      message: '本次编辑每 8 秒尝试在应用私有缓存中明文暂存。敏感配置请勿开启。最多保留 7 天的恢复资格，系统清理缓存后无法恢复。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '开启', action: () => {
        if (!this.mounted || this.busy) return;
        this.autoDraft = true;
        this.persistDraft();
      } }
    });
  }

  private forget(path: string): void {
    if (!this.draftScope) return;
    forgetDraft(this.context().cacheDir, this.draftScope, path).catch(() => {});
  }

  private async restoreDraft(): Promise<void> {
    const saved = this.savedDraft;
    if (!saved || this.changed || this.busy || !this.loaded) return;
    this.busy = true;
    try {
      await this.putDocument(saved.text);
      await this.markOriginal();
      this.changed = saved.text !== this.doc.text;
      const conflict = saved.digest !== this.digest;
      this.digest = saved.digest;
      this.savedDraft = null;
      this.lastText = saved.text;
      this.autoDraft = true;
      this.status(conflict ? '远端已变化，请对比并另存为；不会直接覆盖' : '已载入草稿，尚未上传', conflict);
    } catch (_) { this.status('草稿恢复失败，请重新打开', true); }
    finally { this.busy = false; }
  }

  private async markOriginal(): Promise<void> {
    await this.run(`window.__editOriginal='';true`);
    for (let at = 0; at < this.doc.text.length; at += CHUNK) {
      await this.run(`(window.__editOriginal+=${literal(this.doc.text.slice(at, at + CHUNK))}).length`);
    }
    await this.run('window.markClean(window.__editOriginal);delete window.__editOriginal;true');
  }

  aboutToAppear(): void {
    this.mounted = true;
    this.fileId = this.sessionId;
    if (this.draftScope) this.draftTimer = setInterval(() => { this.persistDraft(); }, 8000);
    this.current = this.path;
    this.bindBack(() => this.back());
    this.bridge.changed = (value: boolean) => {
      if (this.mounted && this.loaded) this.changed = value;
    };
    this.bridge.request = () => {
      if (this.mounted && !this.copying && this.changed) this.saveTo(this.current, false);
    };
  }

  aboutToDisappear(): void {
    if (this.draftTimer !== -1) clearInterval(this.draftTimer);
    this.mounted = false;
    this.bindBack(null);
    this.bridge.changed = () => {};
    this.bridge.request = () => {};
    try { this.controller.deleteJavaScriptRegister('editBridge'); } catch (_) { /* Detached. */ }
  }

  private back(): void {
    if (!this.mounted || this.busy || this.draftBusy) return;
    if (this.diff.length) { this.diff = []; return; }
    if (this.copying) {
      this.copying = false;
      return;
    }
    if (!this.changed) {
      this.onExit();
      return;
    }
    this.getUIContext().showAlertDialog({ title: '放弃未保存的修改？',
      message: this.autoDraft ? '放弃将清除本机草稿。需要保留时请先导出。' : '退出后无法恢复当前修改。可先导出到本机。',
      primaryButton: { value: '继续编辑', action: () => {} },
      secondaryButton: { value: '放弃并退出', action: () => { if (this.mounted && !this.busy && !this.draftBusy) { if (this.autoDraft) this.forget(this.current); this.onExit(); } } }
    });
  }

  private status(message: string, failed: boolean = false): void {
    if (!this.mounted) return;
    this.note = message;
    this.failed = failed;
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private run(script: string): Promise<string> {
    return new Promise<string>((resolve, reject) => {
      if (!this.mounted || !this.pageReady) {
        reject(new Error('detached'));
        return;
      }
      this.controller.runJavaScript(script, (error: BusinessError, result: string) => {
        if (error || !this.mounted) reject(new Error('editor'));
        else resolve(result);
      });
    });
  }

  // Send only JSON string literals to the local editor. Bound every IPC message,
  // including heavily escaped text and UTF-16 surrogate pairs straddling chunks.
  private async putDocument(text: string): Promise<void> {
    await this.run(`window.__editCache='';true`);
    for (let pos = 0; pos < text.length;) {
      let end = Math.min(pos + CHUNK, text.length);
      if (end < text.length && /[\ud800-\udbff]/.test(text[end - 1])) end--;
      const size = await this.run(`(window.__editCache+=${literal(text.slice(pos, end))}).length`);
      if (Number(size) !== end) throw new Error('chunk');
      pos = end;
    }
    const ok = await this.run(`window.loadDoc(${literal(this.current)},window.__editCache);Number(window.getDoc()===window.__editCache)`);
    if (Number(ok) !== 1) throw new Error('load');
    await this.run(`delete window.__editCache;true`);
  }

  private async snapshot(): Promise<string> {
    const n = Number(await this.run(`(window.__editCache=window.getDoc()).length`));
    if (!Number.isSafeInteger(n) || n < 0 || n > EDIT_LIMIT) throw new Error('size');
    const parts: string[] = [];
    for (let pos = 0; pos < n; pos += CHUNK) {
      const raw = await this.run(`JSON.stringify([window.__editCache.slice(${pos},${pos + CHUNK})])`);
      // Some ArkWeb versions JSON-wrap a script's string result, others return it verbatim.
      const json: string = raw.startsWith('"') ? JSON.parse(raw) as string : raw;
      const pair = JSON.parse(json) as string[];
      if (!Array.isArray(pair) || pair.length !== 1 || typeof pair[0] !== 'string' ||
        pair[0].length !== Math.min(CHUNK, n - pos)) throw new Error('chunk');
      parts.push(pair[0]);
    }
    return parts.join('');
  }

  private async request(op: string, path: string, fd: number): Promise<EditReply> {
    if (!this.mounted || !this.connected || this.sessionId !== this.fileId) throw new Error('closed');
    if (!ssh.sftpEx(this.fileId, op, path, op === 'saveEdit' ? this.digest : '', fd)) throw new Error('busy');
    while (this.mounted && this.connected && this.sessionId === this.fileId) {
      await new Promise<void>((resolve) => { setTimeout(() => resolve(), 100); });
      if (!this.mounted || !this.connected || this.sessionId !== this.fileId) break;
      const raw: string = ssh.sftpPoll(this.fileId);
      if (!raw) continue;
      const reply = JSON.parse(raw) as EditReply;
      if (!reply.error && !reply.conflict && reply.path !== path) throw new Error('path');
      return reply;
    }
    throw new Error('closed');
  }

  private async openDocument(): Promise<void> {
    if (this.busy || this.loaded || !this.mounted) return;
    this.busy = true;
    this.status('正在读取远程文件…');
    try {
      const tab = this.tabs.find((t: EditorTab) => t.path === this.current);
      if (tab) {
        this.doc = tab.doc;
        this.digest = tab.digest;
        await this.putDocument(tab.draft);
        this.changed = tab.draft !== this.doc.text;
        if (this.changed) await this.markOriginal();
        this.loaded = true;
        this.setFormat();
        this.status('已恢复内存标签 · 保存时重新核对远端');
        return;
      }
      const file = await openEditFile(this.context().cacheDir);
      try {
        const reply = await this.request('readEdit', this.current, file.fd);
        if (reply.error) {
          this.status(reply.error, true);
          return;
        }
        const bytes = await readEditBytes(file.fd);
        if (!/^[a-f0-9]{64}$/.test(reply.digest) || await editDigest(bytes) !== reply.digest) {
          this.status('读取校验失败，未打开文件', true);
          return;
        }
        this.digest = reply.digest;
        try { this.doc = parseEdit(bytes); }
        catch (_) {
          this.status('仅支持 UTF-8 文本，超长行（超过 32K）请下载后处理', true);
          return;
        }
      } finally { await fs.close(file); }
      await this.putDocument(this.doc.text);
      this.setFormat();
      this.loaded = true;
      this.savedDraft = await readDraft(this.context().cacheDir, this.draftScope, this.current);
      this.status(this.savedDraft ? '发现本机草稿，可选择恢复或清除' : '');
    } catch (_) {
      this.status('打开失败，请检查连接及文件大小（最多 2 MiB）', true);
    } finally {
      if (this.mounted) this.busy = false;
    }
  }

  private async park(): Promise<void> {
    if (this.draftBusy) return;
    if (this.busy || !this.loaded || !this.connected) return;
    if (this.tabs.length >= 4 && !this.tabs.some((t: EditorTab) => t.path === this.path)) {
      this.status('最多暂存四个标签，请先保存或关闭一个', true);
      return;
    }
    this.busy = true;
    try {
      await this.run('window.setEditing(false);true');
      const draft = await this.snapshot();
      const tab: EditorTab = { path: this.current, doc: this.doc, digest: this.digest, draft: draft };
      if (this.connected && this.mounted) this.onPark(tab);
    } catch (_) { this.status('无法暂存，请先导出草稿', true); }
    finally {
      if (this.mounted) {
        this.busy = false;
        this.run('delete window.__editCache;window.setEditing(true);true').catch(() => {});
      }
    }
  }

  private setFormat(): void {
    const line = this.doc.mixed ? '混合换行' : this.doc.ending === '\r\n' ? 'CRLF' : this.doc.ending === '\r' ? 'CR' : 'LF';
    this.format = (this.doc.bom ? 'UTF-8 BOM' : 'UTF-8') + ' · ' + line;
  }

  private showCopy(): void {
    if (!this.connected || this.busy || !this.loaded) return;
    const start = this.current.lastIndexOf('/') + 1;
    const dot = this.current.lastIndexOf('.');
    const at = dot > start ? dot : this.current.length;
    this.destination = this.current.slice(0, at) + '-副本' + this.current.slice(at);
    this.copying = true;
  }

  private async compare(remote: boolean): Promise<void> {
    if (this.draftBusy) return;
    if (!this.loaded || this.busy || !this.mounted) return;
    this.busy = true;
    try {
      let baseline = this.doc.text;
      if (remote) {
        const f = await openEditFile(this.context().cacheDir);
        try {
          const result = await this.request('readEdit', this.current, f.fd);
          if (result.error) throw new Error(result.error);
          const bytes = await readEditBytes(f.fd);
          if (await editDigest(bytes) !== result.digest) throw new Error('远端校验失败');
          baseline = parseEdit(bytes).text;
        } finally { await fs.close(f); }
      }
      const snapshot = await this.snapshot();
      this.diff = compareText(baseline, snapshot);
      this.againstRemote = remote;
      this.status(this.diff.length ? '仅列出变化行 · 对比不会修改文件' : '文本一致（已忽略换行格式和 BOM）');
    } catch (e) { this.status((e as Error).message || '对比失败', true); }
    finally {
      if (this.mounted) {
        this.busy = false;
        this.run('delete window.__editCache;true').catch(() => {});
      }
    }
  }

  private conflict(): void {
    this.status('远端已变更，未覆盖。请另存为或导出草稿。', true);
    this.getUIContext().showAlertDialog({ title: '远端文件已变化',
      message: '已停止覆盖。可将当前草稿保存为新的远端文件，或返回后导出到本机。',
      primaryButton: { value: '对比远端', action: () => { this.compare(true); } },
      secondaryButton: { value: '另存为', action: () => { if (this.mounted) this.showCopy(); } }
    });
  }

  private async exportLocal(bytes: Uint8Array): Promise<void> {
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [`SSH-草稿-${Date.now()}.txt`];
    const uris = await new picker.DocumentViewPicker(this.context()).save(options);
    if (!this.mounted || !uris || !uris.length) {
      this.status('已取消导出');
      return;
    }
    const f = await fs.open(uris[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try { await writeEditBytes(f.fd, bytes); } finally { await fs.close(f); }
    this.status('草稿已导出，未更改远端');
  }

  private async saveTo(path: string, local: boolean, normalize: boolean = false): Promise<void> {
    if (!this.mounted || !this.loaded || this.busy || this.draftBusy || (!local && !this.connected)) return;
    const copy = !local && path !== this.current;
    if (copy && this.tabs.some((tab: EditorTab) => tab.path === path)) {
      this.status('该路径已有编辑标签，请更换另存位置', true);
      return;
    }
    if (!local && (!validTarget(path) || (this.copying && !copy))) {
      this.status('请填写不同于原文件的有效绝对路径', true);
      return;
    }
    this.busy = true;
    this.status(local ? '正在导出草稿…' : '正在保存…');
    try {
      const text = await this.snapshot();
      let bytes: Uint8Array;
      try {
        bytes = editBytes(this.doc, text, normalize);
      } catch (e) {
        if ((e as Error).message === 'mixed') {
          this.status('混合换行的行数已改变，请另存为或导出为 LF 文本', true);
          if (copy || local) {
            this.getUIContext().showAlertDialog({ title: '将副本换行统一为 LF？',
              message: '原文件使用混合换行，行数变化后无法完整还原。此操作不修改原文件。',
              primaryButton: { value: '取消', action: () => {} },
              secondaryButton: { value: '继续', action: () => { this.saveTo(path, local, true); } }
            });
          }
        } else this.status('内容超过 2 MiB 或含不可保存的字符', true);
        return;
      }
      if (local) {
        await this.exportLocal(bytes);
        return;
      }
      let verified: EditText;
      try { verified = parseEdit(bytes); } catch (_) {
        this.status('存在超长行或不可无损保存的文本，请导出到本机', true);
        return;
      }
      const digest = await editDigest(bytes);
      const file = await openEditFile(this.context().cacheDir);
      let result: EditReply;
      try {
        await writeEditBytes(file.fd, bytes);
        result = await this.request(copy ? 'upload' : 'saveEdit', path, file.fd);
      } finally { await fs.close(file); }
      if (!this.mounted) return;
      if (result.conflict) {
        this.conflict();
        return;
      }
      if (result.error || (!copy && result.digest !== digest)) {
        this.status(result.error || '写入校验不一致，请核查远端文件', true);
        return;
      }
      if (this.autoDraft) this.forget(this.current);
      this.lastText = null;
      this.current = path;
      this.copying = false;
      this.digest = digest;
      this.doc = verified;
      this.setFormat();
      const clean = await this.run(`window.markClean(window.__editCache);Number(window.getDoc()===window.__editCache)`);
      this.changed = Number(clean) !== 1;

      this.status(this.changed ? '已保存，仍有新修改' : copy ? '已切换到远端副本' : '已保存');
    } catch (e) {
      if ((e as Error).message === 'size') this.status('编辑内容超过 2 MiB', true);
      else this.status(local ? '未完成导出，已保留草稿' : '保存未确认，请检查远端。草稿仍保留。', true);
    } finally {
      if (this.mounted) {
        this.busy = false;
        this.run('delete window.__editCache;true').catch(() => {});
      }
    }
  }

  @Builder
  private fileToolbar() {
    Row({ space: 6 }) {
      Button('返回').height(34).fontSize(14).padding({ left: 10, right: 10 }).backgroundColor('#23354A')
        .enabled(!this.busy).onClick(() => this.back())
      Text((this.changed ? '● ' : '') + this.current.slice(this.current.lastIndexOf('/') + 1))
        .layoutWeight(1).fontColor(this.changed ? '#FCD68A' : '#E5EEF8').fontSize(15).fontWeight(FontWeight.Medium)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Button('导出').height(34).fontSize(13).padding({ left: 8, right: 8 }).backgroundColor('#23354A')
        .enabled(this.loaded && !this.busy).onClick(() => { this.saveTo('', true); })
      Button('另存为').height(34).fontSize(13).padding({ left: 8, right: 8 }).backgroundColor('#23354A')
        .enabled(this.loaded && this.connected && !this.busy).onClick(() => this.showCopy())
      Button('保存').height(34).fontSize(14).padding({ left: 10, right: 10 }).backgroundColor('#246ACB')
        .enabled(this.loaded && this.connected && !this.busy && this.changed && !this.copying)
        .onClick(() => { this.saveTo(this.current, false); })
    }.width('100%').padding({ left: 8, right: 8, top: 8, bottom: 6 })
  }

  build() {
    Column() {
      Column() { this.fileToolbar() }.enabled(!this.diff.length)
      Scroll() {
        Row({ space: 8 }) {
        if (this.draftScope && !this.diff.length) {
          if (this.autoDraft && this.changed) {
            Button('留稿退出').height(28).fontSize(12).backgroundColor('#246ACB')
              .enabled(!this.busy).onClick(() => { this.persistDraft(true); })
          }
          if (this.savedDraft) {
            Button('恢复草稿').height(28).fontSize(12).backgroundColor('#246ACB')
              .enabled(this.loaded && !this.changed && !this.busy).onClick(() => { this.restoreDraft(); })
          }
          Button(this.savedDraft || this.autoDraft ? '清除草稿' : '本机草稿').height(28).fontSize(12).backgroundColor('#23354A')
            .enabled(this.loaded && !this.busy).onClick(() => this.toggleDraft())
        }
        Button('暂存标签').height(28).fontSize(12).backgroundColor('#23354A')
          .enabled(this.loaded && this.connected && !this.busy).onClick(() => { this.park(); })
        Button(this.diff.length ? '返回编辑' : '查看修改').height(28).fontSize(12).backgroundColor('#23354A')
          .enabled(this.loaded && !this.busy).onClick(() => {
            if (this.diff.length) this.diff = [];
            else this.compare(false);
          })
        Button('对比远端').height(28).fontSize(12).backgroundColor('#23354A')
          .enabled(this.loaded && !this.busy && this.connected).onClick(() => this.compare(true))
        if (this.diff.length) {
          Text(this.againstRemote ? '远端 → 草稿' : '原文 → 草稿').fontColor('#AABBD0').fontSize(12)
        }
        }.padding({ left: 8, bottom: 4 })
      }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      if (this.copying && this.connected) {
        Row({ space: 6 }) {
          TextInput({ text: this.destination, placeholder: '新文件绝对路径，不覆盖已有文件' })
            .layoutWeight(1).height(40).backgroundColor('#1B2B3F').fontColor('#F1F5F9').fontSize(14)
            .onChange((value: string) => { this.destination = value; })
          Button('取消').height(34).fontSize(13).backgroundColor('#23354A').onClick(() => { this.copying = false; })
          Button('创建副本').height(34).fontSize(13).backgroundColor('#246ACB')
            .onClick(() => { this.saveTo(this.destination, false); })
        }.padding(8).width('100%').enabled(!this.busy)
      }
      if (!this.connected) {
        Text(this.loaded ? '连接已断开 · 草稿仍可编辑，请导出到本机' : '连接已断开')
          .width('100%').fontColor('#FCD68A').fontSize(13).padding({ left: 10, bottom: 4 })
      }
      Row({ space: 6 }) {
        if (this.busy) { LoadingProgress().width(16).height(16).color('#7AB8FF') }
        Text(this.note || this.current).fontColor(this.failed ? '#FDA4AF' : '#AABBD0').fontSize(12)
          .layoutWeight(1).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.format).fontColor('#94A7C0').fontSize(11)
      }.width('100%').padding({ left: 10, right: 10, bottom: 6 })
      if (this.diff.length) {
        List() {
          ForEach(this.diff, (row: DiffLine) => {
            ListItem() {
              Text(`${row.sign} ${row.line}  ${row.text}`).width('100%').fontFamily('monospace').fontSize(13)
                .fontColor(row.sign === '+' ? '#A6F3C7' : '#FFB2AD').padding(5).copyOption(CopyOptions.LocalDevice)
                .backgroundColor(row.sign === '+' ? '#10352D' : '#401D25')
            }
          }, (row: DiffLine) => `${row.sign}${row.line}:${row.text}`)
        }.width('100%').layoutWeight(1)
      }
      Web({ src: PAGE, controller: this.controller })
        .width('100%').layoutWeight(1).backgroundColor('#0C121B')
        .visibility(this.diff.length ? Visibility.None : Visibility.Visible)
        .blockNetwork(true).fileAccess(false).domStorageAccess(false).javaScriptAccess(true)
        .multiWindowAccess(false).zoomAccess(false).enabled(this.loaded)
        .onLoadIntercept((event) => {
          const url = event.data.getRequestUrl();
          if (event.data.isMainFrame()) return this.pageReady || url !== PAGE;
          return !/^resource:\/\/rawfile\/ssh\/editor\/editor\.(js|css)$/.test(url);
        })
        .onControllerAttached(() => {
          try {
            this.controller.registerJavaScriptProxy(this.bridge, 'editBridge', ['dirty', 'save']);
          } catch (_) { this.status('编辑器桥接失败，请重新打开', true); }
        })
        .onPageEnd(() => {
          if (!this.mounted || this.pageReady || this.failed) return;
          this.pageReady = true;
          this.openDocument();
        })
        .onErrorReceive((event: OnErrorReceiveEvent) => {
          if (event.request.isMainFrame()) this.status('编辑器加载失败，请重新打开', true);
        })
    }.width('100%').height('100%').backgroundColor('#0D1522')
  }
}
