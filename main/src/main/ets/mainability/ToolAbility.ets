import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { AppUtil } from '@pura/harmony-utils';
import { GlobalContextHolder } from '../utils/GlobalContextHolder';

import { PageNames } from '../constant/PageNames';

// 内部 Ability 共用窗口初始化，不覆盖主窗口的路由、事件和 WindowStage。
export default class ToolAbility extends UIAbility {
  onWindowStageCreate(stage: window.WindowStage): void {
    if (!GlobalContextHolder.getInstance().uiAbilityContext) {
      AppUtil.init(this.context);
    }
    const name = this.context.abilityInfo.name;
    const entry = name === 'ProxyAbility' ? PageNames.PROXY_PAGE :
      name === 'CpamcAbility' ? PageNames.CPAMC_PAGE : 'pages/ToolTask';
    const win = stage.getMainWindowSync();
    win.setWindowLayoutFullScreen(true).then(() => {
      return win.setWindowSystemBarProperties({ statusBarColor: '#00000000', navigationBarColor: '#00000000' });
    }).catch(() => {
      console.warn('ToolAbility: immersive layout unavailable');
    }).then(() => stage.loadContent(entry)).catch((err: Error) => {
      console.error(`ToolAbility: ${err.message}`);
    });
  }
}
