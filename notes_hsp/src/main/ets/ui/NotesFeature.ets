import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { mediaquery, uiMaterial } from '@kit.ArkUI';
import { NotesSdk } from '../api/NotesSdk';
import { Note, NoteMeta, countChars, deriveTitle, formatTime } from '../model/Note';
import { NoteCard } from './NoteCard';
import { EditorToolbar } from './EditorToolbar';
import { MarkdownEditor } from './MarkdownEditor';
import { EditorSession } from '../model/EditorSession';
import { exportMarkdown } from '../data/NoteExport';
import { SearchService, SearchHit } from '../data/SearchService';
import { runTransfer } from '../api/NoteTransferService';
import { LibraryActions } from './LibraryActions';
import { TrashUndoBar } from './TrashUndoBar';
import { NotesTheme } from './NotesTheme';

/**
 * Markdown 笔记的完整功能组件。
 *
 * 宿主 HAP 只负责：路由壳、壁纸、顶部状态栏/底部安全区；
 * 列表、编辑器、预览、删除确认、自动保存、本地仓库全部在这里（HSP 内）。
 */
@ComponentV2
export struct NotesFeature {
  /** 列表页返回宿主（编辑器内部返回列表，不调用它）。 */
  @Event onBack: () => void = () => {};
  /** 宿主底部安全区（px 字符串），由 HAP 的 SafeArea 计算后传入。 */
  @Param safeBottom: string = '0px';
  /** 宿主当前全局光感档位（0=关闭 1=柔和 2=标准 3=精致），由 HAP 传入。 */
  @Param lightSense: number = NotesTheme.LEVEL_EXQUISITE;

  @Param headerHidden: boolean = false;
  @Event onListScroll: (dy: number, state: ScrollState, position: number) => void = () => {};
  private bodyScroller: Scroller = new Scroller();
  @Local isDark: boolean = false;
  @Local mode: string = 'list';
  @Local notes: NoteMeta[] = [];
  @Local query: string = '';
  @Local sort: string = 'updated';
  @Local tags: string[] = [];
  @Local tag: string = '';
  @Local pinnedOnly: boolean = false;
  @Local trash: boolean = false;
  @Local undoId: string = '';
  @Local editingTags: string = '';
  @Local tagInput: string = '';
  @Local transferring: boolean = false;
  @Local panel: string = '';
  @Local initialQuery: string = '';
  @Local results: NoteMeta[] = [];
  @Local searching: boolean = false;
  @Local skipped: number = 0;
  private searchService: SearchService = new SearchService();
  private snippets: Map<string, string> = new Map<string, string>();
  private inBody: Set<string> = new Set<string>();
  private listPosition: number = 0;
  private restorePosition: boolean = false;
  @Local loadError: string = '';
  @Local initialized: boolean = false;

  @Local session: EditorSession = new EditorSession(new Note(), true);
  @Local showPreview: boolean = false;
  @Event bindNavigation: (back: () => boolean, hide: () => void) => void = () => {};
  private themeMq: mediaquery.MediaQueryListener | null = null;
  private exporting: boolean = false;

  aboutToAppear(): void {
    this.initTheme();
    this.initSdk();
    this.bindNavigation((): boolean => {
      return this.consumeBack();
    }, () => this.flushOnHide());
  }

  private flushOnHide(): void {
    if (this.mode === 'editor' && !this.session.failed) {
      this.saveDraft(true);
    }
  }

  aboutToDisappear(): void {
    this.searchService.cancel();
    this.themeMq?.off('change');
    this.themeMq = null;
    this.flushOnHide();
    this.session.cancel();
    this.bindNavigation(() => false, () => {});
  }

  private initTheme(): void {
    try {
      // HarmonyOS 的深色模式媒体特征是 (dark-mode: true)；
      // 旧的 (display-mode: dark) 是 PWA 显示模式，不能用于判断深浅色。
      this.themeMq = this.getUIContext().getMediaQuery().matchMediaSync('(dark-mode: true)');
      this.isDark = this.themeMq.matches;
      this.themeMq.on('change', (event: mediaquery.MediaQueryResult) => {
        this.isDark = event.matches;
      });
    } catch (e) {
      this.isDark = false;
    }
  }

