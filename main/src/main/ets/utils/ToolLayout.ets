/** 工具页布局（vp）。顶部系统避让由导航容器负责，底部安全区由各页外层负责。 */
export class ToolLayout {
  static readonly edge: number = 16;
  static readonly top: number = 8;
  static readonly gap: number = 12;
  static readonly card: number = 12;
  static readonly controlGap: number = 10;
  static readonly field: number = 10;

  static headerArea(): Padding {
    return { left: ToolLayout.edge, right: ToolLayout.edge, top: ToolLayout.top };
  }

  static scrollArea(top: number = ToolLayout.top): Padding {
    return { left: ToolLayout.edge, right: ToolLayout.edge, top: top, bottom: 24 };
  }

  static fixedArea(safeBottom: string): Padding {
    return { left: ToolLayout.edge, right: ToolLayout.edge, top: ToolLayout.top, bottom: safeBottom };
  }
}
