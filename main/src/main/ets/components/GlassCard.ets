import { mediaquery } from '@kit.ArkUI';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { LightSense } from '../utils/LightSense';
import { Readability } from '../utils/Readability';

import { PanelTabs } from './PanelTabs';

// 内容决定卡片尺寸；绝对定位的背板不参与测量，避免撑开 Scroll。
@ComponentV2
export struct GlassCard {
  @Local panelHeight: number = 0;
  @Param cardWidth: Length = '100%';
  @Param fillHeight: boolean = false;
  /** 不展示工具箱壁纸的独立主题页可关闭此衬底。 */
  @Param wallpaperSurface: boolean = true;
  private reading = Readability.state();

  @Computed
  get panelLevel(): number {
    return LightSense.panelLevel();
  }

  @BuilderParam content: () => void;
  /** 沉浸光感：跟随系统深/浅色模式 */
  @Local isDark: boolean = false;
  private themeMq: mediaquery.MediaQueryListener | null = null;

  aboutToAppear(): void {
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

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.panelLevel > 0 && this.panelHeight > 0) {
        PanelTabs({ level: this.panelLevel, panelHeight: this.panelHeight })
          .position({ x: 0, y: 0 })
      }
      Column() {
        this.content()
      }
      .width(this.cardWidth === 'auto' ? 'auto' : '100%')
      .height(this.fillHeight ? '100%' : 'auto')
      // 只染内容容器的背景，保留底层系统材质，不遮盖图片、视频或二维码。
      .backgroundColor(this.wallpaperSurface ?
        Readability.surface(this.reading.level, this.reading.hasWallpaper, this.isDark) : Color.Transparent)
      .onAreaChange((_old: Area, area: Area) => {
        const height = Number(area.height);
        if (Number.isFinite(height) && this.panelHeight !== height) {
          this.panelHeight = height;
        }
      })
    }
    .width(this.cardWidth)
    .height(this.fillHeight ? '100%' : 'auto')
    .borderRadius(ImmersiveStyles.cardRadius())
    .clip(true)
    .backgroundColor(this.panelLevel > 0 ? Color.Transparent : ImmersiveStyles.cardBase(this.isDark))
    .backgroundBlurStyle(this.panelLevel > 0 ? BlurStyle.NONE : ImmersiveStyles.cardBlurStyle(),
      { colorMode: ThemeColorMode.SYSTEM })
    .linearGradient({
      angle: 135,
      colors: this.panelLevel > 0 ? [[Color.Transparent, 0], [Color.Transparent, 1]] : ImmersiveStyles.cardSurfaceColors(this.isDark)
    })
    .border({ width: this.panelLevel > 0 ? 0 : ImmersiveStyles.cardRimWidth(), color: ImmersiveStyles.cardOuterRim(this.isDark) })
    .visualEffect(this.panelLevel > 0 ? undefined : LightSense.lightVisualEffect())
    .shadow({ radius: 14, color: this.panelLevel > 0 ? Color.Transparent : ImmersiveStyles.cardShadow(this.isDark), offsetY: 4 })
  }
}
