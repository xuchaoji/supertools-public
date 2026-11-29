# libs —— 本地 HAR 依赖目录

仓内**只提交本目录与说明**，HAR 文件本身不提交（`.gitignore` 里已有 `/libs/*.har`）。
新环境拉代码后按下表把 HAR 放回来，再执行 `ohpm install` 即可。

| 文件 | 包名 | 版本 | 是否必需 | 用途 |
|---|---|---|---|---|
| `hw-petal-ads-sdk.har` | `@hw-ads/petal-ads-sdk` | 8.4.90-302.11 | 必需 | 聚合广告主包（竞价 / 瀑布 / 流量分组 / AdComponent / AutoAdComponent） |
| `ads_sdk-public.har` | `@hw-ads/ads-sdk-inner` | 8.4.90-302.11 | 离线兜底 | 华为广告内核（本地版）。默认走 ohpm 的 `8.4.90-316.10`，见下方说明 |

来源目录：`PPSHarmonyOSSDK 8.4.90.302\ads-sdk-public-public-8.4.90.302.11`（同目录还带
`hw-petal-ads-csj-adapter.har` / `hw-petal-ads-gdt-adapter.har` / `hw-petal-ads-ks-adapter.har`
三个三方适配器，当前项目只接华为，未使用）。

## 依赖声明（工程根 `oh-package.json5`）

```json5
"@hw-ads/petal-ads-sdk": "file:./libs/hw-petal-ads-sdk.har",
"@hw-ads/ads-sdk-inner": "8.4.90-316.10"   // 走 ohpm，与 petal-ads-sdk 声明的版本对齐
```

## 版本对齐

`@hw-ads/petal-ads-sdk@8.4.90-302.11` 自己声明依赖 `@hw-ads/ads-sdk-inner@8.4.90-316.10`，
而随包下发的 `ads_sdk-public.har` 是 `8.4.90-302.11`。因此：

- **默认（联网环境）**：内核走 ohpm 的 `8.4.90-316.10`，与聚合包声明一致；`libs/` 里的
  `ads_sdk-public.har` 只作离线备份。
- **离线环境**：把根 `oh-package.json5` 改成 `"@hw-ads/ads-sdk-inner": "file:./libs/ads_sdk-public.har"`，
  并确保两者同版本，**不要**同时声明 ohpm 版本，否则会出现同包双版本。

## 注意

- 这些 HAR 都是 `byteCodeHar`（带 `.abc` 字节码），改 `oh_modules` 里的内容无效，一切配置走运行期 API。
- 不要改包名或版本号后重新打包，签名/版本校验会失效。
