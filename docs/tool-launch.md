# 工具打开方式、入口可见性与 Tab 栏握姿

核对基线：3.0.9，`cc655f7`。**能否看见入口、点按后在哪个任务打开、底栏是否跟随握持侧**是三套独立规则。独立任务指独立的 UIAbility 窗口和系统多任务入口，不意味着单独进程或单独存储。

## 卡片拖动

拖动沿用静止时的圆角背板、壁纸可读性与投影，不在外层 Column 叠加方形阴影或单独覆盖底色。浅色壁纸下长按并跨行拖动，检查四角和背景连续性。

原来穿过间隙就会撤销让位，跨行卡片还会斜穿中间卡片。现以原始网格核心区切换目标，边缘保留前一落点，回到源卡核心撤销；小卡按中心、宽卡横向按触点判定。同行卡片仅平移，跨行直接在新槽淡入，占位不参与补间。边缘滚动按实际偏移补偿，松手吸附后才回填可见顺序。验证三列蛇形拖动、混排、间隙松手、长按改尺寸、边缘停留及取消后重启。

## 工具标识与升级兼容（3.1.0）

首页排序、尺寸与入口匹配使用稳定 ID。给工具改标题时不要修改已有 ID，也不要删除旧标题映射。旧版按显示名保存的排序和尺寸由新版读取并转换，不需要重排；独立任务偏好仍按 `independent.<Ability>` 读取。覆盖安装验证时先混排不同宽度的卡片、隐藏一组开发入口，再升级、重新显示、搜索并启动，最后杀进程重开核对顺序、宽度和启动方式。不要用清数据后的首次安装代替升级测试。

## 首页搜索

工具箱顶部按名称、描述和[别名关键词](../main/src/main/ets/utils/ToolSearch.ets)即时匹配，不区分英文大小写；支持常用拼音首字母及空格分隔的多词交集，例如 `wjhx`、`SHA-256`、`JSON 格式化`、`GIF`。搜索词仅保留在当前首页实例，不写入历史。

[首页](../main/src/main/ets/pages/HomePage.ets)先取 `visibleTools()` 再检索。结果按原卡片顺序单独显示，点按复用原入口及其默认打开方式；调整大小、拖拽或选择本次打开方式需清空搜索后在原网格操作。原网格保持挂载，搜索不参与排版或持久化。回归时隐藏开发者入口再搜 `SSH`，检查不出现；拖动并调整卡片后搜索、清空、重启，检查布局未变。

## 卡片状态与二维码回归

网格与搜索列表共用副标题。录屏和悬浮压测读取现有模型；[ToolActivity](../main/src/main/ets/model/ToolActivity.ets) 汇总当前进程的 Web 监听端口、抓包状态与保留条数、SSH 已认证就绪连接数、HDC 命令执行状态和 CPAMC 最近刷新结果。CPAMC 按窗口汇总，不把多个窗口当成去重后的服务器数；HDC 不将命令执行误报为设备在线。无活动时恢复原描述，不额外联网，不保存主机名或凭据。验证时用独立任务启动服务，切回首页检查状态，再停止服务核对描述恢复。

二维码生成仅对当前输入有效，改字、清空或切换历史时旧结果失效。回归：生成 A、输入 B，不应能保存 A；生成 B 后核对预览文本并扫码核验相册图片。快速清空时过期回调不能恢复图片。

## 屏幕标尺

打开时临时请求传感器自动旋转，退出恢复原方向策略。横屏安全宽度至少 540 vp 时并排显示两组尺寸；分窗若不允许旋转，按实际窗口更新。

工具箱「设备信息」旁默认提供「屏幕标尺」。使用全屏模态层绕开主页顶部留白，保留系统栏以测量日常布局。橙色为避让区，青线为窗口安全区；每边取系统栏、挖孔和导航指示条的最大值，不包含键盘或额外设计留白。尺寸以 px 计算后换算 vp，分窗时另列窗口大小。检查旋转、分窗、关闭后返回主页及重复打开。

## CPAMC 路由与日志

刷新失败不等于凭据被清空。用两个窗口分别验证正常、异常、全冷却与断网，检查首页提示及关闭窗口后的汇总；模拟修改后无法回读，旧快照只能作为参考，恢复连接后手动刷新核对再继续修改。过期提示不代表已自动重新查询。

