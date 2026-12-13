import { NotesTheme } from './NotesTheme';

@ComponentV2
export struct LibraryActions {
  @Param isDark: boolean = false;
  @Param lightSense: number = NotesTheme.LEVEL_EXQUISITE;
  @Param sort: string = 'updated';
  @Event onSort: (key: string) => void = () => {};
  @Event onTransfer: (action: string) => void = () => {};
  @Event onTrash: () => void = () => {};

  @Builder
  options() {
    Menu() {
      MenuItemGroup({ header: '排序方式' }) {
        MenuItem({ content: '最近修改' }).selected(this.sort === 'updated').selectIcon(true)
          .onClick(() => this.onSort('updated'))
        MenuItem({ content: '创建时间' }).selected(this.sort === 'created').selectIcon(true)
          .onClick(() => this.onSort('created'))
        MenuItem({ content: '标题顺序' }).selected(this.sort === 'title').selectIcon(true)
          .onClick(() => this.onSort('title'))
      }
      MenuItemGroup() {
        MenuItem({ content: '导入 Markdown / TXT' }).onClick(() => this.onTransfer('import'))
        MenuItem({ content: '备份笔记' }).onClick(() => this.onTransfer('backup'))
        MenuItem({ content: '从备份恢复' }).onClick(() => this.onTransfer('restore'))
        MenuItem({ content: '回收站' }).onClick(() => this.onTrash())
      }
    }
  }

  build() {
    Button('•••', { type: ButtonType.Circle }).width(44).height(44).fontSize(14)
      .fontColor($r('sys.color.font_primary'))
      .backgroundColor(NotesTheme.cardBase(this.isDark, this.lightSense))
      .accessibilityText('排序、导入备份和回收站')
      .bindMenu(this.options())
  }
}
