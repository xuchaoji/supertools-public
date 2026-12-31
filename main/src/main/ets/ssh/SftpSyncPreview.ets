import { common } from '@kit.AbilityKit';
import { fileUri, picker } from '@kit.CoreFileKit';
import { absolute, BrowserChannel, unitSize } from './SftpBrowser';
import { difference, LocalTreeSource, RemoteTreeSource, SyncOp, tree } from './SftpSync';

@ComponentV2
export struct SftpSyncPreview {
  @Require @Param channel: BrowserChannel;
  @Param folder: string = '';
  @Param server: string = '';
  @Event onReading: (busy: boolean) => void = () => {};
  @Event onExit: () => void = () => {};
  @Local private localRoot: string = '';
  @Local private state: string = '授权一个本机目录，只比较，不写入。';
  @Local private ops: SyncOp[] = [];
  @Local private counts: string = '';
  @Local private busy: boolean = false;
  private mounted: boolean = true;
  private runId: number = 0;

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
      Text('此版仅比较目录、文件名、大小、修改时间；固定目录对比，未实现同步写入、删除、基线或单向/双向同步。').fontSize(12).fontColor('#95AECA')
    }.width('100%').height('100%').padding(12).backgroundColor('#0C121B')
  }
}
