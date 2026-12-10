# Google Account Hub (macOS 原生版)

个人自用、本地优先、只读监控的原生 macOS（Swift 6 + SwiftUI + GRDB）Google 多账号资源管理应用。

## 核心特性（V0.1 MVP）

- **纯原生 macOS 15+ 应用**：App 内置仅监听本机回环地址的扩展接收器，直接通过 SwiftPM 编译并组装为标准 `GoogleAccountHub.app`（支持主窗口 + `MenuBarExtra` 菜单栏快捷状态 + 原生 `UNUserNotificationCenter` 提醒）。
- **已验证的多账号 OAuth 2.0 方案**：采用系统默认浏览器 + PKCE (`S256`) + 临时 `127.0.0.1` 回环监听，基于 Phase 0 实测通过的 `Desktop app` + `In Production` + Non-Sensitive `drive.file` 权限，避免 Testing 模式 7 天 Refresh Token 过期，严格校验 `id_token.sub` 与 `userinfo.sub` 杜绝串号。
- **信封加密本地凭证库**：macOS Keychain 仅保存 1 把 256-bit 主密钥，各账号 OAuth Token 与 Desktop OAuth 客户端配置经 `CryptoKit` (`AES.GCM`) 加密后存入本地 SQLite（WAL 模式），磁盘、日志和导出文件零明文凭证。
- **精准多账号官方页面跳转**：适配同一浏览器多账号混登习惯，所有官方入口自动拼接 `?authuser=<email>`。
- **Drive / Google One 容量与共享存储池去重**：按 Google One 1024 进制口径展示总容量、Drive 用量与非 Drive 推算用量（Gmail + 相册），支持创建共享存储池并按池去重，提供 Swift Charts 历史趋势图。
- **原币种订阅与 GCP 赠金台账**：按原币种最小整数单位记录套餐、优惠期与续费日期，严格按原币种分组汇总（不做跨币种汇率合并），提前 7 天 / 1 天自动提醒。
- **AGY 模块插件化预留**：预留 `AntigravityAdapterStub` 槽位与占位视图，待提供具体数据源方案后直接接入。

## 快速开始

### 1. 运行自动化测试

```bash
swift run gahub-test
```

### 2. 编译并启动原生 macOS App

```bash
./scripts/bundle_app.sh debug
open build/GoogleAccountHub.app
```

首次启动后：
1. 进入 **设置 (`⌘,`)** → 点击 **导入 `client_secret_*.json`**（详见 [docs/oauth-setup.md](docs/oauth-setup.md)）。
2. 在设置中打开 **browser-extension** 文件夹，在 Chrome 的 `chrome://extensions` 开启开发者模式并加载该文件夹。已安装旧版时请点「重新加载」。
3. 首次连接时选择 Google 账号并授权。此后 App 运行期间每小时自动更新，未完成项约每 15 分钟自动重试。Drive 通过官方 API 同步，Chrome 关闭时也能更新。
4. Chrome 已运行且已加载扩展时，扩展在后台检查订阅、家庭组、存储分项和付款地区，复用已加载的官方页或通过登录会话读取官方 HTML。同步不会启动 Chrome、打开窗口或新建标签页。页面需要交互、仅有动态内容或身份不明确时，保留最近一次成功的数据。
5. 也可在设置页点击 **载入演示数据** 预览完整仪表盘，体验后随时一键清除。

## 目录结构

- `Sources/GoogleAccountHubCore/`：数据库（GRDB WAL）、信封加密、OAuth/PKCE、Drive Adapter、同步编排器、提醒引擎与脱敏导出。
- `Sources/GoogleAccountHubApp/`：SwiftUI 原生 macOS 界面与 `MenuBarExtra`。
- `Sources/GoogleAccountHubCLI/`：Phase 0 命令行验证工具 `gahub-phase0`。
- `Sources/GoogleAccountHubSelfTest/`：无 Xcode 依赖的自动化测试入口 `gahub-test`。
- `scripts/bundle_app.sh`：组装并本地 ad-hoc 签名 `build/GoogleAccountHub.app`。
- `docs/`：OAuth 配置指引与 Phase 0 实测验证记录。