  private initSdk(): void {
    try {
      const context = this.getUIContext().getHostContext();
      if (!context) {
        throw new Error('UIAbilityContext is unavailable');
      }
      NotesSdk.init(context as common.UIAbilityContext);
      this.initialized = true;
      this.loadError = '';
      this.refreshNotes();
    } catch (e) {
      this.initialized = false;
      this.loadError = '笔记仓库初始化失败';
      console.error(`NotesFeature init failed: ${JSON.stringify(e)}`);
    }
  }

  private refreshNotes(): void {
    if (!this.initialized) {
      return;
    }
    try {
      this.tags = NotesSdk.listTags();
      if (this.tag && !this.tags.includes(this.tag)) {
        this.tag = '';
      }
      this.notes = this.trash ? NotesSdk.listTrash() : NotesSdk.list(this.sort, this.tag, this.pinnedOnly);
      this.loadError = '';
      this.search();
    } catch (e) {
      console.error(`NotesFeature refresh failed: ${JSON.stringify(e)}`);
      this.loadError = '读取笔记失败';
    }
  }

  private search(): void {
    this.searchService.cancel();
    this.snippets.clear();
    this.inBody.clear();
    this.skipped = 0;
    this.searching = !this.trash && this.query.trim().length > 0;
    if (!this.searching) {
      this.results = this.notes;
      return;
    }
    this.results = [];
    this.searchService.search(this.notes, this.query.trim(),
      (id: string): Promise<string | null> => NotesSdk.readForSearch(id),
      (hits: SearchHit[], done: boolean, failed: number) => {
        this.skipped = failed;
        this.searching = !done;
        this.results = hits.map((hit: SearchHit): NoteMeta => {
          this.snippets.set(hit.id, hit.snippet);
          if (hit.offset >= 0) {
            this.inBody.add(hit.id);
          }
          return hit.note;
        });
      });
  }

  private setFilter(tag: string, pinned: boolean): void {
    this.tag = tag;
    this.pinnedOnly = pinned;
    this.restorePosition = false;
    this.refreshNotes();
  }

  private changeTrash(value: boolean): void {
    this.trash = value;
    this.undoId = '';
    this.refreshNotes();
  }

  private updateNote(id: string, action: string): void {
    try {
      if (action === 'pin' || action === 'unpin') {
        NotesSdk.setPinned(id, action === 'pin');
      } else if (action === 'tags') {
        NotesSdk.setTags(id, this.tagInput.split(/[,，、\s]+/).filter((word: string) => word.length > 0));
        this.editingTags = '';
      } else if (action === 'trash') {
        NotesSdk.trash(id);
        this.undoId = id;
      } else if (action === 'restore') {
        NotesSdk.restore(id);
        this.undoId = '';
        this.toast('已恢复到笔记列表');
      } else if (action === 'purge') {
        NotesSdk.purge(id);
        this.toast('已彻底删除');
      }
      this.refreshNotes();
    } catch (e) {
      this.toast('操作失败，请检查存储空间后重试');
    }
  }

  private confirmPurge(item: NoteMeta): void {
    this.getUIContext().showAlertDialog({
      title: '彻底删除这篇笔记？', message: '“' + item.title + '”将永久删除，此操作不可撤销。',
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: { value: '彻底删除', fontColor: NotesTheme.DANGER,
        action: (): void => this.updateNote(item.id, 'purge') }
    });
  }

