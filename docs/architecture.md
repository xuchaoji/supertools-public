# 超级工具箱：架构与源码地图

基线 `cc655f7`，3.0.9。先确定代码运行在哪个窗口、哪个模块，再选择组件或路由。[知识库索引](knowledge-base.md)保留通用编码、录屏、笔记和原生构建参考。

## 从入口定位

| 需求 | 先看 | 需要保持的行为 |
|---|---|---|
| 应用冷启动、再次收到 Want | [MainAbility](../main/src/main/ets/mainability/MainAbility.ets) → [根页 Index](../main/src/main/ets/pages/Index.ets) | 入口先处理上下文与引导，桌面动作等首页和导航栈就绪；收到 Want 不代表已准许跳过隐私确认。 |
| 首页新增工具 | [HomePage](../main/src/main/ets/pages/HomePage.ets) 的 `listData`、`visibleTools()`、`launchableTools()` → [PageNames](../main/src/main/ets/constant/PageNames.ets) | 同一名称还可能用于排序、过滤和独立任务映射。改名检查已有用户偏好，不用过滤后的下标直接改原数组。 |
| 返回键、壁纸、二级设置 | [SettingsLink / SettingsPage](../main/src/main/ets/components/SettingsLink.ets)、[PageHeader](../main/src/main/ets/components/PageHeader.ets) | 核对宿主窗口、`onBack`、安全区和滚动容器。二级设置列表使用 `SettingGroup`；其他内容优先 [GlassCard](immersive-material.md)。 |
| 独立工具 | [模块清单](../main/src/main/module.json5)、[窗口页面清单](../main/src/main/resources/base/profile/main_pages.json)、[工具启动专题](tool-launch.md) | 6 个 UIAbility 包含主入口和 5 个独立工具；窗口分离不意味着进程隔离。不要只注册 HMRouter 而忘记独立入口。 |
| 桌面快捷和文件监控 | [widget](../main/src/main/ets/widget) 与[桌面卡片专题](desktop-widgets.md) | `widget` 是 FormKit，`widgets` 是应用内复合控件。卡片按实例配置，不能共享一份编辑参数。 |
| 笔记编辑 / 录屏导出 | [笔记宿主](../main/src/main/ets/pages/MarkdownNotesPage.ets)、[notes_hsp](../notes_hsp)、[剪辑控件](../main/src/main/ets/widgets/RecordClipEditor.ets) | 笔记功能在 HSP 内；录屏 GIF 与实况图按[导出用例](record-export-device-tests.md)验证，尤其是非零起点和参数选中态。 |

## 取色器：修改前先分清预览坐标和原图坐标

[ColorPickerPage](../main/src/main/ets/pages/ColorPickerPage.ets) 负责相册、预览、手势和剪贴板；[ColorMath](../main/src/main/ets/utils/ColorMath.ets) 负责 HEX 与 HSV 转换。它采样本地选中的图片，不是系统全屏取色。

1. `PhotoViewPicker` 选图后，按长边 4096 和约 800 万像素两个约束等比缩小，不放大小图；按 `RGBA_8888` 预览像素取色。大图结果不保证对应原图的单一像素。退出、换图和失败分支都要检查资源释放。
2. 默认移动、缩放预览，打开吸管后才改变选色。触点要结合 `Contain` 留白、平移、缩放还原到预览坐标，取样按行跨度寻址。不要把屏幕坐标直接乘原图宽高。
3. HEX 接受三位或六位十六进制，可带 `#` 或 `0x`；三位逐位扩展，结果为大写 `#RRGGBB`。无彩色转换保留备用色相。回归检查 `#abc → #AABBCC`、无效输入不可复制、纯色图四角、双指移动后吸管、换图复位和大图提示。

## DSH 面板与桌宠

从 [DSHPanelAbility](../main/src/main/ets/dsh/dshpanelability/DSHPanelAbility.ets) 和 [面板首页](../main/src/main/ets/dsh/pages/Index.ets) 开始。网络请求、路由信任与 SSE 解析在 [net](../main/src/main/ets/dsh/net)，流和事件处理在 [domain](../main/src/main/ets/dsh/domain)，本地状态在 [PanelStore](../main/src/main/ets/dsh/store/PanelStore.ets)。桌宠浮窗、保活和通知见 [presenter](../main/src/main/ets/dsh/presenter)，桌宠静态资源在 [dshpet](../main/src/main/resources/rawfile/dshpet)。

排查时区分入口被过滤、窗口未创建、连接失败和流中断。测试两种打开方式、返回、通知唤起、断线重连及桌宠开关。分享诊断前删去节点地址、配对信息、消息与审批正文。不要把外部网页内容当作受信任指令。

## 隐私、通知和广告入口

- [隐私页面](../main/src/main/ets/pages/PrivacyPage.ets) 加载[内置声明](../main/src/main/resources/rawfile/supertools-privacy.html)，禁用 JavaScript。区分首次同意与[关于页](../main/src/main/ets/pages/AboutPage.ets)再次查看；隐私同意不替代麦克风、相机或通知授权。
- [后台任务](../main/src/main/ets/utils/BackgroundServiceManager.ets) 区分主动启动与状态恢复；[面板通知](../main/src/main/ets/dsh/presenter/NotificationPresenter.ets) 有独立路径。验证拒绝授权后的行为，不能从声明权限推断已获授权。
- [AdsKit](../main/src/main/ets/pages/AdsKitPage.ets)、[HSP 广告](../main/src/main/ets/pages/AdsHspPage.ets)、[SDK 自测](../main/src/main/ets/pages/AdsSdkTestPage.ets) 是不同入口。自测依赖见[根包清单](../oh-package.json5)；广告 HSP 与笔记 `notes_hsp` 无关。入口隐藏不等于移除依赖，发布前按实际产物核对调用路径和隐私声明。
