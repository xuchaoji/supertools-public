import { HMRouterMgr } from '@hadss/hmrouter';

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

@Builder
export function settingsHeader(title: string, onExit?: () => void) {
  Row({ space: 12 }) {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph($r('sys.symbol.chevron_left'))
        .fontSize(20)
        .fontColor([$r('sys.color.font_primary')])
    }
    .width(44)
    .height(44)
    .backgroundColor(Color.Transparent)
    .accessibilityText('返回')
    .onClick(() => {
      if (onExit) onExit();
      else HMRouterMgr.pop();
    })
    Text(title)
      .fontSize(22)
      .fontWeight(FontWeight.Bold)
      .fontColor($r('sys.color.font_primary'))
  }
  .padding({ left: 8 })
  .height(60)
  .width('100%')
  .backgroundColor($r('sys.color.background_secondary'))
}
