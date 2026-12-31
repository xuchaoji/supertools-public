import { util } from '@kit.ArkTS';
import { BrowserChannel, FileEntry, fileTime, isLink, joinPath, octal, plain, unitSize } from './SftpBrowser';

const HISTORY = '.sftp-history';

export function snapshotName(name: string): string {
  return `${name}.${Date.now()}.bak`;
}

@ComponentV2
export struct SftpHistory {
  @Require @Param channel: BrowserChannel;
  @Param path: string = '';
  @Event onReading: (busy: boolean) => void = () => {};
  @Event onExit: () => void = () => {};
  @Local private rows: FileEntry[] = [];
  @Local private note: string = '正在读取版本…';
  @Local private busy: boolean = false;
  private mounted: boolean = true;
  private folder: string = '';
  private name: string = '';
  private historyDir: string = '';

  aboutToAppear(): void {
    this.folder = this.path.substring(0, this.path.lastIndexOf('/')) || '/';
    this.name = this.path.substring(this.path.lastIndexOf('/') + 1);
    this.historyDir = (this.folder === '/' ? '/' : this.folder + '/') + HISTORY;
    this.refresh();
  }

  aboutToDisappear(): void { this.mounted = false; }

  private async work(text: string, action: () => Promise<void>): Promise<void> {
    if (this.busy || !this.mounted) return;
    this.busy = true;
    this.onReading(true);
    this.note = text;
    try {
      await action();
    } catch (e) { if (this.mounted) this.note = (e as Error).message || '操作失败'; }
    finally { if (this.mounted) { this.busy = false; this.onReading(false); } }
  }

  private async refresh(): Promise<void> {
    await this.work('读取版本列表…', () => this.readVersions());
  }

  private async readVersions(): Promise<void> {
      let meta = (await this.channel.request('stat', this.historyDir)).meta;
      if (isLink(meta) || (meta.mode & 0xf000) !== 0x4000) throw new Error('历史路径不是普通目录');
      const listing = await this.channel.request('list', this.historyDir);
      if (listing.path !== this.historyDir || listing.skipped) throw new Error('历史目录变化或含异常项');
      const prefix = this.name + '.';
      const rows = listing.entries.filter((item: FileEntry) => item.name.startsWith(prefix) &&
        item.name.endsWith('.bak') && /^\d{10,16}$/.test(item.name.substring(prefix.length, item.name.length - 4)) &&
        plain(item));
      rows.sort((a: FileEntry, b: FileEntry) => b.name < a.name ? -1 : b.name > a.name ? 1 : 0);
      if (!this.mounted) return;
      this.rows = rows;
      this.note = rows.length ? `仅保存本目录下手动快照（${rows.length} 份）` : '暂无快照，可点击创建当前版本';
  }

  private async ensureDir(): Promise<void> {
    try {
      const meta = (await this.channel.request('stat', this.historyDir)).meta;
      if (isLink(meta) || (meta.mode & 0xf000) !== 0x4000) throw new Error('历史路径不是普通目录');
    } catch (_) {
      await this.channel.request('mkdir', this.historyDir);
    }
  }

  private async snapshot(): Promise<string> {
    const meta = (await this.channel.request('stat', this.path)).meta;
    if (isLink(meta) || (meta.mode & 0xf000) !== 0x8000 || meta.size > 128 * 1024 * 1024) {
      throw new Error('仅保存 128 MiB 以内普通文件');
    }
    await this.ensureDir();
    const target = joinPath(this.historyDir, snapshotName(this.name));
    await this.channel.request('copy', this.path, target);
    return target;
  }

  private create(): void {
    this.work('正在复制当前文件为快照…', async () => {
      await this.snapshot();
      await this.readVersions();
    });
  }

  private restore(item: FileEntry): void {
    this.getUIContext().showAlertDialog({ title: '恢复这个历史版本？',
      message: '会先把当前文件另存快照，再原子替换为目标版本。请确认没有并发修改。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '恢复', action: () => { this.work('正在保存当前版本并恢复…', async () => {
        const current = (await this.channel.request('stat', this.path)).meta;
        if (isLink(current) || (current.mode & 0xf000) !== 0x8000 || (current.mode & 0xe00) !== 0) {
          throw new Error('仅恢复普通文件，特殊权限请下载后处理');
        }
        await this.snapshot();
        const source = joinPath(this.historyDir, item.name);
        const parent = this.path.substring(0, this.path.lastIndexOf('/')) || '';
        const temp = (parent === '' ? '' : parent) + '/.sftp-u' +
          util.generateRandomUUID(true).replace(/-/g, '').toLowerCase() + '.part';
        await this.channel.request('copy', source, temp);
        await this.channel.request('chmod', temp, octal(current.mode));
        await this.channel.request('replace', temp, this.path);
        await this.readVersions();
        if (this.mounted) this.note = '已恢复所选快照；原当前内容已保留为快照';
      }); } }
    });
  }

  private remove(item: FileEntry): void {
    this.getUIContext().showAlertDialog({ title: '删除这份历史快照？', message: '不可恢复，不影响当前文件。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', action: () => { this.work('删除快照…', async () => {
        await this.channel.request('unlink', joinPath(this.historyDir, item.name));
        await this.readVersions();
      }); } }
    });
  }

  @Builder
  private button(label: string, click: () => void, enabled: boolean = true) {
    Button(label).height(34).fontSize(13).padding({ left: 10, right: 10 }).backgroundColor('#20394E')
      .enabled(enabled && !this.busy).onClick(click)
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        this.button('返回', () => this.onExit())
        Text('历史版本').layoutWeight(1).fontSize(18).fontWeight(FontWeight.Bold).fontColor('#EAF3FF')
        this.button('创建快照', () => this.create())
        this.button('刷新', () => this.refresh())
      }.width('100%')
      Text(this.path).width('100%').fontSize(13).fontColor('#79D5FF').maxLines(2).copyOption(CopyOptions.LocalDevice)
      Text(this.note).width('100%').fontSize(13).fontColor(this.busy ? '#CEB989' : '#B9CBE0')
      List() {
        ForEach(this.rows, (item: FileEntry) => {
          ListItem() {
            Column({ space: 6 }) {
              Text(item.name).fontSize(12).fontColor('#EAF3FF').maxLines(2).copyOption(CopyOptions.LocalDevice)
              Row({ space: 8 }) {
                Text(`${fileTime(item.mtime)} · ${unitSize(item.size)}`).fontSize(12).fontColor('#9EB3CA').layoutWeight(1)
                this.button('恢复', () => this.restore(item))
                this.button('删除', () => this.remove(item))
              }.width('100%')
            }.width('100%').padding({ top: 9, bottom: 9 })
          }
        }, (item: FileEntry) => item.name)
      }.width('100%').layoutWeight(1)
      Text('历史位于同目录 .sftp-history，需手动创建；不自动备份，下载或删除文件不会记录。').fontSize(12).fontColor('#95AECA')
    }.width('100%').height('100%').padding(12).backgroundColor('#0C121B')
  }
}
