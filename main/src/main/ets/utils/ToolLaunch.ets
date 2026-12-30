import { router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { HMRouterMgr } from '@hadss/hmrouter';
import { PreferencesUtil } from '@pura/harmony-utils';
import { PageNames } from '../constant/PageNames';
import { ToolId } from '../model/ToolRegistry';

interface LaunchTarget {
  id: ToolId;
  ability: string;
  route: string;
}

const targets: LaunchTarget[] = [
  { id: ToolId.PROXY, ability: 'ProxyAbility', route: PageNames.PROXY_PAGE },
  { id: ToolId.CPAMC, ability: 'CpamcAbility', route: PageNames.CPAMC_PAGE },
  { id: ToolId.SSH, ability: 'SshAbility', route: PageNames.SSH_PAGE },
  { id: ToolId.DSH, ability: 'DSHPanelAbility', route: 'dsh/pages/Index' },
  { id: ToolId.HDC, ability: 'HdcAbility', route: PageNames.HDC_DEBUG_PAGE },
  { id: ToolId.MARKDOWN, ability: 'MarkdownAbility', route: PageNames.MARKDOWN_NOTES_PAGE },
  { id: ToolId.LOCAL_WEB, ability: 'LocalWebAbility', route: PageNames.LOCAL_WEB_PAGE },
  { id: ToolId.H5, ability: 'BrowserAbility', route: PageNames.H5_PAGE }
];

export class ToolLaunch {
  private static target(id: string): LaunchTarget | undefined {
    return targets.find((item: LaunchTarget) => item.id === id);
  }

  static supports(id: string): boolean {
    return ToolLaunch.target(id) !== undefined;
  }

  static isIndependent(id: string): boolean {
    const target = ToolLaunch.target(id);
    return target !== undefined && PreferencesUtil.getBooleanSync(`independent.${target.ability}`, true);
  }

  static setIndependent(id: string, value: boolean): void {
    const target = ToolLaunch.target(id);
    if (target) PreferencesUtil.putSync(`independent.${target.ability}`, value);
  }

  static independentId(route: string): string | undefined {
    const target = targets.find((item: LaunchTarget) => item.route === route);
    return target && ToolLaunch.isIndependent(target.id) ? target.id : undefined;
  }

  static async open(ui: UIContext, id: string, independent?: boolean): Promise<void> {
    const target = ToolLaunch.target(id);
    if (!target) throw new Error('Unknown tool');
    if (independent ?? ToolLaunch.isIndependent(id)) {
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
