# supertools-public 知识库

> **维护基线：2026-12-22 · 3.0.9 · `cc655f7`**。本次按 `edb10c9..cc655f7` 的 24 个提交复核变更路径，并纠正旧的启动、构建和样式说明。未变更章节保留历史设计与示例；示例不是已通过的测试记录。

## 按任务查阅

| 我要做什么 | 先读这里 |
|---|---|
| 定位模块、取色器、DSH 面板、广告和隐私入口 | [架构与源码地图](architecture.md) |
| 加卡片、修壁纸、调整底栏或排查没有折射 | [原生背板与降级](immersive-material.md) |
| 修改工具显隐、独立任务、打开方式或握姿 | [工具启动](tool-launch.md) |
| JSON、文本对比、文件哈希、时间戳和正则 | [离线工具](local-labs.md) |
| SSH 终端、SFTP 文件传输、指纹、凭据和会话 | [SSH 终端](ssh.md) |
| 修改桌面快捷卡片、监控卡片、编辑和直达 | [桌面卡片](desktop-widgets.md) |
| 修改传输、服务恢复、访问记录或统计 | [本地 Web 服务](web-service.md) |
| Wi-Fi 显式代理、过滤、会话和 HAR | [网络抓包](proxy.md) |
| 排查 HDC 输出串流、超时、取消或日志 | [HDC 调试](hdc-debug.md) |
| 构建、验签、安装和交付 | [构建与发布](build-and-release.md) |
| 找故障验证步骤、追踪版本变化 | [排障索引](troubleshooting.md) · [变更记录](changelog.md) |

以下保留通用参考：§1–5 工程与样式，§6 API，§7–9 构建与权限，§10–15 扩展与检查，§16–17 笔记及录屏。维护要求见 [AGENTS.md](../AGENTS.md)。

---

## 1. 项目概览

| 属性 | 值 |
|---|---|
| 项目名 | supertools-public |
| 应用 ID | `com.xuchaoji.hmos.supertools` |
| 版本 | [3.1.0 / 3001000](../AppScope/app.json5)；构建编号不等于应用版本 |
| 平台 | HarmonyOS，最低 5.0.5(17)；DEV 包名追加 `.dev` |
| SDK 版本 | 编译/目标 API 26.0.0(26)；compatibleSdkVersion 5.0.5(17) |
| 目标设备 | phone, tablet, 2in1 |
| 语言 | ArkTS (strict mode: `caseSensitiveCheck` + `useNormalizedOHMUrl`) |
| 构建系统 | Hvigor；modelVersion 5.0.5；最近 DEV 构建 SDK 26.0.1.130 |
| 包管理器 | ohpm |
| 全局根页面 | `pages/Index` (HMNavigation 容器, `homePageUrl: PageNames.GUIDE_PAGE`) |

**主要功能模块：**
- 设备高负载模拟器 / 压测工具 (CPU 多 Worker 线程斐波那契计算 + StressWorker 百分比强度控制)
- **Markdown 笔记**（`notes_hsp` HSP：编辑与预览、全文检索、标签与置顶、回收站、导入导出及备份恢复，见 §16）
- 屏幕录制（H.264/H.265 编码，可选麦克风，后台保活；支持截取 GIF 和实况图保存到图库，见 §17）
- 悬浮时钟 (`capabilities/floatingclock/`，毫秒级实时显示)
- 悬浮压测小窗 (`capabilities/floatingstress/`，CPU/MEM 实时圆环监控 + 强度滑动调节)
- 本地 Web 服务：文件传输、按路径频控、访问历史和指定监控；首次默认关闭。应用启动恢复受隐私同意、总开关与各服务已保存状态控制，不是系统开机自启。
- 取色器、二维码、App Linking、H5、HDC 终端、DSH 面板及桌宠、广告自测与路由演示；列表受产品和显隐状态过滤。
- 四格/八格快捷卡片、双尺寸 Web 监控卡片；八种工具支持独立任务或应用内打开，见上方专题。
- 字符串编解码 (Base64 / URL)
- 设备信息实时监控 (CPU 型号/架构、屏幕、内存、电池电压/充电状态/健康度、存储分区)

---

## 2. 技术栈

| 类别 | 技术 / 库 |
|---|---|
| UI 框架 | ArkUI `@ComponentV2` 声明式框架（部分旧页面使用 `@Component` v1） |
| 路由 | `@hadss/hmrouter` (HMNavigation + `@HMRouter` 装饰器) + `@hadss/hmrouter-transitions`；另有系统 `router` 演示页（`pages/RouterDemo*`，仅用于路由共存演示） |
| 状态管理 | ArkUI V2 响应式 (`@ObservedV2`, `@Trace`, `@Local`, `@Param`, `@Require`, `@Event`, `@Monitor`, `@Builder`, `@BuilderParam`, `PersistenceV2`, `AppStorage`) |
| 工具库 | `@pura/harmony-utils` (AppUtil, PreferencesUtil, ToastUtil, DialogUtil, DateUtil, FileUtil) |
| 文件/图片选择 | `@pura/picker_utils` (PhotoHelper) |
| 路由转场 | `@hadss/hmrouter-transitions` |
| 广告 SDK | `@hw-ads/ads` 8.4.91-313；`@hw-ads/ads-sdk-test` 8.4.92-300；[根依赖](../oh-package.json5) |
| Markdown 渲染 | `@luvi/lv-markdown-in`（3.4.6，MIT；仅在 `notes_hsp` 中依赖） |
| 测试 (开发依赖) | `@ohos/hypium` (1.0.21), `@ohos/hamock` (1.0.0) |
| 运行时 | HarmonyOS only, 严格模式 |

**HarmonyOS SDK Kit 引用约定：**

```typescript
// System SDK kits 使用 @kit.* 前缀
import { display, window } from '@kit.ArkUI';
import { common, UIAbility, Want, wantAgent, WantAgent } from '@kit.AbilityKit';
import { hilog, hidebug } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { worker } from '@ohos.worker';
import { media } from '@kit.MediaKit';
import { socket } from '@kit.NetworkKit';
import { fileIo } from '@kit.CoreFileKit';
import { notificationManager } from '@kit.NotificationKit';
import { webview } from '@kit.ArkWeb';
import { wifiManager } from '@kit.ConnectivityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { audio } from '@kit.AudioKit';
import { batteryInfo, deviceInfo } from '@kit.BasicServicesKit';
import statfs from '@ohos.file.statvfs';
import { PersistenceV2, Type } from "@ohos.arkui.StateManagement";
import { pasteboard } from '@kit.BasicServicesKit';

// Third-party 库
import { AppUtil } from '@pura/harmony-utils';
import { HMRouter, HMRouterMgr } from '@hadss/hmrouter';
import { PhotoHelper } from '@pura/picker_utils';
```

---

## 3. 目录结构

```
supertools-public/
├── AppScope/                       # 应用级全局配置
│   ├── app.json5                   # 应用清单 (bundleName, versionCode 3001000)
│   └── resources/                  # 全局 i18n 资源
├── hvigorfile.ts                   # 根构建入口 (appTasks + hmrouter appPlugin)
├── hvigor/hvigor-config.json5      # Hvigor 构建配置 (daemon/parallel/logging)
├── build-profile.json5             # 根构建配置 (产品、签名、模块映射)
├── oh-package.json5                # 根依赖声明
├── oh-package-lock.json5           # 依赖锁文件
├── code-linter.json5               # ESLint 检查规则
├── README.md                       # 简要说明
├── docs/
│   └── knowledge-base.md           # 本知识库
├── oh_modules/                     # ohpm 安装的依赖
├── notes_hsp/                      # Markdown 笔记 HSP（完整 UI + 存储 + Markdown SDK，见 §16）
└── main/                           # [唯一 entry HAP] 主入口模块
    ├── hvigorfile.ts               # 模块构建入口 (hapTasks + 自定义 removePermissionPlugin)
    ├── build-profile.json5         # 模块构建配置 (targets + workers 注册)
    ├── oh-package.json5            # FFmpeg、libhdc_z.so 类型、notes_hsp
    ├── obfuscation-rules.txt       # 代码混淆规则 (暂未启用)
    └── src/
        ├── main/                   # 默认源集 (base)
        │   ├── module.json5        # 模块清单 (abilities, permissions, pages, extensions)
        │   ├── ets/                # 全部 ArkTS 源码
        │   │   ├── TargetConstants.ets          # 特性开关 (默认: HAS_FLOATING_PERM=true)
        │   │   ├── mainability/MainAbility.ets  # UIAbility 入口
        │   │   ├── mainbackupability/MainBackupAbility.ets  # 备份 Extension
        │   │   ├── pages/          # 页面组件 (HMRouter 页面 + 系统 router 演示页)
        │   │   ├── components/     # GlassCard、PanelTabs、SettingGroup、SettingsLink 等
        │   │   ├── widget/         # 桌面卡片与扩展
        │   │   ├── widgets/        # 应用内复合控件（含录屏剪辑）
        │   │   ├── dsh/            # DSH 面板、网络、桌宠及展示层
        │   │   ├── utils/          # 工具、服务与启动策略
        │   │   ├── model/          # 5 个数据模型 (2 个为空桩文件)
        │   │   ├── viewmodel/      # 2 个 ViewModel 单例
        │   │   ├── game/           # 模拟游戏：三消逻辑/状态机/广告服务/帧缓冲
        │   │   ├── constant/       # 3 个常量文件
        │   │   ├── capabilities/   # 2 个独立功能模块
        │   │   └── workers/        # 2 个 ThreadWorker 脚本
        │   └── resources/          # 模块资源 (string, color, media, rawfile, profile)
        ├── dev/                    # dev 源集 (develop 构建变体)
        │   └── ets/
        │       └── TargetConstants.ets   # HAS_FLOATING_PERM=true, IS_AG_TARGET=false
        └── product/                # product 源集 (AppGallery 上线变体)
            └── ets/
                └── TargetConstants.ets   # HAS_FLOATING_PERM=false, IS_AG_TARGET=true
```

**注册入口**：以 [main_pages.json](../main/src/main/resources/base/profile/main_pages.json) 和 [module.json5](../main/src/main/module.json5) 为准。纯 HMRouter 页面用装饰器；直接由窗口加载的入口、系统 router、独立工具宿主和浮窗需核对 profile。桌面卡片另走 FormExtensionAbility，不是普通页面。

>
> `pages/RouterDemoPage` / `pages/RouterDemoDetailPage` / `pages/RouterSplashPage` / `pages/RouterMainPage` 是故意保留的**系统 router 演示页**：工具箱「Router 页面跳转」入口用 `router.pushUrl` 进入，与 HMRouter 的 NavPathStack 互不影响，用于演示两套路由栈共存。其中「模拟应用打开」会进入开屏页，实际请求 `@hw-ads/ads` 开屏广告（按 `SPLASH_AD_IDS` 顺序尝试 6 个候选广告位），收到 `onAdClose` 回调后 `router.replaceUrl` 到模拟主页（开屏页不留在栈内）；全部广告位都没有填充时用 5 秒默认开屏兜底。
开发者入口的组合点击、版本迁移、HDC 产品差异和五项启动策略见[工具启动](tool-launch.md)。勿依据工具总表推断用户实际能看到哪些入口。

**页面示例**（新增页面见[架构地图](architecture.md)）：

| 文件 | 入口类型 | 注册方式 | 功能 |
|---|---|---|---|
| `pages/Index.ets` | `@Entry` | main_pages.json | HMNavigation 根容器 |
| `pages/RouterDemoPage.ets` | `@Entry` | main_pages.json | 系统 router 演示页（第一页） |
| `pages/RouterDemoDetailPage.ets` | `@Entry` | main_pages.json | 系统 router 演示页（详情/回传结果） |
| `pages/RouterSplashPage.ets` | `@Entry` | main_pages.json | 模拟应用开屏（`@hw-ads/ads` 开屏广告，onAdClose 后 replaceUrl 进主页） |
| `pages/RouterMainPage.ets` | `@Entry` | main_pages.json | 模拟应用主页（replaceUrl 进入） |
| `pages/FloatBallPage.ets` | `@Entry` | main_pages.json | 浮窗小球 (Web 状态跑马灯) |
| `pages/GuidePage.ets` | `@Entry` + `@HMRouter` | 路由装饰器 | 隐私协议同意引导页 |
| `pages/PrivacyPage.ets` | 隐私页面 | 路由装饰器 | 内置离线 HTML 展示 |
| `pages/HomePage.ets` | `@ComponentV2` + `@HMRouter` | 路由装饰器 | 主面板 (工具网格 + 设置页) |
| `pages/GameDemoPage.ets` | `@Entry` + `@HMRouter` | 路由装饰器 | 模拟游戏（原生 GL 三消 + 游戏广告测试宿主，见 §6.16） |
| `pages/MarkdownNotesPage.ets` | `@ComponentV2` + `@HMRouter` | 路由装饰器 | Markdown 笔记宿主壳（功能在 `notes_hsp`，见 §16） |
| `pages/CalcPage.ets` | `@Entry` + `@HMRouter` | 路由装饰器 | CPU 压测工具页 |
| `pages/ScreenRecordPage.ets` | `@ComponentV2` + `@HMRouter` | 路由装饰器 | 屏幕录制与剪辑导出（§17） |
| `pages/LocalWebPage.ets` | `@Entry` + `@HMRouter` | 路由装饰器 | 本地 Web 服务管理 |
| `pages/StringConverter.ets` | `@Entry` + `@HMRouter` | 路由装饰器 | 字符串编解码 |
| `pages/DeviceInfoPage.ets` | `@Entry` + `@HMRouter` | 路由装饰器 | 设备信息监控 |
| `capabilities/floatingclock/FloatClockPage.ets` | `@Entry` | main_pages.json | 悬浮时钟 UI |
| `capabilities/floatingstress/StressCapsulePage.ets` | `@Entry` | main_pages.json | 悬浮压测 UI |

---

## 4. 核心架构模式

### 4.1 MVVM 分层

```
┌──────────────────────────────────────────┐
│  View (pages/ components/ widgets/)      │  ← ArkUI @ComponentV2, @Entry
├──────────────────────────────────────────┤
│  ViewModel (viewmodel/)                  │  ← Singleton, @ObservedV2, @Trace
├──────────────────────────────────────────┤
│  Model (model/)                          │  ← 纯数据类, @ObservedV2, @Trace
└──────────────────────────────────────────┘
```

