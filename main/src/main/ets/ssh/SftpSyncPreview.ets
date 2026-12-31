import { common } from '@kit.AbilityKit';
import { fileUri, picker } from '@kit.CoreFileKit';
import { absolute, BrowserChannel, unitSize } from './SftpBrowser';
import { additions, difference, LocalTreeSource, RemoteTreeSource, SyncNode, SyncOp, tree } from './SftpSync';
import { TransferItem, SftpQueue } from './SftpQueue';

@ComponentV2
export struct SftpSyncPreview {
  @Require @Param channel: BrowserChannel;
  @Param folder: string = '';
  @Param server: string = '';
  @Require @Param queue: SftpQueue;
  @Event onReading: (busy: boolean) => void = () => {};
  @Event onExit: () => void = () => {};
  @Event onStarted: () => void = () => {};
  @Local private localRoot: string = '';
  @Local private state: string = '授权一个本机目录，只比较，不写入。';
  @Local private ops: SyncOp[] = [];
  @Local private counts: string = '';
  @Local private uploads: number = 0;
  @Local private busy: boolean = false;
  private mounted: boolean = true;
  private runId: number = 0;
  private localNodes: SyncNode[] = [];
  private uploadOps: SyncOp[] = [];

  aboutToDisappear(): void { this.mounted = false; this.runId++; }

  private async compare(root: string): Promise<void> {
    const id = ++this.runId;
    this.busy = true;
    this.onReading(true);
    this.ops = [];
    this.counts = '';
    this.state = '只读扫描两侧目录，包含隐藏项…';
    try {
      const local = await tree(new LocalTreeSource(), root);
      if (!this.mounted || id !== this.runId) return;
      const remote = await tree(new RemoteTreeSource(this.channel), this.folder);
      if (!this.mounted || id !== this.runId) return;
      const ops = difference(local, remote);
      this.localNodes = local;
      // Only additions. Modifications, missing directories and deletions stay preview-only.
      this.uploadOps = additions(local, remote, ops);
      this.uploads = this.uploadOps.length;
      let changed = 0;
      let missing = 0;
      let bytes = 0;
      for (const op of ops) {
        if (op.kind === 'rightMissing' || op.kind === 'leftMissing') missing++;
        else { changed++; bytes += op.size; }
      }
      this.ops = ops.slice(0, 200);
      this.counts = `本机 ${local.length} 项 · 远端 ${remote.length} 项；差异 ${ops.length} 项（修改 ${changed}，单侧缺少 ${missing}），待更新 ${unitSize(bytes)}`;
      this.state = ops.length ? '仅预览差异，尚未写入或删除任何文件' : '目录结构和文件元数据一致（未比较内容摘要）';
    } catch (e) {
      if (this.mounted && id === this.runId) this.state = (e as Error).message || '对比失败';
    } finally {
      if (this.mounted) { this.busy = false; this.onReading(false); }
    }
  }

  private async pick(): Promise<void> {
    if (this.busy || !this.mounted) return;
    if (!canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection')) {
      this.state = '本机不支持目录授权'; return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options = new picker.DocumentSelectOptions();
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      options.maxSelectNumber = 1;
      const uris = await new picker.DocumentViewPicker(ctx).select(options);
      if (!this.mounted || !uris || uris.length !== 1) return;
      const root = new fileUri.FileUri(uris[0]).path.replace(/\/+$/, '');
      if (!root || absolute(root) !== root || root === '/') { this.state = '无法授权该目录，请选择其他目录'; return; }
      this.localRoot = root;
      await this.compare(root);
    } catch (_) { if (this.mounted) this.state = '未获得目录授权'; }
  }

  private label(op: SyncOp): string {
    return op.kind === 'upload' ? '本机较新 →' : op.kind === 'download' ? '← 远端较新' :
      op.kind === 'rightMissing' ? '仅本机有' : '仅远端有';
  }

