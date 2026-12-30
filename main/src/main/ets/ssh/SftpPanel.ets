import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import ssh from 'libsshterm.so';

interface RemoteEntry {
  name: string;
  dir: boolean;
  size: number;
}

interface SftpResult {
  error: string;
  path: string;
  entries: RemoteEntry[];
}

function unsafeText(value: string): boolean {
  return /[\\\x00-\x1f\x7f-\x9f\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff\ufffd]/.test(value);
}

function safeName(name: string): boolean {
  return typeof name === 'string' && name.length > 0 && name.length <= 255 && name.trim() === name &&
    name !== '.' && name !== '..' && !name.includes('/') && !unsafeText(name);
}

function fileSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1048576) return `${(bytes / 1024).toFixed(1)} KB`;
  if (bytes < 1073741824) return `${(bytes / 1048576).toFixed(1)} MB`;
  return `${(bytes / 1073741824).toFixed(2)} GB`;
}

@ComponentV2
export struct SftpPanel {
  @Param sessionId: number = 0;
  @Event onExit: () => void = () => {};
  @Event onBusy: (busy: boolean) => void = () => {};
  @Local private folder: string = '';
  @Local private inputPath: string = '';
  @Local private items: RemoteEntry[] = [];
  @Local private creating: boolean = false;
  @Local private newName: string = '';
  @Local private busy: boolean = false;
  @Local private message: string = '';
  @Local private failed: boolean = false;
  private timer: number = -1;
  private generation: number = 0;
  private active: boolean = false;
  private scroll: Scroller = new Scroller();

  aboutToAppear(): void {
    this.active = true;
    this.list('.');
  }

  aboutToDisappear(): void {
    this.stop();
  }

  private stop(): void {
    this.active = false;
    this.generation++;
    this.clearPoll();
    this.setBusy(false);
  }

  private setBusy(value: boolean): void {
    if (this.busy === value) return;
    this.busy = value;
    this.onBusy(value);
  }

  private clearPoll(): void {
    if (this.timer !== -1) clearInterval(this.timer);
    this.timer = -1;
  }

  private finish(message: string, failed: boolean = false): void {
    this.clearPoll();
    this.setBusy(false);
    this.failed = failed;
    this.message = message;
    this.inputPath = this.folder;
  }

  private child(name: string): string {
    return (this.folder === '/' ? '/' : this.folder + '/') + name;
  }

  private list(path: string, note: string = ''): void {
    if (this.busy || !this.active) return;
    if (path !== '.' && (!path.startsWith('/') || unsafeText(path))) {
      this.finish('请输入以 / 开头的有效绝对路径', true);
      return;
    }
    this.creating = false;
    this.newName = '';
    const normalized = path.replace(/\/{2,}/g, '/').replace(/\/$/, '') || '/';
    if (normalized !== '.' && normalized.split('/').some((part: string) => part === '.' || part === '..')) {
      this.finish('请输入不含 . 或 .. 路径段的绝对路径', true);
      return;
    }
    this.start('list', normalized, -1, note);
  }

  private mkdir(): void {
    if (this.busy || !this.folder) return;
    if (!safeName(this.newName)) {
      this.finish('目录名无效，请检查首尾空格、斜杠或特殊字符', true);
      return;
    }
    this.start('mkdir', this.child(this.newName), -1);
  }

