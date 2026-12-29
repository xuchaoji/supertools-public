import { router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { HMRouterMgr } from '@hadss/hmrouter';
import { PreferencesUtil } from '@pura/harmony-utils';
import { PageNames } from '../constant/PageNames';

interface LaunchTarget {
  name: string;
  ability: string;
  route: string;
}

const targets: LaunchTarget[] = [
  { name: '网络抓包', ability: 'ProxyAbility', route: PageNames.PROXY_PAGE },
  { name: 'CPAMC', ability: 'CpamcAbility', route: PageNames.CPAMC_PAGE },
  { name: 'SSH 终端', ability: 'SshAbility', route: PageNames.SSH_PAGE },
  { name: 'DSH 面板', ability: 'DSHPanelAbility', route: 'dsh/pages/Index' },
  { name: 'HDC 调试', ability: 'HdcAbility', route: PageNames.HDC_DEBUG_PAGE },
  { name: 'Markdown', ability: 'MarkdownAbility', route: PageNames.MARKDOWN_NOTES_PAGE },
  { name: '本地web服务', ability: 'LocalWebAbility', route: PageNames.LOCAL_WEB_PAGE },
  { name: 'H5 页面打开', ability: 'BrowserAbility', route: PageNames.H5_PAGE }
];

export class ToolLaunch {
  private static target(name: string): LaunchTarget | undefined {
    return targets.find((item: LaunchTarget) => item.name === name);
  }

  static supports(name: string): boolean {
    return ToolLaunch.target(name) !== undefined;
  }

  static isIndependent(name: string): boolean {
    const target = ToolLaunch.target(name);
    return target !== undefined && PreferencesUtil.getBooleanSync(`independent.${target.ability}`, true);
  }

  static setIndependent(name: string, value: boolean): void {
    const target = ToolLaunch.target(name);
    if (target) PreferencesUtil.putSync(`independent.${target.ability}`, value);
  }

  static independentName(route: string): string | undefined {
    const target = targets.find((item: LaunchTarget) => item.route === route);
    return target && ToolLaunch.isIndependent(target.name) ? target.name : undefined;
  }

  static async open(ui: UIContext, name: string, independent?: boolean): Promise<void> {
    const target = ToolLaunch.target(name);
    if (!target) throw new Error('Unknown tool');
    if (independent ?? ToolLaunch.isIndependent(name)) {
      const context = ui.getHostContext() as common.UIAbilityContext;
      await context.startAbility({ bundleName: context.abilityInfo.bundleName, abilityName: target.ability });
    } else if (target.ability === 'CpamcAbility' || target.ability === 'ProxyAbility' || target.ability === 'SshAbility') {
      await ui.getRouter().pushUrl({ url: target.route }, router.RouterMode.Single);
    } else if (target.ability === 'DSHPanelAbility') {
      await ui.getRouter().pushUrl({ url: target.route });
    } else {
      HMRouterMgr.push({ navigationId: 'MainNavigation', pageUrl: target.route });
    }
  }
}
