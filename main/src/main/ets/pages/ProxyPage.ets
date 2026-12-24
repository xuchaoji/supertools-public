import { AppUtil } from '@pura/harmony-utils';
import { WallpaperHost } from '../components/WallpaperHost';
import { SafeArea } from '../utils/SafeArea';
import { ProxyPanel } from '../proxy/ProxyPanel';

@Entry
@Component
struct ProxyPage {
  private panelBack: () => boolean = () => false;

  onBackPress(): boolean {
    return this.panelBack();
  }

  build() {
    Stack() {
      WallpaperHost({ fullScreen: true }) {
        Column() {
          ProxyPanel({
            onExit: () => { this.getUIContext().getRouter().back(); },
            bindBack: (handler: () => boolean) => { this.panelBack = handler; }
          })
        }.width('100%').height('100%')
        .padding({ top: `${AppUtil.getStatusBarHeight()}px`, bottom: SafeArea.bottom() })
      }
    }.width('100%').height('100%')
  }
}
