# 内置 HDC：输出隔离、命令队列与调试验证

核对基线：3.0.9，`cc655f7`。`6c4c058` 将客户端输出改为**显式写到每条命令自己的流**，不再通过 `dup2` 接管整个应用进程的标准输出和错误输出。独立任务并不提供新的 HDC 进程；同一进程的入口须共用服务和队列。

## 从页面到原生客户端

1. [入口及启动方式](tool-launch.md) 决定是否显示 HDC、使用主导航还是 `HdcAbility`。`HDC_DEBUG_ENABLED` 控制首页入口，不等于从包中删除原生库。不要把当前 product 目标描述为已禁用 HDC。
2. [HdcDebugPage](../main/src/main/ets/pages/HdcDebugPage.ets) 在 `aboutToAppear` 中调用 [HdcService](../main/src/main/ets/utils/HdcService.ets) 单例的 `startServer()`，不是由主 Ability 冷启动拉起。`serverStarted` 仅表示原生启动调用已返回，不证明服务就绪。
3. [原生 server](../main/src/main/cpp/hdctools/main.cpp) 监听 `::ffff:127.0.0.1:18710`，客户端和页面探测使用 `127.0.0.1:18710`。这是**设备本机回环上的 HDC 服务端**，不是被调设备的连接端口，也不是供电脑直接访问的局域网地址。页面用 `waitForServerReady(6000, 250)` 重试 TCP 探测（单次连接超时 1000 ms），成功后自动执行 `list targets -v`，不写入命令历史。服务就绪不代表已有目标连接。
4. `execCommand` 将请求追加到 `queueTail`；轮到执行时才开始计时，普通命令默认 30 秒。每条命令有自己的 `ExecState`、计时器、目录和结算标志。`aboutToDisappear` 调用 `destroy()`，当前实现仅调用 `cancel()`，不是停止服务、清空等待队列或终止原生线程。

## 为什么目录、线程局部流和锁缺一不可

| 层次 | 约束与源码 |
|---|---|
| 目录 | [N-API 适配层](../main/src/main/cpp/hdctools/napi.cpp) 以进程内原子序号创建 `run_<seq>/`，显式传入 `hdc.out`、`hdc.err` 路径。`hdcCmd` 同步返回目录，工作线程通过线程安全回调异步报告结果。类型入口为 [Index.d.ts](../main/src/main/cpp/types/libhdc_z/Index.d.ts)。 |
| 流 | [CommandOutput](../main/src/main/cpp/hdctools_src/source/src/common/command_output.h) 在两个文件都打开成功后才设置 `thread_local current_`。`Out()` / `Err()` 在本线程作用域内返回命令文件流，其他线程或作用域外回落到普通 `stdout` / `stderr`。`Finish()` 恢复上一作用域并检查关闭结果。 |
| 写入点 | [本地 PrintMessage](../main/src/main/cpp/hdctools/base.cpp)、[客户端响应](../main/src/main/cpp/hdctools_src/source/src/host/client.cpp)、[版本及用法](../main/src/main/cpp/hdctools_src/source/src/host/main.cpp)、[任务消息](../main/src/main/cpp/hdctools_src/source/src/common/task.cpp) 等显式使用上述流。新增要显示在终端的输出也要走该路径；普通 `printf` 不会自动进入回执。新线程不继承当前流。 |
| 互斥 | 文件独立并不使 `cmd()` 可重入：参数解析、临时目录和客户端标志仍有共享状态。即使 ArkTS 已超时或取消，原生会话仍可能持锁。`g_cmdMutex` 最多等 5000 ms，超时返回 `-2`。不能因移除 `dup2` 而删掉队列或锁。 |
| 回收 | [命令适配器](../main/src/main/cpp/hdctools/main.cpp) 在客户端返回后关闭流，再检查失败标记。ArkTS 正常回调异步读两份文本并尝试删除文件及目录；已结算命令的迟到回调直接忽略。清理是尽力而为，不建议将临时文件当作持久日志。 |

这样解决的是 ArkWeb 等**无关进程内输出误入命令结果**的问题。如果主动执行系统日志查询，目标返回的日志仍可能包含 ArkWeb，不能据此判定发生串流。

## 结果判读与停止语义

`HdcShellResult` 包含 `exitCode`、`stdout`、`stderr`、`durationMs`、`timedOut`、`cancelled`、`error`。先判断取消、超时和 `error`，再看返回码及实际内容。两份流是 HDC 客户端的输出通道，不能据此推断远程 shell 一定分离了标准流。