  private async transfer(action: string): Promise<void> {
    if (this.transferring) {
      return;
    }
    this.transferring = true;
    this.searchService.cancel();
    try {
      const report = await runTransfer(this.getUIContext(), action);
      if (report) {
        if (action !== 'backup') {
          this.tag = '';
          this.query = '';
          this.pinnedOnly = false;
        }
        this.getUIContext().showAlertDialog({
          title: action === 'backup' ? '备份结果' : (action === 'restore' ? '恢复结果' : '导入结果'),
          message: report, confirm: { value: '知道了', action: (): void => {} }
        });
      }
    } catch (e) {
      this.toast('文件操作未完成，请检查文件或存储空间');
    } finally {
      this.transferring = false;
      this.refreshNotes();
    }
  }

  private saveStateText(): string {
    if (this.session.failed) {
      return '保存失败 · 点此重试';
    }
    if (this.session.dirty) {
      return '待保存';
    }
    return this.session.savedAt ? '已保存 · ' + formatTime(this.session.savedAt) : '输入后自动保存';
  }

  private consumeBack(): boolean {
    if (this.transferring) {
      return true;
    }
    if (this.editingTags) {
      this.editingTags = '';
    } else if (this.panel) {
      this.panel = '';
    } else if (this.mode === 'editor') {
      this.backToList();
    } else if (this.trash) {
      this.changeTrash(false);
    } else {
      return false;
    }
    return true;
  }

  private handleBack(): void {
    if (!this.consumeBack()) {
      this.onBack();
    }
  }

