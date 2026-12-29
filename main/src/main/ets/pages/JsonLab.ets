import { HMRouter } from '@hadss/hmrouter';
import { mediaquery } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { PageNames } from '../constant/PageNames';
import { WallpaperHost } from '../components/WallpaperHost';
import { ToolScroll } from '../components/ToolScroll';
import { GlassCard } from '../components/GlassCard';
import { GlassButton } from '../components/GlassButton';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { ToolLayout } from '../utils/ToolLayout';
import { SafeArea } from '../utils/SafeArea';
import { Toast } from '../utils/Toast';
import { JSON_INPUT_LIMIT, JsonLabNode, JsonLabParser, jsonLabPath } from '../utils/JsonLabParser';

const TREE_PAGE_SIZE = 16;
const PREVIEW_LIMIT = 8192;

@HMRouter({ pageUrl: PageNames.JSON_LAB_PAGE })
@ComponentV2
export struct JsonLab {
  @Local inputText: string = '';
  @Local outputText: string = '';
  @Local errorText: string = '';
  @Local resultTitle: string = '';
  @Local isDark: boolean = false;
  @Local safeBottom: string = '0px';
  @Local rows: number[] = [];
  @Local pageIndex: number = 0;
  @Local pageCount: number = 0;
  private themeMq: mediaquery.MediaQueryListener | null = null;
  private nodes: JsonLabNode[] = [];
  private folded: Set<number> = new Set<number>();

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

  private updateInput(text: string): void {
    this.inputText = text;
    this.errorText = text.length > JSON_INPUT_LIMIT ? `输入不能超过 ${JSON_INPUT_LIMIT} 个字符` : '';
    this.outputText = '';
    this.resultTitle = '';
    this.nodes = [];
    this.folded.clear();
    this.rows = [];
  }

  private processJson(pretty: boolean, treeOnly: boolean = false): void {
    this.errorText = '';
    try {
      const parser = new JsonLabParser();
      const result = parser.parse(this.inputText, pretty);
      this.nodes = parser.nodes;
      this.folded.clear();
      this.showPage(0);
      this.outputText = treeOnly ? '' : result;
      this.resultTitle = pretty ? '格式化结果' : '压缩结果';
    } catch (err) {
      this.updateInput(this.inputText);
      this.errorText = (err as Error).message;
    }
  }

  // ToolScroll 内不再嵌套长列表，仅挂载当前页的可见节点。
  private showPage(page: number): void {
    const visible: number[] = [];
    let i = 0;
    while (i < this.nodes.length) {
      visible.push(i);
      i = this.folded.has(i) ? this.nodes[i].end : i + 1;
    }
    this.pageCount = Math.ceil(visible.length / TREE_PAGE_SIZE);
    this.pageIndex = Math.max(0, Math.min(page, this.pageCount - 1));
    const start = this.pageIndex * TREE_PAGE_SIZE;
    this.rows = visible.slice(start, start + TREE_PAGE_SIZE);
  }

  private toggleNode(index: number): void {
    if (this.nodes[index].count === 0) {
      return;
    }
    if (this.folded.has(index)) {
      this.folded.delete(index);
    } else {
      this.folded.add(index);
    }
    this.showPage(this.pageIndex);
  }

  private rowText(index: number): string {
    const node = this.nodes[index];
    const marker = node.count === 0 ? '' : (this.folded.has(index) ? '▸ ' : '▾ ');
    const name = index === 0 ? '$' : node.segment;
    const value = node.count > 0 ? `${node.value} ${node.count} 项` : node.value;
    return marker + (name.length > 48 ? name.slice(0, 48) + '…' : name) + '  ' + value.slice(0, 120) +
      (value.length > 120 ? '…' : '');
  }

