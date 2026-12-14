target选择dev，登录账号签名并申请ACL权限，可以使用部分依赖悬浮窗权限的工具。

## Markdown 笔记

首页「Markdown」卡片进入的笔记功能：

- 列表、编辑器、预览、搜索、删除确认、自动保存、本地文件存储；
- 删除确认使用系统沉浸光感弹窗；内容区按官方建议使用半透明底色 + 背景模糊兜底；
- 笔记正文保存在应用沙箱 `filesDir/markdown_notes/`，不依赖数据库或云服务。

> 安装时 HAP 需要同时带上它的依赖模块；`build-dev.bat` / `build-ag-debug.bat` 已经处理两个包的推送和安装，需要显式传入设备 target：
>
> ```bat
> build-dev.bat 192.168.3.144:12345
> ```
>
> DevEco Studio 的 Run 会自动带上依赖模块，不需要手动处理。

## 首次拉取、打包与签名

三个产品对应三种场景，签名来源不同：

| 场景 | 命令 | 产品 / 包名 | 签名来源 | 产物 |
|---|---|---|---|---|
| 日常开发（含悬浮工具） | `build-dev.bat <设备target>` | `dev` / `com.xuchaoji.hmos.supertools.dev` | DevEco 自动签名（`~/.ohos/config/dev_*`） | `main/build/dev/outputs/dev/main-dev-signed.hap` |
| AG 版本地验证 | `build-ag-debug.bat <设备target>` | `default` / `com.xuchaoji.hmos.supertools` | DevEco 自动签名（`~/.ohos/config/default_*`） | `main/build/default/outputs/product/main-product-signed.hap` |
| 上架打包 | `build-ag-release.bat` | `release` / `com.xuchaoji.hmos.supertools` | 工程内 `sign/` 正式发布材料 | `build/outputs/release/supertools-public-release-signed.app` |

- **调试签名**（`dev` / `default`）由 DevEco 登录华为账号后生成，绑定当前设备 UDID 与 ACL，材料在本机 `~/.ohos/config/`；换设备、换电脑或改权限后要重新自动签名。
- **发布签名**（`release`）使用 `sign/supertools.p12`、`sign/supertools.cer`、`sign/supertoolsRelease.p7b`，不绑设备、不依赖账号登录。
- 三个 product 必须各自绑定同名 `signingConfig`（本机 `build-profile.json5` 已配好）。**不要对 `release` 配置勾选 DevEco 自动签名**，否则会覆盖 `sign/` 里的正式发布材料，并可能把当前选中的产品（例如 Dev）的包名写进 `release` 配置。
- 改版本号：编辑 `AppScope/app.json5` 的 `versionName` 与 `versionCode`（当前规则 3.0.5 → 3000005）。

### 调试签名：首次配置或换设备后

1. 用 DevEco Studio 打开工程并登录华为账号，连接要调试的设备；
2. 打开 **File → Project Structure → Signing Configs**；
3. 选中对应 product 的配置（`dev` 或 `default`），勾选 **Automatically generate signature**，按提示完成，点击应用；
4. 之后在 DevEco 里直接选对应 target 运行，或执行上面的 `.bat` 脚本，即可产出并安装签名 HAP。

> 如果 product 没有绑定 `signingConfig`，hvigor 只产出 `-unsigned.hap`（日志 `No signingConfig found for product dev`）；此时在 DevEco 勾自动签名可能误改其他已有配置（例如把 `release` 覆盖成 `.dev` 的 debug 描述文件）。先确认 `products[].signingConfig` 已绑定同名配置。

### 首次拉取 / 换电脑

1. clone 后执行 `node tools/setup_signing.js`（或 `git update-index --skip-worktree build-profile.json5`），让带本机签名口令的 `build-profile.json5` 不被 Git 跟踪；
2. DevEco 登录账号，对 `dev`、`default` 配置各完成一次自动签名；
3. 发布签名：把 `sign/` 三件套复制到工程 `sign/`（该目录已 gitignore），在 DevEco 的 Signing Configs 中为 `release` 配置填写 keystore/key 口令（DevEco 会生成本机可解密的加密串）；`build-profile.json5` 里现在的加密口令**不能跨电脑直接复用**；
4. 仓库里的 `build-profile.json5` 保持无签名骨架（`signingConfigs: []`），不要提交本机签名配置。

> 本机误改后可从备份恢复：`node tools/setup_signing.js --from <备份路径>`。
> 如果旧工作区曾对 `build-profile.json5` 设置过 skip-worktree，拉取新版前先执行
> `git update-index --no-skip-worktree build-profile.json5 && git checkout -- build-profile.json5`，
> 避免旧文件缺少 `notes_hsp` 模块注册，再按上面步骤重新配置本机签名。

### 构建脚本与环境

`build-ag-release.bat` 会优先使用有效的 `DEVECO_HOME`，否则从 `DEVECO_SDK_HOME`、`PATH`、`%ProgramFiles%\Huawei\DevEco Studio`、`%ProgramFiles%\Huawei\DS-*` 自动查找 DevEco Studio。
`build-dev.bat` / `build-ag-debug.bat` 仍需要先设置 `DEVECO_HOME`（例如 `setx DEVECO_HOME "C:\Program Files\Huawei\DevEco Studio"` 后新开终端），或者直接在 DevEco 里选 target 运行。

改完代码建议跑一次自检（dev / default / release 三条构建链 + 发布卫生 + 可选真机冒烟）：

```powershell
pwsh -File tools/verify_build.ps1 -Device 192.168.3.144:12345
```

更多细节（架构、后台长时任务、Web 服务安全、HDC、构建系统）见 `docs/knowledge-base.md`。

## 第三方组件

- [`@luvi/lv-markdown-in`](https://ohpm.openharmony.cn/#/cn/detail/@luvi%2Flv-markdown-in)（MIT）：Markdown 解析与原生渲染，仅在 `notes_hsp` 中依赖；其 LaTeX / 代码高亮 / Mermaid 能力会带入相应原生库，HSP 体积较大。

## 目录结构

supertools/  
├── AppScope/ # 应用全局配置  
├── main/  
│ ├── src/main/ets/  
│ │ ├── capabilities/ # 能力模块  
│ │ │ ├── floatingclock/ # 悬浮时钟  
│ │ │ └── floatingstress/ # 压力测试悬浮窗  
│ │ ├── components/ # 可复用组件  
│ │ ├── model/ # 数据模型  
│ │ ├── pages/ # 页面组件  
│ │ ├── utils/ # 工具类  
│ │ ├── viewmodel/ # 视图模型  
│ │ ├── widgets/ # 微件  
│ │ └── workers/ # Worker 线程  
│ └── resources/ # 资源文件  
├── notes_hsp/ # Markdown 笔记 HSP（UI + 存储 + lv-markdown-in）
├── docs/ # 知识库与设计文档  
├── tools/ # 图标生成、构建自检脚本  
├── hvigor/ # 构建配置  
├── oh_modules/ # 依赖模块  
└── sign/ # 签名配置（不纳入版本控制）

