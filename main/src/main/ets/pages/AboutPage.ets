import { GlassCard } from '../components/GlassCard';
import { bundleManager } from '@kit.AbilityKit';
import { HMRouter } from '@hadss/hmrouter';
import { PageNames } from '../constant/PageNames';
import { SettingGroup } from '../components/SettingGroup';
import { SettingsLink, SettingsPage } from '../components/SettingsLink';
import { SafeArea } from '../utils/SafeArea';

@HMRouter({ pageUrl: PageNames.ABOUT_PAGE })
@ComponentV2
export struct AboutPage {
  private readonly versionName: string = bundleManager.getBundleInfoForSelfSync(
    bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName;

  build() {
    SettingsPage({ title: '关于', bottom: SafeArea.bottom() }) {
      Scroll() {
        Column() {
          Image($r('app.media.chaoji_bust_style'))
            .width(84)
            .height(84)
            .borderRadius(20)
            .margin({ top: 36, bottom: 18 })
          Column() {
            GlassCard({ cardWidth: 'auto' }) {
              Column({ space: 8 }) {
                Text($r('app.string.app_name'))
                  .fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('sys.color.font_primary'))
                Text(`版本 ${this.versionName}`)
                  .fontSize(15).fontColor($r('sys.color.font_secondary'))
              }
              .padding({ left: 24, right: 24, top: 14, bottom: 14 })
            }
          }.margin({ bottom: 32 })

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
  }
}
