import { webview } from '@kit.ArkWeb';
import { FloatPetPresenter } from '../presenter/FloatPetPresenter';

import { BusinessError } from '@kit.BasicServicesKit';

class PetRefreshBridge {
  requestRefresh(): void {
    FloatPetPresenter.instance()?.requestRefresh();
  }
}

@Component
export struct PetCanvas {
  /** Set by FloatPetPresenter: bridge overlay (signed URL) or '' for the rawfile fallback. */
  @StorageProp('petOverlayRevision') @Watch('onOverlayUrlChanged') private revision: number = 0;
  @StorageProp('petStagePercent') @Watch('alignPet') private anchor: number = 50;
  @StorageProp('petTapHint') private tapHint: string = '';
  private ready: boolean = false;

  private alignPet(): void {
    if (!this.ready) return;
    const script: string = `document.documentElement.style.setProperty('--anchor','${this.anchor}vw');`;
    try {
      this.controller.runJavaScript(script, (error: BusinessError, result: string) => {
        if (error) console.warn(`[panel] pet alignment failed: ${error.code}`);
      });
    } catch {
      // The next page-end callback reapplies the latest anchor after navigation.
    }
  }

  private initialUrl: string = AppStorage.get<string>('petOverlayUrl') ?? '';

  private onOverlayUrlChanged(): void {
    this.ready = false;
    const url: string = AppStorage.get<string>('petOverlayUrl') ?? '';
    try {
      this.controller.loadUrl(url.length > 0 ? url : $rawfile('dshpet/pet.html'));
    } catch (error) {
      this.bridge.requestRefresh();
      console.warn(`[panel] pet overlay reload failed: ${JSON.stringify(error)}`);
    }
  }
  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: PetRefreshBridge = new PetRefreshBridge();

  build() {
    Stack() {
      Web({ src: this.initialUrl.length > 0 ? this.initialUrl : $rawfile('dshpet/pet.html'), controller: this.controller })
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Transparent)
        .javaScriptAccess(true)
        .mediaPlayGestureAccess(false)
        .onControllerAttached(() => {
          try {
            this.controller.registerJavaScriptProxy(this.bridge, 'petBridge', ['requestRefresh']);
            console.info('[panel] pet JS bridge registered');
          } catch (error) {
            console.error(`[panel] pet JS bridge failed: ${JSON.stringify(error)}`);
          }
        })
        .onPageEnd((event: OnPageEndEvent) => {
          this.ready = true;
          this.alignPet();
        })
        .onErrorReceive((event: OnErrorReceiveEvent) => {
          if (event.request.isMainFrame()) {
            this.bridge.requestRefresh();
          }
          console.warn(`[panel] pet overlay error: ${JSON.stringify(event.error)}`);
        })
      if (this.tapHint.length > 0) {
        Text(this.tapHint)
          .fontSize(12)
          .fontColor(Color.White)
          .backgroundColor('#DB253149')
          .padding(6)
          .borderRadius(10)
          .textAlign(TextAlign.Center)
          .maxLines(2)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }
}
