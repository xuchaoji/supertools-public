import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * Web 服务、SSH、调试代理与录屏共用的连续后台任务协调器。
 * 这是项目中唯一允许直接调用 start/stopBackgroundRunning 的 owner。
 */
export class BackgroundServiceManager {
  private static readonly NOTIFICATION_ID: number = 10001;

  /** 业务服务状态。 */
  private static isServerRunning: boolean = false;
  private static proxyActive: boolean = false;
  private static isRecording: boolean = false;
  private static currentServiceInfo: string = '';

  /** 系统连续任务的真实状态，仅在系统调用成功后更新。 */
  private static taskActive: boolean = false;
  private static currentMode: number = -1;
  private static context: common.UIAbilityContext | null = null;
  private static runningContext: common.UIAbilityContext | null = null;
  private static sshOwners: Map<number, common.UIAbilityContext> = new Map();

  // 只在 SSH PTY 已建立时申请；独立窗口不能覆盖 MainAbility 的 context。
  static async setSshActive(owner: number, ctx: common.UIAbilityContext | null): Promise<boolean> {
    if (ctx) {
      BackgroundServiceManager.sshOwners.set(owner, ctx);
    } else if (!BackgroundServiceManager.sshOwners.delete(owner)) {
      return true;
    }
    await BackgroundServiceManager.enqueueRefresh(ctx !== null);
    return BackgroundServiceManager.taskActive && BackgroundServiceManager.currentMode ===
      backgroundTaskManager.BackgroundMode.DATA_TRANSFER;
  }

  /** 串行化 start/stop，避免 Web 与录屏同时切换造成竞态。 */
  private static transitionQueue: Promise<void> = Promise.resolve();

  static init(context: common.UIAbilityContext): void {
    BackgroundServiceManager.context = context;
  }

  static async startWebServer(info: string, userInitiated: boolean = false): Promise<void> {
    BackgroundServiceManager.isServerRunning = true;
    BackgroundServiceManager.currentServiceInfo = info;
    await BackgroundServiceManager.enqueueRefresh(userInitiated);
  }

  static async stopWebServer(): Promise<void> {
    BackgroundServiceManager.isServerRunning = false;
    await BackgroundServiceManager.enqueueRefresh();
  }

  static async setProxyActive(active: boolean): Promise<boolean> {
    BackgroundServiceManager.proxyActive = active;
    await BackgroundServiceManager.enqueueRefresh(active);
    return BackgroundServiceManager.taskActive && BackgroundServiceManager.currentMode ===
      backgroundTaskManager.BackgroundMode.DATA_TRANSFER;
  }

  static async startRecordingTask(): Promise<void> {
    BackgroundServiceManager.isRecording = true;
    await BackgroundServiceManager.enqueueRefresh(true);
  }

  static async stopRecordingTask(): Promise<void> {
    BackgroundServiceManager.isRecording = false;
    await BackgroundServiceManager.enqueueRefresh();
  }

  private static enqueueRefresh(userInitiated: boolean = false): Promise<void> {
    const operation: Promise<void> = BackgroundServiceManager.transitionQueue.then(async () => {
      await BackgroundServiceManager.refreshBackgroundState(userInitiated);
    });
    // 队列本身始终恢复为 fulfilled，避免一次失败阻塞后续状态切换。
    BackgroundServiceManager.transitionQueue = operation.catch((err: Object) => {
      console.error(`[BackgroundService] 状态切换失败: ${JSON.stringify(err)}`);
    });
    return BackgroundServiceManager.transitionQueue;
  }

  private static getTargetMode(): number {
    if (BackgroundServiceManager.isRecording) {
      return backgroundTaskManager.BackgroundMode.AUDIO_RECORDING;
    }
    if (BackgroundServiceManager.isServerRunning || BackgroundServiceManager.proxyActive ||
      BackgroundServiceManager.sshOwners.size > 0) {
      return backgroundTaskManager.BackgroundMode.DATA_TRANSFER;
    }
    return -1;
  }

