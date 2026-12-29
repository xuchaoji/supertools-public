import { HMRouter } from '@hadss/hmrouter';
import { common } from '@kit.AbilityKit';
import { mediaquery } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { picker } from '@kit.CoreFileKit';
import { PageNames } from '../constant/PageNames';
import { WallpaperHost } from '../components/WallpaperHost';
import { ToolScroll } from '../components/ToolScroll';
import { GlassCard } from '../components/GlassCard';
import { GlassButton } from '../components/GlassButton';
import { compareDigest, FileDigest, hashFile } from '../utils/FileHashUtil';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { SafeArea } from '../utils/SafeArea';
import { Toast } from '../utils/Toast';
import { ToolLayout } from '../utils/ToolLayout';

function fileLabel(uri: string): string {
  const path = uri.split('?')[0];
  const name = path.substring(path.lastIndexOf('/') + 1) || '所选文件';
  try {
    return decodeURIComponent(name);
  } catch (_) {
    return name;
  }
}

function byteLabel(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1048576) return `${(bytes / 1024).toFixed(2)} KiB`;
  if (bytes < 1073741824) return `${(bytes / 1048576).toFixed(2)} MiB`;
  return `${(bytes / 1073741824).toFixed(2)} GiB`;
}

@HMRouter({ pageUrl: PageNames.FILE_HASH_PAGE })
@ComponentV2
export struct FileHash {
  @Local isDark: boolean = false;
  @Local safeBottom: string = '0px';
  @Local picking: boolean = false;
  @Local running: boolean = false;
  @Local cancelling: boolean = false;
  @Local fileName: string = '';
  @Local done: number = 0;
  @Local total: number = -1;
  @Local status: string = '';
  @Local expected: string = '';
  @Local results: FileDigest[] = [];
  private themeMq: mediaquery.MediaQueryListener | null = null;
  private generation: number = 0;

  aboutToAppear(): void {
    this.safeBottom = SafeArea.bottom();
    try {
      this.themeMq = this.getUIContext().getMediaQuery().matchMediaSync('(dark-mode: true)');
      this.isDark = this.themeMq.matches;
      this.themeMq.on('change', (event: mediaquery.MediaQueryResult) => {
        this.isDark = event.matches;
      });
    } catch (_) {
      this.isDark = false;
    }
  }

  aboutToDisappear(): void {
    this.generation++;
    this.themeMq?.off('change');
    this.themeMq = null;
  }

