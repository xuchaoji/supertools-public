import { HMRouterMgr } from '@hadss/hmrouter';
import { PageHeader } from './PageHeader';
import { WallpaperHost } from './WallpaperHost';
import { ToolLayout } from '../utils/ToolLayout';

@ComponentV2
export struct SettingsLink {
  @Require @Param title: string;
  @Require @Param destination: string;
  @Param toolNames: string[] | undefined = undefined;

  build() {
    Row() {
      Text(this.title)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
        .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(16)
        .fontColor([$r('sys.color.font_secondary')])
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding(16)
    .accessibilityGroup(true)
    .onClick(() => {
      if (this.toolNames) {
        HMRouterMgr.push({ pageUrl: this.destination, param: this.toolNames.slice() });
      } else {
        HMRouterMgr.push({ pageUrl: this.destination });
      }
    })
  }
}

// 二级页统一由壁纸宿主铺底，只有正文区域避让手势条。
@ComponentV2
export struct SettingsPage {
  @Require @Param title: string;
  @Param bottom: string = '0px';
  @Event onBack: () => void = () => { HMRouterMgr.pop(); };
  @BuilderParam content: () => void;

  build() {
    WallpaperHost({ readingScene: 'data' }) {
      Column() {
        PageHeader({ title: this.title, onBack: this.onBack })
          .padding(ToolLayout.headerArea())
          .margin({ bottom: ToolLayout.gap })
        this.content()
      }
      .width('100%').height('100%').padding({ bottom: this.bottom })
    }
  }
}