  private async uploadNew(): Promise<void> {
    if (this.busy || this.queue.running || !this.uploadOps.length || !this.localRoot) return;
    const local = new Map<string, SyncNode>();
    for (const node of this.localNodes) local.set(node.path, node);
    const ops = this.uploadOps.slice().sort((a: SyncOp, b: SyncOp): number => {
      const da = a.path.split('/').length, db = b.path.split('/').length;
      const dirA = local.get(a.path)!.dir, dirB = local.get(b.path)!.dir;
      if (dirA !== dirB) return dirA ? -1 : 1;
      return da - db || (a.path < b.path ? -1 : 1);
    });
    const folder = this.folder;
    const list = ops.slice(0, 5).map((op: SyncOp) => op.path).join('\n') + (ops.length > 5 ? '\n…' : '');
    this.getUIContext().showAlertDialog({ title: `仅上传 ${ops.length} 个远端缺少项？`,
      message: `目标 ${this.server}:${folder}\n只新建，不覆盖、不处理更新项且不删除。遇错停止。\n${list}`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '确认上传', action: () => {
        if (!this.mounted || this.busy || this.queue.running || this.folder !== folder) return;
        const batch: TransferItem[] = [];
        for (const op of ops) {
          const node = local.get(op.path)!;
          const item = new TransferItem(op.path, node.path, false);
          item.directory = node.dir;
          item.tree = true;
          item.total = node.size;
          batch.push(item);
        }
        this.onStarted();
        this.queue.run(batch);
      } }
    });
  }

  private async downloadNew(): Promise<void> {
    if (this.busy || this.queue.running || !this.localRoot) return;
    this.state = '缺失项下载涉及本机新建，当前版本尚未启用。';
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Button('返回').height(34).fontSize(14).backgroundColor('#23354A').enabled(!this.busy)
          .onClick(() => { if (!this.busy) this.onExit(); })
        Text('目录对比预览').layoutWeight(1).fontSize(18).fontWeight(FontWeight.Bold).fontColor('#EAF3FF')
        Button('重选目录').height(34).fontSize(13).backgroundColor('#23577A').enabled(!this.busy).onClick(() => this.pick())
      }.width('100%')
      Text(`远端 ${this.server} · ${this.folder}`).width('100%').fontSize(12).fontColor('#79D5FF').maxLines(2)
      Text(`本机 ${this.localRoot || '未选择'}`).width('100%').fontSize(12).fontColor('#9EB3CA').maxLines(2)
      Text(this.state).width('100%').fontSize(13).fontColor('#E0C48A')
      Text(this.counts).width('100%').fontSize(13).fontColor('#D5E5F5')
      Row({ space: 8 }) {
        Button(`上传远端缺少的 ${this.uploads} 项`).height(36).fontSize(13).backgroundColor('#246ACB')
          .enabled(!this.busy && !this.queue.running && this.uploads > 0).onClick(() => this.uploadNew())
        Button('下载本机缺失项').height(36).fontSize(13).backgroundColor('#23354A')
          .enabled(!this.busy && !this.queue.running).onClick(() => this.downloadNew())
      }.width('100%')
      List() {
        ForEach(this.ops, (op: SyncOp) => {
          ListItem() {
            Column({ space: 4 }) {
              Row({ space: 8 }) {
                Text(this.label(op)).fontSize(12).fontColor(op.kind === 'upload' ? '#9BE8C7' :
                  op.kind === 'download' ? '#79D5FF' : '#EAC88E')
                Text(unitSize(op.size)).fontSize(12).fontColor('#A2B6CD')
              }.width('100%')
              Text(op.path).width('100%').fontSize(12).fontColor('#DCEAF7').copyOption(CopyOptions.LocalDevice)
            }.width('100%').padding({ top: 8, bottom: 8 })
          }
        }, (op: SyncOp) => `${op.kind}:${op.path}`)
      }.width('100%').layoutWeight(1)
      Text('只比较目录、文件名、大小、修改时间。可确认上传远端缺少项；覆盖、删除、下载缺失项与双向基线尚未实现。').fontSize(12).fontColor('#95AECA')
    }.width('100%').height('100%').padding(12).backgroundColor('#0C121B')
  }
}
