import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { common, wantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';

export class KeepAlivePresenter {
  private context: common.UIAbilityContext;
  private running: boolean = false;
  private taskId: number = -1;
  private mode: string = '';

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  isRunning(): boolean {
    return this.running;
  }

  getMode(): string {
    return this.mode;
  }

  async start(): Promise<string> {
    if (this.running) {
      return `already:${this.mode}`;
    }
    const bundleName: string = this.context.abilityInfo.bundleName;
    const abilityName: string = this.context.abilityInfo.name;
    const agent = await wantAgent.getWantAgent({
      wants: [{ bundleName: bundleName, abilityName: abilityName }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    });

    // Path A: legacy data-transfer keep-alive (normal permission).
    try {
      await backgroundTaskManager.startBackgroundRunning(
        this.context,
        backgroundTaskManager.BackgroundMode.DATA_TRANSFER,
        agent
      );
      this.running = true;
      this.mode = 'DATA_TRANSFER';
      this.watchCancel();
      return 'DATA_TRANSFER';
    } catch (error) {
      const businessError: BusinessError = error as BusinessError;
      console.error(`[panel] DATA_TRANSFER failed: ${businessError.code} ${businessError.message}`);
      this.mode = `failed:${businessError.code}`;
      return this.mode;
    }
  }

  async stop(): Promise<void> {
    if (!this.running) {
      return;
    }
    try {
      if (this.taskId >= 0) {
        await backgroundTaskManager.stopBackgroundRunning(this.context, this.taskId);
      } else {
        await backgroundTaskManager.stopBackgroundRunning(this.context);
      }
    } catch (error) {
      const businessError: BusinessError = error as BusinessError;
      console.warn(`[panel] stop keep-alive failed: ${businessError.code}`);
    }
    this.running = false;
    this.taskId = -1;
    this.mode = '';
  }

  /** The system can revoke the task (low speed / long pause); surface it. */
  private watchCancel(): void {
    try {
      backgroundTaskManager.on('continuousTaskCancel', (info: backgroundTaskManager.ContinuousTaskCancelInfo) => {
        console.warn(`[panel] continuous task cancelled: ${info.reason}`);
        this.running = false;
      });
    } catch {
      // Older builds may not expose the callback; ignore.
    }
  }
}
