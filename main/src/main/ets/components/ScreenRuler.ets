import { display, window } from '@kit.ArkUI';

class Measurement {
  width: number = 0;
  height: number = 0;
  screenWidth: number = 0;
  screenHeight: number = 0;
  density: number = 1;
  top: number = 0;
  bottom: number = 0;
  left: number = 0;
  right: number = 0;

  // 同一边的状态栏、挖孔、手势条可能重叠，不累加。
  include(area: window.AvoidArea): void {
    this.top = Math.max(this.top, area.topRect.height);
    this.bottom = Math.max(this.bottom, area.bottomRect.height);
    this.left = Math.max(this.left, area.leftRect.width);
    this.right = Math.max(this.right, area.rightRect.width);
  }

  safeWidth(): number { return Math.max(0, this.width - this.left - this.right); }
  safeHeight(): number { return Math.max(0, this.height - this.top - this.bottom); }
  vp(px: number): string { return `${Math.round(px * 10 / this.density) / 10}`; }
}

@ComponentV2
export struct ScreenRuler {
  @Event closeRuler: () => void = () => {};
  @Local m: Measurement = new Measurement();
  @Local failed: boolean = false;
  private win?: window.Window;
  private previousOrientation?: window.Orientation;
  private refresh = (): void => {
    try {
      if (!this.win) {
        this.win = window.findWindow(this.getUIContext().getWindowName());
        this.win.on('avoidAreaChange', this.refresh);
        this.win.on('windowSizeChange', this.refresh);
        display.on('change', this.refresh);
        this.enableRotation(this.win);
      }
      const props = this.win.getWindowProperties();
      const screen = display.getDisplayByIdSync(props.displayId);
      const next = new Measurement();
      next.width = props.windowRect.width;
      next.height = props.windowRect.height;
      next.screenWidth = screen.width;
      next.screenHeight = screen.height;
      next.density = this.getUIContext().vp2px(100) / 100;
      next.include(this.win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM));
      next.include(this.win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT));
      next.include(this.win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR));
      this.m = next;
      this.failed = false;
    } catch (_) {
      this.failed = true;
    }
  };

  private enableRotation(win: window.Window): void {
    // 分窗等场景可能不允许应用控制方向，仍按实际窗口测量。
    try {
      this.previousOrientation = win.getPreferredOrientation();
      win.setPreferredOrientation(window.Orientation.AUTO_ROTATION).catch(() => {});
    } catch (_) {}
  }

  aboutToAppear(): void { this.refresh(); }
  aboutToDisappear(): void {
    this.win?.off('avoidAreaChange', this.refresh);
    this.win?.off('windowSizeChange', this.refresh);
    display.off('change', this.refresh);
    if (this.win && this.previousOrientation !== undefined) {
      this.win.setPreferredOrientation(this.previousOrientation).catch(() => {});
      this.previousOrientation = undefined;
    }
    this.win = undefined;
  }

  @Builder
  edge(label: string, value: number) {
    Text(`${label}  ${this.m.vp(value)} vp · ${value} px`)
      .fontSize(13).fontColor('#FFCB88').fontWeight(FontWeight.Medium)
  }

  @Builder
  dimensionBlock(label: string, w: number, h: number) {
    Column({ space: 3 }) {
      Text(label).fontSize(13).fontColor('#AABCCB')
      Text(`${this.m.vp(w)} × ${this.m.vp(h)} vp`).fontSize(24).fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF').maxLines(1).minFontSize(12).maxFontSize(24)
      Text(`${w} × ${h} px`).fontSize(14).fontColor('#74E8DA')
    }
  }

  build() {
    Stack() {
      if (this.failed) {
        Column({ space: 16 }) {
          Text('无法读取当前窗口的安全区').fontColor(Color.White)
          Button('重新读取').onClick(this.refresh)
          Button('关闭').onClick(() => this.closeRuler())
        }
      } else {
        Column({ space: 8 }) {
          this.edge('↑ 上', this.m.top)
          Scroll() {
            Column({ space: 12 }) {
              if (this.m.safeWidth() > this.m.safeHeight() && this.m.safeWidth() / this.m.density >= 540) {
                Row() {
                  this.dimensionBlock('屏幕  ·  宽 × 高', this.m.screenWidth, this.m.screenHeight)
                  this.dimensionBlock('窗口安全区  ·  宽 × 高', this.m.safeWidth(), this.m.safeHeight())
                }.width('100%').justifyContent(FlexAlign.SpaceEvenly)
              } else {
                this.dimensionBlock('屏幕  ·  宽 × 高', this.m.screenWidth, this.m.screenHeight)
                this.dimensionBlock('窗口安全区  ·  宽 × 高', this.m.safeWidth(), this.m.safeHeight())
              }
              if (this.m.width !== this.m.screenWidth || this.m.height !== this.m.screenHeight) {
                this.dimensionBlock('当前窗口', this.m.width, this.m.height)
              }
              Row() {
                this.edge('← 左', this.m.left)
                this.edge('右 →', this.m.right)
              }.width('100%').justifyContent(FlexAlign.SpaceBetween)
              Text(`1 vp = ${Number(this.m.density.toFixed(3))} px`).fontSize(12).fontColor('#AABCCB')
              Button('关闭标尺').fontSize(14).backgroundColor('#253E4C').onClick(() => this.closeRuler())
            }.width('100%')
          }.layoutWeight(1).width('100%').align(Alignment.Center)
          this.edge('↓ 下', this.m.bottom)
        }
        .width(`${this.m.safeWidth()}px`).height(`${this.m.safeHeight()}px`)
        .position({ x: `${this.m.left}px`, y: `${this.m.top}px` })
        .border({ width: '1px', color: '#74E8DA' }).backgroundColor('#0B1926').padding(12)
      }
    }
    .width('100%').height('100%').backgroundColor('#654128')
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT])
  }
}