凭据状态先看服务端冷却信息：`quota_blocked` / `recovery_stage=quota_blocked` 或 `credential_quota` 冷却中的凭据显示橙色「额度冷却」，恢复时间依次取凭据冷却 `retry_at`、`next_retry_after` 或 `status_message.error.resets_at`，不把额度用尽显示成凭据异常。只有非冷却的 `unavailable`、`status=error`、`requires_sign_in` 才计入「需检查 / 异常」。倒计时每分钟本地刷新，到点只提示刷新，不自动查询服务器；移除或解析新字段时不保留原始错误消息与凭据内容。

额度窗口保留毫秒时间戳，优先解析上游绝对时间，否则按查询时刻加相对秒数。满一天显示天和小时，满一小时显示小时和分钟。无有效时间则隐藏；到点提醒手动刷新，不推测余额变化。

凭据页滚动时搜索栏固定，避免仅剩边框。Codex 展示名仅简化常见前后缀，不用于查询或更新；展开核对完整文件名。刷新图标用闭合轮廓避免 fillColor 填满圆弧；请求色块用独立亮色，不复用小字颜色。

两种打开方式共享 CPAMC 专属深浅色资源。WallpaperHost 的 cpamc 场景衬底（随全局文字可读性调整） 仅在壁纸解码成功后覆盖图片，不改变内容透明度、模糊设置或其他页面。用明暗混合的照片检查策略说明、选中标记、额度、日志、底栏和切换深色后的效果。

若配置请求 200、加载动画结束且没有错误横幅，却一直显示“此分区未配置或暂时无法读取”，需区别于子路径 404。旧版 `@Builder` 按值接收首帧空数组，异步替换后可能仍按旧参数渲染。改为在 `build()` 直接读取 `loaded` 和配置状态，字段按路径与值标识。回归时检查冷启动、刷新、改值回读、两栏切换、日志页；缺省字段仍展示可选项，真实失败才显示错误与重试。

点可编辑成员整行或「编辑」直接打开底部面板，回填当前值，使用加减、权重快捷值或输入整数，单项「保存到服务器」不经过草稿。取消或下滑不写入。默认权重按 1 估算；参考占比只比较同提供商、同组、同优先级、启用且可改权重的成员，非实际流量。批量编辑是单独模式，勾选后在所选行下方打开编辑器，加入草稿即弹出差异，继续选择或确认提交；保留草稿期间先核对或撤销，不混入单项保存。

旧版在未显式配置 routing、observability.logs 时反复显示无法读取：隔离 v8.1.28 实测子路径 404，但根配置正常。现在[配置页](../main/src/main/ets/components/CpaConfig.ets)读取根配置，缺项显示服务默认值，识别 wrr、ff 等简写；写前重读并以 If-Match 局部 PATCH，回读核对。缺 ETag 禁止配置写入。复测空配置首次写入、旧版本号 412 和未修改兄弟字段保留。

「路由 → 成员与权重」按需加载[看板](../main/src/main/ets/components/CpaRouteBoard.ets)。按模型或提供商筛选，每页 8 项；换页清空选择，跨页保留已加入的草稿，离开路由页丢弃。先改全局策略，再打开或刷新成员。原生 Key 可逐项调度，兼容组改组优先级及子 Key 权重，文件凭据逐个写入。默认权重和 0 不同。提交前预览撤销，确认后[写入服务](../main/src/main/ets/utils/CpaRouteMembers.ets)按配置版本、文件身份及旧值核对，非原子批次失败需检查已确认数量，不自动重试。

## 点按卡片时如何分流

[网络抓包](proxy.md)默认独立打开，两个入口共享代理和会话。返回优先退出详情或设置，退出独立窗口不关闭代理。HAR 和 CA 文件选择器使用发起操作的窗口。

[ToolLaunch](../main/src/main/ets/utils/ToolLaunch.ets) 的 `targets` 是名称、Ability 与应用内路由的对应表；[模块清单](../main/src/main/module.json5) 决定启动模式和窗口资源。所有下列 Ability 均为 `exported: false`。

| 首页名称（精确匹配） | 独立任务 | 清单中的 launchType | 应用内目的地 |
|---|---|---|---|
| 网络抓包 | `ProxyAbility` | `singleton` | 系统 Router 的 `pages/ProxyPage` |
| CPAMC | `CpamcAbility` | `singleton` | 系统 Router 的 `pages/CpamcPage` |
| SSH 终端 | `SshAbility` | `singleton` | 系统 Router 的 `pages/SshPage` |
| DSH 面板 | `DSHPanelAbility` | 未显式指定 | 系统 Router 的 `dsh/pages/Index` |
| HDC 调试 | `HdcAbility` | `singleton` | `PageNames.HDC_DEBUG_PAGE` |
| Markdown | `MarkdownAbility` | `singleton` | `PageNames.MARKDOWN_NOTES_PAGE` |
| 本地web服务 | `LocalWebAbility` | `singleton` | `PageNames.LOCAL_WEB_PAGE` |
| H5 页面打开 | `BrowserAbility` | `multiton` | `PageNames.H5_PAGE` |

