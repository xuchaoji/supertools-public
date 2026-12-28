import { common } from '@kit.AbilityKit';
import { AppUtil } from '@pura/harmony-utils';
import { HdcDebugPage } from './HdcDebugPage';
import { MarkdownNotesPage } from './MarkdownNotesPage';
import { H5Page } from './H5Page';
import { LocalWebPage } from './LocalWebPage';
import { WebHistoryPage } from './WebHistoryPage';
import { WallpaperHost } from '../components/WallpaperHost';

// 每个窗口持有自己的返回处理和导航栈，不能让独立页 pop 主工具箱。
@Entry
@Component
struct ToolTask {
  private host: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
  private stack: NavPathStack = new NavPathStack();
  private handleBack: () => boolean = () => false;
  private handleHide: () => void = () => {};

  aboutToAppear(): void {
    if (this.host.abilityInfo.name === 'LocalWebAbility') {
      this.stack.pushPath({ name: 'service' }, false);
    }
  }

  onBackPress(): boolean {
    return this.handleBack();
  }

  onPageHide(): void {
    this.handleHide();
  }

  @Builder
  webDestination(name: string) {
    if (name === 'service') {
      LocalWebPage({
        onExit: () => { this.host.terminateSelf(); },
        onHistory: () => { this.stack.pushPath({ name: 'history' }); }
      })
    } else {
      NavDestination() {
        WebHistoryPage({ onExit: () => { this.stack.pop(); } })
      }.hideTitleBar(true)
    }
  }

  build() {
    Stack() {
      WallpaperHost({ fullScreen: true }) {
        this.taskContent()
      }
    }
  }

  @Builder
  private taskContent() {
    Stack() {
      if (this.host.abilityInfo.name === 'HdcAbility') {
        HdcDebugPage({ onExit: () => { this.host.terminateSelf(); } })
      } else if (this.host.abilityInfo.name === 'MarkdownAbility') {
        MarkdownNotesPage({
          standalone: true,
          onExit: () => { this.host.terminateSelf(); },
          bindTask: (back: () => boolean, hide: () => void) => {
            this.handleBack = back;
            this.handleHide = hide;
          }
        })
      } else if (this.host.abilityInfo.name === 'BrowserAbility') {
        H5Page({
          onExit: () => { this.host.terminateSelf(); },
          bindBack: (back: () => boolean) => { this.handleBack = back; }
        })
      } else {
        Navigation(this.stack) {}
          .mode(NavigationMode.Stack)
          .hideNavBar(true)
          .navDestination(this.webDestination)
      }
    }
    .width('100%').height('100%')
    .padding({ top: `${AppUtil.getStatusBarHeight()}px` })
  }
}
