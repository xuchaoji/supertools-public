import { findMatches, markdownOutline, OutlineItem } from '../model/MarkdownOutline';
import { NotesTheme } from './NotesTheme';

@ComponentV2
export struct EditorPanel {
  @Param panel: string = '';
  @Param text: string = '';
  @Param initialQuery: string = '';
  @Event onClose: () => void = () => {};
  @Event onLocate: (start: number, end: number) => void = () => {};
  @Local query: string = '';
  @Local offsets: number[] = [];
  @Local active: number = -1;
  @Local headings: OutlineItem[] = [];

  aboutToAppear(): void {
    this.openPanel();
  }

  @Monitor('panel', 'initialQuery')
  openPanel(): void {
    this.query = this.initialQuery;
    this.refresh();
    if (this.panel === 'find' && this.offsets.length > 0) {
      this.step(1);
    }
  }

  @Monitor('text')
  refresh(): void {
    this.active = -1;
    if (this.panel === 'outline') {
      this.headings = markdownOutline(this.text);
    } else {
      this.offsets = findMatches(this.text, this.query);
    }
  }

  private step(delta: number): void {
    const total = this.offsets.length;
    if (total === 0) {
      return;
    }
    this.active = this.active < 0 ? (delta < 0 ? total - 1 : 0) : (this.active + delta + total) % total;
    const start = this.offsets[this.active];
    this.onLocate(start, start + this.query.trim().length);
  }

  @Builder
  private closeButton() {
    Button('×').width(44).height(44).fontSize(21)
      .backgroundColor(Color.Transparent).fontColor($r('sys.color.font_secondary'))
      .accessibilityText('关闭面板').onClick(() => this.onClose())
  }

  build() {
    Column() {
      if (this.panel === 'find') {
        Row() {
          TextInput({ text: this.query, placeholder: '文内查找' })
            .height(44).layoutWeight(1).padding({ left: 8, right: 4 }).fontSize(14)
            .backgroundColor(Color.Transparent).enterKeyType(EnterKeyType.Search)
            .onChange((value: string) => {
              this.query = value;
              this.refresh();
            })
            .onSubmit(() => this.step(1))
          Text(`${this.active + 1}/${this.offsets.length}`)
            .fontSize(12).fontColor($r('sys.color.font_secondary'))
          Button('↑').width(44).height(44).fontSize(18)
            .backgroundColor(Color.Transparent).fontColor(NotesTheme.ACCENT)
            .enabled(this.offsets.length > 0).accessibilityText('上一处').onClick(() => this.step(-1))
          Button('↓').width(44).height(44).fontSize(18)
            .backgroundColor(Color.Transparent).fontColor(NotesTheme.ACCENT)
            .enabled(this.offsets.length > 0).accessibilityText('下一处').onClick(() => this.step(1))
          this.closeButton()
        }.width('100%')
      } else {
        Row() {
          Text(this.headings.length ? `标题大纲 · ${this.headings.length}` : '暂无标题')
            .layoutWeight(1).padding({ left: 14 }).fontSize(14).fontWeight(FontWeight.Medium)
          this.closeButton()
        }.width('100%')
        if (this.headings.length > 0) {
          List() {
            ForEach(this.headings, (item: OutlineItem) => {
              ListItem() {
                Row({ space: 8 }) {
                  Text(item.title).fontSize(14).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1).fontWeight(item.level <= 2 ? FontWeight.Medium : FontWeight.Normal)
                  Text(`第 ${item.line} 行`).fontSize(12).fontColor($r('sys.color.font_secondary'))
                }.width('100%').height(44).padding({ left: 14 + (item.level - 1) * 12, right: 14 })
              }.onClick(() => {
                this.onClose();
                this.onLocate(item.offset, item.offset);
              })
            }, (item: OutlineItem) => `${item.offset}:${item.line}:${item.level}:${item.title}`)
          }.width('100%').height(Math.min(132, this.headings.length * 44))
        }
      }
      Divider()
    }.width('100%')
  }
}
