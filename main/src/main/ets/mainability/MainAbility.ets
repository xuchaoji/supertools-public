import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { applyToolBars } from '../utils/ToolBars';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { display, window } from '@kit.ArkUI';
import { HMRouterMgr } from '@hadss/hmrouter';
import { AppUtil, GlobalContext, PreferencesUtil } from '@pura/harmony-utils';
import { FloatWindowUtil } from '../utils/FloatWindowUtil';
import { BackgroundServiceManager } from '../utils/BackgroundServiceManager';
import { GlobalContextHolder } from '../utils/GlobalContextHolder';
import { SpKeys } from '../constant/SpKeys';
import { systemShare } from '@kit.ShareKit';
import { SftpInbox } from '../ssh/SftpInbox';
import { Toast } from '../utils/Toast';
import { CommonViewModel } from '../viewmodel/CommonViewModel';
import { FloatClockManager } from '../capabilities/floatingclock/FloatClockManager';
import { StressFloatWindowManager } from '../capabilities/floatingstress/StressWindowManager';
import { WebServerUtil } from '../utils/WebServerUtil';
import { WindowStageHolder } from '../utils/WindowStageHolder';
import advertising from '@hw-ads/ads';
import { TargetConstants } from 'main/ets/TargetConstants';
import { getQuickRoute } from '../widget/QuickData';
import { setWebRunning } from '../widget/WebMonitor';

const DOMAIN = 0x0000;

const TAG: string = 'MainAbility';

export default class MainAbility extends UIAbility {
  private barWindow?: window.Window;

