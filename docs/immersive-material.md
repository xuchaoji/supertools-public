# 原生卡片背板与底部 Tab 栏

基线 `cc655f7`，3.0.9。**新工具页使用 `GlassCard`，设置列表使用 `SettingGroup`，不要把 `systemMaterial` 直接挂到普通内容容器上。** 桌面服务卡片不在本方案内。

录屏列表每条 `RecordCard` 使用独立 `GlassCard`，展开播放时跟随内容高度。剪辑和导出预览在同一张填满弹层的 `GlassCard` 内滚动；光感开启时 `bindSheet` 使用透明底，关闭时恢复系统背景。真机检查展开、收起、滑动选段、切换格式和下拉关闭。

## 3.1.0 返回键与内置壁纸

「设置 → 全局壁纸」打开独立全屏设置页，主页入口显示当前壁纸名称。选图、模糊度、文字可读性、光感沿用主页状态和存储键。回归时检查裁切中侧滑先取消裁切，再返回设置列表，确认入口名称、背景与重启后的选择一致。

通用页头与自定义导航使用 `GlassBackButton`，笔记由主模块注入返回键。按钮跟随光感等级，关闭时降级；SSH 终端不使用壁纸衬底。游戏原生画布内的控件不变。

设置 → 全局壁纸：新装默认无壁纸，潮汐、晨曦、青岚、暮色从本地资源加载。`wallpaper_path` 支持空串、`builtin://` 标识和原自定义路径；切离自定义时由 `wallpaper_last_custom` 保留路径。切换无壁纸不删除照片副本，恢复自定义后可显式移除。

## 壁纸文字可读性

在首页设置的壁纸分组调整「文字可读性」：通透、均衡（默认）、清晰、高对比度。仅调阅读衬底，不修改图片、模糊或光感偏好。[Readability](../main/src/main/ets/utils/Readability.ets) 通过 SpKeys.READING_LEVEL 保存，V1 读取 ReadingLevel，V2 通过可观察状态更新。

- 状态栏、首页、设置和所有壁纸工具页统一使用 12% / 36% / 60% / 84% 蒙层，深色用黑、浅色用白，不按页面额外加深。Index 与独立任务在安全区外绘制背景，正文单独避让；系统 Router 整页从零偏移绘制。相同路径和尺寸共用解码，移除时清缓存。DSH 面板在原渐变上显示壁纸，网页和屏幕标尺保留自身背景。
- 衬底只在壁纸下方容器的图片与正文之间，卡片在内容背后补色；独立 DSH 面板关闭 wallpaperSurface。按钮保留显式底色。不要在视频、二维码、网页、裁切预览之上盖层。
- 回归：用黑白交错照片检查浅深色、开关光感、四档切换及冷启动恢复；确认移除壁纸、未设置壁纸时无额外衬底，底栏不截断、独立任务切换正常。

## CPAMC 路由半模态

原先编辑弹层只借用底栏背景和模糊，内部卡片不能替代弹层材质。API 26 及以上支持时使用 SheetOptions.systemMaterial，不同时设置弹层背景或模糊，不再嵌套 PanelTabs。柔和档用厚材质，标准和精致用常规材质。大面积交互高光会遮住权重数字，半模态固定 lightEffect: null，避免 undefined 继承默认光效。滑动和点按时检查文字不被白光覆盖。检查单项编辑、批量编辑及核对页，含深浅色、关闭光感、输入法避让和下滑取消。

## 为什么是两种 Tabs

