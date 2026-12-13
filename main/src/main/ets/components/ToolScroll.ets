import { PageHeader } from './PageHeader';
import { ToolLayout } from '../utils/ToolLayout';
import { ScrollHeader } from '../utils/ScrollHeader';
import { HMRouterMgr } from '@hadss/hmrouter';

/** 标题和滚动区是兄弟节点，反向滚动不必等内容回到第一行。 */
@ComponentV2
export struct ToolScroll {
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param safeBottom: string = '0px';
  @Param bar: BarState = BarState.Auto;
  @Param maxWidth: Length = '100%';
  @Event onBack: () => void = () => { HMRouterMgr.pop(); };
  @BuilderParam content: () => void;
  @Local header: ScrollHeader = new ScrollHeader();
  private scroller: Scroller = new Scroller();

  build() {
    Column() {
      if (!this.header.hidden) {
        Column() {
          PageHeader({ title: this.title, subtitle: this.subtitle, onBack: this.onBack })
        }
        .width('100%')
        .constraintSize({ maxWidth: this.maxWidth })
        .padding({ left: ToolLayout.edge, right: ToolLayout.edge, top: ToolLayout.top, bottom: ToolLayout.gap })
        .transition(ScrollHeader.transition())
      }
      Scroll(this.scroller) {
        this.content()
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(this.bar)
      .padding({ bottom: this.safeBottom })
      .onDidScroll((_x: number, dy: number, state: ScrollState) => {
        this.header.update(this.getUIContext(), dy, state, this.scroller.currentOffset().yOffset);
      })
      .onReachStart(() => this.header.reset(this.getUIContext()))
    }
    .width('100%')
    .height('100%')
  }
}