- 普通点按读取 `independent.<Ability名>`，未设置默认为 `true`。独立模式使用**当前窗口**的 `UIAbilityContext`，按实际包名 `startAbility`。应用内模式除 DSH、CPAMC、SSH 终端、网络抓包使用 `pushUrl` 外，其余四项走 `HMRouterMgr.push` 的 `MainNavigation`。首页启动失败提示用户，不会静默改变偏好。
- [首页](../main/src/main/ets/pages/HomePage.ets) 的 `launchMenu` 由卡片右上角「⋯」触发，仅本次传入显式 `true` / `false`，不写配置。菜单和启动区域是兄弟节点，长按留给网格拖拽。其他工具没有这个菜单。
- 持久切换在「设置 → 工具打开方式」。`launchableTools()` 从 `visibleTools()` 中筛选 `ToolLaunch.supports`；[SettingsLink](../main/src/main/ets/components/SettingsLink.ets) 复制名称数组传参，[二级设置页](../main/src/main/ets/pages/ToolLaunchSettingsPage.ets) 再过滤一次，参数缺失不回退到全部工具。入口隐藏不会删除已存的打开方式。

## 独立窗口的返回与生命周期

[DSHPanelAbility](../main/src/main/ets/dsh/dshpanelability/DSHPanelAbility.ets) 自行加载面板。CPAMC、SSH 终端、网络抓包由 [ToolAbility](../main/src/main/ets/mainability/ToolAbility.ets) 直接加载全屏入口，退出页面时只终止当前独立任务；应用内则返回原页面。其余四个 Ability 共用 ToolAbility 和 [ToolTask](../main/src/main/ets/pages/ToolTask.ets)，通过 `host.abilityInfo.name` 选择内容。不要拿主窗口的全局上下文终止独立窗口，也不要从独立任务直接弹出 `MainNavigation`。

| 工具 | 独立窗口的处理 |
|---|---|
| [HDC](../main/src/main/ets/pages/HdcDebugPage.ets) | 标题返回经 `onExit` 终止本 Ability；服务与命令队列仍共享，见 [HDC 调试](hdc-debug.md)。 |
| [Markdown](../main/src/main/ets/pages/MarkdownNotesPage.ets) | `standalone: true` 时 `bindTask` 连接窗口返回、隐藏事件与 HSP 编辑器；应用内才使用 HMRouter 生命周期观察者。 |
| [H5](../main/src/main/ets/pages/H5Page.ets) | `bindBack` 优先关闭扫码或退出阅读器；都未打开时返回 `false` 交给系统。 |
| [本地 Web](../main/src/main/ets/pages/LocalWebPage.ets) | 独立 `NavPathStack` 的初始目的地为 `service`；访问记录进 `history`，返回只弹出该栈，退出服务页才终止窗口。 |

**桌面卡片与面板通知不是首页点按。** [MainAbility](../main/src/main/ets/mainability/MainAbility.ets) 从冷启动或 `onNewWant` 接收并校验快捷参数；[Index](../main/src/main/ets/pages/Index.ets) 等 `QuickHomeReady` 和主页路由就绪后，按 `ToolLaunch.independentName(pageUrl)` 反查。当前[快捷项](../main/src/main/ets/widget/QuickData.ets)中笔记、本地服务与上表重合；独立启动失败时这里会回退到主导航。非编辑目的地可复用已有页，编辑页需带本次卡片 ID 和尺寸。[DSH 通知](../main/src/main/ets/dsh/presenter/NotificationPresenter.ets) 有额外参数时明确指定 `DSHPanelAbility`，否则使用当前宿主 Ability。

## 首页显隐与握姿

以 [HomePage](../main/src/main/ets/pages/HomePage.ets) 的 `aboutToAppear`、`handleHiddenEntryCombo`、`visibleTools` 和 [SpKeys](../main/src/main/ets/constant/SpKeys.ets) 为准。

**SSH 终端**：与 DSH 面板共用开发者分组，默认隐藏。已解锁用户升级后直接可见，不再读取旧 SSH 显隐偏好。关闭分组时首页和「工具打开方式」同步隐藏，不断开会话、不删除主机或重置打开方式。默认独立任务；应用内使用 `RouterMode.Single` 打开同一无参数页面，不加入桌面快捷项。

