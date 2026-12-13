import { UIContext } from '@kit.ArkUI';

/** 每个工具页独立持有。只累计用户实际滚动的 vp，不把回弹、布局变化或日志自动跟随当成手势。 */
@ObservedV2
export class ScrollHeader {
  @Trace hidden: boolean = false;
  private distance: number = 0;
  private readonly threshold: number = 10;

  update(ui: UIContext, delta: number, state: ScrollState, position: number): void {
    if (position <= 0) {
      this.reset(ui);
      return;
    }
    if (state !== ScrollState.Scroll || delta === 0) {
      return;
    }
    if ((delta > 0) === this.hidden) {
      this.distance = 0;
      return;
    }
    this.distance += Math.abs(delta);
    if (this.distance >= this.threshold && (this.hidden || position >= this.threshold)) {
      this.setHidden(ui, !this.hidden);
    }
  }

  reset(ui: UIContext): void {
    this.setHidden(ui, false);
  }

  private setHidden(ui: UIContext, hidden: boolean): void {
    this.distance = 0;
    if (this.hidden === hidden) {
      return;
    }
    ui.animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
      this.hidden = hidden;
    });
  }

  static transition(): TransitionEffect {
    return TransitionEffect.translate({ y: '-100%' }).combine(TransitionEffect.OPACITY);
  }
}