  private async copyText(text: string, message: string): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      Toast.show(message);
    } catch (err) {
      Toast.show('复制失败，请重试');
    }
  }

  @Builder
  heading(label: string) {
    Text(label)
      .fontSize(15)
      .fontWeight(FontWeight.Bold)
      .fontColor($r('sys.color.font_primary'))
      .textShadow(ImmersiveStyles.textShadow(this.isDark))
  }

  @Builder
  inputCard() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        Row() {
          this.heading('输入 JSON')
          Blank()
          Text(`${this.inputText.length} / ${JSON_INPUT_LIMIT}`)
            .fontSize(11)
            .fontFamily('monospace')
            .fontColor($r('sys.color.font_secondary'))
            .textShadow(ImmersiveStyles.textShadow(this.isDark))
        }.width('100%')

        TextArea({ text: this.inputText, placeholder: '输入或粘贴 JSON…' })
          .height(144)
          .width('100%')
          .fontSize(14)
          .fontFamily('monospace')
          .fontColor($r('sys.color.font_primary'))
          .placeholderFont({ size: 13 })
          .placeholderColor($r('sys.color.font_secondary'))
          .backgroundColor(ImmersiveStyles.inputBg()).backdropBlur(ImmersiveStyles.inputBlur())
          .borderRadius(ImmersiveStyles.inputRadius())
          .border({ width: 1, color: ImmersiveStyles.inputRim(this.isDark) })
          .padding(ToolLayout.field)
          .maxLength(JSON_INPUT_LIMIT + 1)
          .onPaste((value, event) => {
            if (value.length > JSON_INPUT_LIMIT) {
              event?.preventDefault?.();
              Toast.show(`粘贴内容超过 ${JSON_INPUT_LIMIT} 个字符`);
            }
          })
          .onChange((value: string) => { this.updateInput(value); })

        Row() {
          GlassButton({
            label: '示例', fillWidth: true,
            onAction: () => {
              this.updateInput('{"id":90071992547409931234,"items":[{"name":"工具箱","active":true},null]}');
            }
          }).width('48%')
          GlassButton({
            label: '清空', fillWidth: true,
            onAction: () => { this.updateInput(''); }
          }).width('48%')
        }.width('100%').justifyContent(FlexAlign.SpaceBetween)
      }.width('100%').padding(ToolLayout.card)
    }
  }

  @Builder
  actionCard() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        this.heading('处理操作')
        Row() {
          GlassButton({
            label: '格式化', fillWidth: true,
            bgColor: $r('sys.color.comp_background_emphasize'),
            textColor: $r('sys.color.font_on_primary'),
            strokeWidth: 0, fontWeight: FontWeight.Medium,
            onAction: () => { this.processJson(true); }
          }).width('48%')
          GlassButton({
            label: '压缩', fillWidth: true,
            onAction: () => { this.processJson(false); }
          }).width('48%')
        }.width('100%').justifyContent(FlexAlign.SpaceBetween)
        GlassButton({
          label: '校验并查看树形结构', fillWidth: true,
          onAction: () => { this.processJson(false, true); }
        }).width('100%')
        if (this.errorText !== '') {
          Text(this.errorText)
            .fontColor($r('sys.color.font_primary'))
            .fontSize(14).fontWeight(FontWeight.Medium)
            .textShadow(ImmersiveStyles.textShadow(this.isDark))
        } else {
          Text(this.rows.length > 0 ? `校验通过 · ${this.nodes.length} 个节点` : '保留数字原文 · 最多 64 层、5000 个节点')
            .fontSize(12).fontColor($r('sys.color.font_secondary'))
            .textShadow(ImmersiveStyles.textShadow(this.isDark))
        }
      }.width('100%').padding(ToolLayout.card)
    }
  }

  @Builder
  resultCard() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        this.heading(this.resultTitle)
        Scroll() {
          Text(this.outputText.slice(0, PREVIEW_LIMIT))
            .width('100%')
            .fontSize(14)
            .fontFamily('monospace')
            .fontColor($r('sys.color.font_primary'))
            .copyOption(CopyOptions.LocalDevice)
        }
        .align(Alignment.TopStart)
        .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
        .height(168)
        .width('100%')
        .backgroundColor(ImmersiveStyles.inputBg()).backdropBlur(ImmersiveStyles.inputBlur())
        .borderRadius(ImmersiveStyles.inputRadius())
        .border({ width: 1, color: ImmersiveStyles.inputRim(this.isDark) })
        .padding(ToolLayout.field)
        if (this.outputText.length > PREVIEW_LIMIT) {
          Text(`仅预览前 ${PREVIEW_LIMIT} 个字符，复制可获取完整结果`)
            .fontSize(12).fontColor($r('sys.color.font_secondary'))
            .textShadow(ImmersiveStyles.textShadow(this.isDark))
        }
        GlassButton({
          label: '复制完整结果', fillWidth: true,
          onAction: () => { this.copyText(this.outputText, '已复制完整结果'); }
        }).width('100%')
      }.width('100%').padding(ToolLayout.card)
    }
  }

  @Builder
  treeCard() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        this.heading('树形结构')
        Text('点击分支展开或折叠，复制路径使用 JSONPath')
          .fontSize(12).fontColor($r('sys.color.font_secondary'))
          .textShadow(ImmersiveStyles.textShadow(this.isDark))
        if (this.pageCount > 1) {
          Row() {
            GlassButton({
              label: '上一页', fillWidth: true, isEnabled: this.pageIndex > 0,
              onAction: () => { this.showPage(this.pageIndex - 1); }
            }).width('32%')
            Text(`${this.pageIndex + 1} / ${this.pageCount}`)
              .fontSize(12).fontColor($r('sys.color.font_secondary'))
            GlassButton({
              label: '下一页', fillWidth: true, isEnabled: this.pageIndex + 1 < this.pageCount,
              onAction: () => { this.showPage(this.pageIndex + 1); }
            }).width('32%')
          }.width('100%').justifyContent(FlexAlign.SpaceBetween)
        }
        ForEach(this.rows, (index: number) => {
          Row({ space: 6 }) {
            Text(this.rowText(index))
              .fontSize(13).fontFamily('monospace')
              .fontColor($r('sys.color.font_primary'))
              .textShadow(ImmersiveStyles.textShadow(this.isDark))
              .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
              .padding({ left: Math.min(6, this.nodes[index].depth) * 8, top: 8, bottom: 8 })
              .layoutWeight(1)
              .onClick(() => { this.toggleNode(index); })
            GlassButton({
              label: '复制路径', btnHeight: 32, fontSize: 12, padX: 10,
              onAction: () => { this.copyText(jsonLabPath(this.nodes, index), '已复制路径'); }
            })
          }.width('100%')
        }, (index: number) => `${index}:${this.folded.has(index)}`)
      }.width('100%').padding(ToolLayout.card)
    }
  }

  build() {
    WallpaperHost() {
      ToolScroll({
        safeBottom: this.safeBottom, maxWidth: 800,
        title: 'JSON 工作台', subtitle: '格式化、压缩与树形查看'
      }) {
        Column({ space: ToolLayout.gap }) {
          this.inputCard()
          this.actionCard()
          if (this.outputText !== '') {
            this.resultCard()
          }
          if (this.rows.length > 0) {
            this.treeCard()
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