**ViewModel 单例模式：**
```typescript
@ObservedV2
export class CommonViewModel {
  private static instance: CommonViewModel;
  @Trace private _cpuStressOn: boolean = false;

  public set cpuStressOn(value: boolean) { this._cpuStressOn = value; }
  public get cpuStressOn(): boolean { return this._cpuStressOn; }

  public static getInstance() {
    if (!CommonViewModel.instance) {
      CommonViewModel.instance = new CommonViewModel();
    }
    return CommonViewModel.instance;
  }
}
```

**已有 ViewModels:**

| ViewModel | 文件 | 管理状态 |
|---|---|---|
| `CommonViewModel` | `viewmodel/CommonViewModel.ets` | `floatingClockOn`, `cpuStressOn`, `maxCalcCount`, `isWorkerRunning`, Worker 频控 |
| `RecordViewModel` | `viewmodel/RecordViewModel.ets` | `isInRecording`, `currentRecordFileName`, `RecordingCache` (PersistenceV2) |

### 4.2 Capabilities（独立功能模块）

每个 `capabilities/` 子目录是一个自包含的功能模块，遵循 **Manager + Page** 模式：

```
capabilities/
├── floatingclock/
│   ├── FloatClockManager.ets    # 窗口生命周期管理 (静态方法, 类似 Singleton)
│   └── FloatClockPage.ets       # UI 页面 (@Entry, 旧 @Component v1)
└── floatingstress/
    ├── StressWindowManager.ets  # 窗口管理 (Singleton, 封装 FloatWindowManager)
    ├── StressKernel.ets         # Worker 池协调器 (Singleton, 8 线程)
    └── StressCapsulePage.ets    # UI 页面 (@Entry, 老 @Component v1)
```

**新增能力模块的标准步骤：**
1. 在 `capabilities/` 下创建子目录
2. 创建 Manager 类（Singleton 或静态方法，管理窗口/资源生命周期）
3. 创建 Page 组件（`@Entry @Component`）
4. 在 `main_pages.json` 注册页面路径
5. 在 `HomePage` 的 `settingPage()` 中添加开关入口（按需使用 `TargetConstants` 控制可见性）

### 4.3 工具/服务模式

| 文件 | 职责 | 模式 |
|---|---|---|
| `GlobalContextHolder.ets` | 全局 UIAbilityContext 持有者 | Singleton |
| `FloatWindowManager.ets` | 通用系统悬浮窗封装 (createWindow/UIContent/resize/move/destroy) | 构造 + 实例方法 |
| `FloatDragHandler.ets` | 悬浮窗触摸拖拽处理 (基于 TouchEvent，2px 防误触阈值) | 构造 + 实例方法 |
| `FloatWindowUtil.ets` | 悬浮球窗口助手 (封装 FloatBallPage 的 show/destroy) | 静态方法 |
| `MyAVScreenCapture.ets` | AV 屏幕录制封装 (H.264/H.265, 麦克风, 系统胶囊回调) | Singleton, `@ObservedV2` |
| `BackgroundServiceManager.ets` | 后台长时任务 + 通知管理 (录屏/Web服务, 自动切换 BackgroundMode) | 静态 init + 静态方法 |
| `BackgroundTaskUtil.ets` | 后台保活工具 (DATA_TRANSFER 模式, 旧版备用) | 静态 init + 静态方法 |
| `WebServerUtil.ets` | 嵌入式 HTTP 服务器 (TCP Socket, 目录列表, 拖拽上传, MIME, 频控) | Singleton |
| `TimeUtils.ets` | 时间格式化 (formatVideoTime → mm:ss) | 导出函数 |
| `Toast.ets` | **全局轻提示唯一出口** (`Toast.show(msg, duration?)`，走 `UIContext.getPromptAction()`) | 静态方法 |
| `SafeArea.ets` | 底部手势条避让 (`SafeArea.bottom()` → `"84px"`) | 静态方法 |

### 4.4 事件驱动通信

```
页面  ──ViewModels── 组件
 │
 ├── ThreadWorker (postMessage/onmessage) → 后台计算
 │    ├── CalcWorker: 斐波那契数列计算 + 定时 16ms 上报
 │    └── StressWorker: 强度循环 (busy-wait + setTimeout 让路)
 ├── setInterval → 定时监控 (CPU/Memory 刷新每秒)
 ├── PersistenceV2.connect/save → 磁盘持久化 (录屏缓存)
 ├── AppStorage → 跨组件/跨窗口通信 (RecentAccessFile)
 └── BusinessError try/catch → 统一错误处理
```

### 4.5 `@Component` v1 vs `@ComponentV2` 混用

项目中同时存在两种组件风格：
- **v1 (`@Component`)**: `FloatClockPage`, `FloatBallPage`, `Index` 等较旧/浮窗页面，使用 `@State` / `@StorageProp`
- **v2 (`@ComponentV2`)**: `HomePage`, `StressCapsule`, `StressRing`, `SettingGroup`, `RecordCard` 等新组件，使用 `@Local` / `@Param` / `@Trace`

新建组件**必须**使用 `@ComponentV2`。

---

## 5. 编码规范

### 5.1 命名规范

| 类型 | 规范 | 示例 |
|---|---|---|
| 文件名 | PascalCase | `FloatClockManager.ets`, `HomePage.ets` |
| 类/结构体 | PascalCase | `MainAbility`, `RecordViewModel`, `DragCardModel` |
| 接口 | PascalCase | `FloatWindowConfig`, `CalcMsgData` |
| 类型别名 | PascalCase | `ToolClickAction`, `SwitchCardClickAction` |
| 常量 (编译时) | UPPER_SNAKE_CASE | `MAX_WK_CNT`, `POST_MAIN_INTERVAL`, `RECORDING_CACHE` |
| 静态只读属性 | camelCase (类前缀) | `PageNames.HOME_PAGE`, `SpKeys.PRIVACY_AGREE` |
| 变量/函数 | camelCase | `startRecording`, `floatClockOn` |
| 私有成员 | camelCase + `_` 前缀 | `private _isRunning: boolean = false` |
| TAG 常量 | `const TAG: string = 'ComponentName'` | `const TAG: string = 'HOME_PAGE'` |

### 5.2 文件组织

- 每个文件只包含一个主类/结构体（子组件、Builder 函数可以共存）
- **不导出 barrel**：直接从源文件导入
- 导入顺序：HarmonyOS SDK Kit → 第三方库 → 本地相对路径 → 跨源集路径 (`"main/ets/TargetConstants"`)
- 首页工具长按直接缩放并移动原卡，尺寸和排序见[材质专题](immersive-material.md)。

### 5.3 装饰器使用准则

| 装饰器 | 用途 | 使用位置 |
|---|---|---|
| `@Entry` | 标记页面入口 | 页面级 struct |
| `@Component` | 声明式组件 (v1, 旧版) | 旧组件 (逐步迁移至 V2) |
| `@ComponentV2` | 声明式组件 (V2, 新版) | **所有新组件必须使用** |
| `@ObservedV2` | 可观察类 | Model / ViewModel |
| `@Trace` | 被追踪响应式属性 | ObservedV2 类内 |
| `@Local` | 组件本地状态 | ComponentV2 组件内 |
| `@Param` | 父传子参数 | 子组件 |
| `@Require` | 必需参数标记 | 配合 `@Param` |
| `@Event` | 事件回调 | 子组件标签参数 |
| `@Builder` | 声明式构建函数 | 组件内或全局 |
| `@BuilderParam` | 插槽内容入口 | 子组件 |
| `@HMRouter({ pageUrl })` | 路由注册 | 页面级 struct |
| `@Monitor('propName')` | 属性变更监听 | V2 组件方法 |
| `@StorageProp('key')` | 读 AppStorage | `FloatBallPage` (v1 组件) |
| `@State` | 组件状态 (v1) | 旧组件 |
| `@Prop` | 父传子 (v1) | 旧组件 |

### 5.4 日志规范

```typescript
import { hilog } from '@kit.PerformanceAnalysisKit';
const DOMAIN = 0x0000;
const TAG: string = 'ComponentName';

hilog.info(DOMAIN, TAG, '%{public}s', 'message');
hilog.error(DOMAIN, TAG, 'Failed: %{public}s', JSON.stringify(err));
```

对于 utils/capabilities/components，使用 `console.info` / `console.error` 配合 TAG 前缀：
```typescript
console.info(`[StressKernel] 暴力模式启动: ${this.CORE_COUNT} 线程`);
```

### 5.5 错误处理

```typescript
import { BusinessError } from '@kit.BasicServicesKit';

try {
  await someAsyncOperation();
} catch (exception) {
  const err = exception as BusinessError;
  console.error(`${TAG} Error: Code=${err.code}, Msg=${err.message}`);
}
```

### 5.6 样式约定

- 优先使用系统资源引用：`$r('sys.color.background_primary')`，`$r('sys.float.corner_radius_level4')`
- 自定义颜色使用 hex/RGBA：`'#FF6B6B'`，`'rgba(255, 255, 255, 0.8)'`
- 间距使用 `'vp'` 单位：`'16vp'`，`'8vp'`
- 毛玻璃效果组合：`.backgroundBlurStyle(...)`；卡片/设置分组统一走 `ImmersiveStyles.cardBlurStyle()`，**不要再用裸 `backdropBlur` 叠两层**（小面积控件如按钮/输入框/选中胶囊才用 `backdropBlur`）
- **禁止使用 `gridSpan`**（已弃用），改用 `constraintSize`
- **禁止在 `Row` 上使用 `minHeight`**，改用 `.constraintSize({ minHeight: '100vp' })`

### 5.7 沉浸式安全区（状态栏 / 手势条）

`MainAbility` 调用 `setWindowLayoutFullScreen(true)`，页面铺满整屏，内容会延伸到状态栏与底部系统手势条下方。**避让责任是分开的：**

| 区域 | 谁负责 | 做法 |
|---|---|---|
| 顶部状态栏 | `Index.ets` 根级 HMNavigation 容器 | 已统一 `padding({ top: getStatusBarHeight() + 'px' })` |
| 底部手势条 | **各页面自己** | `.padding({ bottom: SafeArea.bottom() })` |

> **坑 1（页面不要再避让状态栏）**：`Index` 已经给整个导航容器加了状态栏高度的顶部内边距，
> 页面内部再加一次会整页下移一个状态栏高度。曾出问题：`HdcDebugPage` 因此整页偏下 108px。
>
> **坑 2（底部必须自己避让）**：`Index` 不处理底部，页面内容会一直铺到手势条下方。
> 曾出问题：HDC 页输入区、LocalWeb 文件列表、隐私页按钮被手势条压住。
>
> **坑 3（底部 padding 区域也要有底色）**：`MainAbility` 已把 status/nav bar 设透明，
> 但页面底部 padding 区域不能是“无底色的裸容器”，否则会露出 NavDestination 白底，
> 形成一条“底部没有沉浸”的白条。`HomePage.mainTabs` 外层 Stack 必须设置
> `backgroundColor(wallpaperPath === '' ? 页面灰底 : Color.Transparent)`。

统一入口是 `main/src/main/ets/utils/SafeArea.ets`：

```typescript
import { SafeArea } from '../utils/SafeArea';

build() {
  Column() { /* ... */ }
    .width('100%').height('100%')
    .padding({ bottom: SafeArea.bottom() })   // 底部避让手势条
}
```

`SafeArea.bottom()` 返回 **px 字符串**（如 `"84px"`）—— `AppUtil.getNavigationIndicatorHeight()`
返回的是 px，而 ArkUI 数值型 Length 默认单位是 vp，**必须带单位**，否则差 3 倍。

本机实测（1084×2412，density 3）：状态栏 `108px`、手势条区域 `y 2328..2412`（高 `84px`）。
自查命令：

```bash
hdc -t "<target>" shell "hidump -s WindowManagerService -a '-a'"   # 看 SCBStatusBar24 / SCBGestureNavBar15 两行
hdc -t "<target>" shell "uitest dumpLayout -p /data/local/tmp/l.xml"  # 看元素 bounds 是否越过 2412-84
```

**检查清单**（改页面底部时逐条过）：
- 底部元素（输入框 / 按钮 / Tab 栏）是否 `y1 <= 屏幕高 - 84`？
- `List` / `Scroll` 是否 `layoutWeight(1)` 一直铺到屏底？→ 需要容器级 bottom padding。
- 滚动列表滚动到末尾后，最后一个元素是否仍被手势条盖住？
- 全屏 `Web` / 相机预览可以铺到屏底（沉浸式是预期设计），其余内容不行。

### 5.8 样式契约（新建/改造子页面必须遵守）

