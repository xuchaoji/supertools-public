# 聚合广告（petal-ads-sdk）接入设计

- 日期：2026-11-29
- 目标：把 `@hw-ads/petal-ads-sdk` 聚合 SDK 接进主工程，**当前只注册华为平台**（`HwAdAdapter` 由 SDK 内部注册），
  并提供一个**默认隐藏**的测试入口，覆盖开屏 / 原生 / 激励 / 插屏 / 横幅 / 贴片六种广告形式。
- 参考实现：`pages/AdsHspPage.ets`（入口显隐策略、广告位配置持久化、瀑布流加载）。

## 1. 依赖与安装

| 项 | 值 |
|---|---|
| 聚合主包 | `@hw-ads/petal-ads-sdk@8.4.90-302.11`（本地 HAR，`libs/hw-petal-ads-sdk.har`） |
| 华为内核 | `@hw-ads/ads-sdk-inner@8.4.90-316.10`（ohpm；离线可换 `libs/ads_sdk-public.har`） |
| 原有直连包 | `@hw-ads/ads@8.4.90-313.3`（保留，AdsKit / AdsHsp / 游戏页继续用） |

工程根 `oh-package.json5` 里以 `file:` 引用本地 HAR；`libs/*.har` 已在 `.gitignore` 中忽略，
仓库只提交 `libs/` 目录与 `libs/README.md`（里面写了放回哪些 HAR、版本如何对齐）。

安装过程中 ohpm 会把 `@hw-ads/ads-resources` 从 `…-312.2` 自动提升到 `…-316.10`
（`@hw-ads/ads` 与聚合内核都声明了该包），会出现一批 `ads_network_error` 之类的
**资源同名冲突 Warning**——首次声明者生效，不影响编译与运行。

## 2. 初始化

`mainability/MainAbility.ets` → `onWindowStageCreate`：

```ts
import { advertising as mediationAdvertising } from '@hw-ads/petal-ads-sdk';

mediationAdvertising.init(this.context, windowStage);   // 二参都不可省
```

要点：

1. `windowStage` 必传（开屏等格式强依赖窗口），因此初始化放在 `onWindowStageCreate` 而不是 `onCreate`；
2. 只接华为时**不需要**注册任何 adapter，第三方 adapter（`CsjAdapter` / `GdtAdapter` / `KsAdapter`）
   以后接入时再加 `XxxAdapter.register(this.context)`，并且必须排在 `init` 之后；
3. 与直连 `@hw-ads/ads` 的 `advertising.init(this.context)` 并列存在，两者互不影响（包名、模块名不同：
   `ads_sdk` vs `sdkhsp`）。

## 3. 广告位配置

- 默认值：`constant/MediationAdDefaults.ets`（六种形式各一条候选列表，默认值为华为官方测试位，上线前替换）；
- 持久化：`utils/MediationPreferences.ets`，键 `mediation_*`（`SpKeys.MEDIATION_*_ID`）+ `mediation_ids_json` 快照；
- **与 `AdsKitPreferences` 分开**：直连位 ID 与聚合位 ID 是两套体系，混用只会拿到
  `21800002`（广告位无效 / 未配置聚合源）；
- 支持“逗号 / 中文逗号 / 分号 / 空白”分隔的多候选位，顺序即媒体侧兜底优先级。

## 4. 六种形式的展示通道

| 形式 | adType | 通道 | 状态回调来源 |
|---|---|---|---|
| 开屏 | 1 | `AdComponent` 全屏叠层 | `interactionListener`（`onAdClose` / `onAdFail` 收起叠层） |
| 原生 | 3 | `AdComponent` 内联 | `interactionListener` |
| 激励 | 7 | `advertising.showAd(ad, opts, ctx, listener)` | `interactionListener` 的 `onAdReward`（幂等发奖） |
| 插屏 | 12 | `advertising.showAd(...)` | `interactionListener` |
| 横幅 | 8 | `AutoAdComponent`（自请求 + 轮播） | `interactionListener`，`onAdFail` 推进候选位 |
| 贴片 | 60 | `AdComponent` + `rollPlayState`（1 播放 / 2 暂停） | `interactionListener` |

硬性约束（聚合版与直连版差异）：

- `advertising` 是**命名导出**，`import { advertising } from '@hw-ads/petal-ads-sdk'`，不要 default import；
- `AdComponent` / `AutoAdComponent` 的 `rollPlayState` 无默认值，**必传**；
- 不订阅任何 PPS 公共事件（`PPS_REWARD_STATUS_CHANGED` 等属旧架构遗留在从未被导入的类里）；
- 只有在接入 csj / gdt / ks 时才需要 `csjInnerComponent` / `gdtInnerComponent` / `ksInnerComponent`
  注入；仅华为可省，省了不影响渲染。

## 5. 竞价归因

加载成功后从 `ad.mediationExt` 读：

```ts
const ext = ad.mediationExt;   // MediationExtension 未从 advertising 命名空间导出，用推断类型
ext.platform   // 命中平台，与 adapterApi.AdPlatformIds.HW/CSJ/YLH/KS 比较
ext.ecpm       // 本次竞价 eCPM
ext.medSlotId  // 聚合位 ID
```

页面顶部「竞价归因」实时展示，用来验证「请求 → 竞价 → 瀑布兜底 → 命中平台」这条链路是否通。

## 6. 入口显隐（默认不展示）

沿用 Ads Hsp 的策略，不新增开关：

- `HomePage.listData` 新增 `聚合广告` 卡片，`visibleTools()` 里与 `AdsKit广告测试` / `Ads Hsp广告`
  共用 `isAdsKitVisible`（`SpKeys.ENABLE_ADS_KIT_VISIBLE`，默认 `false`）；
- 解锁方式：设置页 5 秒内连点 8 次（`handleSettingsEasterEgg`），解锁后持久可见；
- `PageNames.ADS_MEDIATION_PAGE = 'adsMediationPage'`，页面同时登记到
  `resources/base/profile/main_pages.json` 与 `@HMRouter`（构建产物 `hm_router_map.json` 已确认生成）。

## 7. 验证

```bash
hvigorw --mode module -p module=main@dev -p product=dev -p buildMode=debug \
  -p requiredDeviceType=phone assembleHap --no-daemon
```

编译通过（仅有与本页无关的历史 warning：`getContext` / `showToast` 已废弃，与 AdsHspPage 写法一致）。

真机自检顺序：

1. 冷启动看 hilog：`Mediation Ads SDK init done`；
2. 设置页连点 8 次 → 首页出现「聚合广告」入口；
3. 逐项点「加载」：横幅走 `AutoAdComponent` 自动加载，其余走 `AdLoader`；
4. 顶部「竞价归因」应出现 `命中 platform=HW(华为) ecpm=…`；
5. 失败时按错误码定位：`21800002` 广告位未配置聚合源 / `21800003` 各平台均无填充。

## 8. 后续接入第三方平台

1. 把 `hw-petal-ads-csj-adapter.har` / `gdt` / `ks` 放进 `libs/`，`oh-package.json5` 加 `file:` 依赖；
2. `ohpm install` 后，在 `MainAbility.onWindowStageCreate` 的 `init` 之后
   `CsjAdapter.register(this.context)`（异步，首次请求前可 `await isRegistered()`）；
3. `AdsMediationPage` 里补 `@Builder csjInner / gdtInner / ksInner` 并传给 `AdComponent` /
   `AutoAdComponent` 的 `*InnerComponent`，否则命中该平台时渲染空白；
4. 联盟 SDK 所需的额外权限按各自文档补进 `module.json5`。