  private start(op: string, path: string, fd: number, note: string = ''): void {
    if (!this.active) return;
    const id = this.sessionId;
    const token = ++this.generation;
    this.failed = false;
    this.setBusy(true);
    this.message = op === 'list' ? note + '正在读取目录…' : op === 'mkdir' ? '正在创建目录…' :
      op === 'upload' ? '正在上传，请勿断开连接…' : '正在下载，请勿断开连接…';
    try {
      // A previous panel may have closed before collecting its final reply.
      ssh.sftpPoll(id);
      if (!ssh.sftp(id, op, path, fd)) {
        this.finish(note + '会话忙或已断开，请稍后刷新', true);
        return;
      }
      this.timer = setInterval(() => {
        if (!this.active || token !== this.generation) return;
        if (id !== this.sessionId) {
          this.finish('连接已变更，请重新打开文件面板', true);
          return;
        }
        try {
          const raw: string = ssh.sftpPoll(id);
          if (!raw) return;
          const result = JSON.parse(raw) as SftpResult;
          if (result.error) {
            this.finish(note + result.error, true);
          } else if (op === 'list') {
            this.showDirectory(result, note);
          } else if (op === 'download') {
            this.finish('下载完成');
          } else {
            this.finish('');
            this.list(this.folder, op === 'upload' ? '上传完成。' : '目录已创建。');
          }
        } catch (_) {
          this.finish(note + '无法读取 SFTP 响应，请检查连接', true);
        }
      }, 150);
    } catch (_) {
      this.finish(note + '无法启动 SFTP 操作，请检查连接', true);
    }
  }

  private showDirectory(result: SftpResult, note: string): void {
    if (!result.path.startsWith('/') || unsafeText(result.path) || !Array.isArray(result.entries)) {
      this.finish(note + '服务器返回的目录无效', true);
      return;
    }
    const seen = new Set<string>();
    const entries: RemoteEntry[] = [];
    let skipped = 0;
    for (const item of result.entries) {
      if (item.name === '.' || item.name === '..') continue;
      if (!safeName(item.name) || seen.has(item.name)) {
        skipped++;
        continue;
      }
      seen.add(item.name);
      entries.push(item);
    }
    entries.sort((a: RemoteEntry, b: RemoteEntry) => {
      if (a.dir !== b.dir) return a.dir ? -1 : 1;
      return a.name.localeCompare(b.name);
    });
    this.folder = result.path.replace(/\/+$/, '') || '/';
    this.items = entries;
    this.finish(note + `${entries.length} 项` + (skipped ? `，已跳过 ${skipped} 个异常名称` : ''));
    this.scroll.scrollEdge(Edge.Top);
  }

  private async transfer(downloadName: string = ''): Promise<void> {
    if (this.busy || !this.active || !this.folder) return;
    const id = this.sessionId;
    const token = ++this.generation;
    const downloading = downloadName !== '';
    this.setBusy(true);
    this.failed = false;
    this.message = downloading ? '请选择保存位置…' : '请选择上传文件…';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const document = new picker.DocumentViewPicker(context);
      let uris: string[] = [];
      if (downloading) {
        if (!safeName(downloadName) || /[:*?"<>|]/.test(downloadName) || downloadName.endsWith('.')) {
          this.finish('该文件名无法安全保存到本机', true);
          return;
        }
        const save = new picker.DocumentSaveOptions();
        save.newFileNames = [downloadName];
        uris = await document.save(save);
      } else {
        const select = new picker.DocumentSelectOptions();
        select.maxSelectNumber = 1;
        uris = await document.select(select);
      }
      if (token !== this.generation || id !== this.sessionId) return;
      if (!uris || !uris.length) {
        this.finish('已取消');
        return;
      }
      const uri = uris[0];
      const name = downloading ? downloadName : decodeURIComponent(uri.substring(uri.lastIndexOf('/') + 1));
      if (!safeName(name)) {
        this.finish('文件名无效，请重命名后重试', true);
        return;
      }
      const file = await fs.open(uri, downloading ? fs.OpenMode.WRITE_ONLY : fs.OpenMode.READ_ONLY);
      try {
        if (token === this.generation && id === this.sessionId) {
          this.start(downloading ? 'download' : 'upload', this.child(name), file.fd);
        }
      } finally {
        // Native duplicates accepted descriptors synchronously, including on long transfers.
        fs.closeSync(file);
      }
    } catch (_) {
      if (token === this.generation && id === this.sessionId) this.finish('未能选择或打开本地文件', true);
    }
  }

