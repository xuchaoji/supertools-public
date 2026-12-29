import { HMRouter } from '@hadss/hmrouter';
import { mediaquery } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { PageNames } from '../constant/PageNames';
import { WallpaperHost } from '../components/WallpaperHost';
import { ToolScroll } from '../components/ToolScroll';
import { GlassCard } from '../components/GlassCard';
import { GlassButton } from '../components/GlassButton';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { SafeArea } from '../utils/SafeArea';
import { ToolLayout } from '../utils/ToolLayout';
import { Toast } from '../utils/Toast';
import { DateLabMath } from '../utils/DateLabMath';

@HMRouter({ pageUrl: PageNames.DATE_LAB_PAGE })
@ComponentV2
export struct DateLab {
  @Local isDark: boolean = false;
  @Local safeBottom: string = '0px';
  private themeMq: mediaquery.MediaQueryListener | null = null;
  @Local input: string = '';
  @Local instant: string = '';
  @Local start: string = '';
  @Local end: string = '';
  @Local days: string = '7';
  @Local difference: string = '';
  @Local shifted: string = '';

  aboutToAppear(): void {
    this.safeBottom = SafeArea.bottom();
    this.now();
    this.start = DateLabMath.format(Number(this.instant), false, true);
    this.end = DateLabMath.shift(this.start, this.days);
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

  private now(): void {
    this.instant = Date.now().toString();
    this.input = this.instant;
  }

  private convert(ms: number, errorMessage: string): void {
    if (!Number.isFinite(ms)) {
      Toast.show(errorMessage);
    } else if (!DateLabMath.format(ms, true) || !DateLabMath.format(ms, false)) {
      Toast.show('本地和 UTC 年份须在 0001 至 9999 之间');
    } else {
      this.instant = ms.toString();
    }
  }

  private async copy(value: string): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value));
      Toast.show('已复制');
    } catch (e) {
      Toast.show('复制失败');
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
  field(value: () => string, hint: string, change: (text: string) => void) {
    TextInput({ text: value(), placeholder: hint })
      .width('100%')
      .fontSize(14)
      .fontColor($r('sys.color.font_primary'))
      .placeholderFont({ size: 13 })
      .placeholderColor($r('sys.color.font_secondary'))
      .backgroundColor(ImmersiveStyles.inputBg()).backdropBlur(ImmersiveStyles.inputBlur())
      .borderRadius(ImmersiveStyles.inputRadius())
      .border({ width: 1, color: ImmersiveStyles.inputRim(this.isDark) })
      .padding(ToolLayout.field)
      .cancelButton({ style: CancelButtonStyle.INPUT })
      .onChange(change)
  }

  @Builder
  actions(primary: string, secondary: string, first: () => void, second: () => void) {
    Row() {
      GlassButton({
        label: primary, fillWidth: true,
        bgColor: $r('sys.color.comp_background_emphasize'),
        textColor: $r('sys.color.font_on_primary'),
        strokeWidth: 0, fontWeight: FontWeight.Medium, onAction: first
      }).width('48%')
      GlassButton({ label: secondary, fillWidth: true, onAction: second }).width('48%')
    }
    .width('100%')
    .justifyContent(FlexAlign.SpaceBetween)
  }

  @Builder
  result(label: string, value: () => string) {
    Row({ space: ToolLayout.controlGap }) {
      Column({ space: 3 }) {
        Text(label)
          .fontSize(12)
          .fontColor($r('sys.color.font_secondary'))
          .textShadow(ImmersiveStyles.textShadow(this.isDark))
        Text(value())
          .fontFamily('monospace')
          .fontSize(14)
          .fontColor($r('sys.color.font_primary'))
          .textShadow(ImmersiveStyles.textShadow(this.isDark))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      GlassButton({ label: '复制', onAction: () => { this.copy(value()); } })
    }.width('100%')
  }

  build() {
    WallpaperHost() {
      ToolScroll({
        safeBottom: this.safeBottom, maxWidth: 800,
        title: '时间戳与日期计算', subtitle: '本地时间、UTC 与日历天数'
      }) {
        Column({ space: ToolLayout.gap }) {
          GlassCard() {
            Column({ space: ToolLayout.controlGap }) {
              this.heading('时间戳或日期时间')
              Text('输入整数时间戳，或输入 YYYY-MM-DD HH:mm:ss.SSS（可省略时间、秒或毫秒）。')
                .fontSize(13)
                .fontColor($r('sys.color.font_secondary'))
                .textShadow(ImmersiveStyles.textShadow(this.isDark))
              this.field(() => this.input, '时间戳或日期时间', (text: string) => {
                if (text !== this.input) {
                  this.input = text;
                  this.instant = '';
                }
              })
              if (/^[+-]?\d+$/.test(this.input.trim())) {
                this.actions('按秒转换', '按毫秒转换', () => {
                  this.convert(DateLabMath.timestamp(this.input, false), '请输入整数秒时间戳');
                }, () => {
                  this.convert(DateLabMath.timestamp(this.input, true), '请输入整数毫秒时间戳');
                })
              } else if (this.input.trim().length > 0) {
                this.actions('按本地时间', '按 UTC 时间', () => {
                  this.convert(DateLabMath.parse(this.input, false), '请输入有效的本地日期时间');
                }, () => {
                  this.convert(DateLabMath.parse(this.input, true), '请输入有效的 UTC 日期时间');
                })
              }
              GlassButton({ label: '当前时间', fillWidth: true, onAction: () => { this.now(); } }).width('100%')
            }.width('100%').padding(ToolLayout.card)
          }

          if (this.instant !== '') {
            GlassCard() {
              Column({ space: ToolLayout.controlGap }) {
                this.heading('转换结果')
                this.result('秒（向下取整）', () => Math.floor(Number(this.instant) / 1000).toString())
                this.result('毫秒', () => this.instant)
                this.result('本地时间', () => DateLabMath.format(Number(this.instant), false))
                this.result('UTC 时间', () => DateLabMath.format(Number(this.instant), true))
              }.width('100%').padding(ToolLayout.card)
            }
          }

          GlassCard() {
            Column({ space: ToolLayout.controlGap }) {
              this.heading('起始日期 · YYYY-MM-DD')
              this.field(() => this.start, '起始日期', (text: string) => {
                this.start = text;
                this.difference = '';
                this.shifted = '';
              })
              this.heading('结束日期 · YYYY-MM-DD')
              this.field(() => this.end, '结束日期', (text: string) => {
                this.end = text;
                this.difference = '';
              })
              GlassButton({
                label: '计算日期差', fillWidth: true,
                bgColor: $r('sys.color.comp_background_emphasize'),
                textColor: $r('sys.color.font_on_primary'),
                strokeWidth: 0, fontWeight: FontWeight.Medium,
                onAction: () => {
                  const count = DateLabMath.difference(this.start, this.end);
                  if (Number.isFinite(count)) {
                    this.difference = count.toString();
                  } else {
                    Toast.show('请输入有效的起始和结束日期');
                  }
                }
              }).width('100%')
              if (this.difference !== '') {
                this.result('结束日期 − 起始日期（天）', () => this.difference)
              }
              this.heading('从起始日期加减天数')
              this.field(() => this.days, '整数天数，负数表示往前', (text: string) => {
                this.days = text;
                this.shifted = '';
              })
              GlassButton({
                label: '计算目标日期（负数往前）', fillWidth: true,
                bgColor: $r('sys.color.comp_background_emphasize'),
                textColor: $r('sys.color.font_on_primary'),
                strokeWidth: 0, fontWeight: FontWeight.Medium,
                onAction: () => {
                  this.shifted = DateLabMath.shift(this.start, this.days);
                  if (!this.shifted) {
                    Toast.show('请检查起始日期、整数天数及年份范围（0001 至 9999）');
                  }
                }
              }).width('100%')
              if (this.shifted !== '') {
                this.result('目标日期', () => this.shifted)
              }
            }.width('100%').padding(ToolLayout.card)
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