| 结果 | 含义 |
|---|---|
| `0` | 客户端调用返回成功且未命中适配层失败标记；不保证远端 shell 命令退出码为零。 |
| `1` | 原始返回为零时，任一输出文件检测到行首 `[Fail]`，适配层转换为失败。它是文本判断，不是远端退出码协议。 |
| `-1` | 可能是原生失败、输出文件打开或关闭失败、调用抛错、超时或取消；结合标志与错误字段区分。 |
| `-2` | `HDC_BUSY_EXIT_CODE`，原生命令尚未释放锁。等待原命令自行结束再试，不并发启动第二套客户端。 |

- `cancel()` 仅结算当前执行中的请求，返回 `cancelled: true`、`durationMs: -1` 和当时可读的部分 `hdc.out`；超时则返回 `timedOut: true`，不保留部分输出。两者均不保证底层会话终止。同进程同时打开两种窗口时，离开其中一个页面可能影响共享的当前请求。
- [持续抓取](../main/src/main/ets/pages/HdcDebugPage.ets) 的兜底超时为 10 分钟；用户手动停止时尝试把部分日志保存到应用沙箱 `hdcz/logs/`，空结果或未连接提示不会当作有效日志保存。停止后 1.5 秒内拒绝再次启动。终端显示字号与抓取无关，范围 9–24 vp，默认 13，使用 `SpKeys.HDC_TERM_FONT_SIZE` 持久化。

## 已抓取日志的删除与导出

- 单条删除显示文件名及大小；清空显示当前文件数和合计大小。只有点确认才执行，按弹窗打开时的文件名清单删除，不重新扫描并扩大范围。删除不可撤销。当前页面操作期间禁止重复删除和导出。
- 导出只在系统选择器返回空列表时提示取消；选择器异常和文件读写异常分别报告。目标数不匹配则不写入，避免内容和文件名错位。选择器可能已经创建空文件。
- 导出逐个异步复制，关闭目标文件后才计成功。删除和导出均在单项失败时继续，终端和提示显示成功数、失败数及首个失败文件与原因。失败的目标可能不完整，重试前请核对；导出不会删除源日志。

## 验证清单（不是已执行的实测记录）

仅在已授权测试设备上验证。区分电脑上的外部 HDC 工具和应用内置客户端，两者看到的目标列表可能不同。按 [仓库约定](../AGENTS.md) 先枚举目标，后续设备命令都显式指定该客户端实际列出的目标。以下为电脑侧示例，临时文件放在仓库 `.tmp/`，不要提交原始日志或设备标识。

```sh
hdc list targets -v
# 先将 TARGET 设为已确认的授权测试目标
mkdir -p .tmp
hdc -t "${TARGET:?}" shell uitest dumpLayout -p /data/local/tmp/supertools-layout.json
hdc -t "${TARGET:?}" file recv /data/local/tmp/supertools-layout.json .tmp/
```

1. **启动与隔离**：冷启动后打开 HDC，观察 `Server ready` 与自动枚举。在独立 H5 窗口加载测试页的同时，内置终端反复执行主机命令 `version` 和 `list targets -v`。检查每次结果只含对应客户端输出，无 ArkWeb 等无关日志。不要用抓取全部系统日志作为隔离测试。
2. **相邻命令**：以两组不同的主机命令交替执行，检查每次 `HdcShellResult`，不能把页面上仍然可见的历史记录误认为串流。注意：[上游选项解析](../main/src/main/cpp/hdctools_src/source/src/host/main.cpp) 将 `-t` 存入 `g_connectKey`，但[当前嵌入式适配器](../main/src/main/cpp/hdctools/main.cpp) 给 `RunClientMode` 传入的是局部空 `key`。不能把内置终端视为已验证支持多目标选择；设备操作请使用电脑端明确指定目标的客户端。
3. **取消与超时**：在测试桩中延迟原生回调，在返回前点取消；检查 UI 解除等待，迟到回调不覆盖下一条结果。可在测试调用中传短 `timeoutMs` 验证超时分支。若原生工作线程仍占锁超过 5 秒，后续可得到 `-2`，原命令结束后应能恢复。不要靠无限日志流测试锁释放。
4. **页面回归**：两种打开方式都检查返回路径、终端滚动、双指缩放和字号恢复。命令文本可能写入历史及诊断日志，使用无敏感数据的测试输入；分享结果前脱敏。
5. **日志管理**：用测试日志检查单删、清空的取消和确认；弹窗期间新增不同文件名的日志，确认后应保留。取消导出、模拟选择器异常、返回目标数不匹配、第二项写入失败或删除失败，分别检查提示、实际文件内容、计数与操作按钮恢复。
