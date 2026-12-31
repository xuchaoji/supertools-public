import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { fileUri, picker } from '@kit.CoreFileKit';
import { SftpTree } from './SftpTree';
import { archiveCommand } from './SftpArchive';
import { SftpPreview } from './SftpPreview';
import { SftpImage } from './SftpImage';
import { SftpAnalysis } from './SftpAnalysis';
import { SftpSyncPreview } from './SftpSyncPreview';
import { SftpHistory } from './SftpHistory';
import { PickedDocument, SftpLocal } from './SftpLocal';
import { SftpQueue, TransferItem } from './SftpQueue';
import { absolute, BrowserChannel, EDIT_LIMIT, editable, extension, FileEntry, FileMeta, fileTime,
  filterItems, isLink, joinPath, locations, octal, parentPath, persistLocations, plain, SORTS, symbolic,
  unitSize, validName } from './SftpBrowser';
import { DeletePlan, Removal } from './SftpBrowserDelete';
import ssh from 'libsshterm.so';
import { util } from '@kit.ArkTS';

interface CommandReply { ok: boolean; exit: number; error: string; output: string; }

const BG = '#0C121B';
const INK = '#EAF3FF';
const MUTED = '#9CB0C8';
const BLUE = '#76D6FF';
const GOLD = '#F9CE83';
const RED = '#FFA3AC';
const SURFACE = '#182638';
const EMPTY: FileEntry = { name: '', dir: false, mode: 0, size: 0, uid: -1, gid: -1, mtime: 0, link: '' };

@ComponentV2
export struct SftpPanel {
  @Param sessionId: number = 0;
  @Require @Param queue: SftpQueue;
  @Local private showQueue: boolean = false;
  @Local private treePlan: SftpTree | null = null;
  @Param hostKey: string = '';
  @Param filesOnly: boolean = false;
  @Param activePage: boolean = true;
  @Param server: string = '';
  @Local private showLocal: boolean = false;
  @Local private paired: boolean = false;
  @Local private picked: PickedDocument[] = [];
  @Event insertPath: (path: string) => void = () => {};
  @Local private preview: string = '';
  @Local private imagePath: string = '';
  @Local private analysis: boolean = false;
  @Local private syncMode: boolean = false;
  @Local private historyPath: string = '';
  @Param refreshToken: number = 0;
  @Event onExit: () => void = () => {};
  @Event onBusy: (busy: boolean) => void = () => {};
  @Event onEdit: (path: string) => void = () => {};
  @Event bindBack: (handler: (() => boolean) | null) => void = () => {};
  @Event onFolder: (folder: string) => void = () => {};
  @Event crossCopy: (path: string, name: string, size: number) => void = () => {};

  @Local private folder: string = '';
  @Local private items: FileEntry[] = [];
  @Local private visibleItems: FileEntry[] = [];
  @Local private stars: string[] = [];
  @Local private history: string[] = [];
  @Local private cursor: number = -1;
  @Local private query: string = '';
  @Local private searching: boolean = false;
  @Local private hidden: boolean = false;
  @Local private sort: number = 0;
  @Local private reverse: boolean = false;
  @Local private selecting: boolean = false;
  @Local private selected: string[] = [];
  @Local private fileClip: string = '';
  @Local private moving: boolean = false;
  @Local private current: FileEntry = EMPTY;
  @Local private detail: FileMeta = EMPTY;
  @Local private modeText: string = '';
  @Local private sheet: string = '';
  @Local private field: string = '';
  @Local private message: string = '';
  @Local private failed: boolean = false;
  @Local private busy: boolean = false;
  @Local private plan: DeletePlan | null = null;
  @Local private deletions: Removal[] = [];
  private channel: BrowserChannel = new BrowserChannel(0);
  private active: boolean = false;
  private fileId: number = -1;
  private pendingRefresh: boolean = false;
  private scroll: Scroller = new Scroller();
  private crumbs: Scroller = new Scroller();

  aboutToAppear(): void {
    this.active = true;
    this.fileId = this.sessionId;
    this.channel = new BrowserChannel(this.fileId);
    this.bindBack(() => this.intercept());
    const state = locations(this.hostKey);
    this.stars = state.stars;
    if (this.queue.running) { this.showQueue = true; return; }
    this.run('正在连接远程目录…', async () => {
      if (state.last) {
        try {
          await this.load(state.last);
          return;
        } catch (_) { this.ensure(); }
      }
      await this.load('.');
      if (state.last) this.notice('上次目录不可用，已打开主目录');
    });
  }

  aboutToDisappear(): void {
    this.active = false;
    if (this.treePlan) this.treePlan.stopped = true;
    this.bindBack(null);
    if (this.plan) this.plan.stopped = true;
    this.channel.close();
    if (this.busy) this.onBusy(false);
  }

  @Monitor('refreshToken')
  editorClosed(): void {
    if (!this.active) return;
    this.preview = '';
    this.imagePath = '';
    this.analysis = false;
    this.syncMode = false;
    this.historyPath = '';
    this.closeSheet();
    if (this.busy) this.pendingRefresh = true;
    else this.browse(this.folder || '.');
  }

  @Monitor('queue.running')
  queueChanged(): void {
    if (!this.active || this.queue.running) return;
    if (this.busy || this.analysis || this.syncMode || this.sheet) return;
    this.browse(this.folder || locations(this.hostKey).last || '.');
  }

  @Monitor('queue.isolated')
  independentReady(): void {
    if (this.active && this.queue.isolated && !this.folder && !this.busy) this.browse(locations(this.hostKey).last || '.');
  }

  private ensure(): void {
    if (!this.active || this.fileId !== this.sessionId) throw new Error('当前会话已切换');
  }

  private closeSheet(): void {
    this.sheet = '';
    this.field = '';
    this.deletions = [];
    this.plan = null;
  }

  private intercept(): boolean {
    if (this.busy) return true;
    if (this.preview) { this.preview = ''; return true; }
    if (this.imagePath) { this.imagePath = ''; return true; }
    if (this.analysis) { this.analysis = false; return true; }
    if (this.syncMode) { this.syncMode = false; return true; }
    if (this.historyPath) { this.historyPath = ''; return true; }
    if (this.showQueue) { this.showQueue = false; return true; }
    if (this.showLocal && !this.sheet) { this.showLocal = false; return true; }
    if (this.sheet) this.closeSheet();
    else if (this.selecting) this.endSelection();
    else if (this.searching) this.toggleSearch();
    else if (this.fileClip) this.fileClip = '';
    else return false;
    return true;
  }

  private notice(text: string, error: boolean = false): void {
    this.message = text;
    this.failed = error;
  }

  private async run(label: string, action: () => Promise<void>): Promise<void> {
    if (this.busy || !this.active || this.fileId !== this.sessionId) return;
    this.busy = true;
    this.onBusy(true);
    this.notice(label);
    try {
      await action();
    } catch (e) {
      if (this.active) this.notice((e as Error).message || '操作未完成，请检查权限或连接', true);
    } finally {
      if (this.active) {
        this.busy = false;
        this.onBusy(false);
        if (this.pendingRefresh) {
          this.pendingRefresh = false;
          this.browse(this.folder || '.');
        }
      }
    }
  }

