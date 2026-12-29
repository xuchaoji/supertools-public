import { HMRouter } from '@hadss/hmrouter';
import { mediaquery } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { PageNames } from '../constant/PageNames';
import { WallpaperHost } from '../components/WallpaperHost';
import { ToolScroll } from '../components/ToolScroll';
import { GlassCard } from '../components/GlassCard';
import { GlassButton } from '../components/GlassButton';
import { ToolLayout } from '../utils/ToolLayout';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { SafeArea } from '../utils/SafeArea';
import { Toast } from '../utils/Toast';
import { compareText, DiffLine, DiffResult } from '../utils/TextDiffEngine';

const PAGE_SIZE: number = 20;

@HMRouter({ pageUrl: PageNames.TEXT_DIFF_PAGE })
@ComponentV2
export struct TextDiff {
  @Local original: string = '';
  @Local revised: string = '';
  @Local result: DiffResult = new DiffResult();
  @Local changesOnly: boolean = false;
  @Local pageIndex: number = 0;
  @Local isDark: boolean = false;
  @Local safeBottom: string = '0px';
  private themeMq: mediaquery.MediaQueryListener | null = null;
  private changes: DiffLine[] = [];

  aboutToAppear(): void {
    this.safeBottom = SafeArea.bottom();
    try {
      this.themeMq = this.getUIContext().getMediaQuery().matchMediaSync('(dark-mode: true)');
      this.isDark = this.themeMq.matches;
      this.themeMq.on('change', (event: mediaquery.MediaQueryResult) => {
        this.isDark = event.matches;
      });
    } catch (e) {
      this.isDark = false;
    }
  }

  aboutToDisappear(): void {
    this.themeMq?.off('change');
    this.themeMq = null;
  }

  private resetResult(): void {
    if (this.result.lines.length > 0 || this.result.error) {
      this.result = new DiffResult();
      this.changes = [];
    }
  }

  private compare(): void {
    if (!this.original && !this.revised) {
      Toast.show('请至少输入一份文本');
      return;
    }
    const diff = compareText(this.original, this.revised);
    this.changes = diff.lines.filter((line: DiffLine) => line.oldNo === 0 || line.newNo === 0);
    this.changesOnly = diff.lines.length > PAGE_SIZE && this.changes.length > 0 && diff.unchanged > 0;
    this.pageIndex = 0;
    this.result = diff;
  }

  private swap(): void {
    const temp = this.original;
    this.original = this.revised;
    this.revised = temp;
    if (this.result.lines.length > 0) {
      this.compare();
    }
  }

  private pageCount(): number {
    return Math.ceil((this.changesOnly ? this.result.added + this.result.removed : this.result.lines.length) / PAGE_SIZE);
  }

  private pageLines(): DiffLine[] {
    const start = this.pageIndex * PAGE_SIZE;
    return (this.changesOnly ? this.changes : this.result.lines).slice(start, start + PAGE_SIZE);
  }

