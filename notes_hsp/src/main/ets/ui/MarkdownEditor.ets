import { KeyboardAvoidMode } from '@kit.ArkUI';
import { continueList, EditHistory, EditState, FormatAction, formatMarkdown, hasComposition } from '../model/MarkdownEditing';
import { NotesMarkdownPreview } from './NotesMarkdownPreview';
import { NotesTheme } from './NotesTheme';
import { EditorPanel } from './EditorPanel';

@ComponentV2
export struct MarkdownEditor {
  @Param text: string = '';
  @Param isDark: boolean = false;
  @Param lightSense: number = NotesTheme.LEVEL_EXQUISITE;
  @Param preview: boolean = false;
  @Param panel: string = '';
  @Param initialQuery: string = '';
  @Event onClosePanel: () => void = () => {};
  @Event onPreviewScroll: (dy: number, state: ScrollState, position: number) => void = () => {};
  private previewScroll: Scroller = new Scroller();
  @Event onTextChange: (value: string) => void = () => {};

  @Local focused: boolean = false;
  @Local composing: boolean = false;
  @Local canUndo: boolean = false;
  @Local canRedo: boolean = false;
  @Local content: string = '';
  private fieldId: string = `markdown-body-${Date.now()}-${Math.random()}`;
  private controller: TextAreaController = new TextAreaController();
  private history: EditHistory = new EditHistory();
  private current: EditState = new EditState('', 0, 0);
  private restoreTimer: number = -1;
  private resumeEditing: boolean = false;

  private previousMode: KeyboardAvoidMode = KeyboardAvoidMode.OFFSET;

  aboutToAppear(): void {
    const ui = this.getUIContext();
    this.previousMode = ui.getKeyboardAvoidMode();
    ui.setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    this.resetText();
  }

  aboutToDisappear(): void {
    this.getUIContext().setKeyboardAvoidMode(this.previousMode);
    this.cancelRestore();
  }

  @Monitor('text')
  resetText(): void {
    // 父组件回传自身编辑结果时，不能重置选区或撤销栈。
    if (this.text !== this.content) {
      this.cancelRestore();
      this.history = new EditHistory();
      this.canUndo = false;
      this.canRedo = false;
      this.composing = false;
      this.content = this.text;
      this.current = new EditState(this.text, 0, 0);
    }
  }

  @Monitor('preview')
  switchMode(): void {
    if (this.preview) {
      this.cancelRestore();
      this.resumeEditing = this.focused;
      this.controller.stopEditing();
      this.focused = false;
      this.composing = false;
    } else if (this.resumeEditing) {
      this.restoreSelection(true);
    }
  }

  private cancelRestore(): void {
    if (this.restoreTimer >= 0) {
      clearTimeout(this.restoreTimer);
      this.restoreTimer = -1;
    }
  }

  private restoreSelection(requestFocus: boolean): void {
    this.cancelRestore();
    // 等待绑定的正文和 visibility 更新；原生输入到达时会取消尚未执行的定位。
    this.restoreTimer = setTimeout(() => {
      if (!this.preview && !this.composing) {
        if (requestFocus) {
          this.getUIContext().getFocusController().requestFocus(this.fieldId);
        }
        if (this.current.start === this.current.end) {
          this.controller.caretPosition(this.current.start);
        } else {
          this.controller.setTextSelection(this.current.start, this.current.end, { menuPolicy: MenuPolicy.HIDE });
        }
      }
      this.restoreTimer = -1;
    }, 16);
  }

  private publish(next: EditState, restore: boolean): void {
    this.current = next;
    this.content = next.text;
    this.canUndo = this.history.canUndo();
    this.canRedo = this.history.canRedo();
    this.onTextChange(next.text);
    if (restore && !this.preview) {
      this.restoreSelection(false);
    }
  }

  private input(value: string, candidate?: PreviewText, options?: TextChangeOptions): void {
    this.composing = hasComposition(candidate?.value);
    if (this.composing) {
      this.cancelRestore();
    }
    // value 是已经提交的正文，不含候选串。即使还有下一段拼音也要同步已上屏的字。
    if (value === this.content) {
      return;
    }
    this.cancelRestore();
    const list = this.composing ? null : continueList(this.current, value);
    const caret = options?.rangeAfter?.end ?? (this.current.end + value.length - this.content.length);
    const next = list ?? new EditState(value, caret, caret);
    const single = !list && this.current.start === this.current.end && Math.abs(value.length - this.content.length) === 1;
    this.history.record(this.current, next, single ? Date.now() : -1);
    this.publish(next, list !== null);
  }