  private refilter(): void {
    this.visibleItems = filterItems(this.items, this.query, this.hidden, this.sort, this.reverse);
    if (this.selecting) this.endSelection();
  }

  private toggleSearch(): void {
    this.searching = !this.searching;
    this.query = '';
    this.refilter();
    this.notice('');
  }

  private star(path: string): void {
    if (!path || this.busy) return;
    const next = this.stars.includes(path) ? this.stars.filter((p: string) => p !== path) : [path].concat(this.stars);
    if (next.length > 32) {
      this.notice('每台主机最多收藏 32 个目录', true);
      return;
    }
    this.stars = next;
    this.notice(persistLocations(this.hostKey, this.folder, next) ? '已更新目录收藏' : '收藏仅本次会话有效');
  }

  private browse(path: string, index: number = -1): void {
    if (this.busy) return;
    const target = path === '.' ? '.' : absolute(path);
    if (!target) {
      this.notice('需要以 / 开头的绝对路径，不含 . 或 .. 路径段', true);
      return;
    }
    this.closeSheet();
    this.run('正在读取目录…', async () => this.load(target, index));
  }

  private async load(path: string, index: number = -1, note: string = ''): Promise<void> {
    this.ensure();
    const reply = await this.channel.request('list', path);
    this.ensure();
    const resolved = absolute(reply.path);
    if (!resolved || resolved !== reply.path || !Array.isArray(reply.entries)) throw new Error('服务器返回的目录无效');
    let skipped: number = reply.skipped || 0;
    const names = new Set<string>();
    const items: FileEntry[] = [];
    for (const item of reply.entries) {
      if (!validName(item.name) || names.has(item.name)) {
        skipped++;
        continue;
      }
      names.add(item.name);
      items.push(item);
    }
    const changed = this.folder !== resolved;
    if (index >= 0 && this.history[index] === resolved) this.cursor = index;
    else if (changed) {
      this.history = this.history.slice(0, this.cursor + 1).concat([resolved]).slice(-60);
      this.cursor = this.history.length - 1;
    }
    this.folder = resolved;
    if (this.active) this.onFolder(resolved);
    this.items = items;
    if (changed) {
      this.searching = false;
      this.query = '';
      const saved = locations(this.hostKey);
      if (this.hostKey && saved.stars.length) this.stars = saved.stars;
      persistLocations(this.hostKey, resolved, this.stars);
    }
    this.refilter();
    this.notice(note + (skipped ? ` 已略过 ${skipped} 个不可用项` : ''));
    if (changed) {
      this.scroll.scrollEdge(Edge.Top);
      this.crumbs.scrollEdge(Edge.End);
    }
  }

  private async afterMutation(note: string): Promise<void> {
    try { await this.load(this.folder, -1, note); }
    catch (_) { throw new Error(note + ' · 目录未能刷新，请重试'); }
  }

  private endSelection(): void {
    this.selected = [];
    this.selecting = false;
  }

  private select(name: string): void {
    this.selecting = true;
    this.selected = this.selected.includes(name) ? this.selected.filter((n: string) => n !== name) : this.selected.concat([name]);
  }

  private chosen(): FileEntry[] {
    const names = new Set<string>(this.selected);
    return this.visibleItems.filter((item: FileEntry) => names.has(item.name));
  }

  private menu(item: FileEntry): void {
    if (this.queue.running) { this.notice('独立传输期间仅可浏览目录'); return; }
    if (this.busy) return;
    if (this.selecting) { this.select(item.name); return; }
    this.current = item;
    this.sheet = '文件操作';
    this.notice('');
  }

  private tap(item: FileEntry): void {
    if (this.queue.running && (!item.dir || isLink(item))) { this.notice('独立传输期间仅可浏览目录'); return; }
    if (this.busy) return;
    if (this.selecting) this.select(item.name);
    else if (isLink(item)) this.details(item);
    else if (item.dir) this.browse(joinPath(this.folder, item.name));
    else if (plain(item) && /\.(png|jpe?g|webp)$/i.test(item.name) && item.size <= 4194304) {
      this.imagePath = joinPath(this.folder, item.name);
    }
    else if (editable(item)) this.edit(item);
    else if (plain(item) && /\.(txt|log|json|xml|yml|yaml|conf|ini|toml|md|csv|sh|py|js|ts|css|html?)$/i.test(item.name)) {
      this.preview = joinPath(this.folder, item.name);
      this.notice('大文件已切换为分页只读预览，避免一次性占用过多内存');
    }
    else this.menu(item);
  }

  private edit(item: FileEntry): void {
    if (this.busy || !plain(item)) return;
    if (item.size > EDIT_LIMIT) {
      this.preview = joinPath(this.folder, item.name);
      this.notice('超过在线编辑大小限制，改为只读分页预览');
      return;
    }
    this.closeSheet();
    this.onEdit(joinPath(this.folder, item.name));
  }

  private compress(item: FileEntry): void {
    this.closeSheet();
    if (this.busy || isLink(item) || !this.folder || item.name.length > 247) return;
    const target = joinPath(this.folder, item.name + '.tar.gz');
    const temp = joinPath(this.folder, '.sftp-archive-' + util.generateRandomUUID(true) + '.tar.gz');
    this.run(`正在压缩 ${item.name}…`, async () => {
      try {
        await this.channel.request('stat', target);
        throw new Error('归档目标已存在，未覆盖');
      } catch (e) {
        if ((e as Error).message === '归档目标已存在，未覆盖') throw new Error((e as Error).message || '操作失败');
      }
      const command = archiveCommand(this.folder, item.name, temp, false);
      if (!ssh.shell(this.fileId, command)) throw new Error('当前会话正在执行其他操作');
      const until = Date.now() + 320000;
      let result = '';
      while (Date.now() < until && this.active) {
        const raw: string = ssh.shellPoll(this.fileId);
        if (raw) { result = raw; break; }
        await new Promise<void>((resolve) => { setTimeout(resolve, 200); });
      }
      this.ensure();
      if (!result) {
        throw new Error('压缩未确认完成，请核对 .sftp-archive 临时文件');
      }
      const reply = JSON.parse(result) as CommandReply;
      if (!reply.ok || reply.output !== 'SFTP_ARCHIVE_OK') {
        throw new Error(`压缩失败，请检查 Bash、tar 和 512 MiB 上限。临时位置：${temp}`);
      }
      await this.channel.request('rename', temp, target);
      await this.load(this.folder, -1, `已压缩为 ${item.name}.tar.gz`);
    });
  }

