import { bundleManager } from '@kit.AbilityKit';
import { HMRouter } from '@hadss/hmrouter';
import { PageNames } from '../constant/PageNames';
import { SettingGroup } from '../components/SettingGroup';
import { SettingsLink, settingsHeader } from '../components/SettingsLink';

@HMRouter({ pageUrl: PageNames.ABOUT_PAGE })
@ComponentV2
export struct AboutPage {
  private readonly versionName: string = bundleManager.getBundleInfoForSelfSync(
    bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName;

  build() {
    Column() {
      settingsHeader('关于')
      Scroll() {
        Column() {
          Image($r('app.media.layered_icon'))
            .width(84)
            .height(84)
            .borderRadius(20)
            .margin({ top: 36, bottom: 18 })
          Text($r('app.string.app_name'))
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.font_primary'))
          Text(`版本 ${this.versionName}`)
            .fontSize(15)
            .fontColor($r('sys.color.font_secondary'))
            .margin({ top: 8, bottom: 40 })
          SettingGroup() {
            ListItem() {
              SettingsLink({ title: '隐私声明', destination: PageNames.PRIVACY_PAGE })
            }
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 600 })
        .padding({ left: 16, right: 16, bottom: 48 })
      }
      .align(Alignment.Top)
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('sys.color.background_secondary'))
  }
}