  private backToList(): void {
    if (this.saveDraft(true)) {
      this.leaveEditor();
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '笔记尚未保存',
      message: '可重试保存，或将当前原文导出后再决定是否放弃修改。',
      buttons: [
        { value: '重试', action: (): void => { this.backToList(); } },
        { value: '导出草稿', action: (): void => { this.exportDraft(); } },
        { value: '放弃修改', fontColor: NotesTheme.DANGER, action: (): void => { this.confirmDiscard(); } }
      ]
    });
  }

  private confirmDiscard(): void {
    this.getUIContext().showAlertDialog({
      title: '放弃未保存的修改？', message: '已保存的版本将保留。',
      primaryButton: { value: '继续编辑', action: (): void => {} },
      secondaryButton: { value: '放弃修改', fontColor: NotesTheme.DANGER, action: (): void => this.leaveEditor() }
    });
  }

  private leaveEditor(): void {
    this.onListScroll(0, ScrollState.Idle, 0);
    this.session.cancel();
    this.mode = 'list';
    this.panel = '';
    this.initialQuery = '';
    this.restorePosition = true;
    this.showPreview = false;
    this.refreshNotes();
    this.session = new EditorSession(new Note(), true);
  }

  private newNote(): void {
    if (!this.initialized) {
      this.initSdk();
    }
    if (!this.initialized) {
      this.toast(this.loadError.length > 0 ? this.loadError : '笔记仓库未初始化');
      return;
    }
    this.searchService.cancel();
    this.undoId = '';
    this.listPosition = 0;
    this.session = new EditorSession(NotesSdk.createDraft(), true);
    this.showPreview = false;
    this.mode = 'editor';
  }

  private openNote(id: string): void {
    if (!this.initialized) {
      this.toast(this.loadError.length > 0 ? this.loadError : '笔记仓库未初始化');
      return;
    }
    try {
      const note: Note | null = NotesSdk.load(id);
      if (note === null) {
        this.toast('笔记不存在或已被删除');
        this.refreshNotes();
        return;
      }
      this.searchService.cancel();
      this.undoId = '';
      this.listPosition = this.bodyScroller.currentOffset().yOffset;
      this.initialQuery = (this.inBody.has(id) || (this.query.trim() && note.content.toLowerCase().includes(this.query.trim().toLowerCase()))) ? this.query.trim() : '';
      this.panel = this.initialQuery ? 'find' : '';
      this.session = new EditorSession(note, false);
      this.showPreview = false;
      this.mode = 'editor';
    } catch (e) {
      console.error(`NotesFeature open failed: ${JSON.stringify(e)}`);
      this.toast('打开笔记失败');
    }
  }

  private saveDraft(silent: boolean): boolean {
    const changed = this.session.dirty;
    const ok = this.session.flush((snapshot: Note): Note => NotesSdk.save(snapshot));
    if (!silent) {
      this.toast(!ok ? '保存失败，请重试' : (changed ? '已保存' : '没有待保存的修改'));
    }
    return ok;
  }

  private async exportDraft(): Promise<void> {
    if (this.exporting) {
      return;
    }
    this.exporting = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (await exportMarkdown(context, this.session.title, this.session.content)) {
        this.toast('已导出 Markdown');
      }
    } catch (e) {
      this.toast('导出未完成，原文仍保留在编辑器中');
    } finally {
      this.exporting = false;
    }
  }

  /**
   * 删除确认使用官方 AlertDialog + systemMaterial。
   * 弹窗是官方支持沉浸光感的容器；内容区自绘控件不能直接用 systemMaterial。
   */
  private showDeleteDialog(): void {
    let material: uiMaterial.ImmersiveMaterial | undefined = undefined;
    try {
      // API 26 才提供 ImmersiveMaterial；旧系统直接使用普通 AlertDialog。
      if (deviceInfo.sdkApiVersion >= 26) {
        const materialInfo: uiMaterial.MaterialInfo = uiMaterial.getMaterialInfo();
        if (materialInfo.state !== uiMaterial.MaterialState.DISABLE) {
          material = new uiMaterial.ImmersiveMaterial({
            style: uiMaterial.ImmersiveStyle.THICK,
            colorInvert: true,
            applyShadow: true,
            interactive: true
          });
        }
      }
    } catch (e) {
      material = undefined;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '移入回收站？',
        message: '笔记可在回收站中恢复。空白新草稿将直接关闭。',
        autoCancel: true,
        systemMaterial: material,
        primaryButton: {
          value: '取消',
          action: (): void => {}
        },
        secondaryButton: {
          value: '移入回收站',
          fontColor: NotesTheme.DANGER,
          action: (): void => {
            this.confirmDeleteAction();
          }
        }
      });
    } catch (e) {
      console.error(`NotesFeature showAlertDialog failed: ${JSON.stringify(e)}`);
      this.toast('删除确认弹窗打开失败');
    }
  }

  private confirmDeleteAction(): void {
    try {
      if (!this.saveDraft(true)) {
        this.toast('保存失败，已保留当前草稿');
        return;
      }
      if (!this.session.isNew) {
        NotesSdk.trash(this.session.id);
        this.undoId = this.session.id;
      }
      this.leaveEditor();
    } catch (e) {
      console.error(`NotesFeature delete failed: ${JSON.stringify(e)}`);
      this.toast('删除失败，请重试');
    }
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({
        message: message,
        duration: 1600
      });
    } catch (e) {
      console.error(`NotesFeature toast failed: ${JSON.stringify(e)}`);
    }
  }

  @Builder
  private backButton(): void {
    Stack() {
      Image($r('app.media.back_arrow'))
        .width(20)
        .height(20)
        .objectFit(ImageFit.Contain)
        .fillColor($r('sys.color.font_primary'))
    }
    .width(44)
    .height(44)
    .borderRadius(22)
    .clip(true)
    .backgroundColor(NotesTheme.cardBase(this.isDark, this.lightSense))
    .backgroundBlurStyle(NotesTheme.cardBlurStyle(this.lightSense), { colorMode: ThemeColorMode.SYSTEM })
    .border({
      width: 1,
      color: NotesTheme.cardBorder(this.isDark)
    })
    .shadow({
      radius: 8,
      color: NotesTheme.cardShadow(this.isDark, this.lightSense),
      offsetX: 0,
      offsetY: 2
    })
    .accessibilityText('返回')
    .onClick(() => {
      this.handleBack();
    })
  }

  @Builder
  private addButton(): void {
    Stack() {
      Text('+')
        .fontSize(26)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_on_primary'))
    }
    .width(44)
    .height(44)
    .borderRadius(22)
    .backgroundColor(NotesTheme.ACCENT)
    .shadow({ radius: 10, color: 'rgba(10,89,247,0.35)', offsetX: 0, offsetY: 4 })
    .accessibilityText('新建笔记')
    .onClick(() => {
      this.newNote();
    })
  }

  @Builder
  private header(): void {
    Row({ space: 12 }) {
      this.backButton()
      Column({ space: 2 }) {
        Text(this.mode === 'list' ? (this.trash ? '回收站' : 'Markdown 笔记') : (this.showPreview ? '阅读预览' : '写笔记'))
          .fontSize(this.mode === 'list' ? 22 : 18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.font_emphasize'))
          .textShadow(NotesTheme.textShadow(this.isDark))
          .maxLines(1)
          .ellipsisMode(EllipsisMode.END)
        Text(this.mode === 'list' ? `共 ${this.notes.length} 篇 · 本地保存`
          : this.saveStateText() + ' · ' + countChars(this.session.content) + ' 字')
          .fontSize(12)
          .fontColor(this.session.failed ? NotesTheme.DANGER : NotesTheme.secondaryText(this.isDark))
          .onClick(() => {
            if (this.session.failed) {
              this.saveDraft(false);
            }
          })
          .textShadow(NotesTheme.textShadow(this.isDark))
          .maxLines(1)
          .ellipsisMode(EllipsisMode.END)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.mode === 'list') {
        if (!this.trash) {
          this.addButton()
          LibraryActions({
            isDark: this.isDark, lightSense: this.lightSense, sort: this.sort,
            onSort: (key: string) => { this.sort = key; this.refreshNotes(); },
            onTransfer: (action: string) => { this.transfer(action); },
            onTrash: () => this.changeTrash(true)
          })
        }
      } else {
        EditorToolbar({
          showPreview: this.showPreview,
          isDark: this.isDark,
          lightSense: this.lightSense,
          onTogglePreview: (value: boolean) => {
            this.onListScroll(0, ScrollState.Idle, 0);
            this.panel = '';
            this.showPreview = value;
          },
          onPanel: (panel: string) => { this.showPreview = false; this.initialQuery = ''; this.panel = panel; },
          onSave: (): void => { this.saveDraft(false); },
          onExport: (): void => { this.exportDraft(); },
          onDelete: (): void => { this.showDeleteDialog(); }
        })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private searchRow(): void {
    TextInput({ text: this.query, placeholder: '搜索标题或正文' })
      .width('100%')
      .height(42)
      .fontSize(14)
      .fontColor($r('sys.color.font_primary'))
      .placeholderColor(NotesTheme.secondaryText(this.isDark))
      .caretColor(NotesTheme.ACCENT)
      .backgroundColor(NotesTheme.inputBg(this.isDark))
      .backdropBlur(NotesTheme.inputBlur(this.lightSense))
      .border({
        width: 1,
        color: NotesTheme.inputBorder(this.isDark)
      })
      .borderRadius(NotesTheme.inputRadius())
      .padding({ left: 14, right: 14 })
      .onChange((value: string): void => {
        this.query = value;
        this.search();
      })
  }

  @Builder
  private emptyState(): void {
    Column({ space: 12 }) {
      Stack() {
        Text('M↓')
          .fontSize(30)
          .fontWeight(FontWeight.Bold)
          .fontColor(NotesTheme.ACCENT)
      }
      .width(72)
      .height(72)
      .borderRadius(22)
      .backgroundColor(NotesTheme.chipBase(this.isDark, this.lightSense))
      .backdropBlur(NotesTheme.inputBlur(this.lightSense))
      .border({
        width: 1,
        color: NotesTheme.inputBorder(this.isDark)
      })

      Text(this.loadError.length > 0 ? this.loadError
        : (this.query.trim().length > 0 ? '没有匹配的笔记' : '还没有笔记'))
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))

      Text(this.loadError.length > 0 ? '请检查设备存储空间后重试'
        : (this.query.trim().length > 0 ? '换个关键词试试' : '用 Markdown 记下第一个想法'))
        .fontSize(13)
        .fontColor(NotesTheme.secondaryText(this.isDark))
        .textAlign(TextAlign.Center)

      Button(this.loadError.length > 0 ? '重试' : (this.query.trim().length > 0 ? '清空搜索' : '写第一篇'))
        .fontSize(14)
        .fontColor(Color.White)
        .height(38)
        .padding({ left: 20, right: 20 })
        .borderRadius(19)
        .backgroundColor(NotesTheme.ACCENT)
        .onClick(() => {
          if (this.loadError.length > 0) {
            this.initSdk();
          } else if (this.query.trim().length > 0) {
            this.query = '';
            this.search();
          } else {
            this.newNote();
          }
        })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .padding({ bottom: 60 })
  }

  @Builder
  private tagSheet() {
    Column({ space: 16 }) {
      Text('编辑标签').fontWeight(FontWeight.Bold).fontSize(20)
      TextInput({ text: this.tagInput, placeholder: '工作，灵感，待读' })
        .height(48).maxLength(240).onChange((value: string) => { this.tagInput = value; })
      Text('用逗号或空格分隔，留空移除全部标签').fontSize(13).fontColor($r('sys.color.font_secondary'))
      Row({ space: 12 }) {
        Button('取消').layoutWeight(1).backgroundColor(NotesTheme.inputBg(this.isDark))
          .fontColor($r('sys.color.font_primary')).onClick(() => { this.editingTags = ''; })
        Button('保存标签').layoutWeight(1).onClick(() => this.updateNote(this.editingTags, 'tags'))
      }.width('100%')
    }.padding(24).width('100%')
  }

  @Builder
  private filters() {
    Scroll() {
      Row({ space: 8 }) {
        Button('全部').height(36).fontSize(14)
          .backgroundColor(!this.pinnedOnly && !this.tag ? NotesTheme.ACCENT : NotesTheme.inputBg(this.isDark))
          .fontColor(!this.pinnedOnly && !this.tag ? Color.White : $r('sys.color.font_primary'))
          .onClick(() => this.setFilter('', false))
        Button('置顶').height(36).fontSize(14)
          .backgroundColor(this.pinnedOnly ? NotesTheme.ACCENT : NotesTheme.inputBg(this.isDark))
          .fontColor(this.pinnedOnly ? Color.White : $r('sys.color.font_primary'))
          .onClick(() => this.setFilter('', true))
        ForEach(this.tags, (name: string) => {
          Button('# ' + name).height(36).fontSize(14)
            .backgroundColor(this.tag === name ? NotesTheme.ACCENT : NotesTheme.inputBg(this.isDark))
            .fontColor(this.tag === name ? Color.White : $r('sys.color.font_primary'))
            .onClick(() => this.setFilter(name, false))
        }, (name: string) => name)
      }
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
  }

  @Builder
  private listView(): void {
    Column({ space: 12 }) {
      if (!this.trash) {
        this.searchRow()
        this.filters()
      }
      if (this.undoId) {
        TrashUndoBar({ noteId: this.undoId, isDark: this.isDark,
          onUndo: (id: string) => this.updateNote(id, 'restore'), onDismiss: () => { this.undoId = ''; } })
      }
      if (this.searching || this.skipped > 0) {
        Text(this.searching ? '正在检索正文…' : '有 ' + this.skipped + ' 篇读取失败')
          .fontSize(13).fontColor($r('sys.color.font_secondary'))
      }
      if (this.results.length === 0) {
        if (this.trash || this.searching || (this.pinnedOnly && !this.notes.length)) {
          Text(this.trash ? '回收站是空的' : (this.searching ? '' : '暂无置顶笔记'))
            .layoutWeight(1).fontSize(16).fontColor($r('sys.color.font_secondary'))
        } else {
          this.emptyState()
        }
      } else {
        List({ space: 10, scroller: this.bodyScroller }) {
          ForEach(this.results, (item: NoteMeta) => {
            ListItem() {
              NoteCard({
                note: item,
                isDark: this.isDark,
                lightSense: this.lightSense,
                hitSnippet: this.snippets.get(item.id) ?? '',
                onOpen: (): void => { if (!this.trash) { this.openNote(item.id); } },
                onPin: () => this.updateNote(item.id, item.pinnedAt ? 'unpin' : 'pin'),
                onEditTags: () => { this.tagInput = item.tags.join('，'); this.editingTags = item.id; },
                onTrash: () => this.updateNote(item.id, 'trash'),
                onRestore: () => this.updateNote(item.id, 'restore'),
                onPurge: () => this.confirmPurge(item)
              })
            }
          }, (item: NoteMeta) => JSON.stringify([item.id, item.updatedAt, item.pinnedAt, item.deletedAt, item.tags, this.snippets.get(item.id)]))
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
        .onAreaChange(() => {
          if (this.restorePosition && !this.searching) {
            this.restorePosition = false;
            this.bodyScroller.scrollTo({ xOffset: 0, yOffset: this.listPosition });
          }
        })
        .onDidScroll((dy: number, state: ScrollState) => {
          this.onListScroll(dy, state, this.bodyScroller.currentOffset().yOffset);
        })
        .onReachStart(() => this.onListScroll(0, ScrollState.Idle, 0))
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private editorView(): void {
    Column() {
      if (!this.showPreview) {
        TextInput({ text: this.session.title, placeholder: this.session.content.trim() ?
          deriveTitle(this.session.content) : '标题（可选）' })
          .width('100%').height(52).fontSize(20).fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.font_primary')).placeholderColor(NotesTheme.secondaryText(this.isDark))
          .caretColor(NotesTheme.ACCENT).backgroundColor(Color.Transparent)
          .padding({ left: 16, right: 16 }).maxLength(60)
          .onChange((value: string): void => {
            this.session.change(value, this.session.content, () => { this.saveDraft(true); });
          })
        Divider().color(NotesTheme.cardBorder(this.isDark)).width('92%')
      }
      MarkdownEditor({
        text: this.session.content,
        preview: this.showPreview,
        onPreviewScroll: (dy: number, state: ScrollState, position: number) => {
          if (this.mode === 'editor' && this.showPreview) {
            this.onListScroll(dy, state, position);
          }
        },
        panel: this.panel,
        initialQuery: this.initialQuery,
        onClosePanel: () => { this.panel = ''; },
        isDark: this.isDark,
        lightSense: this.lightSense,
        onTextChange: (value: string): void => {
          this.session.change(this.session.title, value, () => { this.saveDraft(true); });
        }
      })
        .width('100%')
        .layoutWeight(1)
    }
    .width('100%').layoutWeight(1)
    .backgroundColor(NotesTheme.previewBase(this.isDark, this.lightSense))
    .backgroundBlurStyle(NotesTheme.cardBlurStyle(this.lightSense), { colorMode: ThemeColorMode.SYSTEM })
    .borderRadius(NotesTheme.cardRadius()).clip(true)
    .border({ width: 1, color: NotesTheme.cardBorder(this.isDark) })
  }

  build() {
    Stack() {
      Column({ space: 12 }) {
        if (!this.headerHidden || (this.mode === 'list' ? (this.trash || this.results.length === 0) : !this.showPreview)) {
          Column() {
            this.header()
          }
          .width('100%')
          .transition(TransitionEffect.translate({ y: '-100%' }).combine(TransitionEffect.OPACITY))
        }
        if (this.mode === 'list') {
          this.listView()
        } else {
          this.editorView()
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: this.safeBottom })
      .enabled(!this.transferring)
      .bindSheet(this.editingTags.length > 0, this.tagSheet(), {
        height: SheetSize.FIT_CONTENT, showClose: false, onDisappear: () => { this.editingTags = ''; }
      })
      if (this.transferring) {
        LoadingProgress().width(52).height(52)
      }
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.Center)
    .backgroundColor(Color.Transparent)
  }
}
