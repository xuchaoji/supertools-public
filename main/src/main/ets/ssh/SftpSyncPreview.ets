import { common } from '@kit.AbilityKit';
import { fileUri, picker } from '@kit.CoreFileKit';
import { absolute, BrowserChannel, unitSize } from './SftpBrowser';
import { additions, difference, downloads, LocalTreeSource, pullUpdates, RemoteTreeSource, SyncNode, SyncOp, tree, updates } from './SftpSync';
import { TransferItem, SftpQueue } from './SftpQueue';
import { verifyContents } from './SftpVerify';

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
  @Local private fetched: number = 0;
  @Local private changes: number = 0;
  @Local private pulls: number = 0;
  @Local private busy: boolean = false;
  private mounted: boolean = true;
  private runId: number = 0;
  private localNodes: SyncNode[] = [];
  private uploadOps: SyncOp[] = [];
  private downloadOps: SyncOp[] = [];
  private updateOps: SyncOp[] = [];
  private pullOps: SyncOp[] = [];
  private remoteNodes: SyncNode[] = [];
  @Local private hashState: string = '';
  @Local private deep: boolean = false;
  private stopHash: boolean = false;

  aboutToDisappear(): void { this.mounted = false; this.runId++; }

  private async compare(root: string): Promise<void> {
    const id = ++this.runId;
    this.busy = true;
    this.onReading(true);
    this.stopHash = false;
    this.hashState = '';
    this.ops = [];
    this.uploadOps = [];
    this.downloadOps = [];
    this.updateOps = [];
    this.pullOps = [];
    this.uploads = 0;
    this.fetched = 0;
    this.changes = 0;
    this.pulls = 0;
    this.counts = '';
    this.state = '只读扫描两侧目录，包含隐藏项…';
    try {
      const local = await tree(new LocalTreeSource(), root);
      if (!this.mounted || id !== this.runId) return;
      const remote = await tree(new RemoteTreeSource(this.channel), this.folder);
      if (!this.mounted || id !== this.runId) return;
      const key = JSON.stringify([root, this.folder]);
      const previous = this.queue.previous(key);
      const ops = difference(local, root, remote, this.folder, previous);
      if (this.deep) {
        const report = await verifyContents(this.channel, local, root, remote, this.folder, ops,
          (n: number) => { this.hashState = `正在读取并核对第 ${n} 个文件…`; },
          () => !this.mounted || id !== this.runId || this.stopHash);
        this.hashState = `SHA-256 已核对 ${report.checked} 个 · 失败 ${report.failed} 个`;
      }
      if (!ops.length) this.queue.remember(key, local, remote);
      this.localNodes = local;
      this.remoteNodes = remote;
      if (ops.length > 200) throw new Error('差异超过 200 项，请缩小范围，避免未经预览的变更');
      this.uploadOps = additions(local, remote, ops);
      this.uploads = this.uploadOps.length;
      this.downloadOps = downloads(remote, local, ops);
      this.fetched = this.downloadOps.length;
      this.updateOps = updates(local, remote, ops);
      this.changes = this.updateOps.length;
      this.pullOps = pullUpdates(remote, local, ops);
      this.pulls = this.pullOps.length;
      let changed = 0;
      let missing = 0;
      let bytes = 0;
      for (const op of ops) {
        if (op.kind === 'rightMissing' || op.kind === 'leftMissing') missing++;
        else { changed++; bytes += op.size; }
      }
      this.ops = ops.slice(0, 200);
      this.counts = `本机 ${local.length} 项 · 远端 ${remote.length} 项；差异 ${ops.length} 项（修改 ${changed}，单侧缺少 ${missing}），待更新 ${unitSize(bytes)}`;
      this.state = ops.length ? '仅预览差异，尚未写入或删除任何文件' : this.deep ? '目录一致，已核验同大小文件' : '目录结构和文件元数据一致（未比较内容摘要）';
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
    if (op.kind === 'deleted') return '单侧删除 · 已保护';
    if (op.kind === 'conflict') return '冲突 · 请手动核对';
    return op.kind === 'upload' ? '本机更新 →' : op.kind === 'download' ? '← 远端更新' :
      op.kind === 'rightMissing' ? '仅本机有' : '仅远端有';
  }

  private async uploadNew(): Promise<void> {
    if (this.busy || this.queue.running || !this.uploadOps.length || !this.localRoot) return;
    const local = new Map<string, SyncNode>();
    for (const node of this.localNodes) local.set(node.path, node);
    const ops = this.uploadOps.slice().sort((a: SyncOp, b: SyncOp): number => {
      const da = a.key.split('/').length, db = b.key.split('/').length;
      const dirA = local.get(a.left)!.dir, dirB = local.get(b.left)!.dir;
      if (dirA !== dirB) return dirA ? -1 : 1;
      return da - db || (a.left < b.left ? -1 : 1);
    });
    const folder = this.folder;
    const list = ops.slice(0, 5).map((op: SyncOp) => op.key).join('\n') + (ops.length > 5 ? '\n…' : '');
    this.getUIContext().showAlertDialog({ title: `仅上传 ${ops.length} 个远端缺少项？`,
      message: `目标 ${this.server}:${folder}\n只新建，不覆盖、不处理更新项且不删除。遇错停止。\n${list}`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '确认上传', action: () => {
        if (!this.mounted || this.busy || this.queue.running || this.folder !== folder) return;
        const batch: TransferItem[] = [];
        for (const op of ops) {
          const node = local.get(op.left)!;
          const item = new TransferItem(folder + '/' + op.key, node.path, false);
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
    if (this.busy || this.queue.running || !this.downloadOps.length || !this.localRoot) return;
    const remote = new Map<string, SyncNode>();
    for (const node of this.remoteNodes) remote.set(node.path, node);
    const localMap = new Map<string, SyncNode>();
    for (const node of this.localNodes) localMap.set(node.path, node);
    const ops = this.downloadOps.slice().sort((a: SyncOp, b: SyncOp): number => {
      const da = a.key.split('/').length, db = b.key.split('/').length;
      const dirA = remote.get(a.right)!.dir, dirB = remote.get(b.right)!.dir;
      if (dirA !== dirB) return dirA ? -1 : 1;
      return da - db || (a.right < b.right ? -1 : 1);
    });
    const root = this.localRoot;
    const list = ops.slice(0, 5).map((op: SyncOp) => op.key).join('\n') + (ops.length > 5 ? '\n…' : '');
    this.getUIContext().showAlertDialog({ title: `仅下载本机缺少的 ${ops.length} 项？`,
      message: `目标本机目录：${root}\n服务器：${this.server}\n只新建，不覆盖已有本机文件、不处理更新项且不删除。遇错停止。\n${list}`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '确认下载', action: () => {
        if (!this.mounted || this.busy || this.queue.running || this.localRoot !== root) return;
        const batch: TransferItem[] = [];
        for (const op of ops) {
          const node = remote.get(op.right)!;
          const local = root + '/' + op.key;
          if (localMap.has(local) || local.length > 4096) { this.state = '本机目标已存在或路径过长，未下载'; return; }
          const item = new TransferItem(op.right, local, true);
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

  private async uploadUpdates(): Promise<void> {
    if (this.busy || this.queue.running || !this.updateOps.length) return;
    const folder = this.folder;
    const list = this.updateOps.slice(0, 5).map((op: SyncOp) => op.key).join('\n') +
      (this.updateOps.length > 5 ? '\n…' : '');
    this.getUIContext().showAlertDialog({ title: `覆盖更新远端 ${this.updateOps.length} 个文件？`,
      message: `目标 ${this.server}:${folder}\n本机修改时间较新的普通文件将上传并原子替换远端同名文件。远端在预览后被修改的内容可能被覆盖；不删除其他文件。遇错停止。\n${list}`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '确认覆盖', action: () => {
        if (!this.mounted || this.busy || this.queue.running || this.folder !== folder) return;
        const batch: TransferItem[] = [];
        for (const op of this.updateOps) {
          const item = new TransferItem(op.right, op.left, false);
          item.expectedLocal = this.localNodes.find((node: SyncNode) => node.path === op.left);
          item.expectedRemote = this.remoteNodes.find((node: SyncNode) => node.path === op.right);
          item.overwrite = true;
          item.tree = true;
          item.total = op.size;
          batch.push(item);
        }
        this.onStarted();
        this.queue.run(batch);
      } }
    });
  }

  private async downloadUpdates(): Promise<void> {
    if (this.busy || this.queue.running || !this.pullOps.length || !this.localRoot) return;
    const root = this.localRoot;
    const list = this.pullOps.slice(0, 5).map((op: SyncOp) => op.key).join('\n') +
      (this.pullOps.length > 5 ? '\n…' : '');
    this.getUIContext().showAlertDialog({ title: `覆盖更新本机 ${this.pullOps.length} 个文件？`,
      message: `目标本机目录：${root}\n远端修改时间较新的普通文件将先下载到同目录临时文件，成功后再替换本机同名文件。本机在预览后被修改的内容可能被覆盖；不删除其他文件。遇错停止。\n${list}`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '确认覆盖', action: () => {
        if (!this.mounted || this.busy || this.queue.running || this.localRoot !== root) return;
        const batch: TransferItem[] = [];
        for (const op of this.pullOps) {
          const item = new TransferItem(op.right, root + '/' + op.key, true);
          item.expectedLocal = this.localNodes.find((node: SyncNode) => node.path === op.left);
          item.expectedRemote = this.remoteNodes.find((node: SyncNode) => node.path === op.right);
          item.overwrite = true;
          item.tree = true;
          item.total = op.size;
          batch.push(item);
        }
        this.onStarted();
        this.queue.run(batch);
      } }
    });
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
      Row({ space: 6 }) {
        Text('SHA-256 深度对比 · 最多 40 个同大小文件，合计 256 MiB').layoutWeight(1).fontSize(12).fontColor('#AABBD0')
        if (this.busy && this.deep) {
          Button('停止').height(30).fontSize(12).onClick(() => { this.stopHash = true; })
        } else {
          Toggle({ type: ToggleType.Switch, isOn: this.deep }).enabled(!this.busy)
            .onChange((enabled: boolean) => {
              this.deep = enabled;
              if (this.localRoot) this.compare(this.localRoot);
            })
        }
      }.width('100%')
      Text(this.state).width('100%').fontSize(13).fontColor('#E0C48A')
      Text(this.counts).width('100%').fontSize(13).fontColor('#D5E5F5')
      if (this.hashState) { Text(this.hashState).width('100%').fontSize(12).fontColor('#9AD6F5') }
      Row({ space: 8 }) {
        Button(`补传 ${this.uploads}`).layoutWeight(1).height(36).fontSize(13).backgroundColor('#246ACB')
          .enabled(!this.busy && !this.queue.running && this.uploads > 0).onClick(() => this.uploadNew())
        Button(`补下载 ${this.fetched}`).layoutWeight(1).height(36).fontSize(13).backgroundColor('#246ACB')
          .enabled(!this.busy && !this.queue.running && this.fetched > 0).onClick(() => this.downloadNew())
      }.width('100%')
      Row({ space: 8 }) {
        Button(`覆盖远端 ${this.changes}`).layoutWeight(1).height(36).fontSize(13).backgroundColor('#805627')
          .enabled(!this.busy && !this.queue.running && this.changes > 0).onClick(() => this.uploadUpdates())
        Button(`覆盖本机 ${this.pulls}`).layoutWeight(1).height(36).fontSize(13).backgroundColor('#805627')
          .enabled(!this.busy && !this.queue.running && this.pulls > 0).onClick(() => this.downloadUpdates())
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
              Text(op.key).width('100%').fontSize(12).fontColor('#DCEAF7').copyOption(CopyOptions.LocalDevice)
            }.width('100%').padding({ top: 8, bottom: 8 })
          }
        }, (op: SyncOp) => `${op.kind}:${op.key}`)
      }.width('100%').layoutWeight(1)
      Text('大小与时间一致时记住本会话最近一组基线。冲突不覆盖，不自动删除。深度对比会读取远端文件，消耗流量。').fontSize(12).fontColor('#95AECA')
    }.width('100%').height('100%').padding(12).backgroundColor('#0C121B')
  }
}
