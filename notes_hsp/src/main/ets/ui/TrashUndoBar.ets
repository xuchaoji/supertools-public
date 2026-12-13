import { NotesTheme } from './NotesTheme';

/** 父层在删除成功后设置 noteId，在 onUndo / onDismiss 中清空；超时只收起，不清空回收站。 */
@ComponentV2
export struct TrashUndoBar {
  @Param noteId: string = '';
  @Param isDark: boolean = false;
  @Event onUndo: (id: string) => void = () => {};
  @Event onDismiss: () => void = () => {};
  private timer: number = -1;

  aboutToAppear(): void {
    this.schedule();
  }

  aboutToDisappear(): void {
    this.clear();
  }

  private clear(): void {
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  @Monitor('noteId')
  schedule(): void {
    this.clear();
    if (this.noteId) {
      const id = this.noteId;
      this.timer = setTimeout(() => {
        if (id === this.noteId) {
          this.timer = -1;
          this.onDismiss();
        }
      }, 5000);
    }
  }

  build() {
    if (this.noteId.length > 0) {
      Row({ space: 8 }) {
        Text('已移入回收站').fontSize(14).fontColor(this.isDark ? Color.Black : Color.White)
          .layoutWeight(1).maxLines(1)
        Button('撤销').height(44).fontSize(15).fontWeight(FontWeight.Medium)
          .backgroundColor(Color.Transparent).fontColor(this.isDark ? NotesTheme.ACCENT : '#A8CCFF')
          .onClick(() => {
            this.clear();
            this.onUndo(this.noteId);
          })
        Button('×', { type: ButtonType.Circle }).width(44).height(44).fontSize(20)
          .accessibilityText('关闭提示').backgroundColor(Color.Transparent)
          .fontColor(this.isDark ? Color.Black : Color.White)
          .onClick(() => {
            this.clear();
            this.onDismiss();
          })
      }
      .width('100%').padding({ left: 16, right: 4, top: 2, bottom: 2 })
      .backgroundColor(this.isDark ? '#EFF1F7' : '#252834').borderRadius(16)
    }
  }
}
