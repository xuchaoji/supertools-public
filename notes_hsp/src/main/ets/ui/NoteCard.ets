import { NoteMeta, formatTime } from '../model/Note';
import { NotesTheme } from './NotesTheme';

/** 笔记卡片；管理动作由父层注入，卡片不直接依赖 NotesSdk。 */
@ComponentV2
export struct NoteCard {
  @Param note: NoteMeta = new NoteMeta();
  @Param isDark: boolean = false;
  @Param lightSense: number = NotesTheme.LEVEL_EXQUISITE;
  @Param hitSnippet: string = '';
  @Event onOpen: () => void = () => {};
  @Event onPin: () => void = () => {};
  @Event onEditTags: () => void = () => {};
  @Event onTrash: () => void = () => {};
  @Event onRestore: () => void = () => {};
  @Event onPurge: () => void = () => {};

  private summary(): string {
    if (this.hitSnippet.trim().length > 0) {
      return this.hitSnippet;
    }
    const text = this.note.snippet;
    const title = this.note.title;
    if (text === title || !text) {
      return this.note.chars ? `${this.note.chars} 字` : '空白笔记';
    }
    return title && text.startsWith(title + ' ') ? text.substring(title.length + 1) : text;
  }

  @Builder
  private actions() {
    Menu() {
      if (this.note.deletedAt > 0) {
        MenuItem({ content: '恢复笔记' }).onClick(() => this.onRestore())
        MenuItem({ content: '彻底删除' }).contentFontColor(NotesTheme.DANGER).onClick(() => this.onPurge())
      } else {
        MenuItem({ content: this.note.pinnedAt > 0 ? '取消置顶' : '置顶笔记' }).onClick(() => this.onPin())
        MenuItem({ content: '编辑标签' }).onClick(() => this.onEditTags())
        MenuItem({ content: '移入回收站' }).contentFontColor(NotesTheme.DANGER).onClick(() => this.onTrash())
      }
    }
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        if (this.note.pinnedAt > 0) {
          Text('置顶').fontSize(11).fontColor(NotesTheme.ACCENT)
            .padding({ left: 5, right: 5, top: 2, bottom: 2 })
            .backgroundColor(NotesTheme.chipBase(this.isDark, this.lightSense)).borderRadius(5)
        }
        Text(this.note.title.length > 0 ? this.note.title : '未命名笔记')
          .fontSize(17).fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.font_primary')).textShadow(NotesTheme.textShadow(this.isDark))
          .maxLines(1).ellipsisMode(EllipsisMode.END).layoutWeight(1)
        Text(this.note.deletedAt > 0 ? '删除于 ' + formatTime(this.note.deletedAt) : formatTime(this.note.updatedAt)).fontSize(11)
          .fontColor(NotesTheme.secondaryText(this.isDark)).flexShrink(0)
        Button('•••', { type: ButtonType.Circle }).width(44).height(44).fontSize(12)
          .fontColor($r('sys.color.font_primary'))
          .backgroundColor(Color.Transparent).accessibilityText('笔记管理').bindMenu(this.actions())
      }.width('100%').alignItems(VerticalAlign.Center)

      Text(this.summary()).fontSize(13).lineHeight(19)
        .fontColor(NotesTheme.secondaryText(this.isDark)).textShadow(NotesTheme.textShadow(this.isDark))
        .maxLines(2).ellipsisMode(EllipsisMode.END).width('100%')

      if (this.note.tags.length > 0) {
        Row({ space: 6 }) {
          ForEach(this.note.tags.slice(0, 4), (tag: string) => {
            Text(`#${tag}`).fontSize(11).fontColor(NotesTheme.ACCENT)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
              .padding({ left: 6, right: 6, top: 3, bottom: 3 })
              .backgroundColor(NotesTheme.chipBase(this.isDark, this.lightSense)).borderRadius(7)
          }, (tag: string) => `${this.note.id}_${tag}`)
        }.width('100%')
      }
    }
    .width('100%').padding(14).borderRadius(NotesTheme.cardRadius()).clip(true)
    .backgroundColor(NotesTheme.cardBase(this.isDark, this.lightSense))
    .backgroundBlurStyle(NotesTheme.cardBlurStyle(this.lightSense), { colorMode: ThemeColorMode.SYSTEM })
    .border({ width: 1, color: NotesTheme.cardBorder(this.isDark) })
    .shadow({ radius: 14, color: NotesTheme.cardShadow(this.isDark, this.lightSense), offsetX: 0, offsetY: 4 })
    .onClick(() => this.onOpen())
    .bindContextMenu(this.actions(), ResponseType.LongPress)
  }
}