  private async copyResult(): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.result.asText());
      await pasteboard.getSystemPasteboard().setData(data);
      Toast.show('已复制完整对比结果');
    } catch (e) {
      Toast.show('复制失败，请重试');
    }
  }

  @Builder
  private editor(isOriginal: boolean) {
    Text(isOriginal ? '原文本' : '新文本')
      .fontSize(15)
      .fontWeight(FontWeight.Bold)
      .fontColor($r('sys.color.font_primary'))
      .textShadow(ImmersiveStyles.textShadow(this.isDark))

    TextArea({ text: isOriginal ? this.original : this.revised, placeholder: isOriginal ? '输入或粘贴原文本…' : '输入或粘贴新文本…' })
      .height(120)
      .width('100%')
      .fontSize(14)
      .fontColor($r('sys.color.font_primary'))
      .placeholderFont({ size: 13 })
      .placeholderColor($r('sys.color.font_secondary'))
      .backgroundColor(ImmersiveStyles.inputBg()).backdropBlur(ImmersiveStyles.inputBlur())
      .borderRadius(ImmersiveStyles.inputRadius())
      .border({ width: 1, color: ImmersiveStyles.inputRim(this.isDark) })
      .padding(ToolLayout.field)
      .onChange((value: string) => {
        if (isOriginal) {
          this.original = value;
        } else {
          this.revised = value;
        }
        this.resetResult();
      })
  }

  @Builder
  private diffRow(line: DiffLine) {
    Row({ space: 6 }) {
      Text(`${line.oldNo || '·'} / ${line.newNo || '·'}`)
        .width(78)
        .fontSize(11)
        .fontFamily('monospace')
        .fontColor($r('sys.color.font_secondary'))
      Text(line.prefix())
        .fontSize(14)
        .fontFamily('monospace')
        .fontWeight(FontWeight.Bold)
        .fontColor(line.oldNo === 0 ? (this.isDark ? '#87E9AD' : '#076637') : (this.isDark ? '#FFABA9' : '#A32026'))
      Text(line.text.length === 0 ? '↵' : line.text)
        .layoutWeight(1)
        .fontSize(13)
        .fontFamily('monospace')
        .fontColor($r('sys.color.font_primary'))
        .maxLines(6)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding(6)
    .backgroundColor(line.oldNo === 0 ? '#3022B66F' : (line.newNo === 0 ? '#30F05252' : Color.Transparent))
    .borderRadius(6)
  }

  @Builder
  private outputCard() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        Text(this.result.added + this.result.removed === 0 ? '两份文本一致' : '对比结果')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.font_primary'))
          .textShadow(ImmersiveStyles.textShadow(this.isDark))
        Text(`新增 ${this.result.added} 行 · 删除 ${this.result.removed} 行 · 不变 ${this.result.unchanged} 行`)
          .fontSize(13)
          .fontColor($r('sys.color.font_primary'))
        Row() {
          GlassButton({
            label: this.changesOnly ? '显示全部行' : '只看差异', fillWidth: true,
            isEnabled: this.result.added + this.result.removed > 0 && this.result.unchanged > 0,
            onAction: () => {
              this.pageIndex = 0;
              this.changesOnly = !this.changesOnly;
            }
          }).width('48%')
          GlassButton({
            label: '复制完整结果', fillWidth: true,
            onAction: () => { this.copyResult(); }
          }).width('48%')
        }
        .width('100%')
        .justifyContent(FlexAlign.SpaceBetween)

        if (this.pageCount() > 1) {
          Row() {
            GlassButton({
              label: '上一页', fillWidth: true, isEnabled: this.pageIndex > 0,
              onAction: () => { this.pageIndex--; }
            }).width('32%')
            Text(`${this.pageIndex + 1} / ${this.pageCount()}`)
              .fontSize(13)
              .fontColor($r('sys.color.font_primary'))
            GlassButton({
              label: '下一页', fillWidth: true, isEnabled: this.pageIndex + 1 < this.pageCount(),
              onAction: () => { this.pageIndex++; }
            }).width('32%')
          }
          .width('100%')
          .justifyContent(FlexAlign.SpaceBetween)
        }
        Text('原行号 / 新行号 · ↵ 表示空行 · 长行仅预览')
          .fontSize(12)
          .fontColor($r('sys.color.font_secondary'))
        Column({ space: 2 }) {
          ForEach(this.pageLines(), (line: DiffLine) => {
            this.diffRow(line)
          }, (line: DiffLine) => `${line.oldNo}:${line.newNo}:${line.text}`)
        }.width('100%')
      }
      .width('100%')
      .padding(ToolLayout.card)
    }
  }

  build() {
    WallpaperHost() {
      ToolScroll({
        safeBottom: this.safeBottom, maxWidth: 800,
        title: '文本差异对比', subtitle: '逐行对比，绿色为新增，红色为删除'
      }) {
        Column({ space: ToolLayout.gap }) {
          GlassCard() {
            Column({ space: ToolLayout.controlGap }) {
              this.editor(true)
              this.editor(false)
              Row() {
                GlassButton({ label: '交换', fillWidth: true, onAction: () => { this.swap(); } }).width('48%')
                GlassButton({
                  label: '清空', fillWidth: true,
                  onAction: () => {
                    this.original = '';
                    this.revised = '';
                    this.resetResult();
                  }
                }).width('48%')
              }
              .width('100%')
              .justifyContent(FlexAlign.SpaceBetween)
              GlassButton({
                label: '开始对比', fillWidth: true,
                bgColor: $r('sys.color.comp_background_emphasize'),
                textColor: $r('sys.color.font_on_primary'),
                strokeWidth: 0,
                fontWeight: FontWeight.Medium,
                onAction: () => { this.compare(); }
              }).width('100%')
              if (this.result.error) {
                Text(this.result.error).fontSize(13).fontColor($r('sys.color.font_primary'))
              }
            }
            .width('100%')
            .padding(ToolLayout.card)
          }
          if (this.result.lines.length > 0) {
            this.outputCard()
          }
          Row().height(8)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .constraintSize({ maxWidth: 800 })
        .padding(ToolLayout.scrollArea(0))
      }
    }
  }
}