  private format(action: FormatAction): void {
    if (!this.focused || this.preview || this.composing) {
      return;
    }
    // 正文永远取最新受控值；快速连点时优先使用尚未回写到原生控件的光标。
    let start = this.current.start;
    let end = this.current.end;
    if (this.restoreTimer < 0 && typeof this.controller.getSelection === 'function') {
      const range = this.controller.getSelection();
      if (range && range.start !== undefined && range.end !== undefined && range.start >= 0 && range.end >= 0) {
        if (range.start > this.content.length || range.end > this.content.length) {
          return;
        }
        start = range.start;
        end = range.end;
      }
    }
    const before = new EditState(this.content, start, end);
    const next = formatMarkdown(before, action);
    this.history.record(before, next);
    this.publish(next, true);
  }

  private navigateHistory(redo: boolean): void {
    if (!this.focused || this.preview || this.composing) {
      return;
    }
    const next = this.history.move(this.current, redo);
    if (next) {
      this.publish(next, true);
    }
  }

  @Builder
  private tool(label: string, description: string, run: () => void) {
    Button(label, { type: ButtonType.Normal })
      .height(44)
      .constraintSize({ minWidth: 44 })
      .padding({ left: 10, right: 10 })
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('sys.color.font_primary'))
      .backgroundColor(Color.Transparent)
      .borderRadius(10)
      .focusOnTouch(false)
      .accessibilityText(description)
      .enabled(!this.composing && (label !== '↶' || this.canUndo) && (label !== '↷' || this.canRedo))
      .onClick(() => run())
  }

  @Builder
  private tools() {
    Scroll() {
      Row() {
        this.tool('↶', '撤销', () => this.navigateHistory(false))
        this.tool('↷', '重做', () => this.navigateHistory(true))
        this.tool('H₂', '二级标题', () => this.format(FormatAction.Heading))
        this.tool('B', '加粗', () => this.format(FormatAction.Bold))
        this.tool('待办', '待办列表', () => this.format(FormatAction.Task))
        this.tool('列表', '无序列表', () => this.format(FormatAction.Bullet))
        this.tool('1.', '有序列表', () => this.format(FormatAction.Numbered))
        this.tool('引用', '引用', () => this.format(FormatAction.Quote))
        this.tool('‹›', '行内代码', () => this.format(FormatAction.Code))
        this.tool('斜体', '斜体', () => this.format(FormatAction.Italic))
        this.tool('链接', '插入链接', () => this.format(FormatAction.Link))
        this.tool('代码块', '插入代码块', () => this.format(FormatAction.Block))
        this.tool('表格', '插入表格', () => this.format(FormatAction.Table))
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .align(Alignment.Start)
    .width('100%')
    .height(44)
    .backgroundColor(NotesTheme.chipBase(this.isDark, this.lightSense))
  }

  build() {
    Column() {
      if (!this.preview && (this.panel === 'find' || this.panel === 'outline')) {
        EditorPanel({
          panel: this.panel,
          text: this.content,
          initialQuery: this.initialQuery,
          onClose: (): void => this.onClosePanel(),
          onLocate: (start: number, end: number): void => {
            if (!this.composing) {
              this.current = new EditState(this.content, start, end);
              this.restoreSelection(true);
            }
          }
        })
      }
      // 保持 TextArea 实例，预览不销毁原生输入上下文和滚动位置。
      TextArea({ text: this.content, placeholder: '用 Markdown 写下你的想法…', controller: this.controller })
        .id(this.fieldId)
        .width('100%')
        .layoutWeight(1)
        .visibility(this.preview ? Visibility.None : Visibility.Visible)
        .fontSize(16)
        .lineHeight(25)
        .fontColor($r('sys.color.font_primary'))
        .placeholderColor(NotesTheme.secondaryText(this.isDark))
        .caretColor(NotesTheme.ACCENT)
        .padding(14)
        .backgroundColor(Color.Transparent)
        .enablePreviewText(true)
        .onFocus(() => { this.focused = true; })
        .onBlur(() => {
          this.focused = false;
          this.composing = false;
        })
        .onTextSelectionChange((start: number, end: number) => {
          if (!this.composing && !this.preview && this.restoreTimer < 0 && start >= 0 && end >= 0) {
            this.current = new EditState(this.content, start, end);
          }
        })
        .onChange((value: string, candidate?: PreviewText, options?: TextChangeOptions) => this.input(value, candidate, options))
      if (this.preview) {
        Scroll(this.previewScroll) {
          NotesMarkdownPreview({
            text: this.content,
            isDark: this.isDark,
            onPageChange: (): void => {
              this.previewScroll.scrollEdge(Edge.Top);
              this.onPreviewScroll(0, ScrollState.Idle, 0);
            }
          })
        }
        .width('100%')
        .layoutWeight(1)
        .padding(14)
        .align(Alignment.TopStart)
        .scrollBar(BarState.Auto)
        .onDidScroll((_x: number, dy: number, state: ScrollState) => {
          this.onPreviewScroll(dy, state, this.previewScroll.currentOffset().yOffset);
        })
        .onReachStart(() => this.onPreviewScroll(0, ScrollState.Idle, 0))
      } else if (this.focused) {
        this.tools()
      }
    }
    .width('100%')
    .height('100%')
    .clip(true)
  }
}
