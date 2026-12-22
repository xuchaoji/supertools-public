# 构建、签名与发布

基线 `cc655f7`。版本取 [AppScope](../AppScope/app.json5) 的 `3.0.9 / 3000009`。日常迭代增加构建编号；仅在明确要求升级时改版本。公开的 [build-profile.json5](../build-profile.json5) 是工程骨架，`signingConfigs` 为空，不能据此声称已有发布签名。

## 选择正确的构建

| 产品 / 模式 | main target | 包名 | 入口和用途 |
|---|---|---|---|
| dev / debug | dev | `com.xuchaoji.hmos.supertools.dev` | [build-dev.bat](../build-dev.bat)，DEV 真机验证 |
| default / debug | product | `com.xuchaoji.hmos.supertools` | [build-ag-debug.bat](../build-ag-debug.bat)，AG 源集调试，注意与正式安装包的签名冲突 |
| release / release | product | `com.xuchaoji.hmos.supertools` | [build-ag-release.bat](../build-ag-release.bat)，生成 APP，不自动上传 |

三个产品的 `notes_hsp` target 均为 `default`。目标 SDK `26.0.0`，兼容 `5.0.5(17)`。Windows 调试脚本要求 `DEVECO_HOME` 和显式设备目标；发布脚本另有工具链发现逻辑。先按 [AGENTS.md](../AGENTS.md) 确认设备。命令行在已准备好 SDK、JDK、ohpm 依赖和签名的工程根目录执行：

```bash
hvigorw --mode module -p module=notes_hsp@default -p product=dev -p buildMode=debug assembleHsp
hvigorw --mode module -p module=main@dev -p product=dev -p buildMode=debug -p requiredDeviceType=phone assembleHap
```

上架构建是另一个明确的操作，不是 DEV 的默认下一步：

```bash
hvigorw --mode project -p product=release -p buildMode=release -p requiredDeviceType=phone assembleApp
```

## 远程构建与交付检查

1. 确认工作区、远端分支、待交付的完整提交 SHA 和构建编号。普通构建副本和离线签名副本不会随 Git 推送自动更新。同步受审查的源码、资源和删除项，核对两份副本；各自保留私有配置及权限。不能反向复制签名副本，也不跨路径复用 `.cxx`、`.hvigor` 或 `build` 缓存。
2. 依赖更新先核对锁文件和离线缓存。签名在隔离环境进行，目标产品绑定匹配的签名和 Profile；检查包名及调试设备范围。不要把 `skip-worktree` 当成保密机制；提交前检查真实差异和待发布文件。
3. DEV 原始产物为 `main/build/dev/outputs/dev/main-dev-signed.hap`、`notes_hsp/build/dev/outputs/default/notes_hsp-default-signed.hsp`。排除旧构建目录；复用未改动的 HSP 时也要校验来源、摘要和签名。分别用 SDK `hap-sign-tool.jar verify-app` 验签并核对 Profile、模块、包名、版本和归档完整性。传输前后比对 SHA-256。
4. 归档时同批只取一次北京时间 `MMDDHHmm`。示例：`main-dev-signed_3.0.9_12221015.hap`、`notes_hsp-default-signed_3.0.9_12221015.hsp`、`SuperTools-DEV-Build-000015_3.0.9_12221015.zip`。ZIP 内两个文件与外部同名；保留原构建文件，另存构建号、SHA 和校验清单。只向授权位置交付签名包及 ZIP，不公开签名日志、证书或设备信息。
5. 安装必须同时选择同批 HAP 和 HSP。记录实际测试的构建号，区分编译、验签、可安装、功能验收。默认先本地提交、再构建，验收后检查远端和全部待推送提交，仅快进指定版本，不夹带无关修改。
6. AG 独立核查 `build/outputs/release/` 下 APP 的签名、两个模块、权限、产品差异及隐私声明。未签名 APP 仅供构建验证。由发布者手动上传；DEV 验收不构成正式发布授权。

[返回知识库](knowledge-base.md) · [故障定位](troubleshooting.md)
