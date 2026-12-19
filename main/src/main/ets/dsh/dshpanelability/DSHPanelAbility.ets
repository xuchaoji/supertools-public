import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';

const DOMAIN = 0x0000;

export default class DSHPanelAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
    this.captureDeepLink(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onNewWant');
    this.captureDeepLink(want);
  }

  /** A `dsh://connect?...` launch or a notification button is staged for the page. */
  private captureDeepLink(want: Want): void {
    const parameters: Record<string, Object> | undefined = want.parameters;
    if (parameters !== undefined) {
      if (parameters['panelOpenWeb'] === true) {
        AppStorage.setOrCreate<boolean>('pendingPetWeb', true);
        return;
      }
      const decision: string = `${parameters['panelDecision'] ?? ''}`;
      const approvalId: string = `${parameters['panelApprovalId'] ?? ''}`;
      if (decision.length > 0 && approvalId.length > 0) {
        AppStorage.setOrCreate<string>('pendingDecision', `${approvalId}|${decision}`);
        hilog.info(DOMAIN, 'testTag', 'notification decision staged: %{public}s', decision);
        return;
      }
    }
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  /** Dark mode flips the bar glyphs; the bars themselves stay transparent. */
  private applySystemBars(colorMode: ConfigurationConstant.ColorMode | undefined): void {
    const dark: boolean = colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    // Pages and presenters read this to re-theme the floating ball and cards.
    AppStorage.setOrCreate<boolean>('panel.dark', dark);
    const content: string = dark ? '#F2F4F7' : '#182431';
    try {
      window.getLastWindow(this.context).then((mainWindow: window.Window) => {
        mainWindow.setWindowSystemBarProperties({
          statusBarColor: '#00000000',
          statusBarContentColor: content,
          navigationBarColor: '#00000000',
          navigationBarContentColor: content
        }).catch(() => {});
        mainWindow.setWindowBackgroundColor(dark ? '#000000' : '#F2F3F5');
      }).catch(() => {});
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to style system bars: %{public}s', JSON.stringify(err));
    }
  }

  /** System light/dark switched while the app is alive. */
  onConfigurationUpdate(newConfig: Configuration): void {
    this.applySystemBars(newConfig.colorMode);
  }
  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Main window is created, set main page for this ability
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');

    windowStage.loadContent('dsh/pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
    });

    // Immersive layout: content draws under the system bars and the page supplies
    // its own frosted surfaces, so the bars stay transparent.
    try {
      windowStage.getMainWindow().then((mainWindow: window.Window) => {
        mainWindow.setWindowLayoutFullScreen(true).catch(() => {});
        try {
          const topAvoidArea: window.AvoidArea = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
          const navAvoidArea: window.AvoidArea = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
          const topVp: number = px2vp(topAvoidArea.topRect.height);
          const bottomVp: number = px2vp(navAvoidArea.bottomRect.height);
          AppStorage.setOrCreate<number>('topInset', topVp > 0 ? topVp : 38);
          AppStorage.setOrCreate<number>('bottomInset', bottomVp > 0 ? bottomVp : 16);

          mainWindow.on('avoidAreaChange', (data: window.AvoidAreaOptions) => {
            if (data.type === window.AvoidAreaType.TYPE_SYSTEM) {
              const h: number = px2vp(data.area.topRect.height);
              AppStorage.setOrCreate<number>('topInset', h > 0 ? h : 38);
            } else if (data.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
              const b: number = px2vp(data.area.bottomRect.height);
              AppStorage.setOrCreate<number>('bottomInset', b > 0 ? b : 16);
            }
          });
        } catch (insetErr) {
          hilog.warn(DOMAIN, 'testTag', 'Failed to read initial avoid area: %{public}s', JSON.stringify(insetErr));
        }
      }).catch(() => {});
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to style system bars: %{public}s', JSON.stringify(err));
    }

    // No forced colour mode: every surface is resource-tokenised, so the app follows
    // the system light/dark setting. Only the bar glyph colour needs flipping here.
    this.applySystemBars(this.context.config.colorMode);
  }

  onWindowStageDestroy(): void {
    // Main window is destroyed, release UI related resources
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    AppStorage.setOrCreate<boolean>('panelForeground', true);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    AppStorage.setOrCreate<boolean>('panelForeground', false);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }
}
