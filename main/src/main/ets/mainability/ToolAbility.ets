import { Configuration, UIAbility } from '@kit.AbilityKit';
import { applyToolBars } from '../utils/ToolBars';
import { window } from '@kit.ArkUI';
import { AppUtil } from '@pura/harmony-utils';
import { GlobalContextHolder } from '../utils/GlobalContextHolder';

import { PageNames } from '../constant/PageNames';

// 内部 Ability 共用窗口初始化，不覆盖主窗口的路由、事件和 WindowStage。
export default class ToolAbility extends UIAbility {
  private toolWindow?: window.Window;

  onConfigurationUpdate(config: Configuration): void {
    if (this.toolWindow && config.colorMode !== undefined) {
      applyToolBars(this.toolWindow, config.colorMode).catch(() => {});
    }
  }

  onWindowStageDestroy(): void { this.toolWindow = undefined; }

  onWindowStageCreate(stage: window.WindowStage): void {
    if (!GlobalContextHolder.getInstance().uiAbilityContext) {
      AppUtil.init(this.context);
    }
    const name = this.context.abilityInfo.name;
    const entry = name === 'ProxyAbility' ? PageNames.PROXY_PAGE :
      name === 'SshAbility' ? PageNames.SSH_PAGE :
      name === 'CpamcAbility' ? PageNames.CPAMC_PAGE : 'pages/ToolTask';
    const win = stage.getMainWindowSync();
    this.toolWindow = win;
    win.setWindowLayoutFullScreen(true).then(() => {
      return applyToolBars(win, this.context.config.colorMode);
    }).catch(() => {
      console.warn('ToolAbility: immersive layout unavailable');
    }).then(() => stage.loadContent(entry)).catch((err: Error) => {
      console.error(`ToolAbility: ${err.message}`);
    });
  }
}
