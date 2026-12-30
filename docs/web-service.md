# 本地 Web 服务：启停、传输、访问历史与监控

适用基线：3.0.9（`cc655f7`）。[LocalWebPage](../main/src/main/ets/pages/LocalWebPage.ets)管理服务目录和手动启停；[WebServerUtil](../main/src/main/ets/utils/WebServerUtil.ets)负责 TCP/HTTP；[WebMonitor](../main/src/main/ets/widget/WebMonitor.ets)负责传输快照、历史和桌面刷新。卡片生命周期与编辑参数见[桌面服务卡片](desktop-widgets.md)。

## 启动边界

[网络抓包](proxy.md)不使用本服务的监听器、共享目录或自启动设置。两者共享连续任务：录屏优先，否则任一网络服务活动时请求数据传输模式。

**这是无访问鉴权的明文 HTTP 服务。** 默认端口 `8088`，监听 `0.0.0.0`，不是仅限本机。只在受信任、隔离的网络中手动开启；不要映射到公网，不要把签名材料、隐私文件或应用配置放入共享目录。使用后主动停止。

| 场景 | 当前实现 |
|---|---|
| 首次启动 / 同意隐私 | Web 默认关闭。`AUTO_START_ENABLED` 默认 `true` 只是允许恢复；`WEB_SERVER_ON` 默认 `false`，不按 DEV/AG 区分。 |
| 应用进程冷启动 | [MainAbility](../main/src/main/ets/mainability/MainAbility.ets#L24-L43)先设上下文并同步当前运行状态，再在 [restoreSavedState](../main/src/main/ets/mainability/MainAbility.ets#L71-L83)检查隐私同意与总开关。仅当 [WEB_SERVER_ON 为真](../main/src/main/ets/mainability/MainAbility.ets#L115-L137)才初始化目录并启动，成功后通知后台任务管理器。不是系统开机广播。 |
| 打开管理页 | [页面初始化](../main/src/main/ets/pages/LocalWebPage.ets#L101-L121)以 `context.filesDir + '/wwwroot'` 为共享根，读取传输上限、初始化单例并同步运行状态。初始化目录不等于监听成功。 |
| 手动启停 | [toggleServer](../main/src/main/ets/pages/LocalWebPage.ets#L344-L372)只在总开关开启时保存 `WEB_SERVER_ON`。成功启动调用 `startWebServer(ip, true)`，手动停止调用 `stopWebServer()`；浮窗受 `HAS_FLOATING_PERM` 限制，不能用浮窗有无判断服务状态。 |
| 关闭总开关 | [HomePage](../main/src/main/ets/pages/HomePage.ets#L1493-L1509)直接停止服务和浮窗；不清空旧 `WEB_SERVER_ON` 值，也没有复用管理页的 `stopWebServer()` 路径。再次打开总开关不等于立即启动；回归时单独检查进程重启后的恢复和后台通知状态。 |

[BackgroundServiceManager](../main/src/main/ets/utils/BackgroundServiceManager.ets#L23-L68)将长时任务切换串行化，录屏优先使用 `AUDIO_RECORDING`，否则 Web 使用 `DATA_TRANSFER`。排查时分开核对 TCP 监听、后台任务、卡片快照三个状态。切换独立任务不会给每张桌面卡片单独创建服务器。

## 请求与成功传输的定义

[连接处理](../main/src/main/ets/utils/WebServerUtil.ets#L187-L279)为每个连接分配独立 `ConnState`。请求头未收齐时按 16 KiB 阈值检查；[解析器](../main/src/main/ets/utils/WebServerUtil.ets#L404-L450)对非法 `Content-Length` 返回 400，对 `Transfer-Encoding: chunked` 返回 411。上传使用已知长度的原始文件体，不是 multipart；发送给客户端的响应使用短连接。

| 请求 | 实际行为 | 写入传输历史 |
|---|---|---|
| `GET` 普通文件 | 按 MIME 返回，按 64 KiB 分片读取并等待发送 | 仅服务端累计已发送字节等于文件大小时记 `down`，不代表客户端已保存 |
| `GET` 目录 | 有 `index.html` 时发送实际首页文件，否则生成目录列表和文件/文件夹上传界面 | 首页文件按实际路径记 `down`；生成的目录列表不计 |
| `POST /api/upload` | 从 `X-File-Path` 取目标路径，按段编码，自动准备父目录；收到完整请求并成功关闭文件，再返回成功 | 记 `up`，字节数取请求长度 |
| 其他 `POST` | 若命中已有静态文件则返回该文件，否则回显 JSON，回显缓存上限 1 MiB | 不计；返回静态文件仍受频控且可更新最近访问文件名 |
| 失败、未完成或不支持的方法 | 包括不存在的文件、超限、频控拒绝；其他方法返回 405 | 不计 |

关键实现：[完成上传与分发](../main/src/main/ets/utils/WebServerUtil.ets#L319-L345)、[解析路径、写文件和 GET/POST](../main/src/main/ets/utils/WebServerUtil.ets#L452-L573)、[下载完成判断](../main/src/main/ets/utils/WebServerUtil.ets#L623-L664)。上传使用 `CREATE | TRUNC` 直接写目标，同名文件可能被覆盖；失败不记历史不代表磁盘上没有部分文件。不要把后文快照的临时写入机制误认为上传也具有事务性。

- **路径**：`resolveSafePath` 先去查询串，按 `/` 切段，逐段解码，跳过空段和 `.`，拒绝无效编码、`..`、解码后的分隔符、NUL 和冒号。传给监控的是真实根路径去前缀后的相对路径，不再解码。共享目录、卡片配置、历史快照必须分开放。
- **大小**：[默认上限](../main/src/main/ets/utils/WebServerUtil.ets#L8-L14)为 200 MiB，`setMaxTransferMb` 向下取整并限制到 1～2048，超限返回 413。管理页读取 `WEB_SERVER_MAX_TRANSFER_MB`；当前冷启动恢复分支没有显式重读该偏好，不要假定未进入管理页时自定义上限已生效。
- **频控**：[按文件路径记录的内存 Map](../main/src/main/ets/utils/WebServerUtil.ets#L98-L138)限制两次访问的最小时间间隔，不是每秒字节数。发送文件前检查，拒绝时返回 429；成功上传也会更新已有频控路径的访问时间。`recordAccess` 更新浮窗 `RecentAccessFile`，`reportTransfer` 才更新历史；不可用前者代替后者。

## 本地预览与局域网共享（3.1.0）

旧版点击预览会异步启动共享服务，可能在监听完成前就打开页面，还可能写入服务恢复偏好。现在预览使用 ArkWeb 拦截的虚拟地址读取本地静态资源，不调用共享服务开关，也不需要占用 `8088`。共享已开启时，退出预览不会停止共享。升级不会根据过去的点击行为猜测用户意图；旧版已经保存开启状态的用户，如不需要共享，请手动关闭一次。

预览用于静态页面，仅提供共享根内的本地资源，支持相对路径、站点根路径和目录 `index.html`。不提供目录列表、上传、远程资源或动态接口，不能用它验证依赖外部服务的网页。按当前传输大小上限检查单个文件。

回归：先关闭共享，在含空格和 `#` 的目录中依次预览 `示例#1.html`、`100%.html`、`a%20b.html` 和 `a b.html`，确认后两者内容不同；检查相对引用的样式与图片。退出预览并冷启动，检查开关、后台通知和传输历史未改变。另试手动开启共享、预览、关闭预览，确认原共享仍可用；端口被占用时检查提示及重试。

## 应用内文本编辑（3.1.0）

[编辑页](../main/src/main/ets/pages/LocalWebPage.ets)只对不超过 2 MiB 的文本开放编辑，保存也按 UTF-8 字节数检查；不改变传输上限。编辑取消、页头返回、HMRouter 返回及独立任务 NavDestination 返回统一先处理覆盖层：预览先关闭；内容未变直接关闭编辑器；有修改则提供继续编辑、放弃修改、保存三项。取消弹窗或保存失败时保留当前编辑内容，未保存草稿只在内存中，不保证强杀或销毁窗口后恢复。

[读写实现](../main/src/main/ets/utils/WebFileEditor.ets)通过 TaskPool 在后台处理文件。加载可取消，保存不允许重复提交。在同一应用 `filesDir` 下生成随机暂存文件，不放进共享目录 `wwwroot`。核对写入字节数、同步落盘并关闭，提交前对比原文，原文件已删除或内容被其他窗口改写时不覆盖，可另存为同目录自动命名的副本。正常覆盖仅使用同文件系统 `rename` 替换；失败不先删除原件，尝试清理暂存文件。此检查不是跨进程锁，不能阻止检查后发生的新写入；HTTP 上传流程不在此保护范围内。

回归：分别从独立任务、应用内进入，测试未改、修改后撤回、脏稿连续返回、取消弹窗、放弃、保存；检查空文本、中文和表情、超限内容、另一窗口改写或删除、模拟空间不足。失败应保留编辑内容且不覆盖原文件，成功只关闭编辑器并刷新列表。另验证预览关闭后再返回能正常退出原页面。

## 快照与桌面刷新

监控是**服务成功传输的事件统计**，不是文件系统监听，也不是所有 HTTP 请求的访问日志。应用内直接编辑或删除文件不产生传输。无卡片时也维护历史。

1. [recordTransfer](../main/src/main/ets/widget/WebMonitor.ets#L211-L232)将 `{ path, direction, bytes, at }` 写入内存，`at` 为毫秒时间戳。`history` 最新在前，保留最近 200 笔，重复访问分别计入。`totals` 按完整相对路径合并上传和下载，最近发生的路径移到最前，保存最后一笔及累计次数。超过 500 个路径时从尾部淘汰非指定项，保护指定路径；这是淘汰目标而非无条件硬上限。次数不等于最近 200 笔中的出现次数。
2. [flush](../main/src/main/ets/widget/WebMonitor.ets#L170-L200)对连续传输约每 2 秒合并落盘和推送，计数仍逐笔累积。服务进程通过 `.part` 临时文件改名写入 `filesDir/web_monitor/activity.json`，内容为 `history`、`totals`、`running`、`checked`。随后读取数字 ID 配置、重建指定路径集合、按实例推送，递增 `AppStorage.WebHistoryVersion`。强制结束前尚未落盘的变更可能丢失。系统卡片扩展只读取快照，不覆盖统计。
3. [setWebRunning](../main/src/main/ets/widget/WebMonitor.ets#L201-L210)在启停时立即刷新，运行期间每 5 分钟确认一次。[渲染逻辑](../main/src/main/ets/widget/WebMonitor.ets#L99-L143)优先显示“已停止”；若快照为运行中但距离 `checked` 超过 12 分钟，在**下一次渲染**显示“待确认”。`updated` 是快照确认时间，并非最近文件访问时间；宿主刷新并不保证精确到秒。
4. 最近访问模式从 `totals` 取行，按最后一次方向和路径过滤：默认跳过下载的 CSS、JS、map、woff/woff2、ttf、ico 与 favicon，不过滤上传。指定模式直接按配置顺序查统计。绑定数据包含 `status`、`mode`、`updated`、`rows`、`nameN/timeN/countN/arrowN`，每次写满三个槽，防止减少行数后留下旧值。显示 `↑` 为上传、`↓` 为下载。

## 访问记录与回归检查

[访问记录页](../main/src/main/ets/pages/WebHistoryPage.ets#L20-L47)首次展示时读取历史，之后监听 `WebHistoryVersion`。应用内由 [LocalWebPage.onHistory](../main/src/main/ets/pages/LocalWebPage.ets#L76) 走 HMRouter；独立工具由 [ToolTask](../main/src/main/ets/pages/ToolTask.ets#L30-L46) 接管返回栈。用户确认“清空”后同时清除历史与累计统计，立即刷新；不会删除服务文件或指定路径配置。

以下为应执行的检查，不代表已有真机结果。仅使用自有测试设备、隔离网络和可覆盖的测试文件。

1. 首次启动、仅同意隐私、打开桌面 Web 卡片：确认未手动开启时服务保持关闭。依次测试手动启动、切后台、录屏并行、停止和冷启动恢复，分别观察通知、页面、桌面状态。
2. 向不同子目录各上传一个同名小文件，再完整下载其中一个。历史应有三笔、桌面按路径分两项，指定模式按选择顺序显示。验证目录列表不计、首页文件计入、通用 POST 不计。
3. 核对受限文件被拒绝时次数不变；连续成功传输后等待合并刷新，再打开记录页检查逐笔明细。比较最近模式过滤前后与指定模式，确保上传和历史不受过滤影响。
4. 分别在独立任务和应用内进入访问记录，检查返回栈。仅在测试数据上确认清空，检查历史为空、指定项仍在且次数归零、共享文件仍在；移除某一桌面卡片不得影响其他实例。