  build() {
    Column({ space: 10 }) {
      Row() {
        Text('SFTP 文件').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#F1F5F9').layoutWeight(1)
        Button('返回终端').height(36).fontSize(14).backgroundColor('#26364E').enabled(!this.busy).onClick(() => {
          if (this.busy) return;
          this.stop();
          this.onExit();
        })
      }.width('100%')
      Row({ space: 8 }) {
        TextInput({ text: this.inputPath, placeholder: '远端绝对路径，如 /home' })
          .layoutWeight(1).height(42).fontColor('#F1F5F9').backgroundColor('#192537').borderRadius(10)
          .onChange((value: string) => { this.inputPath = value; })
          .onSubmit(() => this.list(this.inputPath))
        Button('前往').height(38).fontSize(14).backgroundColor('#246ACB').onClick(() => this.list(this.inputPath))
      }.width('100%').enabled(!this.busy)
      Row({ space: 6 }) {
        Button('上级').layoutWeight(1).height(36).fontSize(14).backgroundColor('#26364E')
          .enabled(!!this.folder && this.folder !== '/')
          .onClick(() => this.list(this.folder.substring(0, this.folder.lastIndexOf('/')) || '/'))
        Button('刷新').layoutWeight(1).height(36).fontSize(14).backgroundColor('#26364E')
          .onClick(() => this.list(this.folder || '.'))
        Button(this.creating ? '取消' : '新建目录').layoutWeight(1.5).height(36).fontSize(14).backgroundColor('#26364E')
          .enabled(!!this.folder).onClick(() => { this.creating = !this.creating; this.newName = ''; })
        Button('上传').layoutWeight(1).height(36).fontSize(14).backgroundColor('#246ACB')
          .enabled(!!this.folder).onClick(() => { this.transfer(); })
      }.width('100%').enabled(!this.busy)
      if (this.creating) {
        Row({ space: 8 }) {
          TextInput({ text: this.newName, placeholder: '新目录名称' }).layoutWeight(1).height(42)
            .fontColor('#F1F5F9').backgroundColor('#192537').borderRadius(10)
            .onChange((value: string) => { this.newName = value; }).onSubmit(() => this.mkdir())
          Button('创建').height(38).fontSize(14).backgroundColor('#246ACB').onClick(() => this.mkdir())
        }.width('100%').enabled(!this.busy)
      }
      if (this.inputPath !== this.folder && this.folder) {
        Text(`当前目录：${this.folder}`).width('100%').fontColor('#FBBF24').fontSize(13).maxLines(2)
      }
      Row({ space: 8 }) {
        if (this.busy) {
          LoadingProgress().width(18).height(18).color('#7AB8FF')
        }
        Text(this.message).layoutWeight(1).fontSize(13).fontColor(this.failed ? '#FDA4AF' : '#AABBD0').maxLines(3)
      }.width('100%')
      List({ scroller: this.scroll }) {
        ForEach(this.items, (item: RemoteEntry) => {
          ListItem() {
            Row({ space: 10 }) {
              Text(item.dir ? '目录' : '文件').fontSize(12).fontColor(item.dir ? '#FAD381' : '#9BC8FF')
              Text(item.name).layoutWeight(1).fontSize(15).fontColor('#F1F5F9').maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (!item.dir) {
                Text(fileSize(item.size)).fontSize(12).fontColor('#AABBD0')
              }
              Text(item.dir ? '进入 ›' : '下载').fontSize(14).fontColor('#7AB8FF')
            }.width('100%').padding({ top: 16, bottom: 16 }).onClick(() => {
              if (item.dir) this.list(this.child(item.name));
              else if (item.size > 128 * 1024 * 1024) this.finish('单文件不能超过 128 MiB', true);
              else this.transfer(item.name);
            })
          }
        }, (item: RemoteEntry) => JSON.stringify(item))
      }.width('100%').layoutWeight(1).enabled(!this.busy).divider({ strokeWidth: 1, color: '#223149' })
      Text('单文件 ≤ 128 MiB · 上传不覆盖 · 传输时请保持连接').fontSize(12).fontColor('#91A4BD')
    }.width('100%').height('100%').padding(12).backgroundColor('#0D1522')
  }
}
