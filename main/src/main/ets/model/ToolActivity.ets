// 仅保留当前进程的汇总状态；独立任务与应用内页面可同时存在。
@ObservedV2
export class ToolActivity {
  @Trace webPort: number = 0;
  @Trace proxy: string = '';
  @Trace hdcBusy: boolean = false;
  @Trace sshCount: number = 0;
  @Trace cpa: string = '';
  private sshWindows: Map<number, number> = new Map<number, number>();
  private cpaWindows: Map<number, number> = new Map<number, number>();
  private sequence: number = 0;

  nextWindow(): number { return ++this.sequence; }

  updateSsh(owner: number, ready: number): void {
    const old = this.sshWindows.get(owner) ?? 0;
    if (old === ready) return;
    if (ready === 0) this.sshWindows.delete(owner);
    else this.sshWindows.set(owner, ready);
    this.sshCount += ready - old;
  }

  updateCpa(owner: number, issues: number | null): void {
    if (issues === null) this.cpaWindows.delete(owner);
    else this.cpaWindows.set(owner, issues);
    if (!this.cpaWindows.size) this.cpa = '';
    else if (this.cpaWindows.size > 1) this.cpa = `${this.cpaWindows.size} 个管理窗口`;
    else {
      const count = Array.from(this.cpaWindows.values())[0];
      this.cpa = count < 0 ? '刷新失败' : `需检查 ${count} 项`;
    }
  }
}

export const toolActivity: ToolActivity = new ToolActivity();