[API 26 Release 行为变更](https://developer.huawei.com/consumer/cn/doc/doccenter-release-notes/changelogs-for-all-apps-7003)限制了普通容器的材质生效区域。接口可编译不表示任意位置可见。项目采用的“方案 A”是复用底部 TabBar 的实验布局，并非官方向所有卡片开放的新接口。系统支持范围与功耗建议分别见[官方 FAQ](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-guides/arkts-immersive-light-sense-faq)和[功耗优化](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-guides/arkts-immersive-light-sense-constraints)。

| 场景 | 材质在哪一层 | 谁处理交互 |
|---|---|---|
| [首页底部导航](../main/src/main/ets/pages/HomePage.ets) | `officialBarTabs()` 的 `barFloatingStyle.systemMaterial` 负责悬浮背景；上方选中胶囊仍由 `selectedGlassPill` 绘制 | 两个入口和拦截层；点栏内不能误触下方卡片，点栏外仍可滚动 |
| [PanelTabs](../main/src/main/ets/components/PanelTabs.ets) | 横向 `Tabs`、`BarPosition.End`、`barOverlap(true)`，单个自定义 TabBar 项内的 `Row` 使用 `.systemMaterial()`；高度与卡片一致，不用悬浮栏胶囊外形 | 背板不可滚动、不可聚焦、忽略触摸和无障碍子树；实际内容负责菜单、点按与长按 |
| [GlassCard](../main/src/main/ets/components/GlassCard.ets) / [SettingGroup](../main/src/main/ets/components/SettingGroup.ets) | 内容 `onAreaChange` 得到正高度后插入绝对定位背板。原生路径关闭手绘模糊、高光、描边和投影 | 保留原组件和列表分割线；不能让背板决定父级尺寸 |
| 工具网格 | 小/中/大基础高度为 112/132/156 vp，同一行取最高值，直接放 `PanelTabs`，不再套一层 `GlassCard` | 长按 400 ms 后原卡放大 8% 并显示尺寸菜单，不再绘制另一套带暗影的预览 |

长按工具，松手后选择小卡（1/3）、中卡（1/2）、大卡（整行），点外部取消。菜单高 82 vp，原生分支首帧直接使用与工具卡同档位的 `PanelTabs`，内容层不铺底色（旧版厚色遮罩遮住了光感）。关闭或设备不支持时复用 `GlassCard` 兜底。用明暗壁纸切换光感档位并对比菜单与工具卡。三、二、一格的缩略图表示每行容量，首格表示当前工具的宽度；以卡片为锚点，优先向上展开并避让底栏。长按后移动超过 8 vp 则收起菜单并拖动，按松手位置和滚动偏移命中目标，将拖动项插入目标原索引，向后拖时区间内卡片前移，向前拖时后移，隐藏项保持原索引，沿用 `tool_order`。拖动时按原布局命中，其他卡片预先让位，虚线框显示重新装箱后的落点；松手才保存，取消不修改顺序。尺寸切换通过稳定工具名复用节点，动态读取布局，避免坐标参与键值导致重建、动画消失。`tool_sizes` 按工具名独立保存，旧 `tool_columns` 只作未指定时的默认值，缺失时三列。当前行放不下下一张时换行，不跨行回填，避免后续小卡越过大卡。验收时分别开关原生背板，检查按住时说明、菜单、颜色和边缘不变；测试滚动后双向跨行插入、末行空位、取消、重启和普通点击。

### 行尾空位拖放

原先仅检测已有卡片矩形，拖到半行空白会复位。现在按原行尾之后的插入边界计算目标，先扣除间距并检查卡宽，源项在前时修正移除后的索引。复测：中卡右侧留空，下一行是大卡，从更下方拖另一张中卡到空白，虚线应直接出现在中卡右侧，松手后两卡同行。另测向下拖至末行、取消、越界和宽度不足。

## 判断路径

1. [模块清单](../main/src/main/module.json5) 的 `ohos.arkui.UIMaterial.state` 为 `enable`。[LightSense](../main/src/main/ets/utils/LightSense.ets) 在 API ≥ 26 后检查 `getMaterialInfo().state !== DISABLE` 和 `isImmersiveMaterialSupported()`，探测结果在进程内缓存。旧设备、异常或不支持时走兜底。
2. 光感 0 关闭；1 柔和用 `ULTRA_THIN`，2 标准与 3 精致用 `THIN`，精致额外传 `lightEffect`。这些是应用偏好，不是系统算力分档。设备是否呈现折射不能只靠开关判断。
3. 设置 → 工具与导航 → 原生卡片背板（实验），默认开启，沿用 `devPanelTabs13`，显式关闭后重启仍关闭。`LightSenseState` 跟踪 `level` 和 `panelsEnabled`；首页显式传值，通用卡片用 `@Computed`，二级分组默认参数取创建时的值。卡片开关不影响底栏开关判断。智感握姿是另一项设置，默认关闭。
4. 关闭背板或条件不满足时，通用卡片用 `cardBlurStyle` 等；首页和设置分组用 `panelBlur`、`panelBase`、`panelSurface`。这些是[手绘兜底](../main/src/main/ets/utils/ImmersiveStyles.ets)，不是原生材质。创建材质失败返回 `undefined`，并不保证当前已经选择的原生分支会自动重建成手绘分支。

## 新卡片的写法

```typescript
Column() {
  GlassCard() {
    Column({ space: 8 }) {
      Text('标题')
      Text('内容')
    }.width('100%').padding(12)
  }
}.margin({ bottom: 12 })
```

默认 `cardWidth: '100%'`；短内容可用 `'auto'`。仅在高度有明确约束的终端或日志区用 `fillHeight: true`。外距和 `layoutWeight` 挂外层 `Column`，不能接在带尾随内容块的自定义组件后。`Scroll` 内不要给背景无条件设置满高。

## 验证与边界

基线在 21 个页面文件有 53 处 `GlassCard(...)` 调用，不是同时渲染的卡片数。品牌渐变、输入框、按钮、旧浮球和桌面 Form 不自动迁移。不要把每个内容元素再包一层 Tabs。

- 同一壁纸下切换开关和光感 0/1/2/3，比较明暗模式、重启后选择、边缘折射与文字可读性。滑动时观察背景纹理的变化，白描边本身不是折射。
- 检查展开后增高、收起、旋转、字号变化、列表复用、末行滚过底栏、长按排序、文件菜单和终端双指缩放。滚动掉帧时先对比关闭背板的同一列表，记录设备、系统和同时可见的卡片数。
- 对照入口：[启动与握姿](tool-launch.md) · [排障索引](troubleshooting.md) · [返回知识库](knowledge-base.md)。
