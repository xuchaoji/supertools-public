import { ToolScroll } from '../components/ToolScroll';
import { ToolLayout } from '../utils/ToolLayout';
import { HMRouter } from '@hadss/hmrouter';
import promptAction from '@ohos.promptAction';
import { image } from '@kit.ImageKit';
import { fileIo } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { common } from '@kit.AbilityKit';
import { generateBarcode, scanCore } from '@kit.ScanKit';
import { mediaquery } from '@kit.ArkUI';
import { JSON } from '@kit.ArkTS';
import { PreferencesUtil } from '@pura/harmony-utils';
import { PageNames } from '../constant/PageNames';
import { SpKeys } from '../constant/SpKeys';
import { WallpaperHost } from '../components/WallpaperHost';
import { GlassCard } from '../components/GlassCard';
import { GlassButton } from '../components/GlassButton';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { QrCodeUtil } from '../utils/QrCodeUtil';
import { SafeArea } from '../utils/SafeArea';

const TAG: string = 'QrCodePage';

/** 生成图尺寸（px），越大越清晰；ScanKit 建议范围 [200, 4096] */
const QR_PIXEL: number = 640;
/** 生成图边距（px），ScanKit 范围 [1, 10] */
const QR_MARGIN: number = 4;
/** 文本长度上限（ScanKit 建议最多 512 字符） */
const MAX_TEXT_LENGTH: number = 512;
/** 历史记录条数上限 */
const HISTORY_LIMIT: number = 30;
// QrCodeUtil 使用固定缓存文件，跨页面实例也不能同时覆盖正在导出的 PNG。
let exportInProgress: boolean = false;

/** 历史记录项 */
interface QrHistoryItem {
  text: string;
  ts: number;
}

@HMRouter({ pageUrl: PageNames.QR_CODE_PAGE })
@ComponentV2
export struct QrCodePage {
  /** 输入文本 */
  @Local inputText: string = '';
  /** 当前二维码 PixelMap */
  @Local qrPm: image.PixelMap | undefined = undefined;
  /** 生成中（防重复点击） */
  @Local isGenerating: boolean = false;
  /** 保存中（防重复点击） */
  @Local isSaving: boolean = false;
  /** 历史记录（最新在前） */
  @Local historyList: Array<QrHistoryItem> = [];
  /** 沉浸光感：跟随系统深/浅色模式 */
  @Local isDark: boolean = false;
  /** 页面出现时缓存底部安全区，避免 build 中同步查询窗口服务。 */
  @Local safeBottom: string = '0px';
  private themeMq: mediaquery.MediaQueryListener | null = null;
  private active: boolean = false;
  private generation: number = 0;
  @Local encodedText: string = '';

  aboutToAppear(): void {
    this.active = true;
    this.safeBottom = SafeArea.bottom();
    this.initThemeListener();
    this.loadHistory();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.generation++;
    // 保存任务仍在读取的图片由其 finally 释放。
    if (this.qrPm && !this.isSaving) this.releaseImage(this.qrPm);
    this.themeMq?.off('change');
    this.themeMq = null;
  }

