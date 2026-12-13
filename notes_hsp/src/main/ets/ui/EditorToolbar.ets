import { NotesTheme } from './NotesTheme';

/** 顶部只保留模式切换，文件操作收在菜单中。 */
@ComponentV2
export struct EditorToolbar {
  @Param showPreview: boolean = false;
  @Param isDark: boolean = false;
  @Param lightSense: number = NotesTheme.LEVEL_EXQUISITE;
  @Event onTogglePreview: (preview: boolean) => void = () => {};
  @Event onSave: () => void = () => {};
  @Event onExport: () => void = () => {};
  @Event onDelete: () => void = () => {};
  @Event onPanel: (panel: string) => void = () => {};

  @Builder
  actions() {
    Menu() {
      MenuItem({ content: '文内查找' }).onClick(() => this.onPanel('find'))
      MenuItem({ content: '标题大纲' }).onClick(() => this.onPanel('outline'))
      MenuItem({ content: '立即保存' }).onClick(() => this.onSave())
      MenuItem({ content: '导出 Markdown' }).onClick(() => this.onExport())
      MenuItemGroup() {
        MenuItem({ content: '删除笔记' }).contentFontColor(NotesTheme.DANGER).onClick(() => this.onDelete())
      }
    }
  }

  build() {
    Row({ space: 6 }) {
      Button(this.showPreview ? '编辑' : '预览')
        .fontSize(15).fontWeight(FontWeight.Medium).fontColor(Color.White)
        .height(44).padding({ left: 16, right: 16 })
        .backgroundColor(NotesTheme.ACCENT)
        .onClick(() => this.onTogglePreview(!this.showPreview))
      Button('•••', { type: ButtonType.Circle })
        .width(44).height(44).fontSize(14).fontColor($r('sys.color.font_primary'))
        .backgroundColor(NotesTheme.cardBase(this.isDark, this.lightSense))
        .accessibilityText('更多笔记操作')
        .bindMenu(this.actions())
    }
  }
}