  onConfigurationUpdate(config: Configuration): void {
    if (this.barWindow && config.colorMode !== undefined) {
      applyToolBars(this.barWindow, config.colorMode).catch(() => {});
    }
  }
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    try {
      advertising.init(this.context);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'Ads SDK init skipped or already initialized');
    }
    this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
    AppUtil.init(this.context);
    BackgroundServiceManager.init(this.context);
    FloatWindowUtil.init(this.context);
    GlobalContextHolder.getInstance().uiAbilityContext = this.context;
    setWebRunning(WebServerUtil.getInstance().isRunning);
    HMRouterMgr.openLog("INFO")
    HMRouterMgr.init({ context: this.context })
    AppStorage.setOrCreate<string>('PendingQuickAction', '');
    this.receiveQuickAction(want);
    this.restoreSavedState();
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.receiveQuickAction(want);
  }

  private receiveQuickAction(want: Want): void {
    if (want.action === 'ohos.want.action.sendData') {
      this.receiveFiles(want);
      return;
    }
    if (!want.parameters) return;
    let params: Record<string, Object> = want.parameters;
    const nested = params['params'];
    if (!params['quickTool'] && nested) {
      try {
        params = typeof nested === 'string' ? JSON.parse(nested) as Record<string, Object> :
          nested as Record<string, Object>;
      } catch (_) {
        return;
      }
    }
    if (!params) return;
    const key = params['quickTool'];
    const id = params['quickFormId'];
    const size = params['quickSize'];
    if (typeof key !== 'string' || !getQuickRoute(key) || typeof id !== 'string' ||
      !/^\d{1,20}$/.test(id) || (size !== '4' && size !== '8')) return;
    // 一次写入完整请求。保留十进制字符串，避免长卡片 ID 转 number 后丢精度。
    AppStorage.setOrCreate<string>('PendingQuickAction', `${key}:${id}:${size}`);
  }

  private async receiveFiles(want: Want): Promise<void> {
    const token = SftpInbox.clear();
    try {
      if (!PreferencesUtil.getBooleanSync(SpKeys.PRIVACY_AGREE, false) ||
        !PreferencesUtil.getBooleanSync(SpKeys.ENABLE_H5_VISIBLE, false)) {
        Toast.show('请先同意隐私政策并开启开发者工具，再分享文件');
        return;
      }
      const data = await systemShare.getSharedData(want);
      const records = data.getRecords();
      if (!records.length || records.length > 50) throw new Error('count');
      const files: string[] = records.map((record: systemShare.SharedRecord) => record.uri || '');
      if (SftpInbox.put(token, files, this.context.abilityInfo.bundleName)) {
        Toast.show('请在 10 分钟内进入 SSH → SFTP → 本机文件 → 接收分享，核对后上传');
      } else Toast.show('分享文件无效或重名，请使用系统文件选择器');
    } catch (_) { Toast.show('无法接收分享，请选择 1 至 50 个普通文件'); }
  }

  restoreSavedState(): void {
    const ctx = this.context;
    const TAG = '[StateRestore]';

    if (!PreferencesUtil.getBooleanSync(SpKeys.PRIVACY_AGREE, false)) {
      console.info(`${TAG} privacy not agreed, skip all restore`);
      return;
    }

    if (!PreferencesUtil.getBooleanSync(SpKeys.AUTO_START_ENABLED, true)) {
      console.info(`${TAG} auto-start disabled, skip all restore`);
      return;
    }

    try {
      const clockOn = PreferencesUtil.getBooleanSync(SpKeys.FLOAT_CLOCK_ON, false);
      console.info(`${TAG} reading FLOAT_CLOCK_ON = ${clockOn}`);
      // AG 上架版无悬浮窗权限，恢复时跳过悬浮时钟，避免无权限拉起悬浮窗
      if (clockOn && ctx && TargetConstants.HAS_FLOATING_PERM) {
        CommonViewModel.getInstance().floatingClockOn = true;
        FloatClockManager.show(ctx);
        console.info(`${TAG} float clock restored`);
      } else {
        console.info(`${TAG} float clock skip (on=${clockOn}, ctx=${!!ctx}, perm=${TargetConstants.HAS_FLOATING_PERM})`);
      }
    } catch (e) {
      console.error(`${TAG} restore float clock failed: ${JSON.stringify(e)}`);
    }

    try {
      const stressOn = PreferencesUtil.getBooleanSync(SpKeys.CPU_STRESS_ON, false);
      console.info(`${TAG} reading CPU_STRESS_ON = ${stressOn}`);
      // AG 上架版无悬浮窗权限，恢复时跳过悬浮压测，避免无权限拉起悬浮窗
      if (stressOn && ctx && TargetConstants.HAS_FLOATING_PERM) {
        CommonViewModel.getInstance().cpuStressOn = true;
        StressFloatWindowManager.getInstance().show(ctx);
        console.info(`${TAG} cpu stress restored`);
      } else {
        console.info(`${TAG} cpu stress skip (on=${stressOn}, ctx=${!!ctx}, perm=${TargetConstants.HAS_FLOATING_PERM})`);
      }
    } catch (e) {
      console.error(`${TAG} restore cpu stress failed: ${JSON.stringify(e)}`);
    }

    try {
      // 只恢复用户主动开启过的服务，首次启动保持关闭。
      const wsOn = PreferencesUtil.getBooleanSync(SpKeys.WEB_SERVER_ON, false);
      console.info(`${TAG} reading WEB_SERVER_ON = ${wsOn}`);
      if (wsOn && ctx) {
        WebServerUtil.getInstance().init(ctx.filesDir + '/wwwroot', 8088);
        WebServerUtil.getInstance().start().then(() => {
          const ip = WebServerUtil.getInstance().getIpAddress();
          if (TargetConstants.HAS_FLOATING_PERM) {
            FloatWindowUtil.showFloatWindow();
          }
          BackgroundServiceManager.startWebServer(ip);
          console.info(`${TAG} web server restored`);
        }).catch((err: Object) => {
          console.error(`${TAG} web server start failed: ${JSON.stringify(err)}`);
        });
      } else {
        console.info(`${TAG} web server skip (on=${wsOn}, ctx=${!!ctx})`);
      }
    } catch (e) {
      console.error(`${TAG} restore web server failed: ${JSON.stringify(e)}`);
    }
  }

  onDestroy(): void {
    SftpInbox.clear();
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // 存一份 WindowStage：游戏页要用它创建横幅广告子窗口
    WindowStageHolder.set(windowStage);
    // Main window is created, set main page for this ability
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');

    const loadPage = (): void => {
      windowStage.loadContent('pages/Index', (err) => {
        if (err.code) {
          hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
          return;
        }
        hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
      });
    };

    // 必须先让全屏布局真正生效，再加载页面：
    // setWindowLayoutFullScreen 是异步的，若页面在标志生效前完成首次布局，
    // expandSafeArea 等安全区延伸在冷启动时不会覆盖状态栏（状态栏露出灰白背景）。
    // 因此把 loadContent 放到全屏 Promise 成功回调中执行。
    try {
      const mainWindow = windowStage.getMainWindowSync();
      this.barWindow = mainWindow;
      mainWindow.setWindowLayoutFullScreen(true).then(() => {
        // 底部手势条系统栏透明：否则页面铺满后，最底部仍会露出一条白色导航条，
        // 设置壁纸时会出现“壁纸到最底部突然断掉”的白色边距。
        return applyToolBars(mainWindow, this.context.config.colorMode);
      }).then(() => {
        loadPage();
      }).catch((e: Object) => {
        hilog.error(DOMAIN, 'testTag', 'setWindowLayoutFullScreen failed: %{public}s', JSON.stringify(e));
        loadPage();
      });
    } catch (e) {
      hilog.error(DOMAIN, 'testTag', 'getMainWindowSync failed: %{public}s', JSON.stringify(e));
      loadPage();
    }
  }

  onWindowStageDestroy(): void {
    this.barWindow = undefined;
    // Main window is destroyed, release UI related resources
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    // 后台任务统一由 BackgroundServiceManager 根据实际服务状态管理，
    // 前台切换不能无条件停止，否则会中断仍在运行的 Web/录屏服务。
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }
}
