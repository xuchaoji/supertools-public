# 桌面服务卡片：快捷工具与 Web 监控

适用基线：3.0.9（`cc655f7`）。这里的卡片是由桌面宿主渲染的 **FormKit 服务卡片**，不是应用内的 `GlassCard`、`PanelTabs`。修改应用内玻璃背板不会改变桌面卡片。两种卡片的编辑页则运行在应用内。

## 从哪里改

[模块清单](../main/src/main/module.json5#L87-L111)注册了两个 `type: form` 的扩展，分别通过 `ohos.extension.form` 指向独立 profile。它们都是动态 ArkTS 卡片，颜色模式为 `auto`。

| 类型 | 入口与布局 | 尺寸和更新 |
|---|---|---|
| 快捷工具 | [QuickFormAbility](../main/src/main/ets/widget/QuickFormAbility.ets) → [QuickCard](../main/src/main/ets/widget/QuickCard.ets) | [快捷配置](../main/src/main/resources/base/profile/quick_form_config.json)：默认卡片，默认 `2*2` 四格，可选 `2*4` 八格；关闭周期更新，编辑保存时主动刷新 |
| Web 监控 | [WebFormAbility](../main/src/main/ets/widget/WebFormAbility.ets) → [WebCard](../main/src/main/ets/widget/WebCard.ets) | [Web 配置](../main/src/main/resources/base/profile/web_form_config.json)：默认 `2*4`，可选 `2*2`；`updateEnabled: true`、`updateDuration: 1` 是系统调度配置，不是每秒轮询 |

两个 `onAddForm` 都从 `IDENTITY_KEY` 取字符串 ID，把 `Dimension_2_4` 转为内部尺寸 `8`，其余转为 `4`。**Web 的 4/8 是尺寸码，不是文件行数。** `onUpdateForm` 没有新尺寸，传 `0` 表示按实例配置恢复；`onRemoveForm` 只清理对应实例。不要将长 ID 转成数字，也不要把单个全局偏好当成所有卡片的布局。

## 点击后怎么到达工具

1. [快捷按钮](../main/src/main/ets/widget/QuickCard.ets#L62-L68)和 [Web 主体、编辑区](../main/src/main/ets/widget/WebCard.ets#L113-L130)通过 `postCardAction` 发出 `router` 动作，目标均为 `MainAbility`。三个参数是字符串：`quickTool`、`quickFormId`、`quickSize`。主体工具传公开键，快捷编辑传 `edit`，Web 主体传 `web`，Web 编辑传 `webEdit`。
2. [MainAbility.receiveQuickAction](../main/src/main/ets/mainability/MainAbility.ets#L24-L69)在冷启动 `onCreate` 和热启动 `onNewWant` 共用。兼容直接参数、嵌套 `params` 对象或 JSON 字符串。只接受 [getQuickRoute 白名单](../main/src/main/ets/widget/QuickData.ets#L13-L34)、1～20 位十进制 ID、`'4'` 或 `'8'`。不把 Want 直接当路由或文件名。合格请求以 `key:id:size` 一次写入 `AppStorage.PendingQuickAction`，这是单个待处理槽，不是队列。
3. [HomePage](../main/src/main/ets/pages/HomePage.ets#L376-L378)完成原有引导后设置 `QuickHomeReady`，离开时撤销订阅并复位。根页 [Index](../main/src/main/ets/pages/Index.ets#L20-L79)监听两个键，并在 `onPageShow` 补调度。就绪后延迟到下一轮执行；系统 Router 有覆盖页时先返回 Index，确认 `MainNavigation` 包含首页后再取走请求。不要在 `onCreate` 里直接 `push`，也不要跳过首次隐私确认。
4. [ToolLaunch](../main/src/main/ets/utils/ToolLaunch.ets#L12-L55)按路由和用户偏好决定是否独立启动。快捷列表中只有笔记和本地服务命中该表，默认独立；独立启动失败时回退到应用内路由。`home` 触发 `quickShowTools` 切回工具箱。普通应用内工具若已在栈内则复用，编辑页始终携带本次 `{ id, size }` 新开，避免误改另一张卡片。

## 快捷布局的读写约定

- [QuickData](../main/src/main/ets/widget/QuickData.ets) 的 `QUICK_ITEMS` 依次为 `record`、`notes`、`color`、`qr`、`web`、`device`、`text`、`home`。四格默认取前四项，八格取全部。新增工具要同时核对路由白名单、布局默认值、显示标签及独立启动映射；不要顺手开放隐藏工具。
- [QuickEditPage](../main/src/main/ets/pages/QuickEditPage.ets#L29-L79)先选位置再选工具；已占用的工具与目标位置交换，其余替换。恢复默认只改变编辑中的布局，保存才提交。界面避免重复，底层 `valid` 仅检查长度为 4/8 和键在名单中，不负责去重。
- 扩展和主应用可能不在同一进程。每张卡片使用 `filesDir/quick_<id>.txt`，按格子顺序以逗号分隔键；写临时文件后重命名。缺失、键非法或已知尺寸不符时回退默认；尺寸未知且无有效配置时默认四格。新增实例时会尝试持久化初始布局。
- [保存与刷新](../main/src/main/ets/widget/QuickData.ets#L69-L110)先写布局，再 `formProvider.updateForm`，失败时尝试写回旧布局并向编辑页报错。绑定数据为字符串 `id`、`size` 和从 0 开始的 `keyN`、`labelN`、`iconN`，字段须与 `@LocalStorageProp` 一致。卡片宿主不直接读应用内 `AppStorage`。

## Web 卡片配置

点主体进入本地服务，点底部编辑区进入 [WebEditPage](../main/src/main/ets/pages/WebEditPage.ets)。打开卡片不是开启服务器的命令。`2*2` 显示 1 行，`2*4` 默认 3 行、可选 1～3 行。

| 模式 | 行为 |
|---|---|
| 最近访问（默认） | 从按最近传输排序的路径统计取前 N 项。同一路径仅占一行。默认过滤常见网页资源的下载；不影响上传记录和访问历史。 |
| 指定文件 | 按添加顺序展示相对路径，至少选择一个。可从最近 12 个不同路径、服务目录或手输添加。不要求路径已经有传输记录，未命中时显示“未访问 / 0次”。 |

[目录选择与校验](../main/src/main/ets/pages/WebEditPage.ets#L18-L127)以 `filesDir/wwwroot` 为根，每层最多读 60 项，不递归，按 `lstat` 筛选目录和普通文件。手输路径最长 1024 字符，不能包含空段、`.`、`..`、反斜线或控制字符；编辑器的格式检查不能代替 HTTP 层的路径检查。同名文件按完整相对路径区分，但桌面只显示末段文件名。缩小行数前须先减少已指定项。

[WebMonitor](../main/src/main/ets/widget/WebMonitor.ets#L134-L169)按 `filesDir/web_monitor/<id>.json` 保存 `{ size, prefs: { pinned, paths, limit, filter } }`。保存检查实例仍存在、尺寸匹配、行数有效；更新失败时仅在配置还存在的情况下回写旧值。系统回调从磁盘读共享快照，不主动联网、不启动服务。展示字段和心跳、统计清理、合并刷新详见[本地 Web 服务](web-service.md)。

## 回归检查（需真机桌面）

1. 两类卡片各添加大小两种实例。单独修改其中一张、保存、刷新、移除，确认其余布局和统计不受影响；覆盖安装后检查已有 ID 与配置。
2. 首次未同意隐私时从桌面点击，确认仍走引导。完成后分别测冷启动、应用在后台、已打开同一工具、系统 Router 覆盖页、首页当前在设置页五种情况。编辑两张不同卡片时核对参数不串号。
3. 在“工具打开方式”切换笔记、本地服务的独立/应用内偏好，验证快捷入口、Web 主体和返回栈。禁止通过任意参数跳到隐藏页面。
4. 快捷卡片测交换、替换、恢复默认、取消和保存；Web 卡片测指定同名不同目录文件、最近访问、过滤、切换行数与服务停启。更新失败时比对桌面和重新进入编辑页的值。编译成功不等同于桌面回调和刷新已验证。
