import { LightSense } from '../utils/LightSense';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';

// 仅作背景：在横向底部 TabBar 的自定义项内使用原生材质，避免悬浮栏强制胶囊圆角。
@ComponentV2
export struct PanelTabs {
  @Param @Require level: number;
  @Param @Require panelHeight: number;
  @Param panelRadius: number = ImmersiveStyles.cardRadius();

  @Builder
  surface() {
    Row()
      .width('100%')
      .height(this.panelHeight)
      .borderRadius(this.panelRadius)
      .systemMaterial(LightSense.tabSystemMaterial(this.level))
  }

  build() {
    Tabs({ barPosition: BarPosition.End }) {
      TabContent() {
        Row().width(0).height(0)
      }
      .backgroundColor(Color.Transparent)
      .tabBar(this.surface())
    }
    .width('100%')
    .height(this.panelHeight)
    .vertical(false)
    .barMode(BarMode.Fixed)
    .barHeight(this.panelHeight, true)
    .barOverlap(true)
    .backgroundColor(Color.Transparent)
    .barBackgroundColor(Color.Transparent)
    .barBackgroundBlurStyle(BlurStyle.NONE)
    .scrollable(false)
    .focusable(false)
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no-hide-descendants')
  }
}