  private gunzip(item: FileEntry): void {
    this.closeSheet();
    if (this.busy || !plain(item) || !item.name.endsWith('.gz') || item.name.length < 4 || item.name.length > 251) return;
    if (!validName(item.name.slice(0, -3))) { this.notice('解压后文件名无效', true); return; }
    const target = joinPath(this.folder, item.name.slice(0, -3));
    const temp = joinPath(this.folder, '.sftp-gunzip-' + util.generateRandomUUID(true) + '.tmp');
    this.run(`正在解压 ${item.name}…`, async () => {
      try {
        await this.channel.request('stat', target);
        throw new Error('解压目标已存在，未覆盖');
      } catch (e) {
        if ((e as Error).message === '解压目标已存在，未覆盖') throw new Error((e as Error).message || '操作失败');
      }
      const command = archiveCommand(this.folder, item.name, temp, true);
      if (!ssh.shell(this.fileId, command)) throw new Error('当前会话正在执行其他操作');
      const until = Date.now() + 320000;
      let result = '';
      while (Date.now() < until && this.active) {
        const raw: string = ssh.shellPoll(this.fileId);
        if (raw) { result = raw; break; }
        await new Promise<void>((resolve) => { setTimeout(resolve, 200); });
      }
      this.ensure();
      if (result) {
        const reply = JSON.parse(result) as CommandReply;
        if (!reply.ok || reply.output !== 'SFTP_ARCHIVE_OK') {
          throw new Error(`解压失败，请检查 Bash、gzip、文件完整性和 512 MiB 上限。临时位置：${temp}`);
        }
        await this.channel.request('rename', temp, target);
        await this.load(this.folder, -1, `已解压为 ${item.name.slice(0, -3)}`);
        return;
      }
      throw new Error(`解压未确认完成，请核对临时位置：${temp}`);
    });
  }