  private async choose(): Promise<void> {
    if (this.picking || this.running) return;
    const task = ++this.generation;
    this.picking = true;
    let uri: string = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const uris = await new picker.DocumentViewPicker(context).select(options);
      if (task !== this.generation || !uris || !uris.length) return;
      uri = uris[0];
    } catch (_) {
      if (task === this.generation) Toast.show('未能选择文件');
      return;
    } finally {
      if (task === this.generation) this.picking = false;
    }
    this.fileName = fileLabel(uri);
    this.results = [];
    this.status = '';
    this.done = 0;
    this.total = -1;
    this.running = true;
    this.cancelling = false;
    try {
      const results = await hashFile(uri, () => task !== this.generation || this.cancelling,
        (done: number, total: number) => {
          this.done = done;
          this.total = total;
        });
      if (task === this.generation && !this.cancelling) {
        this.results = results;
        this.status = '计算完成';
      }
    } catch (_) {
      if (task === this.generation) this.status = '计算失败，请确认文件可读且未被修改后重试';
    } finally {
      if (task === this.generation) {
        if (this.cancelling) this.status = '已取消计算';
        this.running = false;
        this.cancelling = false;
      }
    }
  }

  private async copy(item: FileDigest): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, item.value);
      await pasteboard.getSystemPasteboard().setData(data);
      Toast.show(`已复制 ${item.name}`);
    } catch (_) {
      Toast.show('复制失败');
    }
  }

  @Builder
  heading(label: string) {
    Text(label)
      .fontSize(15).fontWeight(FontWeight.Bold)
      .fontColor($r('sys.color.font_primary'))
      .textShadow(ImmersiveStyles.textShadow(this.isDark))
  }

  @Builder
  fileCard() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        this.heading('待校验文件')
        Text(this.fileName || '选择一个文件，在本机计算四种哈希值')
          .fontSize(14).width('100%').wordBreak(WordBreak.BREAK_ALL)
          .fontColor($r('sys.color.font_primary'))
          .textShadow(ImmersiveStyles.textShadow(this.isDark))
        if (this.running) {
          Progress({ value: this.total > 0 ? this.done / this.total * 100 : 0, total: 100, type: ProgressType.Linear })
            .width('100%')
          Text(this.total < 0 ? '正在打开文件…' :
            `${byteLabel(this.done)} / ${byteLabel(this.total)} · ${this.total > 0 ? Math.floor(this.done / this.total * 100) : 0}%`)
            .fontSize(13).fontColor($r('sys.color.font_secondary'))
          GlassButton({ label: this.cancelling ? '正在取消…' : '取消计算', fillWidth: true,
            isEnabled: !this.cancelling, onAction: () => { this.cancelling = true; } })
            .width('100%')
        } else {
          if (this.status) {
            Text(this.total >= 0 ? `${byteLabel(this.total)} · ${this.status}` : this.status)
              .fontSize(13).fontColor($r('sys.color.font_secondary'))
              .textShadow(ImmersiveStyles.textShadow(this.isDark))
          }
          GlassButton({
            label: this.fileName ? '重新选择文件' : '选择文件', fillWidth: true, isEnabled: !this.picking,
            bgColor: $r('sys.color.comp_background_emphasize'), textColor: $r('sys.color.font_on_primary'),
            strokeWidth: 0, fontWeight: FontWeight.Medium, onAction: () => { this.choose(); }
          })
            .width('100%')
        }
      }
      .width('100%').padding(ToolLayout.card)
    }
  }

  @Builder
  compareCard() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        this.heading('对比校验值')
        TextArea({ text: this.expected, placeholder: '粘贴原始校验值，自动识别算法，忽略空白和大小写' })
          .height(96).width('100%').fontSize(14)
          .fontColor($r('sys.color.font_primary'))
          .placeholderFont({ size: 13 }).placeholderColor($r('sys.color.font_secondary'))
          .backgroundColor(ImmersiveStyles.inputBg()).backdropBlur(ImmersiveStyles.inputBlur())
          .borderRadius(ImmersiveStyles.inputRadius())
          .border({ width: 1, color: ImmersiveStyles.inputRim(this.isDark) })
          .padding(ToolLayout.field)
          .onChange((value: string) => { this.expected = value; })
        if (this.expected.length > 0) {
          Text(compareDigest(this.expected, this.results))
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('sys.color.font_primary'))
            .textShadow(ImmersiveStyles.textShadow(this.isDark))
          GlassButton({ label: '清空校验值', fillWidth: true, onAction: () => { this.expected = ''; } })
            .width('100%')
        }
      }
      .width('100%').padding(ToolLayout.card)
    }
  }

  build() {
    WallpaperHost() {
      ToolScroll({ safeBottom: this.safeBottom, maxWidth: 800,
        title: '文件哈希校验', subtitle: 'MD5、SHA1、SHA256、SHA512' }) {
        Column({ space: ToolLayout.gap }) {
          this.fileCard()
          this.compareCard()
          ForEach(this.results, (item: FileDigest) => {
            GlassCard() {
              Column({ space: ToolLayout.controlGap }) {
                Row() {
                  this.heading(item.name)
                  Blank()
                  GlassButton({ label: '复制', btnHeight: 32, onAction: () => { this.copy(item); } })
                }.width('100%')
                Text(item.value)
                  .fontSize(14).fontFamily('monospace').width('100%').wordBreak(WordBreak.BREAK_ALL)
                  .fontColor($r('sys.color.font_primary')).textShadow(ImmersiveStyles.textShadow(this.isDark))
              }
              .width('100%').padding(ToolLayout.card)
            }
          }, (item: FileDigest) => item.name + item.value)
          Row().height(8)
        }
        .width('100%').alignItems(HorizontalAlign.Start)
        .constraintSize({ maxWidth: 800 }).padding(ToolLayout.scrollArea(0))
      }
    }
  }
}