CPAMC 的 [客户端](../main/src/main/ets/utils/CpamcClient.ets) 共用实例级会话，退出即关闭。记住登录默认开启，验证成功后写入 `cpamc.endpoints.v1`（最多八个地址，不含密钥，请勿在路径嵌入秘密）；密钥由[系统资产存储](../main/src/main/ets/utils/CpaVault.ets)按地址隔离，限解锁后读取，不同步。恢复最近地址，点连接才发起请求；关闭记住仅本次不写入，移除实例才清除对应密钥。总览和凭据支持本地示例，示例不调用 API。联网后按需读取[额度](../main/src/main/ets/components/CpaQuotas.ets)、[渠道](../main/src/main/ets/components/CpaProviders.ets)、[日志](../main/src/main/ets/components/CpaLogs.ets)和[设置](../main/src/main/ets/components/CpaConfig.ets)。额度每页最多十条，串行查询，停止不撤回在途请求。验证时检查实例切换、密钥更新和删除、空窗口、限流、未授权与断开重连。

- CPAMC 从首页进入 [CpamcPage](../main/src/main/ets/pages/CpamcPage.ets)（系统 Router，`pages/CpamcPage`，无参数），默认独立任务，不加入搜索或桌面快捷项。两种入口复用同一页面布局，WallpaperHost 的 fullScreen 模式不抵消状态栏；回归时核对壁纸底边、深浅色、关闭光感、导航、表单及弹窗。所有 target 单独读取 `enable_cpamc_visible`，缺省关闭；升级不继承其他入口的解锁状态，也不重置已有版本 3 的偏好。若旧版已显示开发者入口，先在设置中关闭，再使用下述组合重新解锁。关闭分组时同步隐藏 CPAMC；显隐不替代服务鉴权。

- `DEV_ENTRY_VISIBILITY_VERSION < 3` 时一次性重置旧显隐标志并记录版本 3。H5、广告测试、Router 示例、模拟游戏分别按各自标志过滤。App Linking 解析和 DSH 面板跟随 `isDevEntriesVisible()`，默认隐藏。Markdown 和本地 Web 不走开发入口过滤。
- HDC 首页判断为 `HDC_DEBUG_ENABLED && (!IS_AG_TARGET || ENABLE_HDC_VISIBLE)`，其中最后一项指对应偏好值。[dev](../main/src/dev/ets/TargetConstants.ets) 默认显示 HDC，不会仅因 HDC 可见而显示 DSH；[product](../main/src/product/ets/TargetConstants.ets) 默认隐藏 HDC，打开后计入开发者入口。两个目标的 `HDC_DEBUG_ENABLED` 当前都是 `true`。隐藏入口不是权限校验或剔除原生能力。
- 底部按「设置 ×3 → 工具箱 ×2 → 设置 ×3」切换开发者入口。实现检查**相邻点击**间隔，超过 8 秒重置；错按若恰好为首项则从第一步重新计。设置里的开发者分组可再次隐藏。网格拖拽用可见列表的索引找到原列表对象，不能直接用过滤后的下标改原列表。
- 「设置 → Tab 栏智感握姿」用 `tab_grip_enabled` 持久化，**默认关闭、居中**。开启后仅 API ≥ 20 且支持 `SystemCapability.MultimodalAwareness.Motion` 才订阅 `holdingHandChanged`。宽度固定 216 vp，单手靠相应侧、常规边距 16 vp，双手或未知居中；320 ms 防抖，260 ms 动画。关闭会清理计时器、退订并回中；页面销毁也退订。原生背板的 `adaptToHandedness` 保持 `false`，避免重复控制。

## 改动与回归清单

1. 增加或改名时同步名称表、首页卡片、[路由常量](../main/src/main/ets/constant/PageNames.ets)、模块清单及 [入口页清单](../main/src/main/resources/base/profile/main_pages.json)。声明启动图标、背景、标签和必要权限范围。改 Ability 名需迁移旧偏好键；新增独立工具要给 `ToolAbility` 或 `ToolTask` 显式分支，不能误入 Web 默认分支。
2. 对照新装与已有偏好，检查默认入口、显示后和重新隐藏后的设置列表；通过「⋯」临时反选后，下一次普通点按仍应使用原偏好。重启检查持久配置。
3. 分别验证重复打开单例与 H5 多实例、笔记编辑返回、Web 记录返回、快捷卡片冷/热启动。切回工具箱应保留原导航状态。
4. 测试握姿开关、左右手切换、关闭回中；滚动至末尾确认最后一行可滚到悬浮栏上方，点胶囊边缘不触发下方工具，胶囊外仍能滚动。
