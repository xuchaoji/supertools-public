import { HMRouter } from '@hadss/hmrouter';
import { MessageEvents, worker } from '@kit.ArkTS';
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
import { RegexLabRequest, RegexLabResult } from '../utils/RegexLabTypes';

@HMRouter({ pageUrl: PageNames.REGEX_LAB_PAGE })
@ComponentV2
export struct RegexLab {
  @Local pattern: string = '';
  @Local flags: string = 'g';
  @Local sample: string = '';
  @Local replacement: string = '';
  @Local running: boolean = false;
  @Local result: RegexLabResult | null = null;
  @Local notice: string = '';
  @Local isDark: boolean = false;
  @Local safeBottom: string = '0px';
  private themeMq: mediaquery.MediaQueryListener | null = null;
  private active: worker.ThreadWorker | null = null;
  private timer: number = -1;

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
    this.stop();
    this.themeMq?.off('change');
    this.themeMq = null;
  }

  private stop(): void {
    clearTimeout(this.timer);
    this.timer = -1;
    const current = this.active;
    this.active = null;
    this.running = false;
    try {
      current?.terminate();
    } catch (e) {
      // Worker 可能已因异常退出，旧消息由实例身份检查丢弃。
    }
  }

  private resetResult(message: string = ''): void {
    this.stop();
    this.result = null;
    this.notice = message;
  }

  private runTest(): void {
    this.resetResult();
    if (!this.pattern.length) {
      this.notice = '请先输入正则表达式';
      return;
    }
    if (this.pattern.length > 512 || this.sample.length > 16384 || this.replacement.length > 512) {
      this.notice = '表达式和替换内容各限 512 个字符，测试文本限 16384 个字符';
      return;
    }
    const request: RegexLabRequest = {
      pattern: this.pattern, flags: this.flags, text: this.sample, replacement: this.replacement
    };
    try {
      const current = new worker.ThreadWorker('main/ets/workers/RegexLabWorker');
      this.active = current;
      this.running = true;
      current.onmessage = (event: MessageEvents) => {
        if (this.active !== current) {
          return;
        }
        const response: RegexLabResult = event.data;
        this.stop();
        if (response.error) {
          this.notice = response.error;
        } else {
          this.result = response;
        }
      };
      current.onerror = () => {
        if (this.active === current) {
          this.resetResult('测试线程异常，请检查表达式后重试');
        }
      };
      this.timer = setTimeout(() => {
        if (this.active === current) {
          this.resetResult('测试超时（2 秒），请简化表达式或缩短文本');
        }
      }, 2000);
      current.postMessage(request);
    } catch (e) {
      this.resetResult('无法启动测试线程，请稍后再试');
    }
  }

  private loadExample(): void {
    this.resetResult();
    this.pattern = '(\\d{4})-(\\d{2})-(\\d{2})';
    this.sample = '开始：2026-05-01\n结束：2026-05-05';
    this.flags = 'g';
    this.replacement = '$1年$2月$3日';
    this.runTest();
  }

  private async copyText(value: string): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value));
      Toast.show('已复制');
    } catch (e) {
      Toast.show('复制失败，请重试');
    }
  }

  @Builder
  heading(label: string) {
    Text(label)
      .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('sys.color.font_primary'))
      .textShadow(ImmersiveStyles.textShadow(this.isDark))
  }

  @Builder
  hint(label: string) {
    Text(label)
      .fontSize(12).fontColor($r('sys.color.font_secondary'))
      .textShadow(ImmersiveStyles.textShadow(this.isDark))
  }

  @Builder
  field(value: string, prompt: string, fieldHeight: number, update: (text: string) => void) {
    TextArea({ text: value, placeholder: prompt })
      .height(fieldHeight).width('100%').fontSize(14).fontFamily('monospace')
      .fontColor($r('sys.color.font_primary'))
      .placeholderFont({ size: 13 }).placeholderColor($r('sys.color.font_secondary'))
      .backgroundColor(ImmersiveStyles.inputBg()).backdropBlur(ImmersiveStyles.inputBlur())
      .borderRadius(ImmersiveStyles.inputRadius())
      .border({ width: 1, color: ImmersiveStyles.inputRim(this.isDark) })
      .padding(ToolLayout.field)
      .onChange((text: string) => {
        this.resetResult();
        update(text);
      })
  }

  @Builder
  option(flag: string, label: string) {
    Row() {
      Text(`${flag}  ${label}`).fontSize(13).fontColor($r('sys.color.font_primary'))
        .textShadow(ImmersiveStyles.textShadow(this.isDark))
      Blank()
      Toggle({ type: ToggleType.Switch, isOn: this.flags.includes(flag) })
        .accessibilityText(label)
        .onChange((on: boolean) => {
          this.resetResult();
          this.flags = this.flags.replace(flag, '') + (on ? flag : '');
        })
    }.width('48%')
  }

  @Builder
  output(value: string) {
    Scroll() {
      Text(value).width('100%').fontSize(14).fontFamily('monospace')
        .fontColor($r('sys.color.font_primary')).copyOption(CopyOptions.LocalDevice)
    }
    .width('100%').constraintSize({ maxHeight: 260 })
    .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
    .backgroundColor(ImmersiveStyles.inputBg()).backdropBlur(ImmersiveStyles.inputBlur())
    .borderRadius(ImmersiveStyles.inputRadius())
    .border({ width: 1, color: ImmersiveStyles.inputRim(this.isDark) })
    .padding(ToolLayout.field)
  }

  build() {
    WallpaperHost() {
      ToolScroll({
        safeBottom: this.safeBottom, maxWidth: 800,
        title: '正则表达式实验室', subtitle: '测试匹配、捕获组与替换结果'
      }) {
        Column({ space: ToolLayout.gap }) {
          GlassCard() {
            Column({ space: ToolLayout.controlGap }) {
              this.heading('正则表达式')
              this.field(this.pattern, '输入表达式，不含两侧的 / 和选项', 62, (value: string) => {
                this.pattern = value;
              })
              Row() {
                this.option('g', '全局')
                this.option('i', '忽略大小写')
              }.width('100%').justifyContent(FlexAlign.SpaceBetween)
              Row() {
                this.option('m', '多行锚点')
                this.option('u', 'Unicode')
              }.width('100%').justifyContent(FlexAlign.SpaceBetween)
              this.heading('测试文本')
              this.field(this.sample, '输入或粘贴待匹配的文本…', 120, (value: string) => {
                this.sample = value;
              })
              Row() {
                GlassButton({ label: '载入日期示例', fillWidth: true, onAction: () => { this.loadExample(); } })
                  .width('48%')
                GlassButton({ label: '清空', fillWidth: true, onAction: () => {
                  this.resetResult();
                  this.pattern = '';
                  this.sample = '';
                  this.replacement = '';
                  this.flags = 'g';
                } }).width('48%')
              }.width('100%').justifyContent(FlexAlign.SpaceBetween)
            }.width('100%').padding(ToolLayout.card)
          }
          GlassCard() {
            Column({ space: ToolLayout.controlGap }) {
              this.heading('替换内容')
              this.field(this.replacement, '留空将删除匹配内容', 62, (value: string) => {
                this.replacement = value;
              })
              this.hint('$1–$99 引用捕获组，$& 引用整个匹配，$$ 表示 $。')
              GlassButton({
                label: this.running ? '停止测试' : '开始测试', fillWidth: true,
                bgColor: $r('sys.color.comp_background_emphasize'), textColor: $r('sys.color.font_on_primary'),
                strokeWidth: 0, fontWeight: FontWeight.Medium,
                onAction: () => {
                  if (this.running) {
                    this.resetResult('已停止测试');
                  } else {
                    this.runTest();
                  }
                }
              }).width('100%')
              if (this.notice.length > 0) {
                this.hint(this.notice)
              }
            }.width('100%').padding(ToolLayout.card)
          }
          if (this.result !== null) {
            GlassCard() {
              Column({ space: ToolLayout.controlGap }) {
                this.heading(`匹配结果 · ${this.result.count} 处`)
                if (this.result.count > 0) {
                  this.hint('区间从 0 开始，含起点、不含终点，按 UTF-16 计。明细最多展示前 30 处，长值省略。')
                  this.output(this.result.details)
                  GlassButton({
                    label: '复制全部匹配（逐行）', fillWidth: true, isEnabled: this.result.matches.length > 0,
                    onAction: () => { this.copyText(this.result?.matches ?? ''); }
                  }).width('100%')
                } else {
                  this.hint('未找到匹配项，替换后文本不变。')
                }
              }.width('100%').padding(ToolLayout.card)
            }
            GlassCard() {
              Column({ space: ToolLayout.controlGap }) {
                this.heading('替换预览')
                if (this.result.preview.length > 0) {
                  this.output(this.result.preview)
                  GlassButton({
                    label: '复制替换结果', fillWidth: true,
                    onAction: () => { this.copyText(this.result?.preview ?? ''); }
                  }).width('100%')
                } else {
                  this.hint('替换结果为空字符串')
                }
              }.width('100%').padding(ToolLayout.card)
            }
          }
          Row().height(8)
        }
        .width('100%').alignItems(HorizontalAlign.Start)
        .constraintSize({ maxWidth: 800 }).padding(ToolLayout.scrollArea(0))
      }
    }
  }
}
