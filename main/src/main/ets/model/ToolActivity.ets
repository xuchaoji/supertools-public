// 只传汇总，不保存地址、密钥或凭据明细。窗口可能连接到同一实例。
export interface CpaActivity {
  issues: number;
  cooling: number;
  active: number;
  stale: boolean;
  failed: boolean;
}

// 仅保留当前进程的汇总状态；独立任务与应用内页面可同时存在。
@ObservedV2
export class ToolActivity {
  @Trace webPort: number = 0;
  @Trace proxy: string = '';
  @Trace hdcBusy: boolean = false;
  @Trace sshCount: number = 0;
  @Trace cpa: string = '';
  private sshWindows: Map<number, number> = new Map<number, number>();
  private cpaWindows: Map<number, CpaActivity> = new Map<number, CpaActivity>();
  private sequence: number = 0;

  nextWindow(): number { return ++this.sequence; }

  updateSsh(owner: number, ready: number): void {
    const old = this.sshWindows.get(owner) ?? 0;
    if (old === ready) return;
    if (ready === 0) this.sshWindows.delete(owner);
    else this.sshWindows.set(owner, ready);
    this.sshCount += ready - old;
  }

  updateCpa(owner: number, state: CpaActivity | null): void {
    if (state === null) this.cpaWindows.delete(owner);
    else this.cpaWindows.set(owner, state);
    const count = this.cpaWindows.size;
    if (!count) {
      this.cpa = '';
      return;
    }
    let failed = false;
    let stale = false;
    let issues = 0;
    let cooling = 0;
    let unavailable = 0;
    this.cpaWindows.forEach((item: CpaActivity) => {
      failed = failed || item.failed;
      stale = stale || item.stale;
      issues += item.issues;
      cooling += item.cooling;
      if (!item.active) unavailable++;
    });
    // 有过期或失败的窗口时，不把旧数据当作实时统计。
    let label = '运行正常';
    if (failed) label = '刷新失败';
    else if (stale) label = '等待刷新';
    else if (issues) label = `${issues} 项异常`;
    else if (unavailable === count) label = cooling ? '暂无可用凭据 · 冷却中' : '暂无可用凭据';
    else if (unavailable) label = `${unavailable} 窗口无可用凭据`;
    else if (cooling) label = `${cooling} 项冷却`;
    this.cpa = count > 1 ? `${count} 窗口 · ${label}` : label;
  }
}

export const toolActivity: ToolActivity = new ToolActivity();