  private static async refreshBackgroundState(userInitiated: boolean): Promise<void> {
    const targetMode: number = BackgroundServiceManager.getTargetMode();
    const running = BackgroundServiceManager.runningContext;
    if (targetMode < 0) {
      if (running) await BackgroundServiceManager.stopTaskIfActive(running);
      await BackgroundServiceManager.cancelNotification();
      return;
    }

    const sshOnly = !BackgroundServiceManager.isRecording && !BackgroundServiceManager.isServerRunning &&
      !BackgroundServiceManager.proxyActive;
    const context = sshOnly ? Array.from(BackgroundServiceManager.sshOwners.values())[0] : BackgroundServiceManager.context;
    if (!context) throw new Error('BackgroundServiceManager 未初始化 Context');

    if (userInitiated) {
      await BackgroundServiceManager.ensureNotificationPermission(context);
    }

    // 已有任务且模式发生变化：先停止旧模式，再申请新模式。
    if (running && (running !== context || BackgroundServiceManager.currentMode !== targetMode)) {
      await BackgroundServiceManager.stopTaskIfActive(running);
      console.info('[BackgroundService] 已停止旧后台模式，准备切换');
    }

    if (!BackgroundServiceManager.taskActive) {
      const wantAgentObj: WantAgent = await BackgroundServiceManager.createWantAgent(context);
      await backgroundTaskManager.startBackgroundRunning(context,
        targetMode as backgroundTaskManager.BackgroundMode, wantAgentObj);
      BackgroundServiceManager.taskActive = true;
      BackgroundServiceManager.runningContext = context;
      BackgroundServiceManager.currentMode = targetMode;
      console.info(`[BackgroundService] 后台任务启动成功，mode=${targetMode}`);
    }

    if (await notificationManager.isNotificationEnabled()) {
      await BackgroundServiceManager.publishNotification();
    }
  }

  private static async stopTaskIfActive(context: common.UIAbilityContext): Promise<void> {
    if (!BackgroundServiceManager.taskActive) {
      console.info('[BackgroundService] 无活动后台任务，跳过停止');
      return;
    }

    await backgroundTaskManager.stopBackgroundRunning(context);
    BackgroundServiceManager.runningContext = null;
    BackgroundServiceManager.taskActive = false;
    BackgroundServiceManager.currentMode = -1;
    console.info('[BackgroundService] 所有后台服务已停止');
  }

  private static async ensureNotificationPermission(context: common.UIAbilityContext): Promise<void> {
    try {
      const isEnabled: boolean = await notificationManager.isNotificationEnabled();
      if (!isEnabled) {
        console.info('[BackgroundService] 通知权限关闭，申请用户授权');
        await notificationManager.requestEnableNotification(context);
      }
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      // 通知权限异常不应阻止系统连续任务申请，但需要保留诊断信息。
      console.error(`[BackgroundService] 请求通知权限异常: ${error.code}, ${error.message}`);
    }
  }

  private static async cancelNotification(): Promise<void> {
    try {
      await notificationManager.cancel(BackgroundServiceManager.NOTIFICATION_ID);
    } catch (err) {
      console.error(`[BackgroundService] 取消通知失败: ${JSON.stringify(err)}`);
    }
  }

  private static async publishNotification(): Promise<void> {
    const context: common.UIAbilityContext | null = BackgroundServiceManager.runningContext;
    if (!context) {
      return;
    }

    const title: string = BackgroundServiceManager.isRecording ?
      '超熵实验室：正在录屏' : '超熵实验室：服务运行中';
    const services: string[] = [];
    if (BackgroundServiceManager.isRecording) services.push('录屏中');
    if (BackgroundServiceManager.isServerRunning) services.push(`本地服务: ${BackgroundServiceManager.currentServiceInfo}`);
    if (BackgroundServiceManager.proxyActive) services.push('网络抓包代理已开启');
    if (BackgroundServiceManager.sshOwners.size > 0) services.push('SSH 终端已连接');
    const text: string = services.join(' · ');

    try {
      const wantAgentObj: WantAgent = await BackgroundServiceManager.createWantAgent(context);
      const notificationRequest: notificationManager.NotificationRequest = {
        id: BackgroundServiceManager.NOTIFICATION_ID,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: title,
            text: text,
            additionalText: BackgroundServiceManager.isRecording ? '录屏服务' : '数据传输服务'
          }
        },
        isOngoing: true,
        isUnremovable: true,
        tapDismissed: false,
        color: 0xFF0000,
        wantAgent: wantAgentObj
      };
      await notificationManager.publish(notificationRequest);
    } catch (err) {
      console.error(`[BackgroundService] 发布通知失败: ${JSON.stringify(err)}`);
    }
  }

  private static async createWantAgent(context: common.UIAbilityContext): Promise<WantAgent> {
    const wantAgentInfo: wantAgent.WantAgentInfo = {
      wants: [{
        bundleName: context.abilityInfo.bundleName,
        abilityName: context.abilityInfo.name
      }],
      operationType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(wantAgentInfo);
  }
}
