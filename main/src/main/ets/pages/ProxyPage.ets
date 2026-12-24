import { common } from '@kit.AbilityKit';
import { AppUtil } from '@pura/harmony-utils';
import { WallpaperHost } from '../components/WallpaperHost';
import { SafeArea } from '../utils/SafeArea';
import { ProxyPanel } from '../proxy/ProxyPanel';

@Entry
@Component
struct ProxyPage {
  private panelBack: () => boolean = () => false;

  onBackPress(): boolean {
    if (this.panelBack()) return true;
    return this.exitTask();
  }

  private exitTask(): boolean {
    const host = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (host.abilityInfo.name !== 'ProxyAbility') return false;
    host.terminateSelf().catch(() => { this.getUIContext().getRouter().back(); });
    return true;
  }

  build() {
    Stack() {
      WallpaperHost({ fullScreen: true }) {
        Column() {
          ProxyPanel({
            onExit: () => { if (!this.exitTask()) this.getUIContext().getRouter().back(); },
            bindBack: (handler: () => boolean) => { this.panelBack = handler; }
          })
        }.width('100%').height('100%')
        .padding({ top: `${AppUtil.getStatusBarHeight()}px`, bottom: SafeArea.bottom() })
      }
    }.width('100%').height('100%')
  }
}
