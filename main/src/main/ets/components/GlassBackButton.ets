import { mediaquery } from '@kit.ArkUI';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { LightSense } from '../utils/LightSense';
import { Readability } from '../utils/Readability';
import { PanelTabs } from './PanelTabs';

// 只绘制返回键；点击、长按和无障碍说明由宿主绑定，避免劫持独立任务或网页历史。
@ComponentV2
export struct GlassBackButton {
  @Param diameter: number = 38;
  @Param iconSize: number = 20;
  @Param icon: Resource = $r('app.media.back_arrow');
  @Param ink: ResourceColor = $r('sys.color.font_primary');
  @Param wallpaperSurface: boolean = true;
  @Local isDark: boolean = false;
  private reading = Readability.state();
  private themeMq: mediaquery.MediaQueryListener | null = null;

  @Computed
  get panelLevel(): number {
    return LightSense.panelLevel();
  }

  aboutToAppear(): void {
    try {
      this.themeMq = this.getUIContext().getMediaQuery().matchMediaSync('(dark-mode: true)');
      this.isDark = this.themeMq.matches;
      this.themeMq.on('change', (event: mediaquery.MediaQueryResult) => {
        this.isDark = event.matches;
      });
    } catch {
      this.isDark = false;
    }
  }

  aboutToDisappear(): void {
    this.themeMq?.off('change');
    this.themeMq = null;
  }

  build() {
    Stack() {
      if (this.panelLevel > 0) {
        PanelTabs({ level: this.panelLevel, panelHeight: this.diameter, panelRadius: this.diameter / 2 })
      }
      Row() {
        Image(this.icon).width(this.iconSize).height(this.iconSize).objectFit(ImageFit.Contain)
          .fillColor(this.ink).accessibilityLevel('no')
      }
      .width('100%').height('100%').justifyContent(FlexAlign.Center)
      .backgroundColor(Readability.button(this.reading.level, this.wallpaperSurface && this.reading.hasWallpaper,
        this.isDark))
    }
    .width(this.diameter).height(this.diameter).borderRadius(this.diameter / 2).clip(true)
    .backgroundColor(this.panelLevel > 0 ? Color.Transparent : ImmersiveStyles.cardBase(this.isDark))
    .backgroundBlurStyle(this.panelLevel > 0 ? BlurStyle.NONE : ImmersiveStyles.cardBlurStyle(),
      { colorMode: ThemeColorMode.SYSTEM })
    .border({ width: this.panelLevel > 0 ? 0 : ImmersiveStyles.cardRimWidth(),
      color: ImmersiveStyles.cardOuterRim(this.isDark) })
    .visualEffect(this.panelLevel > 0 ? undefined : LightSense.lightVisualEffect())
    .shadow({ radius: 8, color: this.panelLevel > 0 ? Color.Transparent : ImmersiveStyles.cardShadow(this.isDark),
      offsetY: 2 })
  }
}