壁纸页默认使用 [四档文字可读性](immersive-material.md#壁纸文字可读性)，数据密集页指定 readingScene，不对媒体本身叠色。

#### 5.8.0 材质选型与生效范围

1. 新的应用内内容卡片复用 `GlassCard`，设置列表复用 `SettingGroup`。它们优先使用 `PanelTabs`，没有能力或用户关闭时保留玻璃兜底。不要在每个页面复制一套滤镜。
2. `PanelTabs` 在横向底部 TabBar 的自定义项上调用系统材质；并非普通 Grid、Column 或 List 直接获得了原生材质。它是项目实验方案，不能承诺所有设备的折射或性能相同。
3. 不把手绘高光、渐变或点光源称为系统材质。区分应用 metadata、设备能力、光感档位及卡片开关；卡片开关不关闭底部导航材质。详见[材质专题](immersive-material.md)。


| 关注点 | 唯一实现 | 说明 |
|---|---|---|
| 组件模型 | `@ComponentV2` + `@Local` / `@Param` / `@Event` | V1 仅存于尚未迁移的旧页面 |
| 页面背景 | `components/WallpaperHost.ets` | 根节点包一层，内容容器 `backgroundColor(Color.Transparent)` |
| 页面标题栏 | `components/PageHeader.ets` | 玻璃圆底返回键 + 标题 + 副标题；`Index` 已 `hideNavBar(true)`，**不写标题栏就没有可见返回键** |
| 卡片 | `components/GlassCard.ets` | 内容决定高度，默认全宽；按需设置 `cardWidth`、`fillHeight` |
| 沉浸光感 | `utils/LightSense.ets` + `components/PanelTabs.ets` | 复用能力检查与 TabBar 材质，保留低版本路径 |
| 底部悬浮 Tab 栏 | `pages/HomePage.ets` 的 `mainTabs / officialBarTabs` | 216vp 固定短宽度 + 滑动玻璃胶囊；官方材质 + 低版本兜底，详见 §6.15 |
| 按钮 | `components/GlassButton.ets` | 内层高斯模糊背景透上来；可配 `bgColor`/`textColor`/`strokeWidth`/`strokeColor`/`blurRadius`/`padX` |
| 输入框 | `utils/ImmersiveStyles.ets` 的 `inputBg/inputBlur/inputRadius` | 半透明底 + `backdropBlur` + 普通 border；**禁止**再用不透明的 `comp_background_gray` / `background_primary`；新增代码不要再叠加自绘 rim |
| 分组列表 | `components/SettingGroup.ets` | 需要自动分割线的设置项用这个（同一配方的 List 变体） |
| 轻提示 | `utils/Toast.ets` 的 `Toast.show('...')` | 走 `UIContext.getPromptAction()`；**禁止**再用 `promptAction.showToast` / `ToastUtil` |
| 底部安全区 | `utils/SafeArea.ets` 的 `SafeArea.bottom()` | 带 `px` 单位字符串，页面自己加 |

> `GlassButton`、输入框、品牌色块及桌面 Form 不会因使用玻璃卡片而自动获得原生材质。

**普通滚动工具页（3.0.4 起）**：参考 `pages/StringConverter.ets`。`components/ToolScroll.ets` 内置 `PageHeader`，标题与滚动区是兄弟节点，内容里不要再放标题或重复加底部安全区。间距复用 `utils/ToolLayout.ets`。

自带列表或滚动容器的页面可独立持有 `@Local header: ScrollHeader = new ScrollHeader()`。在 `onDidScroll` 中调用 `header.update(this.getUIContext(), dy, state, yOffset)`，到顶时调用 `header.reset(this.getUIContext())`。`utils/ScrollHeader.ets` 只累计 `ScrollState.Scroll` 的位移：向后浏览累计 10 vp 隐藏，反向累计 10 vp 即显示，无需滚回首行。

```typescript
build() {
  WallpaperHost() {
    ToolScroll({ title: '页面标题', subtitle: '一句话说明', safeBottom: this.safeBottom, maxWidth: 800 }) {
      Column({ space: ToolLayout.gap }) {
        GlassCard() {
          Column({ space: ToolLayout.controlGap }) { /* ... */ }.width('100%').padding(ToolLayout.card)
        }
      }
      .width('100%').alignItems(HorizontalAlign.Start)
      .constraintSize({ maxWidth: 800 })
      .padding(ToolLayout.scrollArea(0))
    }
  }
}
```

> `WallpaperHost` / `ImmersiveGlassCard` 仍是 V1 实现：前者是页面背景宿主（V1/V2 页面都能用），
> 后者是**旧的自绘玻璃卡片**，只剩 `FloatBallPage` 在用，新代码一律用 `GlassCard`。

**按钮用法（`GlassButton`）**：默认即玻璃态（模糊层 + 光感基底 + rim 亮边），
主按钮通过覆盖底色/文字色表达，**不要再手写 `Button(){...}.backgroundColor(...)`**：

```typescript
// 次要按钮：默认玻璃态（背景模糊后透上来）；父容器给了宽度 → fillWidth: true
GlassButton({ label: '清空', fillWidth: true, onAction: () => { this.inputText = '' } })
  .layoutWeight(1)

// 主要按钮：覆盖底色与文字色、去掉描边
GlassButton({
  label: '生成二维码',
  fillWidth: true,
  bgColor: $r('sys.color.comp_background_emphasize'),
  textColor: $r('sys.color.font_on_primary'),
  strokeWidth: 0,
  fontWeight: FontWeight.Medium,
  isEnabled: !this.isGenerating,
  onAction: () => { this.generateQr(this.inputText); }
})
  .layoutWeight(1.5)
```

**`fillWidth` 怎么定（最容易漏，漏了就"按钮宽度不齐"）**：

| 调用处给了什么 | `fillWidth` |
|---|---|
| `.layoutWeight(n)` / `.width(...)` / `.width('40%')` / 放在 `GridItem` 里 | **必须 `true`** |
| 父容器按内容排列（Row + `Blank()` / `SpaceBetween`，不设宽度） | **必须 `false`**（默认） |

> 原因：父容器把宽度分配给了**自定义组件的包装节点**（dump 里的 `__Common__`），
> 而可见的玻璃层是组件内部的根节点。`fillWidth: false` 时它按内容宽度收缩
> → 胶囊粗细不齐、四周留出看不见的空白（实测 H5Page 三颗填充率只有 60% / 32% / 55%）；
> `fillWidth: true` 时它撑满被分配的宽度。**反过来**在按内容排列的行里用 `true`，
> 会撑满可用宽度并把后面的兄弟节点挤出屏幕（`LocalWebPage` 操作行踩过）。
>
> 实测参照（像素真值）：H5Page 三颗 271/272/273，QrCodePage 348:528 ≈ 1:1.5，
> StringConverter 2×2 各 431/433，LocalWebPage 内容宽 165/248/168。

> **布局与语法约束**（都踩过）：
> 1. 自定义组件的成员名**不能与 ArkUI 通用属性同名**——`borderWidth` / `borderColor` /
>    `enabled` / `height` 会报 `Property 'x' is not assignable to the same property in base
>    type 'CustomComponent'`，所以这里是 `strokeWidth` / `strokeColor` / `isEnabled` / `btnHeight`。
>    新增自研组件时先避开通用属性名。
> 2. **带尾随块（`@BuilderParam`）的自定义组件后面不能继续挂属性**：`GlassCard() { … }.margin(16)`
>    会报 `Declaration or statement expected`；需要外距就把 margin 挂到外层容器，或把组件写成
>    纯参数式（如 `GlassButton` / `PageHeader`），参数式组件可以正常链式挂 `.layoutWeight()`。
> 3. **自研组件内部不要用百分比尺寸的子节点当背景层**：`Stack { Column().width('100%') + 内容 }`
>    会让 Stack 反过来撑满父容器的可用宽度——调用方没给宽度时（如 `LocalWebPage` 的操作行）
>    绝对定位的 `PanelTabs` 不参与内容测量；不要把它改成决定父布局高度的普通子节点。
> 4. **`onAction`/回调里用块体**：`() => this.foo()` 这种表达式体要求 `foo` 有显式返回类型声明，
>    否则触发 `arkts-no-implicit-return-types`；统一写 `() => { this.foo(); }`。
> 5. **宽度不确定的容器里不要靠 `layoutWeight` 等分**：`GlassCard` 的宽度可能是**内容驱动**的
>    （实测同一页三张卡片：输入卡 988px、操作卡 806px、输出卡 988px——只有内容里有百分比子节点的
>    那两张拿到了全宽）。在这种卡片里给按钮加 `layoutWeight(1)`，等分会算歪并溢出行边界
>    （实测 `StringConverter` 2×2：442 / 300，第二列被卡片裁掉右侧）。
>    **对策：用百分比宽度**（`.width('48%')` + 行 `justifyContent(SpaceBetween)`），
>    百分比会按可用宽度解析，与同页 `TextArea`/`width('100%')` 按钮拿到 908 是同一机制。
>    `layoutWeight` 只在宽度确定的容器里用（普通 `Row`、对话框等，均已像素验证正确）。

**输入框写法（`TextArea` / `TextInput`）**：底色必须是**半透明**的，让卡片/壁纸透上来；
`comp_background_gray`、`background_primary` 这类不透明色会让输入框变成一块纯色贴片
（AppLinkingTool / LocalWebPage / HdcDebugPage 都踩过）：

```typescript
TextArea({ text: this.inputUrl, placeholder: '输入…' })
  .fontColor($r('sys.color.font_primary'))
  .placeholderColor($r('sys.color.font_secondary'))
  .padding(12)
  .backgroundColor(ImmersiveStyles.inputBg())        // rgba(128,128,128,0.12)
  .backdropBlur(ImmersiveStyles.inputBlur())         // 背景高斯模糊后透上来
  .borderRadius(ImmersiveStyles.inputRadius())
  .border({ width: 1, color: ImmersiveStyles.inputRim(this.isDark) })
```

> 需要 `this.isDark` 的页面要自己订阅一次深浅色（`mediaquery.matchMediaSync('(dark-mode: true)')`），
> 并在 `aboutToDisappear` 里 `off('change')`。**禁止使用 `(display-mode: dark)`**——它是 PWA 显示模式，
> 在系统深色下 `matches` 仍为 false，会导致关闭光感时出现“黑底黑字/白底白字”（2026-11-22 已全应用替换）。
> 终端输出区已接入 `GlassCard`，命令输入框仍保留实色。表单和编辑器按可读性选择背景。

**按钮选型**：共用玻璃按钮用 `GlassButton`；部分页面保留原生 `Button`，如文件菜单需直接绑定 `bindMenu`，不要机械替换。

| 场景 | 传参 |
|---|---|
| 中性/次要操作（清空、刷新、导入、取消…） | 不传颜色，用默认玻璃态 |
| 主操作（生成、保存、打开、测试拉起…） | `bgColor: $r('sys.color.comp_background_emphasize')` + `textColor: $r('sys.color.font_on_primary')` + `strokeWidth: 0` |
| 有语义词的实色（启动负载绿/红、Conn 绿、Send 蓝、取消扫码灰） | 传原 `bgColor`/`textColor` + `strokeWidth: 0` + `blurRadius: 0`（相机/裁剪浮层上不要模糊） |
| 透明"幽灵"按钮（文件行 ⚙️ 菜单、编辑器工具栏） | `bgColor: Color.Transparent` + `strokeWidth: 0` + `blurRadius: 0` |

> 注意：`Text` 当按钮用的**文字链接**（HDC 的 `Copy`/`Clear`、历史条目的 `✕`/`清空`、
> 工具箱卡的 `[清空]` 等）**不在** `GlassButton` 范围内，它们是有意的纯文字样式，不要一起替换。

**尚未迁移（风格分裂的剩余部分）**：

| 文件 | 卡在哪 |
|---|---|
| `pages/Index.ets` | V1 根容器，`@StorageProp('WallpaperPath'/'WallpaperBlur') + @Watch`。V2 不支持 `@StorageProp`，必须与 `components/WallpaperHost.ets`、写入方 `pages/HomePage.ets`（`AppStorage.setOrCreate`）**一起**改到 `AppStorageV2` + `@ObservedV2` 状态类，否则壁纸在子页面失效 |
| `components/WallpaperHost.ets` | 与根容器及壁纸写入方联动，迁移前检查所有引用 |
| `pages/FloatBallPage.ets` | V1 浮窗，`@StorageProp('RecentAccessFile')` 跑马灯；写入方是 `utils/WebServerUtil.ets`，同样要一起改成 V2 状态类 |
| `components/ImmersiveGlassCard.ets` | 旧的自绘玻璃卡片，仅 `FloatBallPage` 引用；随 `FloatBallPage` 迁移一起下线 |

> 这四处属于**同一个 AppStorage 契约迁移**，收益是纯内部一致性（用户看不到差别），
> 代价是动到应用根容器与全站背景；必须一次性做完并做壁纸/跑马灯的端到端回归
> （壁纸要手动在设置页选图，无法纯脚本验证）。建议与「深浅色订阅去重（统一为单一
> `@ObservedV2` 主题源）」合并成一次改动。
>
> 已迁移的：`StringConverter`、`AppLinkingTool`（原 V1 页面）、`CalcPage` 的 `LogPanel`、
> `FloatClockPage`（浮窗）；`StressCapsulePage` 本来就是 V2。

**真机回归基线（每次改页面骨架后照这个过一遍）**：

```powershell
# 1. 进页面后 dump，断言「主标题 + 副标题 + 左上角返回键 Image」三件套
hdc -t "<target>" shell "uitest dumpLayout -p /data/local/tmp/p.xml -b com.xuchaoji.hmos.supertools.dev"
# 2. 点返回键中心，再 dump，断言回到工具箱主页（Text '工具箱' 存在）
# 3. 功能回归：输入 → 点主按钮 → dump 断言结果文本（V1→V2 迁移最容易坏的是 @Local 响应式）
# 4. 崩溃检查
hdc -t "<target>" shell "hilog -x -e 'GlassCard|PageHeader|jscrash' -L E"
```

> **改布局/宽度时必须量几何，不能只断言"文字存在"**（这条是踩出来的）：
> `dumpLayout` 只证明节点在、坐标可点，**不证明按钮自身宽高对不对**。
> 判断按钮宽度要取「可见玻璃层（`Text` 的父节点）bounds」与「它的包装节点 `__Common__` bounds」，
> 算填充率；期望填充的按钮应 ≈100%，按内容排列的应 ≈文字宽 + 2×padX。
>
> **dump 的坑**：同一个 `Row` 里**第 2 个及以后的自定义组件**，bounds 会上报成被裁剪/错位的样子
> （实测 `StringConverter` 第二列报 [560,1125][996,1206]，而 `snapshot_display` 像素显示它与第一列
> 同高同宽）。**结论：dump 用来定位与点击，宽度/高度争议一律用截图取像素真值**：
>
> ```powershell
> hdc -t "<target>" shell "snapshot_display -f /data/local/tmp/x.jpeg"; hdc -t "<target>" file recv /data/local/tmp/x.jpeg .tmp/x.jpeg
> # System.Drawing 读图；在按钮行 y 上按列统计"亮边像素占比"找竖直边缘，或按颜色连贯段找胶囊左右边界
> ```

---

## 6. 关键组件 / API 模式

### 6.1 路由跳转

```typescript
// 页面注册 (在目标页面上)
@HMRouter({ pageUrl: PageNames.CALC_PAGE })
@Entry
@Entry
@ComponentV2
export struct CalcPage { ... }

// 导航跳转
import { HMRouterMgr } from '@hadss/hmrouter';

HMRouterMgr.push({ pageUrl: PageNames.CALC_PAGE });
HMRouterMgr.push({ pageUrl: PageNames.SCREEN_RECORD, param: { key: 'value' } });
HMRouterMgr.pop(); // 返回
HMRouterMgr.replace({ pageUrl: PageNames.HOME_PAGE }); // 替换当前页
```

**页面 URL 常量** 定义在 `constant/PageNames.ets`：
```typescript
export class PageNames {
  public static readonly GUIDE_PAGE: string = 'guidePage';
  public static readonly PRIVACY_PAGE: string = 'privacyPage';
  public static readonly SPLASH_PAGE: string = 'splashPage';
  public static readonly HOME_PAGE: string = 'HomePage';
  public static readonly SCREEN_RECORD: string = 'ScreenRecordPage';
  public static readonly CALC_PAGE = 'calcPage';
  public static readonly STR_CONVERT = 'stringConvertPage';
  public static readonly LOCAL_WEB_PAGE = 'localWebPage';
  public static readonly DEVICE_INFO_PAGE = 'deviceInfoPage';
}
```

### 6.2 悬浮窗创建

使用 `FloatWindowManager` 封装类：

```typescript
import { FloatWindowManager, FloatWindowConfig } from '../../utils/FloatWindowManager';

const config: FloatWindowConfig = {
  name: 'unique_window_name',      // 唯一标识 (API 12 window.findWindow 同步查找)
  pagePath: 'capabilities/myfeature/MyPage', // 必须与 main_pages.json 一致
  widthVp: 240,
  heightVp: 64,
  initX: 100,                      // 可选, 默认屏幕右侧
  initY: 300,                      // 可选
  focusable: false                 // 可选, 默认 false
};

const manager = new FloatWindowManager(context, config);
await manager.show();   // 首次 display→createWindow; 后续仅 showWindow
await manager.hide();   // destroyWindow (完全销毁)
manager.getWindowRect(); // { left, top, width, height }
```

**Capability 层的封装模式：**

- `FloatClockManager`：使用**静态方法** + 内部静态 `windowClass`（直接调用 `window.createWindow` 而非 `FloatWindowManager`）
- `StressFloatWindowManager`：**Singleton 封装** `FloatWindowManager` 实例
- `FloatWindowUtil`：**静态方法封装**（管理 FloatBallPage 浮窗）

**注意：**
- `FloatWindowManager` 内部处理 `801` 权限错误并弹出"去设置"引导对话框。
- 每个浮窗必须有唯一的 `name`，用于 `FloatDragHandler` 定位窗口。
- API 12 下 `window.findWindow(name)` 为同步调用。
- `showPermissionGuideDialog()` 会跳转至系统设置。

### 6.3 拖拽处理

```typescript
import { FloatDragHandler } from '../../utils/FloatDragHandler';

// FloatDragHandler 构造时同步调用 window.findWindow(name)
this.dragHandler = new FloatDragHandler('unique_window_name');

// 在 build() 中绑定
.onTouch((event: TouchEvent) => {
  this.dragHandler.handleTouch(event);
})
```

**`FloatDragHandler` 内部逻辑：**
- `init()` 时获取屏幕密度 (`display.getDefaultDisplaySync().densityPixels`)
- `TouchType.Down`: 记录起始触摸位置和窗口位置
- `TouchType.Move`: 超过 **2px 阈值**后启动拖拽（防误触），delta 坐标乘以 density 转为物理像素后调用 `moveWindowTo`
- 注意：`FloatBallPage` 内联实现了自己的拖拽逻辑（不使用 FloatDragHandler），且有 bug：`targetY` 写成了 `this.startWinY + deltaY_px` 但实际代码写成了 `deltaX_px`（第 81 行）

### 6.4 ThreadWorker 使用

**注册**: Worker 脚本必须在 `main/build-profile.json5` 中注册：
```json5
"buildOption": { "sourceOption": { "workers": [
  "./src/main/ets/workers/CalcWorker.ets",
  "./src/main/ets/workers/StressWorker.ets"
]}}
```

**CalcWorker.ets** — 高负载计算 Worker:
```typescript
import worker, { ErrorEvent, MessageEvents, ThreadWorkerGlobalScope } from '@kit.ArkTS';

const workerPort: ThreadWorkerGlobalScope = worker.workerPort;

workerPort.onmessage = (event: MessageEvents) => {
  if (event.data.action === 'start') {
    // 每 16ms 执行一次斐波那契计算
    setInterval(() => {
      const result = heavyCalculation(); // fibonacci(10~maxCalcCount)
      if (CommonViewModel.getInstance().canPostToMain()) {
        workerPort.postMessage({ type: 'log', message: `...` });
      }
    }, 16);
  }
  if(event.data.action === 'stop') {
    CommonViewModel.getInstance().isWorkerRunning = false;
  }
};
```

**StressWorker.ets** — 压测强度 Worker:
```typescript
// 50ms 基准周期, busyTime = (intensity/100) * 50ms
// 每帧执行 Math.random + sqrt + sin 计算
// setTimeout(restTime, 1) 给 Event Loop "呼吸孔"
workerPort.onmessage = (e) => {
  if (action === 'START') { isRunning = true; currentIntensity = data.intensity; runStressLoop(); }
  else if (action === 'UPDATE') { currentIntensity = data.intensity; }
  else if (action === 'STOP') { isRunning = false; currentIntensity = 0; }
};
```

**StressKernel** (`capabilities/floatingstress/StressKernel.ets`) — Worker 池管理：
```typescript
const kernel = StressKernel.getInstance();
kernel.start(intensity);    // 创建 8 个 StressWorker, postMessage START
kernel.updateIntensity(50); // 运行时调整所有 Worker 强度
kernel.stop();              // 遍历 terminate() 所有 Worker
```
- `CORE_COUNT = 8`（根据手机核心数可调整）
- `start()` 先 `terminateAll()` 清理旧资源再创建新池
- 所有 Worker 注册了 `onerror` 回调防止静默崩溃

### 6.5 PersistenceV2 持久化

```typescript
import { PersistenceV2, Type } from "@ohos.arkui.StateManagement";

const STORAGE_KEY = 'recording_cache';

@ObservedV2
export class RecordingCache {
  @Type(RecordModel)
  @Trace recordings: Array<RecordModel> = new Array<RecordModel>();
  @Trace recordMic: boolean = false;
  @Trace preset: number = media.AVScreenCaptureRecordPreset.SCREEN_RECORD_PRESET_H265_AAC_MP4;
}

// 在 ViewModel 中连接持久化
this.cache = PersistenceV2.connect(RecordingCache, STORAGE_KEY,
  () => new RecordingCache())!;

// 手动强制同步到磁盘 (在关键数据变更后调用)
PersistenceV2.save(RecordingCache);
```

### 6.6 hidebug 性能监控

```typescript
import { hidebug } from '@kit.PerformanceAnalysisKit';

const cpuUsage = hidebug.getSystemCpuUsage(); // 返回 0.0~1.0
const memInfo = hidebug.getSystemMemInfo();    // { totalMem: number(KB), freeMem: number(KB), availableMem: number(KB) }

// 实际使用 (StressCapsule)
const rawCpu = hidebug.getSystemCpuUsage();
this.realCpu = rawCpu * 100; // 转为百分比
const usedMem = memInfo.totalMem - memInfo.availableMem;
this.realMem = usedMem / 1024; // KB → MB
```

### 6.7 屏幕录制 (MyAVScreenCapture)

```typescript
import { MyAVScreenCapture } from '../utils/MyAVScreenCapture';

const capture = MyAVScreenCapture.getInstance();

// 开始录制
await capture.startRecording(filesDir); // 自动创建日期命名的 .mp4 文件

// 手动停止
await capture.stopRecording();

// 系统胶囊停止 → 监听 stateChange 事件自动触发 addRecordTask
// SCREENCAPTURE_STATE_STOPPED_BY_USER → addRecordTask → PersistenceV2.save
// SCREENCAPTURE_STATE_CANCELED → cleanUp
```

**关键细节：**
- 动态获取 `RecordViewModel.getInstance()` 避免循环依赖
- 点击开始且设置启用麦克风时才请求权限，未授权仅本次关闭麦克风，不改偏好。等待 `setMicEnabled(useMic)` 完成后再启动。
- 编码预设：`SCREEN_RECORD_PRESET_H265_AAC_MP4` 或 `SCREEN_RECORD_PRESET_H264_AAC_MP4`
- 录制参数: `videoBitrate: 30000000`, `audioSampleRate: 48000`, `audioBitrate: 96000`

### 6.8 后台服务管理 (BackgroundServiceManager)

```typescript
import { BackgroundServiceManager } from '../utils/BackgroundServiceManager';

// MainAbility.onCreate 中初始化
BackgroundServiceManager.init(this.context);

// Web 服务启动/停止时通知
BackgroundServiceManager.startWebServer(info);
BackgroundServiceManager.stopWebServer();

// 录屏启动/停止时通知
BackgroundServiceManager.startRecordingTask();
BackgroundServiceManager.stopRecordingTask();
```

**核心逻辑：**
- `refreshBackgroundState()` 自动判断：啥都没跑→取消后台任务+移除通知；仅录屏→AUDIO_RECORDING 模式；仅 Web→DATA_TRANSFER 模式
- 优先级: **录音 > 数据传输**
- 区分用户主动操作与被动恢复。仅 `userInitiated` 路径检查并按需请求通知权限；发布前检查通知是否允许。
- 发布常驻通知 (`isOngoing: true`, `isUnremovable: true`)
- 通知 ID: `10001`

**唯一 owner 原则（重要）**：

Web 与录屏的连续后台任务由本类统一管理；DSH 自身的保活逻辑需另查 `KeepAlivePresenter`。
历史上存在三个 owner 互相踩踏，已统一：

| 曾经的 owner | 现状 |
|---|---|
| `MainAbility.startContinuousTask/stopContinuousTask` | **已删除**。`onForeground()` 曾无条件 `stopBackgroundRunning`，会撤销仍在运行的 Web/录屏保活，是 `9800005 application has not applied for a continuous task` 的直接来源 |
| `utils/BackgroundTaskUtil.ets` | **已删除**（无业务调用的残留实现，另有独立 `isRunning` 标志） |
| `BackgroundServiceManager` | 保留，唯一入口 |

**状态机与串行化**：

```typescript
// 业务状态（谁在跑）
private static isServerRunning: boolean;
private static isRecording: boolean;
// 系统任务真实状态（只在系统调用成功后更新）
private static taskActive: boolean;
private static currentMode: number;
// 串行化 Web 与录屏的并发切换
private static transitionQueue: Promise<void>;
```

- 两个业务标志都为 false 时**先判断 `taskActive`**，没有活动任务就只撤通知、不调系统 stop
  → 从根本上消除 `9800005`（重复停止 / 从未申请就停止）
- 串行化：Web 与录屏同时 start/stop 时按队列顺序执行，避免异步互相覆盖
- 模式切换（DATA_TRANSFER ↔ AUDIO_RECORDING）：先 stop 旧模式、清状态，再 start 新模式
- `isServerRunning` / `isRecording` 表示业务意图；`taskActive` / `currentMode` 表示系统事实，**不要用前者推断后者**

`MainAbility.restoreSavedState()` 恢复成功后调用 `startWebServer(ip)`；管理页手动启动传 `true`。首页关闭总开关的停止路径有差异，见[服务生命周期](web-service.md)。

### 6.9 WebServerUtil (本地 HTTP 服务器)

以[本地 Web 服务专题](web-service.md)为准：启停、原始文件体、路径校验、大小与频控、成功事件、历史与卡片快照。**服务没有访问鉴权**，只在受信任网络中使用。

### 6.10 共享偏好与上下文

```typescript
// SharedPreferences / AppUtil
import { AppUtil } from '@pura/harmony-utils';

AppUtil.getBoolean('key', false);    // 读取
AppUtil.putBoolean('key', true);     // 写入

// 全局 UIAbilityContext
import { GlobalContextHolder } from '../utils/GlobalContextHolder';
const ctx = GlobalContextHolder.getInstance().uiAbilityContext;

// 状态栏高度 (用于顶部安全区)
AppUtil.getStatusBarHeight();
```

### 6.11 设备信息 API

```typescript
import { deviceInfo, batteryInfo } from '@kit.BasicServicesKit';
import { display, hidebug } from '@kit.ArkUI';
import statfs from '@ohos.file.statvfs';

// CPU 硬件: deviceInfo.productModel, brand, manufacture, hardwareProfile, abiList
// OS 信息: deviceInfo.osFullName, sdkApiVersion
// 屏幕: display.getDefaultDisplaySync() → width/height(px), densityPixels, densityDPI, refreshRate
// 内存: hidebug.getSystemMemInfo() → totalMem(KB), availableMem(KB), freeMem(KB)
// 电池: batteryInfo.batterySOC(%), chargingStatus(0=NONE/1=AC/2=USB/3=WIRELESS), healthStatus, technology, voltage(µV→需/1000000转V)
// 存储: statfs.getTotalSizeSync(root), getFreeSizeSync(root)
```

### 6.12 录制保存到图库

```typescript
// 使用 @pura/picker_utils 的 PhotoHelper
// 或直接使用 photoAccessHelper (RecordCard 中的 saveRecord 函数)
import { photoAccessHelper } from '@kit.MediaLibraryKit';

let phAccessHelper = photoAccessHelper.getPhotoAccessHelper(context);
let desFileUris = await phAccessHelper.showAssetsCreationDialog(srcFileUris, photoCreationConfigs);
await fileIo.copyFile(srcFile.fd, desFile.fd);
```

### 6.13 ArkUI V2 实时刷新模式 (核心原则)

在 `@ComponentV2` 中实现定时刷新 UI 的正确方式：

```
setInterval → 更新 @ObservedV2.@Trace 属性 → build() 中直接读取 Text(this.xxx) → UI 自动更新
```

**关键原则：**
- 动态数据必须用 `@ObservedV2` 类 + `@Trace` 属性包装，`@ComponentV2` 中用 `@Local` 持有该对象实例
- `build()` 中直接 `Text(this.state.property)` 读取 `@Trace` 属性，**不要通过嵌套 `@Builder` 传参**
- 嵌套 `@Builder` 在 V2 中不建立 `@Local` → UI 的响应式依赖链，会导致数据变更不刷新
- `@Builder` 仅用于静态模板（一次性渲染数据如设备型号、屏幕参数等）
- `setInterval` 中的箭头函数保持 `this` 绑定，可直接修改 `@Local` / `@Trace`
- `@Local` 对数组仅检测引用变更，数组内元素属性变更不会触发 UI 更新。如需元素级刷新，元素类须用 `@ObservedV2` + `@Trace`

**示例 — StressCapsule CPU 实时刷新：**
```typescript
@ObservedV2
class StressState {
  @Trace realCpu: number = 0;
}

@ComponentV2
struct StressCapsule {
  @Local state: StressState = new StressState();
  private timerId: number = -1;

  aboutToAppear(): void {
    this.timerId = setInterval(() => {
      const rawCpu = hidebug.getSystemCpuUsage();
      this.state.realCpu = rawCpu * 100; // 直接修改 @Trace 属性触发 UI 更新
    }, 1000);
  }

  build() {
    Text(`${this.state.realCpu.toFixed(0)}%`) // 直接读取
  }
}
```

### 6.14 HdcService (内置 HDC 终端)

`libhdc_z.so`（`main/src/main/cpp/hdctools/`，基于裁剪的 hdctools_src）的 ArkTS 封装。

**终端输出缩放（`pages/HdcDebugPage.ets`）**：输出字号可调，9~24vp，默认 13，持久化于
`SpKeys.HDC_TERM_FONT_SIZE`。

| 交互 | 实现 |
|---|---|
| 双指捏合 | 终端区 `onTouch` 手写：`Down` 记基准、`Move` 按两指距离比例缩放、`Up/Cancel` 落盘 |
| `A−` / `A+` | 终端标题栏内，步进 1vp 并立即落盘 |
| 点中间数字 | 恢复默认 13 |

> 为什么手写而不用 `PinchGesture`：本环境 `PanGesture/PinchGesture` 识别器不可靠
> （HomePage 裁切浮层的缩放也是因此改手写，见 `HomePage.handleCropTouch` 注释）。
> 手写版**只处理双指**（`touches.length >= 2`），单指事件不消费，终端列表滚动不受影响。
> 注意 `uitest uiInput` 没有多指注入能力，双指路径无法自动化验证，改动后需真机手测；
> `A−/A+` 与持久化可以脚本验证（用 dump 里输出行的**高度**随字号变化来断言）。

```typescript
import { HdcService, HDC_BUSY_EXIT_CODE } from '../utils/HdcService';

const hdc = HdcService.getInstance();   // 全进程唯一
hdc.startServer();                      // 在进程内拉起内置 HDC server，监听 127.0.0.1:18710
await hdc.waitForServerReady(6000, 250);// 真实 TCP 探活，替代固定延时
const r = await hdc.execCommand('list targets -v', 30000);
// r.exitCode / r.stdout / r.stderr / r.durationMs / r.timedOut / r.cancelled / r.error
hdc.cancel();                           // 取消「当前正在执行」的命令
```

**为什么必须是单例 + 队列**：

native 客户端仍有共享状态，需串行。当前使用线程局部 `CommandOutput` 显式分流，**不再重定向进程级 stdout/stderr**。详见 [HDC 专题](hdc-debug.md)。
因此：

1. ArkTS 侧所有命令经 `HdcService.getInstance()` 的同一队列串行执行；
2. 每条命令持有一个私有 `ExecState`，**迟到的 native 回调只能结算自己那条命令**
   （旧实现用 4 个实例字段表示「唯一在飞命令」，A 超时后 B 开始，A 的回调会清掉 B 的定时器并用 A 的 runDir 结算 B 的 promise）；
3. native 侧另有一把 `std::timed_mutex` 单飞保护，5 秒拿不到锁返回 `-2`，避免 `shell hilog` 这类永不退出的命令把后续命令焊死。

**输出隔离**：每条命令有自己的 `run_<seq>/hdc.out|hdc.err`，由 native 显式接收路径参数
（不再用 `setenv` 传路径——那是进程级共享状态，多线程下会串线）。ArkTS 读完即清理 `run_<seq>/`。

**退出码**：

- `cmd()` 返回 `RunClientMode()` 的真实结果，不再硬编码 `return 0`。
- hdc 协议层没有 shell 退出码通道（上游 `ExecuteCommand` 只返回 `0/-1`），
  因此适配层额外把 hdc 自己的失败标记（**行首 `[Fail]`**）翻译成退出码 `1`
  → 例如 `tconn 192.0.2.1:8710` 现在报告 `exit: 1`，而不是永远 `0`。
- `-1` 表示原生异常/超时/取消（`timedOut` / `cancelled` 标志可进一步区分），`-2` 表示 native busy。
- 局限：Cancel 不会终止已经在 native 线程里跑的 hdc 会话（`-2` 是兜底，不是真正的中断）。

**target 门控与懒启动**：

- 入口可见性**沿用原有规则**（`HomePage.aboutToAppear`）：
  - `dev` 目标（`IS_AG_TARGET = false`）：默认可见；
  - `default` / `release`（AG 上架版，`IS_AG_TARGET = true`）：**默认隐藏**，需要底部 Tab 组合点击
    （`handleHiddenEntryCombo`，相邻点击间隔不超过 8 秒，依次「设置×3 → 工具箱×2 → 设置×3」）写入 `ENABLE_HDC_VISIBLE` 后才出现；
    解锁后可在设置页「开发者入口」分组用开关重新隐藏（可逆），再次完成组合也可切换显隐。
- `TargetConstants.HDC_DEBUG_ENABLED` 是**显式总闸**（三个 target 均为 `true`）；
  只有确实要在某个 target 上彻底移除该能力时才改成 `false`。
- `MainAbility.onCreate` **不再**启动内置 HDC server；服务在首次进入 HDC 页面
  （`HdcDebugPage.aboutToAppear` → `startServer()`）时才拉起。
  > 回环监听不等于电脑可直接访问该端口。

**类型声明必须放在约定位置（踩过的坑）**：

`import nativeHdc from 'libhdc_z.so'` 的声明文件**只能**放在：

```
main/src/main/cpp/types/libhdc_z/Index.d.ts
```

这是 hvigor 里 `BuildDirConst.CPP_TYPES` 对应的约定（`src/main/cpp/types/<库名>/Index.d.ts`），
也是 DevEco 新建 Native C++ 模块的模板布局。历史上声明被放在
`cpp/hdctools/libhdc_z/Index.d.ts` 与 `ets/types/libhdc_z.d.ts` 两处非约定位置，后果是：

- **命令行 `hvigorw` 能编译通过**（递归扫描到了那份声明）；
- **DevEco 编辑器一直报** `Cannot find module 'libhdc_z.so' or its corresponding type declarations. <ArkTSCheck>`
  ——即「构建绿、IDE 红」，很容易被误判成编译失败。

> 判断口诀：`<ArkTSCheck>` 标记 = IDE 检查器；hvigor 报错通常是 `ArkTS Compiler Error` + 错误码。
> 两者同时出现才需要 `-Clean` 清缓存；只有前者先检查声明文件位置。
> 新增 native 库时照约定放声明，不要再往 `ets/types/` 或 CMake 子目录里塞。

---

### 6.15 沉浸光感与底部悬浮 Tab 栏

#### 6.15.1 能力矩阵与兼容保护

见[原生背板与降级](immersive-material.md)。API 26 材质判断与 API 20 点光源、握姿订阅是三件事。高版本类不要在模块初始化时直接实例化。

#### 6.15.2 Tab 栏结构

- 固定尺寸：`TAB_BAR_WIDTH = 216vp`、`TAB_BAR_HEIGHT = 56vp`、`TAB_BAR_AREA_HEIGHT = 64vp`、左右最小 16vp、内容底部避让 96vp。
- 默认居中，智感握姿默认关闭。开启后按握持侧调整水平位置而不改变宽度。内容底部可滚过胶囊，触摸应由胶囊拦截而非下层入口。
- 三层结构：
  1. 内容 `Tabs`：`barHeight(0)`，只负责页面内容与左右滑动；
  2. 官方材质栏：一条独立的 216vp 宽 `Tabs`，标签为空，用 `barFloatingStyle` 渲染 `systemMaterial` 背板；
  3. overlay：两个透明入口 + 一整块滑动玻璃胶囊（`selectedGlassPill`）。
- 选中胶囊参数：
  - 官方栏：宽 92vp，槽位 96vp，左内缩 2vp；
  - 兜底栏：宽 100vp，槽位 104vp，左内缩 2vp；
  - `translate` 跟随 `currentIndex`，`animation({ duration: 300, curve: Curve.Friction })`；
  - 玻璃配方：`backdropBlur(8)` + 半透明蓝色底 + 左上高光渐变 + 1px 白 rim + 淡蓝光晕；0 档退化为扁平蓝色选中。
- 手势滑动时用内容 Tabs 的 `onAnimationStart` 提前同步 `currentIndex`，让页面滑动和胶囊滑动同时发生。
- API 26 以下或光感关闭时，`glassBar()` 用同一套滑动胶囊，仅背板换成手绘玻璃。

#### 6.15.3 光感档位的响应式广播

`LightSenseState` 用 `@ObservedV2` 和 `@Trace` 保存 `level`、`panelsEnabled`；档位和卡片开关分别读取。

- `LightSense.getLevel()` 读取 `lightSenseState.level`（首次从 Preferences 恢复）；
- `ImmersiveStyles.*` 在 build 期间调用 `getLevel()`，从而建立响应式依赖；
- 调档后检查已挂载卡片和重新进入的二级页面；不要假设所有 `@Param` 默认值都会持续订阅。
- **不要再在每次 build 里直接 `PreferencesUtil.getNumberSync()`**：那样不是响应式的，滑杆改了卡片不会刷新。

#### 6.15.4 已知坑

- 官方悬浮栏自带的 `BackgroundMask` / 矩形阴影会在圆角胶囊外露出直角白边：`barFloatingStyle` 设 `maskColor: Color.Transparent`、`maskHeight: 0`，`ImmersiveMaterial.applyShadow: false`，Tabs/TabContent 背景透明。
- 选中胶囊不要 100% 撑满标签槽，留 2%~4% 内缩，否则圆角会被槽位边界裁成直角；也不要在胶囊上叠会被父容器裁剪的 shadow。
- 底部白条不一定是系统导航条：先检查页面底部 padding 区域有没有底色（见 §5.7 坑 3）。
- `targetSdkVersion` 写 `26.0.0`，不能写 `26.0.0(26)`（hvigor `ApiVersion` 解析会报 `api version parameter is illegal`）。
- 在 TabBar 里再嵌一层 `systemMaterial` 做选中胶囊不可靠（第二个页签上可能不生效），统一用 overlay 的手绘滑动胶囊。

### 6.16 原生整屏游戏（模拟游戏入口，2026-11）

工具箱「模拟游戏」入口是一个**整屏原生渲染**的三消 demo，用来验证游戏场景下的广告变现
（开屏/激励/插屏/横幅）。设计细节与验证记录见
`docs/superpowers/specs/2026-11-21-native-gl-game-demo.md`。

**目标不是"能玩"，而是"像游戏"**：开启开发者选项的「显示布局边界」后，整屏应当只有一个
Surface，HUD、按钮、弹窗、调试面板都不能是 ArkUI 控件。

**结构**：

| 层 | 文件 | 职责 |
|---|---|---|
| 页面 | `pages/GameDemoPage.ets` | 只放一个全屏 XComponent；显示列表、命中测试、广告调度、帧循环 |
| 逻辑 | `game/BoardModel.ets` | 8×8/5 色、无初始三连、有效步检测、下落补齐、死局洗牌（纯函数） |
| 状态机 | `game/GameEngine.ets` | IDLE/SWAPPING/RESOLVING/PAUSED/WIN/LOSE、动画时间线、棋盘帧装配 |
| UI | `game/GameUi.ets` | UI 显示列表（归一化矩形 + 文本） |
| 广告 | `game/GameAdService.ets` | 激励/插屏（`showAd`）+ 开屏（只加载，渲染交页面 `AdComponent`）+ Mock 兜底 |
| 横幅 | `pages/GameBannerPage.ets` + `WindowStageHolder` | 横幅广告放独立子窗口，不进游戏布局树 |
| 原生 | `cpp/game/` | `libgame.so`：GL 画棋盘 + OH_Drawing 画 UI 纹理 + 原生触摸 |

**必须知道的 9 个坑**：

1. **`@Entry` 的 build 根必须是容器**，不能直接返回 XComponent；包一层 `Stack` 即可。
2. **SURFACE 类型的 XComponent 收不到 ArkTS `.onTouch`**，输入必须走原生
   `DispatchTouchEvent` + 每帧 `pollTouch()` 轮询；按钮命中测试在 ArkTS 做。
3. **UI 也走原生**：`OH_Drawing_Typography` 画中文，`DrawRoundRect` 画卡片/按钮；
   每帧先画所有矩形再画所有文本，所以**弹窗/面板打开时不要再画底层 HUD**，
   否则半透明遮罩盖不住底层文本。
4. **OH_Drawing 要链接 `libnative_drawing.so`**，否则大量 undefined symbol。
5. **UI 纹理懒创建的鸡生蛋**：先判断 texture 是否为空再 return 会导致永远不创建；
   必须先 `RenderUi` 再判断。
6. **`@Builder` 按值参数不刷新、`@Trace` 在嵌套 builder 里不建立依赖**（见 §6.13）。
   整屏原生 UI 不依赖 ArkUI 响应式，改为每帧比较 UI key、变化时重建显示列表。
7. **`window.Window` 没有 hide API**；子窗口"隐藏"用 `moveWindowTo` 移到屏幕外。
8. **尺寸用 `getSurfaceSize()`** 拿实际像素再换算 vp，不要依赖 ArkTS `onAreaChange`
   （本机 XComponent 上不触发）。
9. **开屏只能 `AdComponent`，不能 `showAd`**：`showAd` 只适用于激励/插屏。拿开屏去调
   `showAd` 会得到一个没有组件宿主的全屏窗口——白屏、不回调 `onAdClose`，而且窗口销毁失败
   （真机 `ShowAdWindowManager: Destroy showAd window error, code 1300002`），叠在页面之上
   把所有触摸吃掉，表现就是「开屏展示后整个应用点不动」。正确做法：`GameAdService` 只负责
   load，页面用 `AdComponent({ ads: [ad], interactionListener })` 叠层渲染，
   `onAdClose`/`onAdFail` 时把组件从布局树上摘掉（不是 visibility 隐藏）再 `engine.resume()`，
   另配 8s 兜底定时器防广告不回调。

**入口可见性**：所有 target 默认隐藏（dev 也不再默认展示），与 AdsKit/Router 一样
靠底部 Tab 组合点击解锁（相邻点击间隔不超过 8 秒，依次「设置×3 → 工具箱×2 → 设置×3」，写入 `SpKeys.ENABLE_GAME_DEMO_VISIBLE`）；
解锁后可在设置页「开发者入口」分组用开关重新隐藏，再次完成同一组合也会切换显隐。升级到显隐策略版本 3 时会一次性清掉历史解锁标记。

**状态栏与图标**：游戏页进入时用 `setWindowSystemBarProperties({ statusBarColor: '#07090F',
statusBarContentColor: '#FFFFFF' })` 把状态栏切成深色 + 白图标，退出时恢复；入口图标放在
`AppScope/resources/base/media/game_match3.svg`，与其它工具图标统一为 `#7B68EE` 描边 +
`#FF4500` 点缀的线性风格。

---

## 7. 构建系统

### 7.1 产品配置与签名

[公开构建骨架](../build-profile.json5) 定义三个产品和两个模块，`signingConfigs` 为空。签名配置须在受控环境单独提供；不要把本地路径、凭据或设备列表写回仓库。产品、构建顺序和验签标准见[构建与发布](build-and-release.md)。


### 7.2 源集覆盖

```
构建 dev 产品      → main/ets/... + src/dev/ets/TargetConstants.ets
构建 default 产品  → main/ets/... + src/product/ets/TargetConstants.ets
构建 release 产品  → main/ets/... + src/product/ets/TargetConstants.ets
```

源集只在 `TargetConstants.ets` 上有差异，通过该文件控制功能开关。
（`targets[].source.sourceRoots` 是**扩展**源集目录，`src/main` 始终参与构建，同名文件由目标源集覆盖。）

### 7.2.1 dev target 的应用名称与图标

正式版应用名 `app_name` 和桌面入口 `MainAbility_label` 统一由 AppScope 提供，base、zh 均为「超熵实验室」，en 为「Entroverse Lab」。不要在 main 中重复定义。AGC 简体中文上架名称须与包内默认名称一致。

dev target 与 AG 上架版本必须能一眼区分，相关配置分散在三处：

| 位置 | 配置 | 作用 |
|---|---|---|
| `build-profile.json5` → `products[dev].label` | `$string:app_name_dev` | 应用信息（设置→应用）中的名称 |
| `build-profile.json5` → `products[dev].icon` | `$media:layered_icon_dev` | 应用级图标 |
| `main/build-profile.json5` → `targets[dev].source.abilities` | `MainAbility` 的 `label` / `icon` | **桌面图标与应用列表中的名称/图标** |

> **关键点**：桌面（Launcher）上显示的是 **MainAbility 的 label/icon**，不是 `app.json5` 的。
> 只改 `products[dev].label` 不会改变桌面显示的名称，必须同时覆盖 ability 的 label/icon。
> `targets[].source.abilities` 只支持覆盖 `icon` / `label` / `launchType`，且是**合并语义**（不会裁剪其它 ability，
> 见 hvigor `mergeBuildProfileAbilities`）。

名称资源 `app_name_dev`（见 `AppScope/resources` 下的字符串资源），dev 图标资源在 `AppScope/resources/base/media/`：

| 资源 | 说明 |
|---|---|
| `foreground_dev.png` | 生产前景图 + 底部 `DEV` 小黄标，1024×1024 |
| `layered_icon_dev.json` | 分层图标描述文件，复用生产 `$media:background` |

> dev 图标**只多一个小黄标**：logo 图形与底版配色完全沿用生产图标，保证桌面上仍能认出是同一个 App。
> `layered_icon_dev.json` 的 background 直接指向 `$media:background`，不额外复制底版文件。

> 资源放在 `AppScope/` 而非 `main/src/dev/resources/` 的原因：**同名资源 AppScope 优先于模块资源**
> （`main` 模块内也有一套 `background.png`/`foreground.png`，但构建产物取的是 AppScope 的版本），
> 且 `app.json5` 的 icon 只能在 AppScope 资源中解析。

生产图标（`background.png` / `foreground.png`）与 dev 图标（`foreground_dev.png`）均为 1024×1024，
由 `tools/gen_icon_1024.py` 从 216×216 旧资源 + 1024×1024 的 `icon.png` 一次性重生成：

```bash
python tools/gen_icon_1024.py
```

> 分层图标规范：后景图须为 1024×1024、方角、不透明；前景图须为 1024×1024、透明底只含 logo。
> `gen_icon_1024.py` 会把圆角后景图的透明圆角用描边色填成方角不透明，并把 logo 从 `icon.png`
> 中抠到透明前景上，合成结果与原图标逐点一致。旧的 `tools/gen_dev_icon.py`（216 角标派生）已废弃。

### 7.3 自定义 Hvigor 插件

`main/hvigorfile.ts` 中的 `removePermissionPlugin()`：
- 对 **非 dev 目标**（即 `default` / `release` 上架版）构建后，自动从 `module.json` 中移除 `ohos.permission.SYSTEM_FLOAT_WINDOW` 权限。
- 原理：在 `GeneratePkgModuleJson` 任务后、`PackageHap` 前修改中间产物 `module.json`。
- 遍历 `main/build/<产品名>/intermediates/package/<target>/module.json`（**不硬编码产品名**），兼容任意产品名；`dev` 目标放行、保留悬浮窗权限。

### 7.4 常用构建命令

参见[构建与发布](build-and-release.md)。不要仅安装主 HAP，必须配套 HSP。

### 7.5 构建后自检脚本

```powershell
# 全部三条构建链 + 发布卫生检查
pwsh -File tools/verify_build.ps1

# 追加：从零构建（先清 build/.cxx）+ 上架 .app 打包
pwsh -File tools/verify_build.ps1 -Clean -IncludeApp

# 追加真机冒烟（安装 dev 包、冷启动、长时任务日志、Web 访问）
pwsh -File tools/verify_build.ps1 -Device "<target>"

# 只跑检查、不重新编译
pwsh -File tools/verify_build.ps1 -SkipBuild -Device "<target>"
```

覆盖的三条构建链（**必须全部覆盖**，只测 dev + release 会漏掉 DevEco 默认选中的产品）：

| 链 | 命令 | 产物 |
|---|---|---|
| dev | `module=main@dev product=dev buildMode=debug` | `main/build/dev/outputs/dev/main-dev-signed.hap` |
| ag-debug | `module=main@product product=default buildMode=debug` | `main/build/default/outputs/product/main-product-signed.hap` |
| ag-release | `module=main@product product=release buildMode=release` | `main/build/release/outputs/product/main-product-signed.hap` |
| 上架 .app | `--mode project product=release buildMode=release assembleApp` | `build/outputs/release/*.app` |

其余检查项（任一失败退出码非 0，可用作 CI 门禁）：

| 类别 | 检查 |
|---|---|
| 环境 | DevEco、hvigorw、依赖锁及私有签名隔离；旧脚本假设与当前公开骨架有差异时先核对 |
| 哈希 | release 原生构建**不含** `TEST_HASH`；`hdc_hash_gen.h` 已生成且为 32 位十六进制；dev 按预期含 `TEST_HASH` |
| 产物 | 三个 HAP 均存在、**不含** `libhdc_napi.so`（已删除的 Rust 实现）、含 `libhdc_z.so` |
| 真机 | 冷启动、通知与后台任务；Web 冒烟前先确认服务已按预期开启，不能预设首次启动可访问 |

> **锁屏设备无法用命令拉起应用**：`aa start` 会返回
> `10106102 The device screen is locked during the application launch`（开发者模式下不会自动解锁）。
> 此时脚本会打印 `[SKIP]` 并跳过运行时检查，而不是误报失败；解锁设备后重跑
> `pwsh -File tools/verify_build.ps1 -SkipBuild -Device <ip:port>` 即可补上这部分。

> 之所以不做「GitHub Actions 式 CI」：构建需要 DevEco SDK 与 hvigor，标准托管 runner 上没有；
> 这个脚本在装了 DevEco 的机器（含自建 runner）上可直接作为门禁使用。

#### 7.5.1 陈旧缓存导致的假故障（务必先看这条）

**症状**：某个产品编译失败，报 `Cannot find module 'libhdc_z.so' or its corresponding type declarations.`
（DevEco 里带 `<ArkTSCheck>` 标记），并伴随
`ENOENT: ... loader_out/<target>/ets/sourceMaps.map`，但同一份代码在别的产品下能编译通过。

**原因**：`main/.cxx/<product>/<target>/<buildMode>/` 与 `main/build/<product>/` 是**按产品分开**的缓存。
改了 CMake 配置（例如本轮把 `base.h` 的 `configure_file` 目标从源码树改到 build 目录、
调整 `include_directories` 顺序）后，旧产品目录里残留的原生构建中间态/原生库清单会让 ArkTS 侧的
`.so` 模块解析失败——即使 CMake 自己重跑过配置。

**处理**（实测有效，AG 调试包由此恢复）：

```powershell
Remove-Item -Recurse -Force main\build\default, main\.cxx\default
# 或直接全清（-Clean 等价于此）：
pwsh -File tools/verify_build.ps1 -Clean
```

**排查经验**：先用 `-Clean` 重跑一次再判断是不是代码问题；跨产品比较时不要只看 dev——
**dev 通过不代表 `product=default` 通过**，两者的原生构建目录与源集都不同。

---

## 8. 特性标志 (Feature Flags)

以 [main](../main/src/main/ets/TargetConstants.ets)、[dev](../main/src/dev/ets/TargetConstants.ets)、[product](../main/src/product/ets/TargetConstants.ets) 的实际定义为准。

| 源集 | HAS_FLOATING_PERM | IS_AG_TARGET | HDC_DEBUG_ENABLED |
|---|---|---|---|
| main / dev | true | false | true |
| product | false | true | true |

入口隐藏、功能开关和构建剔除是三回事。发布前检查最终包与合规要求，不要将 AG 默认隐藏解释成已移除调试代码。Web 启动不由这些常量决定。

**使用方式：**
```typescript
import { TargetConstants } from "main/ets/TargetConstants";

// 控制 UI 部分可见性
.visibility(TargetConstants.HAS_FLOATING_PERM ? Visibility.Visible : Visibility.None)

// 传入组件控制
SettingGroup({ vis: TargetConstants.HAS_FLOATING_PERM }) { ... }
SettingSwitchItem({ ..., vis: TargetConstants.HAS_FLOATING_PERM, ... })

// 控制逻辑分支
if (TargetConstants.IS_AG_TARGET) { /* AG 版本逻辑 */ }
```

> 导入路径使用**不带源集前缀**的 `"main/ets/TargetConstants"`，构建系统根据当前目标自动解析到正确的源集文件。

---

## 9. 权限模型

`main/src/main/module.json5` 声明的权限：

| 权限 | 用途 |
|---|---|
| `ohos.permission.INTERNET` | Web 服务器、网络通信 |
| `ohos.permission.GET_WIFI_INFO` | 获取 WiFi 信息 (用于 Web 服务器 IP 展示) |
| `ohos.permission.MICROPHONE` | 屏幕录制时录制麦克风 (运行时请求) |
| `ohos.permission.KEEP_BACKGROUND_RUNNING` | 后台长时任务 (录制/Web服务保活) |
| `ohos.permission.SYSTEM_FLOAT_WINDOW` | 悬浮窗，核对产品构建后清单 |
| `ohos.permission.APP_TRACKING_CONSENT` | 广告相关；声明不等于授权 |
| `ohos.permission.GET_NETWORK_INFO` | 网络状态 |
| `ohos.permission.CAMERA` | 相机与扫码场景 |
| `ohos.permission.DETECT_GESTURE` | 握姿感知 |

**后台模式:**
- `dataTransfer` — Web 服务数据传输
- `audioRecording` — 录屏音频

---

## 10. 扩展指南

### 10.1 新增一个工具页

1. **新建页面**：参考 [ColorPickerPage](../main/src/main/ets/pages/ColorPickerPage.ets) 的 HMRouter 注册、壁纸和通用卡片。不要用不透明的整页背景覆盖壁纸。

2. **注册路由常量**: 在 `constant/PageNames.ets` 中添加
   ```typescript
   public static readonly NEW_TOOL_PAGE = 'newToolPage';
   ```

3. **在 HomePage 工具列表中添加入口**: 编辑 `pages/HomePage.ets` 中的 `listData` 数组
   ```typescript
   {
     name: '新工具',
     desc: '工具描述',
     icon: $r('app.media.new_icon'),
     onClick: (event: ClickEvent) => { HMRouterMgr.push({ pageUrl: PageNames.NEW_TOOL_PAGE }) }
   },
   ```

> 纯 HMRouter 路由不用重复注册。若支持独立任务、桌面直达或受限入口，同步[启动策略](tool-launch.md)与[桌面映射](desktop-widgets.md)，检查显隐、工具排序及旧配置兼容。

### 10.2 新增一个 Capability 模块

1. 在 `capabilities/` 下创建目录，例 `capabilities/myfeature/`
2. 创建 Manager（Singleton / 静态方法模式管理窗口/资源）
3. 创建 Page（`@Entry @Component`）
4. 在 `main_pages.json` 中注册页面路径
5. 在 `HomePage.settingPage()` 中添加开关，使用 `TargetConstants.HAS_FLOATING_PERM` 控制可见性

### 10.3 新增一个 Worker 线程

1. 创建 Worker 脚本: `main/src/main/ets/workers/MyWorker.ets`
   ```typescript
   import worker from '@ohos.worker';
   const workerPort = worker.workerPort;
   workerPort.onmessage = (e) => { /* ... */ };
   ```
2. 在 `main/build-profile.json5` 的 `workers` 数组中注册路径
3. 使用: `new worker.ThreadWorker('main/ets/workers/MyWorker')`

### 10.4 新增持久化数据

1. 创建 `@ObservedV2` 类，添加 `@Trace` 属性，使用 `@Type` 标注复杂类型
2. 调用 `PersistenceV2.connect(MyClass, 'storage_key', () => new MyClass())`
3. 需要手动同步时调用 `PersistenceV2.save(MyClass)`

### 10.5 引用应用/系统资源

```typescript
// 系统资源
$r('sys.color.background_primary')
$r('sys.color.background_secondary')
$r('sys.color.font_primary')
$r('sys.color.font_secondary')
$r('sys.color.font_emphasize')
$r('sys.color.icon_emphasize')
$r('sys.color.icon')
$r('sys.color.comp_background_gray')
$r('sys.color.comp_background_emphasize')
$r('sys.color.ohos_fa_list_card_bg_blur')
$r('sys.float.corner_radius_level4')
$r('sys.float.Body_L')
$r('sys.float.Body_M')
$r('sys.float.padding_level2')

// 应用资源
$r('app.media.bench')
$r('app.media.recorder')
$r('app.media.redstone_repeater')
$r('app.media.code')
$r('app.media.deviceinfo')
$r('app.media.settings')
$r('app.media.globalSetting')
$r('app.media.playIcon')
$r('app.media.pauseIcon')
$r('app.media.delete')
$r('app.media.export')
$r('app.media.image')
$r('app.media.layered_icon')
$r('app.media.chaoji_bust_style')
$r('app.string.app_name')
$r('app.string.tools_tab')
$r('app.string.setting_tab')
```

---

## 11. 组件/模型细节对照表

### 11.1 Model 清单

| 文件 | 内容 | 说明 |
|---|---|---|
| `HomePageModel.ets` | `ToolCardItem`, `DragCardModel`, `ToolCardModel`, `ToolClickAction` | `ToolCardModel` 为空定义; `ToolCardItem` 含 `@Trace name/desc/icon` |
| `RecordModel.ets` | `RecordModel` | 含 `@Trace filePath` + `@Trace fineName` (注意: 拼写为 `fineName` 非 `fileName`) |
| `CalcMsgData.ets` | `CalcMsgData` | Worker 消息格式 `{ type, message }` |
| `ScreenRecordModel.ets` | (空文件) | 占位桩 |
| `ChatModel.ets` | (空文件) | 占位桩 |

### 11.2 Component 清单

| 文件 | 组件 | 模式 | 说明 |
|---|---|---|---|
| `GlassCard.ets` | `GlassCard` | V2 | 通用卡片：原生背板优先，内容内边距由调用方提供 |
| `PanelTabs.ets` | `PanelTabs` | V2 | 仅作背景的横向底部 TabBar，忽略触摸及无障碍焦点 |
| `SettingsLink.ets` | `SettingsLink` / `SettingsPage` | 设置组件 | 二级入口和页面骨架 |
| `GlassButton.ets` | `GlassButton` | V2 | **通用玻璃按钮**：内层高斯模糊背景透上来；可配底色/文字色/描边宽/描边色/模糊半径/高度/字号/圆角/是否可点 |
| `PageHeader.ets` | `PageHeader` | V2 | **通用页面标题栏**（玻璃圆底返回键 + 标题 + 副标题；默认 `HMRouterMgr.pop()`，可传 `onBack`） |
| `ImmersiveGlassCard.ets` | `ImmersiveGlassCard` | v1 | 旧的自绘玻璃卡片（仅 `FloatBallPage` 在用，新代码用 `GlassCard`） |
| `SettingGroup.ets` | `SettingGroup` | V2 | 设置项分组容器 (自动分割线, `@BuilderParam` 插槽) |
| `SettingSwitchItem.ets` | `SettingSwitchItem` | V2 | 开关设置行 (title + Toggle + onChange 事件) |
| `StressCapsule.ets` | `StressCapsule` | V2 | 悬浮压测面板 (拖拽 + 圆环 + 启停 + PanGesture 强度调节) |
| `StressRing.ets` | `StressRing` | V2 | CPU/MEM 圆环指示器 (value/displayValue/label/isActive) |

> 沉浸光感参数统一走 `utils/LightSense.ets`（档位 / 版本能力探测）与
> `utils/ImmersiveStyles.ets`（颜色 / 模糊 / rim / 阴影）；不要在各页面写死 rgba 玻璃参数。
> 档位通过 `LightSenseState`（`@ObservedV2` + `@Trace`）广播，详见 §6.15。

### 11.3 Widget 清单

| 文件 | 组件 | 说明 |
|---|---|---|
| `ListSetting.ets` | `ListSetting` + `SettingItemModel` | 设置列表 (基于 `ForEach` + `@Monitor` 可见性) |
| `RecordCard.ets` | `RecordCard` | 录像卡片 (播放/暂停 Video, 删除, 保存到图库) |
| `SettingSwitchItemCard.ets` | `SettingSwitchItemCard` | 简洁开关卡片 (title + Toggle, 无分割线) |
| `StatusIndicator.ets` | `StatusIndicator` | 圆环进度指示器 (value/label/color, `@Monitor` 监听) |

---

## 12. 安全与检查清单

- **Linter**: 对 `*.ets` 文件运行 `@performance/recommended` + `@typescript-eslint/recommended` + 安全规则
- **安全规则**: `no-unsafe-aes`, `no-unsafe-hash`, `no-unsafe-dh`, `no-unsafe-dsa`, `no-unsafe-ecdsa`, `no-unsafe-rsa-*`, `no-unsafe-3des`
- **忽略路径**: `ohosTest`, `test`, `mock`, `node_modules`, `oh_modules`, `build`, `.preview`
- **构建严格模式**: `caseSensitiveCheck: true`, `useNormalizedOHMUrl: true`
- **测试**：录屏/GIF 主机测试见 §17；构建和真机检查分开记录。
- **可执行的自检**: `tools/verify_build.ps1`（§7.5）把构建与安全约定固化为断言，任一失败即非 0 退出

**本地 Web 服务（对外暴露面，改动前请对照 §6.9 / §15.5）**：

| 关注点 | 约定 |
|---|---|
| 访问控制 | **不做鉴权**（本机调试工具有意为之）；**不要**恢复 `Access-Control-Allow-Origin: *` |
| 路径 | 一律经 `resolveSafePath()`；先解码后校验必错 |
| 输出 | 目录列表/文件名必须转义 |
| 上限 | header 16KB、单请求/单文件上限可配置（默认 200MB）；新增读文件路径必须复用同一上限 |
| 内存 | 上传直接落盘、下载分片发送；**不要**再引入「整包读入内存」的写法 |

**内置 HDC（发布前单独审核）**：

| 关注点 | 约定 |
|---|---|
| target 门控 | `HDC_DEBUG_ENABLED` 在 product 也为 `true`；发版须单独核查 |
| 启动时机 | 懒启动（进入 HDC 页面），不在 `onCreate` 里拉起 |
| 并发 | 只能经 `HdcService.getInstance()` 的队列发命令；native 侧另有 `timed_mutex` 兜底 |
| release 哈希 | 不得出现 `TEST_HASH`；由 CMake 按 `CMAKE_BUILD_TYPE` 分流（§15.8） |
| 产物 | 不得再打包已删除的 `libhdc_napi.so`（Rust 旧实现） |

**沉浸光感（强制，详见 §5.8.0）**：

| 关注点 | 约定 |
|---|---|
| 官方材质 | 只在 Navigation/NavDestination 标题栏、底部 TabBar、Dialog/Toast 等生效区域使用 `systemMaterial` / `uiMaterial.ImmersiveMaterial` |
| 内容区 | 通用卡片优先 `PanelTabs`，降级效果不是系统材质；检查长列表负载与交互 |
| 应用级开关 | entry `module.json5` 必须显式配置 `ohos.arkui.UIMaterial.state = enable` |
| 关闭材质 | 用 `uiMaterial.Material.empty`，不要用 `undefined` |

---

## 13. 状态持久化分析 (2026-06-28)

### 13.1 持久化现状

**持久化示例：**

| 状态 | 所在位置 | 持久化方式 | 键名 |
|---|---|---|---|
| H265/H264 编码预设 | `RecordViewModel.recordingCache.preset` | `PersistenceV2` | `recording_cache` |
| 录制麦克风开关 | `RecordViewModel.recordingCache.recordMic` | `PersistenceV2` | `recording_cache` |
| 录屏记录列表 | `RecordViewModel.recordingCache.recordings` | `PersistenceV2` | `recording_cache` |
| 隐私协议同意 | `PrivacyPage.ets` → `PreferencesUtil` | `Preferences` | `privacy_agree` |
| 扫描解析开关 | `HomePage.ets` → `PreferencesUtil` | `Preferences` | `enable_scan_parse` |

**已实现持久化 (2.1.2 新增):**

| 状态 | 写入位置 | 读取/恢复位置 | 键名 | 默认值 |
|---|---|---|---|---|
| `floatingClockOn` | `HomePage.ets` | `MainAbility.ets` | `float_clock_on` | `false` |
| `cpuStressOn` | `HomePage.ets` | `MainAbility.ets` | `cpu_stress_on` | `false` |
| `isServerRunning` | `LocalWebPage.ets` → `toggleServer()` | `MainAbility.ets` → `restoreSavedState()` | `web_server_on` | `false` |

### 13.2 服务恢复与持久化

[MainAbility.restoreSavedState](../main/src/main/ets/mainability/MainAbility.ets#L71-L137) 在隐私未同意或 `AUTO_START_ENABLED` 为 false 时直接返回。总开关默认 true，各服务保存值默认 false；浮窗还要求 `HAS_FLOATING_PERM`。关闭总开关停止当前服务，不等于清除保存值。首次同意隐私协议不会自动启动 Web。详见[服务专题](web-service.md)。

### 13.3 卡片及工具偏好

卡片背板沿用 `devPanelTabs13`，由 `LightSense` 统一管理；不要换键覆盖已有选择。智感握姿键为 `SpKeys.TAB_GRIP_ENABLED`，默认关闭。桌面卡片是按实例保存的另一套数据，见[桌面卡片](desktop-widgets.md)。

### 13.4 SpKeys 枚举

```typescript
export class SpKeys {
  public static readonly PRIVACY_AGREE: string = 'privacy_agree';
  public static readonly ENABLE_SCAN_PARSE: string = 'enable_scan_parse';
  public static readonly FLOAT_CLOCK_ON: string = 'float_clock_on';
  public static readonly CPU_STRESS_ON: string = 'cpu_stress_on';
  public static readonly WEB_SERVER_ON: string = 'web_server_on';
  public static readonly AUTO_START_ENABLED: string = 'auto_start_enabled';
  // …其余见 constant/SpKeys.ets（壁纸/光感/工具顺序/各类历史均在此声明）
}
```

> 新增持久化键一律加在 `constant/SpKeys.ets`，不要在页面里写字符串字面量。
> 现有键：隐私同意、扫码入口、HDC 入口、悬浮时钟/压测、Web 服务与其传输上限、自启动总开关、
> 工具卡顺序、HDC 抓取日志开关、**HDC 终端字号 `hdc_term_font_size`**、壁纸路径与模糊度、
> 光感档位、二维码/H5/App Linking 历史、App Linking 拉起方式、开发者入口显隐
> （AdsKit/Router/游戏 + 策略版本 `dev_entry_visibility_version`）。

## 14. 自动化测试

### 14.1 工具链

| 工具 | 用途 | 命令示例 |
|---|---|---|
| `uitest dumpLayout` | 导出当前 UI 层级 JSON，含每个元素的 bounds/text/type | `uitest dumpLayout -p /data/local/tmp/layout.xml -b <bundleName>` |
| `uitest uiInput click <x> <y>` | 在指定坐标点击 | `uitest uiInput click 889 1742` |
| `uitest uiInput swipe <x1> <y1> <x2> <y2>` | 滑动操作 | `uitest uiInput swipe 540 1500 540 500 1000` |
| `aa start/force-stop` | 启动/停止应用 | `aa start -a MainAbility -b <bundleName>` |
| `snapshot_display` | 设备截图 | `snapshot_display` |
| `netstat -tlnp` | 端口监听检查 | `netstat -tlnp` |
| `hidumper -s WindowManagerService` | 窗口状态查询 | `hidumper -s WindowManagerService -a '-a'` |
| `hilog -x -e <regex>` | 应用日志过滤 | `hilog -x -e StateRestore` |
| `bm dump -n <bundleName>` | 应用信息查询 | `bm dump -n com.xuchaoji.hmos.supertools.dev` |
| `cat <prefsPath>` | 读取 Preferences 文件 | `cat /data/app/el2/.../preferences/SP_HARMONY_UTILS_PREFERENCES` |

### 14.2 UI 自动化工作流

```
0. 确认前台是 dev 包：hdc -t "<target>" shell "aa dump -l" | grep supertools
   或 hdc -t "<target>" shell "ps -ef | grep supertools"
   dev/release 可能同时安装；aa start .dev 后截图仍是旧 UI 时，
   先 force-stop 两个包，再启动 dev，避免把 release 包当成 dev 验证
1. hdc -t "<target>" shell "uitest dumpLayout -p /data/local/tmp/layout.xml -b <bundle>"
2. hdc -t "<target>" file recv /data/local/tmp/layout.xml .tmp/local_layout.xml
3. 解析 JSON，找到目标元素的 bounds
4. 计算中心坐标: x = (left+right)/2, y = (top+bottom)/2
5. hdc -t "<target>" shell "uitest uiInput click <x> <y>"
6. 验证: Preferences / netstat / hidumper / hilog
```

### 14.3 Preferences 文件路径

```
/data/app/el2/100/base/<bundleName>/haps/main/preferences/SP_HARMONY_UTILS_PREFERENCES
```

格式: XML，根元素 `<preferences>`, 子元素 `<bool key="..." value="true/false"/>`。

## 15. 已知陷阱与注意事项

### 15.1 已弃用 API
- `gridSpan` → 改用 `constraintSize`
- `Row.minHeight` → 改用 `.constraintSize({ minHeight: '100vp' })`
- `backgroundBlurStyle` 拼写注意，已统一使用正确拼写

### 15.2 ArkUI V2 响应式陷阱
- **嵌套 `@Builder` 传参不建立响应式链**：动态数据直接写在 `build()` 层的组件中
- **`@Local` 对数组仅检测引用变更**：数组元素属性变更需 `@ObservedV2` + `@Trace`
- **`@Component` (v1) vs `@ComponentV2` (V2) 不可混用**：v1 用 `@State`/`@Prop`/`@StorageProp`，V2 用 `@Local`/`@Param`/`@Trace`
- **`@Monitor` 只能监听当前组件的 `@Param` / `@Local` 等属性**

### 15.3 单位转换陷阱
- `batteryInfo.voltage` 单位是 **µV** → 需 `/1000000` 转 V
- `hidebug.getSystemMemInfo()` 返回值单位是 **KB** → 需 `/1024` 转 MB / `/1024/1024` 转 GB
- `display.densityPixels` → vp 转 px 需乘法

### 15.4 已知 Bug
- `pages/FloatBallPage.ets` 第 81 行: `let targetY = this.startWinY + deltaY_px;` 应为 `deltaY_px`（变量名错误，导致 Y 轴拖拽偏移异常）
- `model/RecordModel.ets`: 属性名 `fineName` 应统一为 `fileName`（多处引用中使用 `.fineName` 而非 `.fileName`）

### 15.5 Web 服务与路径安全
- 路径校验统一走 `WebServerUtil.resolveSafePath()`：**逐段解码后再校验**，
  拒绝 `..`、段内 `/` `\` `:` `NUL`，返回 `null` 时响应 403。
  必须先解码再查（旧实现先查 `..` 再解码，`%2e%2e%2f` 可直接绕过）；
  也不能整串解码后再查（`%2F` 会变成真实分隔符），逐段解码是唯一同时封堵两条路径的形式。
- 所有入口（GET / 通用 POST / `/api/upload` 的 `X-File-Path`）都必须经过它；历史上通用 POST 漏检 = 任意文件读。
- 目录列表输出必须 `escapeHtml()`，否则恶意文件名（HarmonyOS 允许 `<`）构成存储型 XSS。
- 局域网访问**不需要令牌**（本机调试工具，有意不做鉴权）。
- 单次上传/下载上限默认 200MB（`setMaxTransferMb`），超限 413；header 上限 16KB（431）。
- 所有文件路径操作需处理 `file://` 前缀的添加/剥离。

### 15.6 循环依赖
- `MyAVScreenCapture` 通过**方法内动态获取** `RecordViewModel.getInstance()` 避免循环导入
- `BackgroundServiceManager` 须在 `MainAbility.onCreate` 中 `init(context)`，确保在使用前初始化

### 15.7 FloatBallPage 拖拽坐标问题
- 第 81 行 `let targetY = this.startWinY + deltaY_px;` 存在明显错误：第四个参数应该是 `deltaY_px` 而非 `deltaY_px`。实际上当前写法导致 Y 轴偏移使用了 X 轴的位移增量，而非 Y 轴的位移增量。

### 15.8 HDC 原生构建与握手哈希
- `hdctools/CMakeLists.txt` 按 `CMAKE_BUILD_TYPE` 分流：`Debug` 用固定测试常量（`-DTEST_HASH -DHDC_MSG_HASH="TEST"`），
  **其他构建必须用源码派生的哈希**——由 CMake 对 `hdctools_src` 与本地适配层源码算 SHA256，
  生成 `hdc_hash_gen.h` 到 build 目录（源码里 `#include "hdc_hash_gen.h"` 位于 `#ifndef TEST_HASH` 之内，两者互斥）。
- 因此**不能简单删掉 `-DTEST_HASH`**：该头不存在时 `client.cpp` / `session.cpp` / `server_for_client.cpp` 会直接编译失败。
- 判据必须用 `CMAKE_BUILD_TYPE`，**不能用 `NDEBUG`**——hvigor 把 `CMAKE_CXX_FLAGS_RELEASE` 置空了。
- `hdctools/CMakeLists.txt` 用 `configure_file` 把本地 `base.h` 输出到 **build 目录**（以 BEFORE 加入 include 路径），
  不再写回被跟踪的 `hdctools_src/source/src/common/base.h`，避免每次构建弄脏源码树。
- 命令输出使用专属流，不要恢复进程级重定向或无界共享输出文件，见[HDC 调试](hdc-debug.md)。

### 15.9 后台连续任务（长时任务）陷阱
- **不要在任何生命周期回调里无条件 `stopBackgroundRunning`**：`MainAbility.onForeground` 曾经这么做，
  结果是「Web/录屏仍在跑，但保活被撤销」，且冷启动必报
  `Continuous Task verification failed / application has not applied for a continuous task (9800005)`。
- 停止前必须先确认系统里**确实有**活动任务（`BackgroundServiceManager.taskActive`）；
  没有活动任务就只撤通知。
- Web 和录屏统一经 `BackgroundServiceManager`；恢复 Web 成功后同样需要通知该类。

### 15.10 release 构建卫生现状
- `main/build-profile.json5` 的 release `buildOptionSet` 中 `obfuscation.enable = false`：
  **release 目前不混淆**。若要打开，需先确认 HMRouter 等基于字符串/反射的机制不受影响，
  并同步维护 `obfuscation-rules.txt`，属于独立改动。
- `build-profile-pad-release.json5` 等按设备形态区分的 profile 是本机文件（被忽略）；
  其中模块 target 名必须是 `main/build-profile.json5` 里声明过的 `product` / `dev`。
- 构建后自检请跑 `tools/verify_build.ps1`（见 §7.5），它把上述约定固化成了断言。

### 15.11 沉浸光感 / 底部 Tab 栏 / targetSdk（2026-11）
- 旧设备 crash 的两个源头：字段初始化里的 `new HdsTabsController()` 和
  `new hdsEffect.HdsEffectBuilder()`。高版本 API 必须懒执行并做版本/syscap 保护；
  空 `visualEffect` 用 API 12 就有的 `uiEffect.createEffect()`。
- 普通内容区直接设材质与 `PanelTabs` 内底部 TabBar 的材质不同。排查顺序见[材质专题](immersive-material.md)。
- 底部悬浮栏的直角白边来自官方 `barFloatingStyle` 的 `BackgroundMask` / 矩形阴影：
  设 `maskColor: Color.Transparent`、`maskHeight: 0`、`applyShadow: false`，
  Tabs/TabContent 背景透明。
- 底部“没有沉浸”的白条优先检查 `mainTabs` Stack 的底部 padding 区域有没有底色，
  不要只改系统导航条。
- 选中胶囊要滑动 + 圆角完整：用 overlay 单胶囊 `translate`，槽位宽度留 2%~4% 内缩；
  不要在 TabBar 标签里嵌第二层 `systemMaterial`（第二个页签上可能不生效）。
- `targetSdkVersion` 写 `"26.0.0"`，不是 `"26.0.0(26)"`，否则 hvigor 报
  `api version parameter is illegal`。
- 验证 UI 前先确认前台是 `.dev` 包（`aa dump -l` / `ps -ef`）；
  dev/release 同时安装时，截图可能落在 release 包上。


---

## 16. Markdown 笔记 HSP（3.0.5）

> [初版设计](superpowers/specs/2026-11-22-markdown-notes-hsp.md) · [M1–M3 计划](superpowers/specs/2026-12-13-markdown-notes-roadmap.md) · [开发版验证记录](superpowers/specs/2026-12-13-markdown-notes-verification.md)

### 16.1 模块与边界

- `notes_hsp` 是 `type: "shared"` 的 HSP，导出 `NotesFeature`（完整功能组件）与 `NotesSdk`（门面）。
- 宿主 `pages/MarkdownNotesPage.ets` 负责 HMRouter 路由、壁纸、安全区、光感和 `ScrollHeader`；向编辑器转发 `onBackPressed`、`onHidden`，销毁时移除观察者。系统返回应先交给编辑器处理，避免直接弹出整个笔记页。
- 没有做“HSP 页面跳转”：HMRouter 跨 HSP 路由有版本/路由表风险；组件导出方案更稳，功能 UI 仍全在 HSP。
- HAP 首页入口：`HomePage` 的「Markdown」工具卡；`PageNames.MARKDOWN_NOTES_PAGE = 'markdownNotesPage'`。

### 16.2 存储

```
<filesDir>/markdown_notes/
  index.json         // 活动笔记的列表索引
  <id>.md            // 原始 Markdown
  <id>.meta.json     // 标题模式、标签、置顶等元数据副本
  <id>.trash         // 回收站正文
  <id>.trash.json    // 回收站元数据，含 deletedAt
  .seeded            // 首次示例已写标记，避免删空后反复 seed
```

- `data/NotesRepository.ets` 初始化时先调用 `NotesTransaction.recover()`，再扫描 `.md` 和 `.trash`。活动索引缺项时优先读取同 ID 的元数据副本，缺失时从正文和文件时间重建。仅复制 `.md` 会丢失标签等信息。
- 保存、移入回收站、还原和批量导入走 `data/NotesTransaction.ets`。临时文件写入时检查 UTF-8 字节数并执行 `fsyncSync`；不要绕过事务单独修改索引。
- 自动保存：编辑停止 1.2s；保存按钮/返回列表/组件销毁时也会 flush。
- 首次启动 seed 一篇欢迎笔记，覆盖标题/列表/任务/引用/代码块/表格/LaTeX，作为渲染自检。

### 16.3 Markdown SDK

- 依赖：`@luvi/lv-markdown-in@3.4.6`（MIT），只声明在 `notes_hsp/oh-package.json5`，HAP 不直接依赖。
- 预览：`Markdown({ text, controller })`，text 模式；**不**用 rawfile/sandbox 模式。
- `setThreadRenderEnable(false)`：避免 HSP 内 Worker 路径依赖；笔记场景够用。
- `setMermaidEnable(false)`：运行时不启用；资源仍会打包。
- 代码复制：SDK 从 3.1.0 起不再直接写剪贴板，注册 `setCodeCopyListener` + `pasteboard`。
- `Markdown` 是 V1 组件，`NotesFeature` 是 V2；只在预览分支创建，且切页销毁重建，避免依赖 V1/V2 跨版本实时状态同步。
- 体积：HSP 约 33.5MB（signed）/30MB（unsigned），主要来自 Mermaid 3.2MB + LaTeX/Prism 仓颉原生库（arm64+x86_64）。release `.app` 压缩后约 15.8MB。

### 16.4 构建与安装（容易踩）

- `notes_hsp` 是 HSP，**HAP 和 HSP 必须一起安装**；只 `hdc -t "<target>" install` HAP 会缺模块。
- `build-dev.bat` / `build-ag-debug.bat` 已改成：先 `assembleHsp`，再 `assembleHap`，然后 `hdc -t "<target>" file send` 两个包 + `bm install -r -p <hap> <hsp>`。
- 两个脚本现在要求显式 target：`build-dev.bat "<target>"`（符合仓库 hdc `-t` 约定）。
- `build-ag-release.bat` 用 `assembleApp`，HSP 自动进 `.app`。
- `tools/verify_build.ps1` 也已补 HSP 构建与联合安装；真机冒烟前会断言 `notes_hsp/build/dev/.../notes_hsp-default-signed.hsp` 存在。
- 构建 HAP 本身不会自动产出 HSP；单独构建某个 product 时，记得先跑 `notes_hsp` 的 `assembleHsp`，否则安装会缺包。

### 16.5 编辑、检索与文件交换

- **编辑**：`ui/MarkdownEditor.ets` 同步输入法正文和选区，`model/MarkdownEditing.ets` 处理快捷格式命令。输入法组词、预览或恢复选区期间忽略选区回调，防止连续插入时使用旧光标。回归时覆盖连续插入、撤销重做、文内查找和标题大纲。
- **预览**：超过 16000 个 UTF-16 码元时由 `model/PreviewPages.ets` 按块分页，超大单块显示原文。预览滚动通过 `onPreviewScroll` 回传位移、状态和当前位置；翻页回顶并复位标题栏。分页不改变导出正文。
- **列表**：支持按修改时间、创建时间或标题排序。`data/SearchService.ets` 检索元数据和正文（含代码），可叠加标签和置顶筛选。移入回收站后 5 秒内可撤销，超时仍可还原；彻底删除另需确认。

文件入口见 `api/NoteTransferService.ets`，校验逻辑见 `model/TransferCore.ets`：

| 操作 | 格式与约束 |
|---|---|
| 单篇导出 | 编辑器菜单导出 Markdown 原文，不包含管理元数据 |
| 批量导入 | UTF-8 `.md` / `.txt`；最多 100 个文件，单个 ≤4 MiB、整批 ≤32 MiB；任一文件不合格即停止整批 |
| 整库备份 | **明文 JSON**，包含回收站、标题模式、标签、置顶和时间；最多 10000 篇、32 MiB。SHA-256 只检查损坏，不加密也不认证来源 |
| 恢复 | 校验后预览冲突，确认后以新 ID 合并，不覆盖已有笔记 |

Node 24 回归：`node --test notes_hsp/tests/*.test.mjs`。千篇检索基准在主机运行；真机千篇列表、100 KB 长文首屏、跨设备整库恢复及大批量同步事务耗时仍待验证。

### 16.6 沉浸光感与深色模式（2026-11-22 修复）

> 本节是 §5.8.0「不得伪造系统材质」的应用实例；后续页面不得再复制这套自绘配方。

- **深色判断必须用 `(dark-mode: true)`**，不是 `(display-mode: dark)`；后者是 PWA 显示模式，会导致系统深色下 `isDark` 仍为 false，出现“黑底黑字/白底白字（关闭光感时最明显）”。2026-11-22 已把主应用 16 处与 `notes_hsp` 全部统一为 `(dark-mode: true)` + `on('change')`。
- HAP 通过 `MarkdownNotesPage` 的 `lightSense: LightSense.getLevel()` 把全局光感档位传给 `NotesFeature`；HSP 不读 HAP 的 `LightSense` 单例（HAR/HSP 拷贝不共享）。
- 应用级开关：entry `module.json5` 配 `metadata: { name: "ohos.arkui.UIMaterial.state", value: "enable" }`，Dialog/Toast 等官方支持组件自动使用系统材质。
- 官方 `systemMaterial` 只在 Navigation/NavDestination 标题栏、底部 TabBar、Dialog/Toast 等容器生效；普通页面内容区不生效。笔记的删除确认已改为官方 `AlertDialog + uiMaterial.ImmersiveMaterial`。
- 内容区卡片/输入框/预览按官方 FAQ 兜底：半透明 `backgroundColor` + `backgroundBlurStyle`/`backdropBlur` + 普通 border/shadow；**不再**自绘光感渐变、rim 亮边、`hdsEffect` 点光源。
- `NotesTheme` 只剩兜底浓度/模糊档位/圆角/文字色；全局光感档位仍由 HAP 的 `LightSense.getLevel()` 传给 `NotesFeature`。
- Markdown 深色适配要同时改：代码块主题、LaTeX 颜色、引用文字/边框、表格背景/表头/隔行/边框、行内代码背景；只改 `setTextColor` 不够。
- V2 嵌套 `@Builder` 不建立 `@Local` 响应式依赖：`编辑/预览` 分段控件已拆成独立 `EditorToolbar` 组件，避免“内容切到预览、高亮还在编辑”。

---

## 17. 录屏剪辑与导出（3.0.3 起）

- 进入录屏页不申请麦克风。开始前有 3 秒可取消倒计时，结束后才启动录制资源；核验取消、系统拒绝和胶囊停止后可再次启动，并确认麦克风关闭时不请求录音权限。
- `pages/ScreenRecordPage.ets` 从录屏列表打开 `widgets/RecordClipEditor.ets`。起止时间单位为毫秒，默认选前 3 秒（短片取实际时长），选段上限由 `utils/RecordGifPlan.ets` 的 `MAX_CLIP_MS` 控制，当前为 9000 ms。
- **GIF**：`gifExportArgs` 生成编码参数，支持长边 540/720/1080/1440 px 或原尺寸、10/15/20/25/30 FPS、64/128/256 色。默认长边上限 1080 px、20 FPS、256 色。
- **实况图**：`utils/RecordExport.ets` 先截取并转码视频，再从成片提取首帧 JPEG。保存时在同一个 `MOVING_PHOTO` 请求中添加图片和视频资源。
- **生成与保存分开**：`render()` 在缓存目录生成预览文件；用户点击剪辑面板的「保存至图库」后，`save()` 等待 `applyChanges()` 完成。`dispose()` 清理临时图片和视频。预览成功不代表已写入图库。

主机回归：将 `FFMPEG` 指向 ffmpeg 可执行文件，用 Node 24 执行 `node --test tools/record-gif.test.mjs`。设备端按[录屏导出真机验收](record-export-device-tests.md)复核非零起点、默认参数和实况图保存；图库内长按回放需单独验证。