  /** 订阅系统深/浅色模式变化，驱动文字阴影等可读性参数 */
  private initThemeListener(): void {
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

  // ===================== 历史记录 =====================

  private loadHistory(): void {
    try {
      const raw: string = PreferencesUtil.getStringSync(SpKeys.QR_HISTORY, '');
      if (!raw) {
        this.historyList = [];
        return;
      }
      const list: Array<QrHistoryItem> = JSON.parse(raw) as Array<QrHistoryItem>;
      this.historyList = Array.isArray(list) ? list : [];
    } catch (e) {
      console.error(`[${TAG}] loadHistory failed: ${JSON.stringify(e)}`);
      this.historyList = [];
    }
  }

  private persistHistory(): void {
    try {
      PreferencesUtil.putSync(SpKeys.QR_HISTORY, JSON.stringify(this.historyList));
    } catch (e) {
      console.error(`[${TAG}] persistHistory failed: ${JSON.stringify(e)}`);
    }
  }

  /** 记录一条历史：去重、最新在前、截断上限 */
  private addHistory(text: string): void {
    const trimmed: string = text.trim();
    if (trimmed.length === 0) {
      return;
    }
    const next: Array<QrHistoryItem> = [];
    next.push({ text: trimmed, ts: Date.now() });
    for (const item of this.historyList) {
      if (item.text !== trimmed) {
        next.push(item);
      }
    }
    this.historyList = next.length > HISTORY_LIMIT ? next.slice(0, HISTORY_LIMIT) : next;
    this.persistHistory();
  }

  private removeHistory(index: number): void {
    if (index < 0 || index >= this.historyList.length) {
      return;
    }
    const next: Array<QrHistoryItem> = [];
    for (let i = 0; i < this.historyList.length; i++) {
      if (i !== index) {
        next.push(this.historyList[i]);
      }
    }
    this.historyList = next;
    this.persistHistory();
  }

  private clearHistory(): void {
    this.historyList = [];
    try {
      PreferencesUtil.putSync(SpKeys.QR_HISTORY, '');
    } catch (e) {
      console.error(`[${TAG}] clearHistory failed: ${JSON.stringify(e)}`);
    }
  }

  private formatTime(ts: number): string {
    const d: Date = new Date(ts);
    const pad = (n: number): string => (n < 10 ? '0' + n.toString() : n.toString());
    return `${pad(d.getHours())}:${pad(d.getMinutes())}`;
  }

  // ===================== 生成 / 保存 =====================

  private async releaseImage(pm: image.PixelMap): Promise<void> {
    try {
      await pm.release();
    } catch (e) {
      console.error(`[${TAG}] release image failed: ${JSON.stringify(e)}`);
    }
  }

  private updateInput(value: string): void {
    if (!this.active || this.isSaving || value === this.inputText) return;
    this.generation++;
    this.isGenerating = false;
    this.inputText = value;
    const old = this.qrPm;
    this.qrPm = undefined;
    this.encodedText = '';
    if (old) this.releaseImage(old);
  }

  private async generateQr(): Promise<void> {
    if (!this.active || this.isGenerating || this.isSaving) return;
    const content: string = this.inputText.trim();
    if (content.length === 0) {
      promptAction.showToast({ message: '请先输入或粘贴文本', duration: 1500 });
      return;
    }
    if (content.length > MAX_TEXT_LENGTH) {
      promptAction.showToast({ message: `内容过长，最多 ${MAX_TEXT_LENGTH} 字符`, duration: 2000 });
      return;
    }
    const task = ++this.generation;
    this.isGenerating = true;
    try {
      const options: generateBarcode.CreateOptions = {
        scanType: scanCore.ScanType.QR_CODE,
        width: QR_PIXEL,
        height: QR_PIXEL,
        margin: QR_MARGIN,
        level: generateBarcode.ErrorCorrectionLevel.LEVEL_M
      };
      const pm: image.PixelMap = await generateBarcode.createBarcode(content, options);
      if (task !== this.generation) {
        this.releaseImage(pm);
        return;
      }
      const old = this.qrPm;
      this.qrPm = pm;
      this.encodedText = content;
      if (old) this.releaseImage(old);
      this.addHistory(content);
      promptAction.showToast({ message: '二维码已生成', duration: 1000 });
    } catch (e) {
      if (task !== this.generation) return;
      console.error(`[${TAG}] generateQr failed: ${JSON.stringify(e)}`);
      promptAction.showToast({ message: '二维码生成失败', duration: 2000 });
    } finally {
      if (task === this.generation) this.isGenerating = false;
    }
  }

  /** 保存二维码到相册：PNG 写入缓存 → 系统创建相册弹窗授权 */
  private async saveToAlbum(): Promise<void> {
    const pm = this.qrPm;
    if (!this.active || !pm || this.isSaving || this.isGenerating || this.encodedText !== this.inputText.trim()) {
      return;
    }
    if (exportInProgress) {
      promptAction.showToast({ message: '正在保存其他二维码，请稍后重试', duration: 1500 });
      return;
    }
    exportInProgress = true;
    this.isSaving = true;
    let srcFile: fileIo.File | null = null;
    let desFile: fileIo.File | null = null;
    try {
      const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const srcPath: string = await QrCodeUtil.savePngToCache(context, pm);
      if (!this.active) return;
      const phAccessHelper: photoAccessHelper.PhotoAccessHelper = photoAccessHelper.getPhotoAccessHelper(context);
      const srcFileUris: Array<string> = [srcPath];
      const photoCreationConfigs: Array<photoAccessHelper.PhotoCreationConfig> = [{
        fileNameExtension: 'png',
        photoType: photoAccessHelper.PhotoType.IMAGE
      }];
      const desFileUris: Array<string> = await phAccessHelper.showAssetsCreationDialog(srcFileUris, photoCreationConfigs);
      if (!desFileUris || desFileUris.length === 0) {
        if (this.active) promptAction.showToast({ message: '已取消保存', duration: 1000 });
        return;
      }
      desFile = await fileIo.open(desFileUris[0], fileIo.OpenMode.WRITE_ONLY);
      srcFile = await fileIo.open(srcPath, fileIo.OpenMode.READ_ONLY);
      await fileIo.copyFile(srcFile.fd, desFile.fd);
      if (this.active) promptAction.showToast({ message: '二维码已保存到相册', duration: 1500 });
    } catch (e) {
      console.error(`[${TAG}] saveToAlbum failed: ${JSON.stringify(e)}`);
      if (this.active) promptAction.showToast({ message: '保存失败', duration: 1500 });
    } finally {
      if (srcFile) {
        try { fileIo.closeSync(srcFile); } catch (e) { console.error(`[${TAG}] close source failed`); }
      }
      if (desFile) {
        try { fileIo.closeSync(desFile); } catch (e) { console.error(`[${TAG}] close destination failed`); }
      }
      exportInProgress = false;
      if (this.active) {
        this.isSaving = false;
      } else {
        this.releaseImage(pm);
      }
    }
  }

  // ===================== UI =====================

  build() {
    // 全局壁纸宿主：背景透明，任意页面继承主页沉浸光感壁纸
    WallpaperHost() {
      ToolScroll({
        safeBottom: this.safeBottom, maxWidth: 800,
        title: '二维码生成', subtitle: '粘贴文本，一键生成可保存的二维码'
      }) {
        Column({ space: ToolLayout.gap }) {
          // ---------- 输入卡片 ----------
          GlassCard() {
            Column({ space: ToolLayout.controlGap }) {
              Row() {
                Text('文本内容')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('sys.color.font_primary'))
                  .textShadow(ImmersiveStyles.textShadow(this.isDark))
                Blank()
                Text(`${this.inputText.length}/${MAX_TEXT_LENGTH}`)
                  .fontSize(11)
                  .fontColor($r('sys.color.font_secondary'))
                  .textShadow(ImmersiveStyles.textShadow(this.isDark))
                  .fontFamily('monospace')
              }
              .width('100%')

              TextArea({ text: this.inputText, placeholder: '粘贴或输入文本，生成二维码…' })
                .height(104)
                .width('100%')
                .fontSize(14)
                .fontColor($r('sys.color.font_primary'))
                .placeholderFont({ size: 13 })
                .placeholderColor($r('sys.color.font_secondary'))
                .backgroundColor(ImmersiveStyles.inputBg()).backdropBlur(ImmersiveStyles.inputBlur())
                .borderRadius(ImmersiveStyles.inputRadius())
                .border({ width: 1, color: ImmersiveStyles.inputRim(this.isDark) })
                .padding(ToolLayout.field)
                .enabled(!this.isSaving)
                .onChange((value: string) => { this.updateInput(value); })

              Row({ space: ToolLayout.controlGap }) {
                GlassButton({
                  label: '清空',
                  fillWidth: true,
                  isEnabled: !this.isSaving,
                  onAction: () => { this.updateInput(''); }
                })
                  .layoutWeight(1)

                GlassButton({
                  label: this.isGenerating ? '生成中…' : '生成二维码',
                  fillWidth: true,
                  bgColor: $r('sys.color.comp_background_emphasize'),
                  textColor: $r('sys.color.font_on_primary'),
                  strokeWidth: 0,
                  fontWeight: FontWeight.Medium,
                  isEnabled: !this.isGenerating && !this.isSaving,
                  onAction: () => { this.generateQr(); }
                })
                  .layoutWeight(1.5)
              }
              .width('100%')
            }
            .width('100%')
            .padding(ToolLayout.card)
          }

          // ---------- 二维码预览卡片 ----------
          if (this.qrPm) {
            GlassCard() {
              Column({ space: 12 }) {
                // 白色底承载二维码，保证任意背景下扫码清晰
                Stack() {
                  Image(this.qrPm)
                    .width(230)
                    .height(230)
                    .objectFit(ImageFit.Contain)
                    .borderRadius(8)
                }
                .width(246)
                .height(246)
                .backgroundColor('#FFFFFF')
                .borderRadius(12)
                .shadow({ radius: 12, color: 'rgba(0, 0, 0, 0.25)', offsetX: 0, offsetY: 3 })

                Text(this.encodedText)
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontSize(12)
                  .fontColor($r('sys.color.font_secondary'))
                  .textShadow(ImmersiveStyles.textShadow(this.isDark))

                Row({ space: ToolLayout.controlGap }) {
                  GlassButton({
                    label: this.isSaving ? '保存中…' : '保存到相册',
                    fillWidth: true,
                    iconRes: $r('app.media.export'),
                    bgColor: $r('sys.color.comp_background_emphasize'),
                    textColor: $r('sys.color.font_on_primary'),
                    strokeWidth: 0,
                    btnHeight: 42,
                    fontWeight: FontWeight.Medium,
                    isEnabled: !this.isSaving && !this.isGenerating && this.encodedText === this.inputText.trim(),
                    onAction: () => { this.saveToAlbum(); }
                  })
                    .layoutWeight(1)

                  GlassButton({
                    label: '重新生成',
                    fillWidth: true,
                    btnHeight: 42,
                    isEnabled: !this.isGenerating && !this.isSaving,
                    onAction: () => { this.generateQr(); }
                  })
                    .layoutWeight(1)
                }
                .width('100%')
              }
              .width('100%')
              .padding(ToolLayout.card)
            }
          }

          // ---------- 历史记录卡片 ----------
          GlassCard() {
            Column({ space: 8 }) {
              Row() {
                Circle({ width: 8, height: 8 })
                  .fill($r('sys.color.comp_foreground_primary'))
                Text('历史记录')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('sys.color.font_emphasize'))
                  .textShadow(ImmersiveStyles.textShadow(this.isDark))
                  .margin({ left: 6 })
                Text(`(${this.historyList.length})`)
                  .fontSize(11)
                  .fontColor($r('sys.color.font_secondary'))
                  .textShadow(ImmersiveStyles.textShadow(this.isDark))
                  .fontFamily('monospace')
                  .margin({ left: 4 })
                Blank()
                Text('清空')
                  .fontSize(12)
                  .fontColor($r('sys.color.font_secondary'))
                  .textShadow(ImmersiveStyles.textShadow(this.isDark))
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .border({ width: 1, color: ImmersiveStyles.cardDivider(this.isDark) })
                  .borderRadius(6)
                  .visibility(this.historyList.length > 0 ? Visibility.Visible : Visibility.None)
                  .onClick(() => {
                    this.clearHistory();
                    promptAction.showToast({ message: '历史已清空', duration: 1000 });
                  })
              }
              .width('100%')
              .padding({ bottom: 4 })

              if (this.historyList.length === 0) {
                Text('暂无历史，生成过的文本会出现在这里，点击可快速切换')
                  .fontSize(12)
                  .fontColor($r('sys.color.font_secondary'))
                  .textShadow(ImmersiveStyles.textShadow(this.isDark))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .padding({ top: 10, bottom: 10 })
                  .opacity(0.8)
              } else {
                ForEach(this.historyList, (item: QrHistoryItem, index: number) => {
                  Row() {
                    Text(this.formatTime(item.ts))
                      .fontSize(10)
                      .fontColor($r('sys.color.font_secondary'))
                      .textShadow(ImmersiveStyles.textShadow(this.isDark))
                      .fontFamily('monospace')
                      .constraintSize({ minWidth: 40 })
                    Text(item.text)
                      .fontSize(13)
                      .fontColor($r('sys.color.font_primary'))
                      .textShadow(ImmersiveStyles.textShadow(this.isDark))
                      .maxLines(1)
                      .ellipsisMode(EllipsisMode.END)
                      .layoutWeight(1)
                      .margin({ left: 8, right: 8 })
                    Text('✕')
                      .fontSize(12)
                      .fontColor($r('sys.color.font_secondary'))
                      .textShadow(ImmersiveStyles.textShadow(this.isDark))
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(4)
                      .backgroundColor('rgba(128, 128, 128, 0.15)')
                      .onClick(() => this.removeHistory(index))
                  }
                  .width('100%')
                  .padding({ left: 10, right: 10, top: 9, bottom: 9 })
                  .borderRadius(8)
                  .backgroundColor('rgba(128, 128, 128, 0.10)')
                  // 点击历史：回填输入框并快速生成
                  .onClick(() => {
                    if (this.isSaving) return;
                    this.updateInput(item.text);
                    this.generateQr();
                  })
                }, (item: QrHistoryItem, index: number) => item.ts.toString() + '_' + index.toString())
              }
            }
            .width('100%')
            .padding(ToolLayout.card)
          }

          // 底部呼吸空间
          Row()
            .height(16)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        // [Pad大屏适配] 限制最大宽度
        .constraintSize({ maxWidth: 800 })
        .padding(ToolLayout.scrollArea(0))
      }
    }
  }
}