  private async copyText(text: string): Promise<void> {
    this.closeSheet();
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      if (this.active && !this.busy) this.notice('已复制到剪贴板');
    } catch (_) { if (this.active && !this.busy) this.notice('无法写入剪贴板', true); }
  }

  private prepareMove(move: boolean): void {
    this.fileClip = joinPath(this.folder, this.current.name);
    this.moving = move;
    this.closeSheet();
    this.notice('进入目标目录后点「粘贴」，可修改目标名称');
  }

  private prompt(title: string, text: string): void {
    this.field = text;
    this.sheet = title;
    this.notice('');
  }

  private submit(): void {
    if (this.busy) return;
    if (this.sheet === '前往目录') { this.browse(this.field); return; }
    if (!validName(this.field)) {
      this.notice('名称不能含斜杠、首尾空格、特殊字符或为 . 和 ..', true);
      return;
    }
    const target = joinPath(this.folder, this.field);
    const title = this.sheet;
    const paste = title === '粘贴到此处';
    const source = paste ? this.fileClip : title === '重命名' ? joinPath(this.folder, this.current.name) : '';
    if (source === target || (source && target.startsWith(source + '/'))) {
      this.notice('请选择其他名称或目标目录', true);
      return;
    }
    const op = title === '新建文件' ? 'touch' : title === '新建文件夹' ? 'mkdir' : paste && !this.moving ? 'copy' : 'rename';
    if (op === 'rename' && !source) return;
    this.closeSheet();
    this.run('正在处理…', async () => {
      await this.channel.request(op, source || target, source ? target : '');
      this.ensure();
      if (paste) this.fileClip = '';
      if (this.query) { this.query = ''; this.searching = false; }
      if (target.substring(target.lastIndexOf('/') + 1).startsWith('.')) this.hidden = true;
      await this.afterMutation(`${title}完成`);
    });
  }

  private details(item: FileEntry): void {
    this.closeSheet();
    this.current = item;
    this.run('读取文件属性…', async () => {
      const result = await this.channel.request('stat', joinPath(this.folder, item.name));
      this.ensure();
      if (!result.meta || (result.meta.mode & 0xf000) !== (item.mode & 0xf000)) throw new Error('文件已改变，请刷新');
      this.detail = result.meta;
      this.modeText = octal(this.detail.mode);
      this.sheet = '属性与权限';
      this.notice('');
    });
  }

  private modeValue(): number {
    return /^[0-7]{3,4}$/.test(this.modeText) ? parseInt(this.modeText, 8) : -1;
  }

  private flip(bit: number): void {
    const value = this.modeValue();
    if (value >= 0) this.modeText = octal(value ^ bit);
  }

  private chmod(): void {
    const mode = this.modeValue();
    if (mode < 0 || isLink(this.detail) || this.busy) return;
    const path = joinPath(this.folder, this.current.name);
    const text = octal(mode);
    const before = this.detail;
    this.getUIContext().showAlertDialog({
      title: '修改远端权限？',
      message: `${path}\n${octal(before.mode)} → ${text}  ${symbolic(mode)}\n仅此项，不递归。` +
        ((mode & 0xe02) ? '\n包含特殊权限或允许其他用户写入，请确认风险。' : ''),
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '应用', action: () => {
        if (!this.active || this.sheet !== '属性与权限' || this.busy) return;
        this.closeSheet();
        this.run('正在修改权限…', async () => {
          const now = (await this.channel.request('stat', path)).meta;
          if (isLink(now) || now.mode !== before.mode || now.uid !== before.uid || now.gid !== before.gid) {
            throw new Error('属性已改变，未修改权限');
          }
          await this.channel.request('chmod', path, text);
          await this.afterMutation('权限已更新');
        });
      } }
    });
  }

  private reviewDelete(items: FileEntry[]): void {
    if (this.busy || !items.length) return;
    this.closeSheet();
    const plan = new DeletePlan(this.channel, this.folder);
    this.plan = plan;
    this.run('正在检查删除范围，尚未删除…', async () => {
      try {
        await plan.plan(items);
        this.ensure();
        this.deletions = plan.actions.slice();
        this.sheet = '删除预览';
        this.notice('');
      } catch (e) { this.plan = null; throw new Error((e as Error).message || '操作失败'); }
    });
  }

  private confirmDelete(): void {
    const planned = this.plan;
    if (!planned || !this.deletions.length || this.busy) return;
    const count = this.deletions.length;
    this.getUIContext().showAlertDialog({
      title: `永久删除 ${count} 项？`,
      message: `当前目录：${this.folder}\n将永久删除预览清单中的全部项目及所列子项，包括隐藏文件。无法撤销。`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '永久删除', fontColor: '#D92D43', action: () => {
        if (planned !== this.plan || this.sheet !== '删除预览' || this.busy || !this.active) return;
        this.sheet = '';
        this.run(`正在删除 0 / ${count}`, async () => {
          let warning = '';
          try { await planned.execute((n: number) => this.notice(`正在删除 ${n} / ${count}`)); }
          catch (e) { warning = (e as Error).message; }
          this.ensure();
          this.closeSheet();
          this.endSelection();
          const summary = `已删除 ${planned.completed} / ${count}` + (warning ? ` · ${warning}` : '');
          await this.afterMutation(summary);
          if (warning) this.notice(summary, true);
        });
      } }
    });
  }

  private folderTransfer(download: boolean): void {
    if (this.busy || !this.folder || this.queue.running) return;
    const name = this.current.name;
    this.closeSheet();
    if (!canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection')) {
      this.notice('本机不支持目录授权，请使用多选文件传输', true);
      return;
    }
    this.run('请选择本地目录…', async () => {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options = new picker.DocumentSelectOptions();
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      options.maxSelectNumber = 1;
      const locations = await new picker.DocumentViewPicker(ctx).select(options);
      this.ensure();
      if (!locations || locations.length !== 1) { this.notice('已取消'); return; }
      const local = new fileUri.FileUri(locations[0]).path.replace(/\/+$/, '');
      if (!local || absolute(local) !== local) throw new Error('无法安全访问所选目录');
      const child = download ? name : local.substring(local.lastIndexOf('/') + 1);
      if (!validName(child) || (download && (/[:*?"<>|]/.test(child) || child.endsWith('.')))) throw new Error('目录名称无效');
      const dest = joinPath(this.folder, child);
      const plan = new SftpTree(this.channel);
      this.treePlan = plan;
      this.notice('扫描目录及隐藏文件，尚未写入…');
      try {
        if (download) await plan.download(dest, joinPath(local, child));
        else await plan.upload(local, dest);
        this.ensure();
        if (plan.stopped) throw new Error('已取消');
        const target = download ? joinPath(local, child) : dest;
        const folder = this.folder;
        this.notice('');
        this.getUIContext().showAlertDialog({ title: download ? '下载整个目录？' : '上传整个目录？',
          message: `${plan.folders} 个目录、${plan.tasks.length - plan.folders} 个文件（含隐藏项），共 ${unitSize(plan.bytes)}。目标：${target}。仅新建，不合并；遇错停止。`,
          primaryButton: { value: '取消', action: () => {} },
          secondaryButton: { value: '开始', action: () => {
            if (this.active && this.folder === folder && !this.busy && !this.queue.running) {
              this.showQueue = true;
              this.queue.run(plan.tasks);
            }
          } }
        });
      } finally { this.treePlan = null; }
    });
  }

  private transfer(files: FileEntry[] = []): void {
    if (this.busy || !this.folder) return;
    this.closeSheet();
    const download = files.length > 0;
    if (download && files.some((item: FileEntry) => !plain(item) ||
      /[:*?"<>|]/.test(item.name) || item.name.endsWith('.'))) {
      this.notice('请仅选择名称可保存到本机的普通文件', true);
      return;
    }
    if (files.length > 50) { this.notice('一次最多下载 50 个文件，请分批选择', true); return; }
    this.run(download ? '请选择保存位置…' : '请选择要上传的文件…', async () => {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const document = new picker.DocumentViewPicker(ctx);
      let uris: string[] = [];
      try {
        if (download) {
          const save = new picker.DocumentSaveOptions();
          save.newFileNames = files.map((item: FileEntry) => item.name);
          uris = await document.save(save);
        } else {
          const select = new picker.DocumentSelectOptions();
          select.maxSelectNumber = 50;
          uris = await document.select(select);
        }
      } catch (_) { throw new Error('选择已取消或无法访问本地文件'); }
      this.ensure();
      if (!uris || !uris.length) { this.notice('已取消'); return; }
      if ((download && files.length !== uris.length) || new Set<string>(uris).size !== uris.length || uris.length > 50) {
        throw new Error('本地文件数量不匹配，未传输，请减少选择数量后重试');
      }
      const batch: TransferItem[] = [];
      for (let i = 0; i < uris.length; i++) {
        const uri = uris[i];
        const name = download ? files[i].name : decodeURIComponent(uri.substring(uri.lastIndexOf('/') + 1));
        if (!validName(name)) throw new Error('请检查文件名');
        batch.push(new TransferItem(joinPath(this.folder, name), uri, download));
      }
      this.endSelection();
      this.notice('');
      this.showQueue = true;
      this.queue.run(batch);
    });
  }

  @Builder
  private fileKey(label: string, click: () => void, enabled: boolean = true, tint: string = INK) {
    Button(label).height(34).padding({ left: 11, right: 11 }).fontSize(13).fontWeight(FontWeight.Medium)
      .fontColor(tint).backgroundColor(tint === BLUE ? '#173B53' : tint === RED ? '#482735' : SURFACE)
      .borderRadius(10).enabled(enabled).opacity(enabled ? 1 : 0.45).onClick(() => click())
  }

  @Builder
  private nav() {
    Row({ space: 6 }) {
      Text('SFTP').fontSize(19).fontWeight(FontWeight.Bold).fontColor(INK)
      Blank()
      this.fileKey('收藏', () => this.prompt('收藏目录', ''))
      this.fileKey(this.searching ? '收起' : '搜索', () => this.toggleSearch(), !!this.folder)
      this.fileKey(this.filesOnly ? '返回主机' : '返回终端', () => this.onExit(), true, BLUE)
    }.width('100%')
    Row({ space: 6 }) {
      Scroll(this.crumbs) {
        Row({ space: 3 }) {
          Text('/').fontColor(BLUE).fontWeight(FontWeight.Bold).fontSize(17).padding(9).onClick(() => this.browse('/'))
          ForEach(this.folder.split('/').filter((part: string) => !!part), (part: string, index: number) => {
            Text(part).fontSize(14).fontColor(INK).maxLines(1).padding({ top: 10, bottom: 10, left: 3, right: 3 })
              .onClick(() => this.browse(this.folder.split('/').slice(0, index + 2).join('/')))
            Text('›').fontColor(MUTED).fontSize(16)
          }, (part: string, index: number) => `${index}:${part}`)
        }
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).layoutWeight(1)
      Text(this.stars.includes(this.folder) ? '★' : '☆').fontColor(GOLD).fontSize(23).padding(6)
        .accessibilityText(this.stars.includes(this.folder) ? '取消收藏' : '收藏当前目录').onClick(() => this.star(this.folder))
      this.fileKey('路径', () => this.prompt('前往目录', this.folder || '/'), true, BLUE)
    }.width('100%').padding({ right: 4, left: 2 }).backgroundColor('#121F2E').borderRadius(12)
    Scroll() {
      Row({ space: 6 }) {
        this.fileKey(this.showLocal ? '收起本机' : '本机文件', () => { this.showLocal = !this.showLocal; }, !!this.folder, BLUE)
        this.fileKey('目录同步', () => { this.syncMode = true; }, !!this.folder && this.folder !== '/' && !this.queue.running, BLUE)
        this.fileKey('搜索与空间', () => { this.analysis = true; }, !!this.folder, BLUE)
        if (this.queue.canIsolate) {
          this.fileKey(this.queue.dedicated ? '独立传输 · 开' : '独立传输 · 关', () => {
            if (this.queue.dedicated) { this.queue.dedicated = false; return; }
            this.getUIContext().showAlertDialog({ title: '为普通文件传输单独登录？',
              message: '仅本会话。需已保存的登录凭据，每批额外建立一条 SFTP 连接，同一指纹下网络中断可自动重试一次。目录、覆盖、跨主机任务仍使用原连接。',
              primaryButton: { value: '取消', action: () => {} },
              secondaryButton: { value: '开启', action: () => { if (this.active && !this.queue.running) this.queue.dedicated = true; } }
            });
          }, !this.queue.running, BLUE)
        }
        this.fileKey('后退', () => this.browse(this.history[this.cursor - 1], this.cursor - 1), this.cursor > 0)
        this.fileKey('前进', () => this.browse(this.history[this.cursor + 1], this.cursor + 1), this.cursor + 1 < this.history.length)
        this.fileKey('上级', () => this.browse(parentPath(this.folder)), !!this.folder && this.folder !== '/')
        this.fileKey('主目录', () => this.browse('.'))
        this.fileKey('刷新', () => this.browse(this.folder || '.'))
        this.fileKey(this.hidden ? '隐藏点文件' : '显示点文件', () => { this.hidden = !this.hidden; this.refilter(); })
      }
    }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
    if (this.searching) {
      TextInput({ text: this.query, placeholder: '搜索当前目录 · 不区分大小写' }).fontSize(14).height(38)
        .backgroundColor(SURFACE).fontColor(INK).placeholderColor(MUTED).borderRadius(10).enableAutoFill(false)
        .onChange((value: string) => { this.query = value; this.refilter(); })
    }
    Row({ space: 6 }) {
      Text(`${this.visibleItems.length} / ${this.items.length} 项`).layoutWeight(1).fontSize(12).fontColor(MUTED).maxLines(1)
      this.fileKey(`${SORTS[this.sort]} ${this.reverse ? '↓' : '↑'}`, () => this.prompt('排序与显示', ''))
      this.fileKey(this.hidden ? '隐藏点文件' : '含隐藏项', () => {
        this.hidden = !this.hidden;
        this.refilter();
      }, true, this.hidden ? BLUE : INK)
    }.width('100%')
  }

  @Builder
  private entry(item: FileEntry) {
    Row({ space: 11 }) {
      if (this.selecting) {
        Text(this.selected.includes(item.name) ? '✓' : '').width(22).height(22).textAlign(TextAlign.Center)
          .fontSize(14).fontColor(BG).backgroundColor(this.selected.includes(item.name) ? BLUE : SURFACE)
          .borderRadius(11).border({ width: 1, color: this.selected.includes(item.name) ? BLUE : '#576781' })
      }
      Row({ space: 10 }) {
        Text(isLink(item) ? '↗' : item.dir ? 'DIR' : (extension(item.name).slice(0, 4).toUpperCase() || 'TXT'))
          .fontSize(isLink(item) ? 19 : 11).fontWeight(FontWeight.Bold).fontColor(isLink(item) ? '#C6B5FF' : item.dir ? GOLD : BLUE)
          .width(39).height(39).textAlign(TextAlign.Center).borderRadius(12).maxLines(1)
          .backgroundColor(isLink(item) ? '#2E254A' : item.dir ? '#322B22' : '#132E42')
        Column({ space: 4 }) {
          Text(item.name).maxLines(2).fontColor(INK).fontSize(15).fontWeight(FontWeight.Medium)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text((isLink(item) ? '符号链接' : item.dir ? '目录' : unitSize(item.size)) + '  ·  ' + fileTime(item.mtime) + '  ·  ' + octal(item.mode))
            .maxLines(1).fontSize(12).fontColor(MUTED).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).padding({ top: 12, bottom: 12 })
        .gesture(GestureGroup(GestureMode.Exclusive,
          LongPressGesture({ repeat: false }).onAction(() => this.menu(item)),
          TapGesture().onAction(() => this.tap(item))
        ))
      if (!this.selecting) {
        Text('•••').fontColor(MUTED).fontSize(14).width(40).height(44).textAlign(TextAlign.Center)
          .accessibilityText(`${item.name} 的操作`).onClick(() => this.menu(item))
      }
    }.width('100%').padding({ left: 6, right: 2 }).borderRadius(10)
      .backgroundColor(this.selected.includes(item.name) ? '#16344B' : Color.Transparent)
      .onClick(() => { if (this.selecting) this.select(item.name); })
  }

  @Builder
  private fileToolbar() {
    if (this.selecting) {
      Row({ space: 5 }) {
        Text(`${this.selected.length} 项`).layoutWeight(1).fontSize(12).fontColor(BLUE).maxLines(1)
        this.fileKey(this.selected.length === this.visibleItems.length ? '清空' : '全选', () => {
          this.selected = this.selected.length === this.visibleItems.length ? [] : this.visibleItems.map((item: FileEntry) => item.name);
        })
        this.fileKey('下载', () => this.transfer(this.chosen()), this.selected.length > 0, BLUE)
        this.fileKey('删除', () => this.reviewDelete(this.chosen()), this.selected.length > 0, RED)
        this.fileKey('完成', () => this.endSelection())
      }.width('100%')
    } else if (this.fileClip) {
      Row({ space: 6 }) {
        Text(`${this.moving ? '移动' : '复制'}：${this.fileClip}`).fontSize(13).fontColor(INK).layoutWeight(1).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        this.fileKey('取消', () => { this.fileClip = ''; this.notice(''); })
        this.fileKey('粘贴', () => this.prompt('粘贴到此处', this.fileClip.substring(this.fileClip.lastIndexOf('/') + 1)), true, BLUE)
      }.width('100%')
    } else {
      Row({ space: 6 }) {
        this.fileKey('多选', () => { this.selecting = true; }, this.visibleItems.length > 0)
        this.fileKey('新建', () => this.prompt('新建', ''), !!this.folder)
        Blank()
        this.fileKey('传目录', () => this.folderTransfer(false), !!this.folder)
        this.fileKey('上传', () => this.transfer(), !!this.folder, BLUE)
      }.width('100%')
    }
  }

  @Builder
  private option(label: string, click: () => void, tint: string = INK) {
    Row({ space: 8 }) {
      Text(label).fontColor(tint).fontSize(15).layoutWeight(1).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text('›').fontColor(MUTED).fontSize(17)
    }.padding({ left: 14, right: 14, top: 12, bottom: 12 }).width('100%').backgroundColor(SURFACE).borderRadius(11)
      .onClick(() => click())
  }

  @Builder
  private shortcut(icon: Resource, label: string, click: () => void) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 6 }) {
        Image(icon).width(23).height(23).draggable(false)
        Text(label).fontColor(INK).fontSize(13).maxLines(1)
      }.width('100%').justifyContent(FlexAlign.Center)
    }.layoutWeight(1).height(70).padding(0).backgroundColor('#203247').borderRadius(16)
      .accessibilityText(label).onClick(click)
  }

  @Builder
  private actionLine(icon: Resource, label: string, click: () => void, hint: string = '', danger: boolean = false) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        Image(icon).width(19).height(19).draggable(false)
        Text(label).fontSize(15).fontColor(danger ? RED : INK).layoutWeight(1).maxLines(2)
        if (hint) { Text(hint).fontSize(12).fontColor(MUTED).maxLines(1) }
        if (!danger) { Image($r('app.media.sftp_action_chevron')).width(14).height(14).opacity(0.6) }
      }.width('100%').padding({ left: 15, right: 13, top: 10, bottom: 10 }).constraintSize({ minHeight: 45 })
    }.width('100%').padding(0).borderRadius(0).backgroundColor(Color.Transparent).onClick(click)
  }

  @Builder
  private rule() {
    Divider().strokeWidth(0.5).color('#26384B').margin({ left: 46, right: 14 })
  }

  private isPicture(): boolean {
    return plain(this.current) && /\.(png|jpe?g|webp)$/i.test(this.current.name) && this.current.size <= 4194304;
  }

  private previewCurrent(): void {
    const path = joinPath(this.folder, this.current.name);
    if (this.isPicture()) this.imagePath = path;
    else this.preview = path;
    this.closeSheet();
  }

  @Builder
  private actionHeader() {
    Column({ space: 7 }) {
      Column() {}.width(36).height(4).borderRadius(2).backgroundColor('#536579')
      Row({ space: 12 }) {
        Stack() {
          if (isLink(this.current)) { Image($r('app.media.sftp_action_link')).width(25).height(25) }
          else if (this.current.dir) { Image($r('app.media.sftp_action_folder')).width(26).height(26) }
          else if (this.isPicture()) { Image($r('app.media.sftp_action_image')).width(25).height(25) }
          else if (/\.(sh|bash|zsh)$/i.test(this.current.name)) { Image($r('app.media.sftp_action_terminal')).width(26).height(26) }
          else { Image($r('app.media.sftp_action_file')).width(25).height(25) }
        }.width(46).height(46).borderRadius(15).backgroundColor(this.current.dir ? '#453826' : '#1B3D50')
        Column({ space: 4 }) {
          Text(this.current.name).fontSize(17).fontWeight(FontWeight.Bold).fontColor(INK).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).copyOption(CopyOptions.LocalDevice)
          Text(`${isLink(this.current) ? '符号链接' : this.current.dir ? '文件夹' : unitSize(this.current.size)}  ·  ${fileTime(this.current.mtime)}`)
            .fontSize(12).fontColor(MUTED).maxLines(1)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.sftp_action_close')).width(18).height(18)
        }.width(36).height(36).padding(0).backgroundColor('#253548').accessibilityText('关闭文件操作').onClick(() => this.closeSheet())
      }.width('100%').padding({ top: 4, bottom: 4 })
    }.width('100%').gesture(PanGesture({ direction: PanDirection.Down, distance: 12 }).onActionEnd((event: GestureEvent) => {
      if (event.offsetY > 42) this.closeSheet();
    }))
  }

  @Builder
  private actions() {
    Row({ space: 8 }) {
      if (plain(this.current)) {
        if (editable(this.current)) {
          this.shortcut($r('app.media.sftp_action_edit'), '编辑', () => this.edit(this.current))
        } else {
          this.shortcut($r('app.media.sftp_action_eye'), '预览', () => this.previewCurrent())
        }
        this.shortcut($r('app.media.sftp_action_download'), '下载', () => this.transfer([this.current]))
        this.shortcut($r('app.media.sftp_action_copy'), '复制', () => this.prepareMove(false))
      } else {
        if (this.current.dir && !isLink(this.current)) {
          this.shortcut($r('app.media.sftp_action_download'), '下载', () => this.folderTransfer(true))
        } else {
          this.shortcut($r('app.media.sftp_action_link'), '复制路径', () => this.copyText(joinPath(this.folder, this.current.name)))
        }
        this.shortcut($r('app.media.sftp_action_rename'), '重命名', () => this.prompt('重命名', this.current.name))
        this.shortcut($r('app.media.sftp_action_select'), '多选', () => { this.closeSheet(); this.select(this.current.name); })
      }
      this.shortcut($r('app.media.sftp_action_move'), '移动', () => this.prepareMove(true))
    }.width('100%')
    Column() {
      if (plain(this.current)) {
        this.actionLine($r('app.media.sftp_action_rename'), '重命名', () => this.prompt('重命名', this.current.name))
        this.rule()
        this.actionLine($r('app.media.sftp_action_select'), '多选', () => { this.closeSheet(); this.select(this.current.name); })
        this.rule()
        if (editable(this.current)) {
          this.actionLine($r('app.media.sftp_action_eye'), '只读预览', () => this.previewCurrent(), '日志 · HEX')
          this.rule()
        } else {
          if (this.isPicture()) {
            this.actionLine($r('app.media.sftp_action_eye'), '只读预览', () => {
              this.preview = joinPath(this.folder, this.current.name);
              this.closeSheet();
            }, '文本 · HEX')
            this.rule()
          }
          if (this.current.size <= EDIT_LIMIT) {
            this.actionLine($r('app.media.sftp_action_edit'), '以文本编辑', () => this.edit(this.current), 'UTF-8')
            this.rule()
          }
        }
      }
      this.actionLine($r('app.media.sftp_action_info'), '属性与权限', () => this.details(this.current), octal(this.current.mode))
    }.width('100%').backgroundColor('#192839').borderRadius(16).clip(true)
    Column() {
      if (!isLink(this.current)) {
        this.actionLine($r('app.media.sftp_action_link'), '复制完整路径', () => this.copyText(joinPath(this.folder, this.current.name)))
        this.rule()
      }
      this.actionLine($r('app.media.sftp_action_file'), '复制名称', () => this.copyText(this.current.name))
      if (!this.filesOnly) {
        this.rule()
        this.actionLine($r('app.media.sftp_action_terminal'), '插入终端路径', () => {
          this.closeSheet();
          this.insertPath(joinPath(this.folder, this.current.name));
        })
      }
    }.width('100%').backgroundColor('#192839').borderRadius(16).clip(true)
    if (!isLink(this.current)) {
      Column() {
        if (plain(this.current)) {
          this.actionLine($r('app.media.sftp_action_send'), '跨服务器传送', () => {
            const path = joinPath(this.folder, this.current.name);
            this.closeSheet();
            this.crossCopy(path, this.current.name, this.current.size);
          })
          this.rule()
          this.actionLine($r('app.media.sftp_action_clock'), '历史版本', () => {
            this.historyPath = joinPath(this.folder, this.current.name);
            this.closeSheet();
          }, '手动快照')
          this.rule()
        }
        this.actionLine($r('app.media.sftp_action_zip'), '压缩', () => this.compress(this.current), 'tar.gz')
        if (plain(this.current) && this.current.name.endsWith('.gz') && this.current.name.length > 3) {
          this.rule()
          this.actionLine($r('app.media.sftp_action_zip'), '解压一层', () => this.gunzip(this.current), 'gzip')
        }
      }.width('100%').backgroundColor('#192839').borderRadius(16).clip(true)
    }
    Column() {
      this.actionLine($r('app.media.sftp_action_trash'), isLink(this.current) ? '删除链接本身' : this.current.dir ? '删除文件夹' : '删除文件',
        () => this.reviewDelete([this.current]), '', true)
    }.width('100%').backgroundColor('#302331').borderRadius(16).clip(true)
  }

  @Builder
  private permissionRow(title: string, start: number) {
    Row({ space: 6 }) {
      Text(title).fontSize(14).fontColor(MUTED).layoutWeight(1)
      ForEach(['读', '写', '执行'], (name: string, index: number) => {
        Button(name).fontSize(13).height(34).layoutWeight(1).padding(0).borderRadius(9)
          .fontColor(this.modeValue() >= 0 && (this.modeValue() & (start >> index)) ? BG : MUTED)
          .backgroundColor(this.modeValue() >= 0 && (this.modeValue() & (start >> index)) ? BLUE : SURFACE)
          .enabled(this.modeValue() >= 0).onClick(() => this.flip(start >> index))
      }, (name: string) => name)
    }.width('100%')
  }

  @Builder
  private properties() {
    Text(joinPath(this.folder, this.current.name)).fontColor(BLUE).fontSize(14).copyOption(CopyOptions.LocalDevice)
    Text(`${unitSize(this.detail.size)}   ·   UID ${this.detail.uid}   ·   GID ${this.detail.gid}`).fontColor(INK).fontSize(13)
    Text(`修改时间：${this.detail.mtime > 0 ? new Date(this.detail.mtime * 1000).toLocaleString() : '未知'}`).fontColor(MUTED).fontSize(13)
    Text(`当前权限：${octal(this.detail.mode)}   ${symbolic(this.detail.mode)}`).fontColor(MUTED).fontSize(13)
    if (isLink(this.detail)) {
      Text(`链接目标：${this.detail.link || '不可读取'}`).fontSize(14).fontColor(GOLD).copyOption(CopyOptions.LocalDevice)
      Text('只显示链接本身的属性，不跟随链接修改权限。').fontColor(MUTED).fontSize(13)
      this.option('链接操作', () => this.menu(this.current))
    } else {
      this.permissionRow('所有者', 256)
      this.permissionRow('用户组', 32)
      this.permissionRow('其他', 4)
      Row({ space: 8 }) {
        TextInput({ text: this.modeText }).width(88).height(38).fontColor(INK).backgroundColor(SURFACE)
          .maxLength(4).type(InputType.Number).enableAutoFill(false).onChange((value: string) => { this.modeText = value; })
        Text(this.modeValue() < 0 ? '需 3–4 位八进制' : symbolic(this.modeValue())).fontSize(13).fontColor(MUTED).layoutWeight(1)
        this.fileKey('应用', () => this.chmod(), this.modeValue() >= 0 && this.modeValue() !== (this.detail.mode & 0xfff), BLUE)
      }.width('100%')
      Text('四位八进制首位为特殊权限；仅修改当前项。').fontSize(12).fontColor(MUTED)
    }
  }

  @Builder
  private content() {
    if (this.sheet === '文件操作') {
      this.actions()
    } else if (this.sheet === '属性与权限') {
      this.properties()
    } else if (this.sheet === '新建') {
      this.option('新建文件', () => this.prompt('新建文件', ''))
      this.option('新建文件夹', () => this.prompt('新建文件夹', ''))
    } else if (this.sheet === '收藏目录') {
      this.option(this.stars.includes(this.folder) ? '移除当前目录收藏' : '收藏当前目录', () => this.star(this.folder), GOLD)
      ForEach(this.stars, (path: string) => {
        Row({ space: 5 }) {
          Text(path).fontSize(14).fontColor(INK).layoutWeight(1).padding({ top: 12, bottom: 12 }).onClick(() => this.browse(path))
          this.fileKey('移除', () => this.star(path))
        }.width('100%')
      }, (path: string) => path)
      Text('按主机和账号保存在本机，最多 32 个目录。').fontSize(12).fontColor(MUTED)
    } else if (this.sheet === '排序与显示') {
      ForEach(SORTS, (label: string, index: number) => {
        this.option((this.sort === index ? '✓  ' : '') + label, () => {
          this.sort = index;
          this.refilter();
        }, this.sort === index ? BLUE : INK)
      }, (label: string) => label)
      Row({ space: 8 }) {
        this.fileKey('升序 ↑', () => { this.reverse = false; this.refilter(); }, true, !this.reverse ? BLUE : INK)
        this.fileKey('降序 ↓', () => { this.reverse = true; this.refilter(); }, true, this.reverse ? BLUE : INK)
        this.fileKey('完成', () => this.closeSheet())
      }.width('100%')
      Text('文件夹始终排在最前。').fontSize(12).fontColor(MUTED)
    } else if (this.sheet === '删除预览') {
      Text(`共 ${this.deletions.length} 项，含全部所列子项与隐藏项。只删除链接本身，不跟随。永久删除不可恢复。`)
        .fontColor(RED).fontSize(14)
      ForEach(this.deletions, (item: Removal) => {
        Text(`${item.directory ? '目录' : isLink(item.meta) ? '链接' : '文件'}   ${item.path}`).fontSize(13).fontColor(INK)
      }, (item: Removal) => item.path)
      this.option('继续确认删除…', () => this.confirmDelete(), RED)
    } else {
      if (this.sheet === '粘贴到此处') {
        Text(`${this.moving ? '移动' : '复制'}自 ${this.fileClip}`).fontSize(13).fontColor(MUTED)
      }
      if (this.sheet !== '前往目录') {
        Text(`目标目录：${this.folder} · 不覆盖同名项`).fontSize(13).fontColor(MUTED)
      }
      TextInput({ text: this.field, placeholder: this.sheet === '前往目录' ? '以 / 开头的绝对路径' : '输入名称' })
        .width('100%').height(44).fontSize(15).fontColor(INK).placeholderColor(MUTED).backgroundColor(SURFACE)
        .borderRadius(12).enableAutoFill(false).maxLength(this.sheet === '前往目录' ? 4096 : 255)
        .onChange((value: string) => { this.field = value; }).onSubmit(() => this.submit())
      Row({ space: 8 }) {
        this.fileKey('确认', () => this.submit(), !!this.field, BLUE)
        if (this.sheet === '前往目录' && this.folder) {
          this.fileKey('复制当前路径', () => this.copyText(this.folder))
        }
      }.width('100%')
    }
  }

  @Builder
  private fileOverlay() {
    Column() {}.width('100%').height('100%').backgroundColor('#A300050C').onClick(() => this.closeSheet())
    Column({ space: 12 }) {
      if (this.sheet === '文件操作') {
        this.actionHeader()
      } else {
        Row() {
          Text(this.sheet).layoutWeight(1).fontColor(INK).fontSize(18).fontWeight(FontWeight.Bold)
          this.fileKey('关闭', () => this.closeSheet())
        }.width('100%')
      }
      Scroll() {
        Column({ space: 10 }) {
          this.content()
          if (this.message) {
            Text(this.message).fontColor(this.failed ? RED : MUTED).fontSize(13)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').scrollBar(BarState.Auto).constraintSize({ maxHeight: '75%' })
    }.width('100%').constraintSize({ maxWidth: 580, maxHeight: '96%' }).padding({ top: 10, left: 14, right: 14, bottom: 14 }).backgroundColor('#101B29')
      .borderRadius({ topLeft: 25, topRight: 25 }).onClick(() => {})
      .transition(TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: 200, curve: Curve.EaseOut }))
  }

  @Builder
  private transferRow(item: TransferItem) {
    Column({ space: 6 }) {
      Row({ space: 10 }) {
        Text(item.download ? '↓ 下载' : '↑ 上传').fontColor(BLUE).fontSize(13)
        Text(item.remote).layoutWeight(1).fontColor(INK).fontSize(14).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(item.state).fontColor(item.error ? RED : MUTED).fontSize(12)
      }.width('100%')
      if (item.state === '传输中' || item.state === '已暂停' || item.state === '准备中') {
        Progress({ value: item.total ? Math.min(100, item.done / item.total * 100) : 0, total: 100,
          type: ProgressType.Linear }).width('100%').color(BLUE).backgroundColor(SURFACE)
        Text(`${unitSize(item.done)} / ${unitSize(item.total)}` + (item.speed > 0 ?
          ` · ${unitSize(Math.round(item.speed))}/s · 约 ${Math.ceil((item.total - item.done) / item.speed)} 秒` : ''))
          .fontSize(12).fontColor(MUTED)
      }
      if (item.error) { Text(item.error).fontColor(RED).fontSize(13) }
    }.alignItems(HorizontalAlign.Start).width('100%').padding({ top: 12, bottom: 12 })
  }

  @Builder
  private transferCenter() {
    Column({ space: 12 }) {
      Row() {
        Text('传输中心').layoutWeight(1).fontSize(19).fontWeight(FontWeight.Bold).fontColor(INK)
        this.fileKey('收起', () => { this.showQueue = false; })
      }.width('100%')
      Text(this.queue.running ? `第 ${this.queue.current + 1} / ${this.queue.items.length} 项 · 返回不影响传输` : this.queue.summary)
        .fontSize(14).fontColor(BLUE).width('100%')
      List() {
        ForEach(this.queue.items, (item: TransferItem) => {
          ListItem() { this.transferRow(item) }
        }, (item: TransferItem, index: number) => `${index}:${item.remote}`)
      }.width('100%').layoutWeight(1).divider({ strokeWidth: 1, color: SURFACE })
      if (!this.queue.running && this.queue.items.some((item: TransferItem) => !item.overwrite && item.state !== '已完成')) {
        Text('续传将逐字节核对已有内容。请勿更换源文件或本地保存位置。').fontColor(GOLD).fontSize(12)
        Row({ space: 8 }) {
          this.fileKey('校验并重试', () => {
            this.getUIContext().showAlertDialog({ title: '恢复未完成的任务？',
              message: `服务器：${this.server}\n将使用列表中的路径，校验已有内容后继续。请先核对原文件与系统授权。`,
              primaryButton: { value: '取消', action: () => {} },
              secondaryButton: { value: '继续', action: () => { if (this.active && !this.busy) this.queue.retry(); } }
            });
          }, !this.busy, BLUE)
          this.fileKey('清除记录', () => { this.queue.forget(); if (!this.queue.items.length) this.showQueue = false; }, !this.busy)
        }
      }
      if (this.queue.recoveryNotice) { Text(this.queue.recoveryNotice).fontSize(12).fontColor(GOLD) }
      if (this.queue.running && this.queue.current >= 0) {
        Row({ space: 12 }) {
          if (this.queue.items[this.queue.current].state === '已暂停') {
            this.fileKey('继续传输', () => this.queue.control(0), true, BLUE)
          } else {
            this.fileKey('暂停', () => this.queue.control(1), this.queue.items[this.queue.current].state === '传输中')
          }
          this.fileKey('取消本批', () => {
            this.getUIContext().showAlertDialog({ title: '停止本批传输？', message: '已完成的文件会保留，当前文件可能不完整。',
              primaryButton: { value: '继续', action: () => {} },
              secondaryButton: { value: '停止', action: () => this.queue.control(2) } });
          }, true, RED)
        }
      }
    }.width('100%').height('100%').padding(14).backgroundColor(BG)
  }

  @Builder
  private remotePane() {
      Column({ space: 8 }) {
        if (this.queue.items.length) {
          Row() {
            Text(this.queue.running ? (this.queue.isolated ? '独立传输中 · 可以浏览目录' : '传输中 · 可返回终端或主机列表') : this.queue.summary)
              .fontColor(BLUE).fontSize(13).layoutWeight(1)
            this.fileKey('传输中心', () => { this.showQueue = true; })
          }.width('100%')
        }
        Column({ space: 7 }) {
          this.nav()
        }.width('100%').enabled(!this.busy && (!this.queue.running || this.queue.isolated))
        if (this.busy || this.message) {
          Row({ space: 8 }) {
            if (this.busy) { LoadingProgress().width(18).height(18).color(BLUE) }
            Text(this.message).layoutWeight(1).fontSize(13).fontColor(this.failed ? RED : MUTED).maxLines(3)
            if (this.busy && this.plan) {
              this.fileKey('停止', () => { if (this.plan) this.plan.stopped = true; }, true, RED)
            }
            if (this.busy && this.treePlan) {
              this.fileKey('取消扫描', () => { if (this.treePlan) this.treePlan.stopped = true; }, true, RED)
            }
          }.width('100%')
        }
        Stack() {
          List({ scroller: this.scroll }) {
            ForEach(this.visibleItems, (item: FileEntry) => {
              ListItem() { this.entry(item) }
            }, (item: FileEntry) => this.folder + ':' + JSON.stringify(item))
          }.width('100%').height('100%').enabled(!this.busy && (!this.queue.running || this.queue.isolated)).divider({ strokeWidth: 1, color: '#1B2B3E' })
          if (!this.visibleItems.length && !this.busy) {
            Text(this.query ? '没有匹配项' : this.items.length ? '仅有隐藏文件' : this.folder ? '空目录' : '无法打开目录，请重试或指定路径')
              .fontSize(14).fontColor(MUTED)
          }
        }.width('100%').layoutWeight(1)
        Column() {
          this.fileToolbar()
        }.padding({ top: 5, bottom: 3 }).width('100%').enabled(!!this.folder && !this.busy && !this.queue.running)
      }.layoutWeight(1).height('100%').padding({ top: 5, left: 12, right: 12, bottom: 6 })
        .enabled(!this.sheet && !this.showQueue && !this.preview && !this.imagePath)
        .visibility(this.showLocal && !this.paired ? Visibility.None : Visibility.Visible)
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Row() {
        if (this.showLocal) {
          SftpLocal({ folder: this.folder, server: this.server, files: this.picked,
            disabled: this.busy || this.queue.running || !!this.sheet || !this.folder,
            change: (files: PickedDocument[]) => { this.picked = files; },
            close: () => { this.showLocal = false; },
            submit: (batch: TransferItem[]) => {
              if (!this.active || this.queue.running || this.busy || this.sheet) return;
              this.showLocal = false;
              this.showQueue = true;
              this.queue.run(batch);
            } })
            .layoutWeight(1).height('100%').enabled(!this.sheet && !this.showQueue && !this.preview && !this.imagePath)
        }
        this.remotePane()
      }.width('100%').height('100%').enabled(!this.analysis && !this.syncMode && !this.historyPath).onAreaChange((_old, area) => { this.paired = Number(area.width) >= 740; })
      if (this.historyPath) {
        SftpHistory({ channel: this.channel, path: this.historyPath,
          onReading: (reading: boolean) => { this.busy = reading; this.onBusy(reading); },
          onExit: () => { if (!this.busy) { this.historyPath = ''; this.browse(this.folder || '.'); } } })
          .width('100%').height('100%')
      }
      if (this.syncMode) {
        SftpSyncPreview({ channel: this.channel, folder: this.folder, server: this.server, queue: this.queue,
          onStarted: () => { this.syncMode = false; this.showQueue = true; },
          onReading: (reading: boolean) => { this.busy = reading; this.onBusy(reading); },
          onExit: () => { if (!this.busy) this.syncMode = false; } })
          .width('100%').height('100%')
      }
      if (this.analysis) {
        SftpAnalysis({ channel: this.channel, folder: this.folder,
          onReading: (reading: boolean) => { this.busy = reading; this.onBusy(reading); },
          onExit: (path: string) => {
            if (this.busy) return;
            this.analysis = false;
            if (path) this.browse(path);
          } })
          .width('100%').height('100%')
      }
      if (this.sheet) { this.fileOverlay() }
      if (this.showQueue) { this.transferCenter() }
      if (this.imagePath) {
        SftpImage({ channel: this.channel, path: this.imagePath,
          onReading: (reading: boolean) => { this.busy = reading; this.onBusy(reading); },
          onExit: () => { this.imagePath = ''; } })
          .width('100%').height('100%')
      }
      if (this.preview) {
        SftpPreview({ channel: this.channel, path: this.preview, activePage: this.activePage,
          onReading: (reading: boolean) => { this.busy = reading; this.onBusy(reading); },
          onExit: () => { if (!this.busy) this.preview = ''; } })
          .width('100%').height('100%')
      }
    }.width('100%').height('100%').backgroundColor(BG)
  }
}
