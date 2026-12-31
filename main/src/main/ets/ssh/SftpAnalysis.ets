import { BrowserChannel, parentPath, unitSize } from './SftpBrowser';
import { ScanRow, SftpScan } from './SftpScan';

@ComponentV2
export struct SftpAnalysis {
  @Require @Param channel: BrowserChannel;
  @Param folder: string = '';
  @Event onReading: (busy: boolean) => void = () => {};
  @Event onExit: (path: string) => void = () => {};
  @Local private running: boolean = false;
  @Local private statement: string = '只读扫描当前目录及子目录，包含隐藏项，不跟随符号链接。';
  @Local private volume: string = '';
  @Local private visible: ScanRow[] = [];
  @Local private count: number = 0;
  @Local private page: number = 0;
  @Local private query: string = '';
  @Local private filesOnly: boolean = false;
  @Local private byName: boolean = false;
  @Local private total: number = 0;
  private scan: SftpScan | null = null;
  private mounted: boolean = true;
  private scroll: Scroller = new Scroller();

  aboutToDisappear(): void {
    this.mounted = false;
    if (this.scan) this.scan.stopped = true;
  }

  private filter(page: number = 0): void {
    if (!this.scan || this.running) return;
    const hits = this.scan.search(this.query, this.filesOnly, this.byName);
    this.count = hits.length;
    this.page = page;
    this.visible = hits.slice(page * 80, page * 80 + 80);
    this.scroll.scrollEdge(Edge.Top);
  }

  private async start(): Promise<void> {
    if (this.running || !this.mounted) return;
    this.running = true;
    this.onReading(true);
    this.visible = [];
    this.count = 0;
    this.page = 0;
    this.statement = '读取磁盘信息…';
    const task = new SftpScan(this.channel, (count: number) => {
      if (this.mounted) this.statement = `扫描中 · 已登记 ${count} 项`;
    });
    this.scan = task;
    try {
      try {
        const space = await this.channel.request('space', this.folder);
        this.volume = `磁盘可用 ${unitSize(space.available || 0)} / ${unitSize(space.capacity || 0)}`;
      } catch (_) { this.volume = '服务器未提供磁盘容量'; }
      await task.walk(this.folder);
      if (!this.mounted) return;
      this.total = task.bytes;
      const label = task.stopped ? '已停止' : task.limited ? '达到扫描上限' : task.skipped ? '部分统计' : '扫描完成';
      this.statement = `${label} · ${task.files} 文件 · ${task.dirs} 目录 · 逻辑大小 ${unitSize(task.bytes)} · 跳过 ${task.skipped} 项`;
    } catch (e) {
      if (this.mounted) this.statement = (e as Error).message || '扫描失败';
    } finally {
      if (this.mounted) {
        this.running = false;
        this.onReading(false);
        this.filter();
      }
    }
  }

  @Builder
  private button(label: string, click: () => void, enabled: boolean = true) {
    Button(label).height(34).fontSize(13).padding({ left: 10, right: 10 }).backgroundColor('#20394E')
      .enabled(enabled).onClick(click)
  }

  build() {
    Column({ space: 9 }) {
      Row({ space: 8 }) {
        this.button('返回', () => this.onExit(''), !this.running)
        Text('递归搜索与空间分析').fontColor('#EAF3FF').fontSize(16).layoutWeight(1)
        if (this.running) {
          this.button('停止', () => { if (this.scan) this.scan.stopped = true; })
        } else { this.button('扫描', () => { this.start(); }) }
      }.width('100%')
      Text(this.folder).width('100%').fontSize(13).fontColor('#79D5FF').maxLines(2).copyOption(CopyOptions.LocalDevice)
      if (this.volume) { Text(this.volume).fontSize(12).fontColor('#A1B4CE').width('100%') }
      Text(this.statement).fontSize(13).fontColor('#E0C48A').width('100%')
      TextInput({ text: this.query, placeholder: '在扫描结果中查找文件名' }).height(36).fontSize(14)
        .fontColor('#EFF6FF').backgroundColor('#172434').onChange((s: string) => { this.query = s; this.filter(); })
      Row({ space: 5 }) {
        this.button(this.filesOnly ? '含目录' : '仅文件', () => { this.filesOnly = !this.filesOnly; this.filter(); })
        this.button(this.byName ? '按大小' : '按路径', () => { this.byName = !this.byName; this.filter(); })
        Blank()
        Text(`${this.count} 项`).fontColor('#9EB3CA').fontSize(13)
      }.width('100%')
      List({ scroller: this.scroll }) {
        ForEach(this.visible, (row: ScanRow) => {
          ListItem() {
            Column({ space: 5 }) {
              Row({ space: 10 }) {
                Text(`${row.dir ? '目录' : '文件'} · ${row.path}`).layoutWeight(1).fontSize(13).fontColor('#EAF3FF')
                  .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(unitSize(row.size)).fontSize(12).fontColor('#79D5FF')
              }.width('100%')
              Progress({ value: this.total ? row.size / this.total * 100 : 0, total: 100, type: ProgressType.Linear })
                .width('100%').color(row.dir ? '#F3BD73' : '#58C6FF').backgroundColor('#192635')
            }.width('100%').padding({ top: 10, bottom: 10 }).onClick(() => this.onExit(row.dir ? row.path : parentPath(row.path)))
          }
        }, (row: ScanRow) => `${row.path}:${row.size}`)
      }.width('100%').layoutWeight(1)
      Row({ space: 8 }) {
        this.button('上一页', () => this.filter(this.page - 1), this.page > 0)
        Text('点结果打开目录').fontColor('#9EB3CA').fontSize(12).layoutWeight(1).textAlign(TextAlign.Center)
        this.button('下一页', () => this.filter(this.page + 1), (this.page + 1) * 80 < this.count)
      }.width('100%')
    }.width('100%').height('100%').padding(12).backgroundColor('#0C121B')
  }
}
