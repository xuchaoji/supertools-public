export class TargetConstants {
  // 是否有悬浮窗权限
  public static readonly HAS_FLOATING_PERM: boolean = false;

  // 是否AG上架target
  public static readonly IS_AG_TARGET: boolean = true;

  // HDC 调试能力开关（显式总闸，默认开启）。
  // AG 上架版并**不**靠这个常量隐藏入口：HomePage 里仍然沿用原有规则——
  // 入口默认隐藏，需要通过底部 Tab 组合点击（设置×3 → 工具箱×2 → 设置×3）写入 ENABLE_HDC_VISIBLE 后显示。
  // 只有确实要在某个 target 上彻底移除该能力时，才把它改成 false。
  public static readonly HDC_DEBUG_ENABLED: boolean = true;
}
