import { PanelTabs } from './PanelTabs';
import { mediaquery } from '@kit.ArkUI';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { LightSense } from '../utils/LightSense';
import { Readability } from '../utils/Readability';

@ComponentV2
export struct SettingGroup {
  private reading = Readability.state();
  // 接受子组件内容
  @BuilderParam content: () => void;
  @Param panelLevel: number = LightSense.panelLevel();
  @Local panelHeight: number = 0;
  @Param vis:boolean = true;
  // 沉浸光感：跟随系统深/浅色模式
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
      // 使用 List 的 ListItemGroup 样式来实现归类
      List() {
        ListItemGroup() {
          this.content()
        }
        .borderRadius(ImmersiveStyles.cardRadius())
        .clip(true)
        .backgroundColor(this.panelLevel > 0 ? Color.Transparent : ImmersiveStyles.panelBase(this.isDark))
        .backdropBlur(this.panelLevel > 0 ? 0 : ImmersiveStyles.panelBlur())
        .linearGradient({
          angle: 135,
          colors: this.panelLevel > 0 ? [[Color.Transparent, 0], [Color.Transparent, 1]] : ImmersiveStyles.panelSurface(this.isDark)
        })
        .border({ width: this.panelLevel > 0 ? 0 : ImmersiveStyles.cardRimWidth(), color: ImmersiveStyles.cardOuterRim(this.isDark) })
        .visualEffect(this.panelLevel > 0 ? undefined : LightSense.lightVisualEffect())
        // 核心功能：自动添加分割线
        .divider({
          strokeWidth: '1px',
          color: ImmersiveStyles.cardDivider(this.isDark),
          startMargin: '16vp',
          endMargin: '16vp'
        })
      }
      .width('100%')
      .height('auto') // 高度自适应内容
      .borderRadius(ImmersiveStyles.cardRadius())
      .backgroundColor(Readability.surface(this.reading.level, this.reading.hasWallpaper, this.isDark))
      .scrollBar(BarState.Off)
      .onAreaChange((_old: Area, area: Area) => {
        const h = Number(area.height);
        if (h !== this.panelHeight) {
          this.panelHeight = h;
        }
      })
    }
    .width('100%')
    .visibility(this.vis ? Visibility.Visible : Visibility.None)
    // 柔和投影（与工具箱卡片一致，依据圆角边界生成）
    .borderRadius(ImmersiveStyles.cardRadius())
    .shadow({
      radius: 14,
      color: this.panelLevel > 0 ? Color.Transparent : ImmersiveStyles.cardShadow(this.isDark),
      offsetX: 0,
      offsetY: 4
    })
  }
}
