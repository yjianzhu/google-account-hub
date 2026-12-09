# Google Account Hub — 原生 macOS 多账号资源管理平台开发规划

> 版本：v0.2（Native macOS 版）· 2026-12-09  
> 文档定位：个人自用、本地优先、只读监控的**原生 macOS 应用（Swift 6 + SwiftUI）**，供 Coding Agent 直接用于项目初始化与分阶段迭代开发。  
> 变更说明（相对 v0.1）：切换为纯原生 macOS 架构（取消 FastAPI/React/Tauri Sidecar）；修正 Google OAuth Restricted Scope 与 7 天过期死锁；适配“同一浏览器多账号混登”工作流；暂不做多币种换算；AGY 模块先保留插件槽位待用户提供方案；补齐数据库读写分离与 GCP 工程约束。

---

## 1. 项目背景与目标

当个人同时持有多个 Google 账号时，订阅等级、付款地区、存储容量、GCP 资源与费用、家庭共享关系及 AI 额度等信息分散在多个 Google 服务与页面中。频繁切换账号不仅耗时，也容易遗漏续费、赠金到期和闲置云资源。

**目标：** 构建一个轻量、原生、高密度的 macOS 桌面应用 **Google Account Hub**，将多账号的存储、订阅、GCP 资源、家庭组与提醒整合为单一工作台；支持一键按指定账号打开官方页面、手动与定时刷新、本地历史记录、原生 macOS 系统通知提醒与脱敏导出。

### 1.1 已确认的产品边界（v0.2 锁定）

- **形态**：原生 macOS App（目标系统 macOS 15+ / Apple Silicon），采用 SwiftPM 管理工程，无需强依赖完整 Xcode 即可编译、测试并组装 `.app` Bundle。
- **多账号浏览器环境**：用户目前在**同一个浏览器内多账号混登**（Google Multi-Login `/u/0`、`/u/1` 等）。OAuth 授权直接唤起系统默认浏览器并弹出账号选择器；官方页面跳转统一附带 `?authuser=<email>` 精准路由到目标账号，避免依赖不稳定的 `/u/N` 序号。
- **币种处理**：**暂不做多币种汇率换算**。所有订阅与费用按原币种（ISO 4217）与最小货币单位整数存储，汇总视图严格按原币种分组展示，绝不将不同币种直接相加。
- **AGY / AI 额度模块**：**当前阶段暂不实现具体采集逻辑**，先在架构与 UI 中保留清晰的 `ServiceAdapter` 插件槽位与占位视图，等待用户后续提供具体方案再接入。

### 1.2 设计原则

- **Local-first & Zero-Server**：纯本地原生进程，无常驻 `127.0.0.1` Web 服务暴露面，凭证不经过第三方服务器。
- **Read-only first**：首版只查询与展示，不修改订阅、家庭组、云资源或账号设置。
- **API first**：优先使用 Google 官方公开 API；无公开 API 时采用人工录入或经明确授权的页面采集降级。
- **Adapter-based**：每个数据源以独立 `Sendable` Adapter 封装，单个服务异常不影响其他模块。
- **Identity-safe**：以 Google OAuth `sub` 作为核心不可变身份标识，严格校验回调身份，杜绝多账号串号。
- **Resource-aware**：家庭共享存储、共享订阅与多账号可见的同一 GCP 项目按真实资源池去重，绝不重复计数。
- **Observable**：每项指标保留上次有效值、来源、更新时间与最新同步状态；绝不将 `unknown` / `unavailable` 显示为 `0`。
- **Compliance**：不收集 Google 密码、不读取或复制浏览器 Cookie、不绕过验证码或登录保护、不在 `WKWebView` 内嵌 Google 登录页。

---

## 2. 功能需求

### 2.1 总览仪表盘（Overview）

顶部摘要指标卡：

- Google 账号总数、已授权数、待重新授权数。
- 活跃订阅数与固定月度支出（按原币种分组展示，例如 `USD 19.99/月`、`JPY 2,900/月`）。
- 独立存储资源池数量、已使用 / 总容量（按资源池去重）。
- GCP 结算账号数、已发现项目数、可确认的剩余赠金。
- 家庭组数量、成员覆盖情况与近期需关注提醒（续费、赠金到期、容量告警、同步异常）。

账号总览表（原生 macOS `Table`，支持列排序、关键词搜索、标签筛选、单项/批量刷新及点击展开右侧/二级详情）：

| 账号别名 | 付款地区 | 订阅/套餐 | Drive 用量 | GCP | 家庭组 | AGY | 状态 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Google-01 | 美国 | Ultra | 840 GB / 2 TB | 1 项目 | A · 管理员 | 待配置 | 正常 |
| Google-02 | 日本 | Pro | 120 GB / 2 TB | 2 项目 | B · 管理员 | 待配置 | 正常 |
| Google-03 | 香港 | 共享权益 | 32 GB（共享池 A） | 无 | A · 成员 | 待配置 | 正常 |
| Google-04 | 美国 | Free | 8 GB / 15 GB | 无 | 无 | 待配置 | 需重授权 |

### 2.2 账号中心（Accounts）

每个账号维护独立档案：

- Google OAuth `sub`（稳定唯一身份标识）、邮箱、自定义别名、用途标签、备注。
- 付款资料地区（`payments_country`）与 Google Play 地区（`play_country`）分别维护，不假设一致。
- 按 Provider 拆分的增量授权连接状态（基础身份 + Drive、可选 GCP 只读）、最后成功同步时间、失效原因。
- 官方页面一键快捷跳转（自动拼接 `?authuser=<email>`）：Google Account、Google One、Google Drive、Google Payments、Google Families、GCP Console。

账号接入流程：点击「添加账号」→ 唤起系统默认浏览器 OAuth（`prompt=select_account consent`）→ 本地临时回环监听接收授权码 → 验证 `id_token.sub` 与邮箱 → 建立或合并档案并自动拉取 Drive 基础配额。同时支持「复制授权链接」备选方式以及「先手工建档、后绑定 OAuth」流程。

### 2.3 Google 订阅与付款（Subscriptions）

- 记录 Google One、Google AI Pro / Ultra、YouTube Premium 等订阅套餐及状态。
- 严格区分**实际付款账号（Payer）**与**家庭共享受益账号（Beneficiary）**。
- 记录周期（月付/年付）、常规价（`regular_amount_minor`）、当前优惠价（`promo_amount_minor`）、优惠结束时间（`promo_ends_at`）、原币种（`currency`）、下次续费时间、订阅渠道（Google / Apple / 运营商等）与数据来源（`manual` / `browser_ext`）。
- 按原币种分别汇总固定月度折算与真实当月扣款，不做跨币种汇率合并。

> 说明：消费级 Google 订阅没有覆盖全部字段的统一公开 API；Apple 等第三方渠道账单亦不完整。MVP 通过本地表单手工录入并提供快速跳转至对应账号的 Payments / Play 订阅页核对。

### 2.4 Google Drive / Google One 存储（Storage）

- 通过官方 Drive API v3 `about.get` 获取配额上限、总使用量、Drive 用量与回收站用量。
- 后续支持补充 Gmail / Google Photos 分项用量（页面提取或手工录入）。
- 支持将家庭共享存储绑定到同一 `resource_pool`，防止同一份 2 TB 空间在多个成员账号下重复计入总容量。
- 记录历史用量快照、Swift Charts 趋势图与容量阈值提醒（默认 80%、90%、95%）。

### 2.5 GCP 管理（Cloud，V0.3 重点）

- 自动发现授权账号可访问的 GCP 项目、结算账号及其绑定关系。
- 扫描 Compute Engine 虚拟机、GPU 实例、持久化磁盘、静态外部 IP 及运行状态；识别闲置未挂载磁盘、未绑定静态 IP 等潜在费用风险。
- 在用户已配置并显式指定 BigQuery Billing Export 表时，只读查询当月/历史消费与账单明细（明确标注账单延迟与原币种）。
- 免费试用/促销赠金（原始金额、剩余金额、到期日、适用范围）支持手工录入与到期倒计时预警。
- 同一个项目或结算账号被多个 Google 账号同时访问时，按 `project_number` / `billing_account_id` 全局去重。
- 严格只读：绝不自动启用付费 API、修改 IAM、创建 BigQuery 数据集或操作云端资源。

### 2.6 Antigravity / AI 额度（AI Quota — 暂留插件槽位）

- 当前版本**暂不实现任何自动采集、轮询或第三方接口逆向逻辑**。
- 架构上预留 `AIQuotaAdapter` 协议接口、通用指标数据结构与占位页面（显示「待配置方案」）。
- 待用户后续提供具体数据源方案后，以独立 Adapter 模块平滑接入，不改动核心账务与存储表结构。

### 2.7 家庭组与资源池（Family）

- 维护家庭组管理员、成员列表、角色与成员变更记录。
- 维护共享订阅的付款人→受益人关系与共享存储池。
- 按产品粒度记录共享模式（`individual` / `shared_pool` / `not_shared` / `unknown`），未确认共享关系时不强行合并总量。

### 2.8 原生通知与历史（Alerts & History）

- 续费、优惠到期、GCP 赠金到期前提醒（默认提前 7 天、1 天）。
- Drive 存储使用率超过阈值、GCP 月度费用超阈值或发现闲置计费资源。
- OAuth 授权失效或持续同步失败提醒。
- 支持通知去重、冷却时间与静默时段；通过 macOS 原生 `UNUserNotificationCenter` 推送，并在应用内提供通知中心。
- 启动 App 时自动执行一次过期提醒补扫（Catch-up），避免关机/休眠期间漏报。
- 本地 SQLite 历史数据支持脱敏 JSON / CSV 导出（绝不含任何 Token 或加密材料）。

---

## 3. 数据源与可行性矩阵

| 功能 | 优先数据源 | 备用方案 | 自动化可行性 / 风险 |
| --- | --- | --- | --- |
| Google 账号身份 | OpenID Connect / OAuth 2.0 (`openid email profile`) | 手工未验证档案 | 高，官方稳定 |
| Drive 总容量/Drive 用量 | Drive API v3 `about.get`（Non-Sensitive scope） | 手工录入 | 高，官方稳定 |
| Gmail / Photos 分项 | 授权页面提取（V0.2 可选） | 手工录入 + 官方页跳转 | 中，依赖页面结构 |
| 订阅套餐、金额与续费 | 手工录入 / 授权页面提取（V0.2 可选） | 官方 Payments/One 跳转 | 中，无统一公开 API |
| 付款地区 / Play 地区 | 手工录入 / 授权页面提取 | 官方页面核对 | 中，无公开 API |
| GCP 项目与结算绑定 | Cloud Resource Manager + Cloud Billing REST API | Console 跳转 | 高，需按账号增量授权 |
| GCP 计算资源（VM/盘/IP） | Compute Engine REST `aggregatedList` | Console 跳转 | 高，注意未启用 API 的项目 |
| GCP 实际消费 | 已配置的 BigQuery Billing Export | 手工录入 / Console | 中，需用户配置表路径且有延迟 |
| GCP 赠金余额与到期日 | 手工录入（Console Credits 页面无稳定公开余额 API） | 授权页面提取 | 中高 |
| 家庭组成员与共享关系 | 手工维护 / 授权页面提取（V0.2+） | Families 页面跳转 | 中高，无公开 API |
| AGY 模型额度 | **待用户提供方案** | 占位状态 `not_configured` | 暂缓 |

### 3.1 Google OAuth 与 Drive API 关键修正（消除 7 天过期死锁）

**为什么不能用 `drive.metadata.readonly` + Testing 模式：**

1. 个人 `@gmail.com` 账号在 GCP Console 中只能创建 **External** 类型的 OAuth Consent Screen。
2. External 应用处于 **`Testing`** 状态时，Google 会强制让所有外部账号签发的 **Refresh Token 在 7 天后自动失效（`invalid_grant`）**，多账号每周重复授权体验不可接受。
3. **`drive.metadata.readonly` 被 Google 归类为 Restricted Scope**（可遍历用户全盘文件名）。未提交 CASA 审核的 External 应用一旦切到 `In Production` 请求 Restricted Scope，会被 Google 硬拦截（`This app is blocked`）。

**v0.2 确定方案：**

1. **Drive 最小 Scope 锁定为 Non-Sensitive 级别 `drive.file`（Phase 0 实测验证）**：实测 `drive.appdata` 调用 `about.get` 返回 `403 insufficientPermissions`，而同样属于 **Non-Sensitive** 的 **`https://www.googleapis.com/auth/drive.file`** 可在 `In Production` 模式下免审核获取完整 `storageQuota` 与长期可刷新的 `refresh_token`，且不会访问用户全盘文件。
2. **OAuth 应用配置**：在自用 GCP 项目中创建 **`Desktop app`** 类型 OAuth Client，将 OAuth Consent Screen 切换为 **`In Production`**（纯 Non-Sensitive Scope 供个人自用无需提交验证，彻底摆脱 7 天 Refresh Token 强制过期）。
3. **严格增量授权**：默认基础连接仅申请 `openid email profile https://www.googleapis.com/auth/drive.file`；仅在用户针对某个拥有 GCP 资源的账号手动开启“连接 GCP”时，才增量申请 GCP 只读 Scope（`cloudplatformprojects.readonly`、`cloud-billing.readonly`、`compute.readonly`、`bigquery.readonly`）。
4. **Drive API 请求示例**：

```http
GET https://www.googleapis.com/drive/v3/about?fields=user(emailAddress,displayName),storageQuota
Authorization: Bearer <access_token>
```

实现要求：
- 必须显式传 `fields`，字节数统一用 `Int64` 存储（API 返回字符串需安全解析）。
- 缺失 `limit` 不代表无限容量，按官方语义展示为“无固定上限/由组织管理”，不伪造百分比。
- UI 按 Google One 口径（1024 进制数值标为 `GB / TB`，实测 `20 TB = 20 × 1024⁴`、`30 TB = 30 × 1024⁴`）展示容量，并在 Tooltip 中展示精确字节数。

### 3.2 GCP 官方 REST API 工程约束（V0.3）

- **统一使用纯 Swift `URLSession` 调用官方 REST JSON 端点**，避免引入重型第三方 SDK。
- **Quota Project 治理**：用户自建 OAuth Client 所在的宿主 GCP 项目启用 `cloudresourcemanager.googleapis.com`、`cloudbilling.googleapis.com`、`compute.googleapis.com`、`bigquery.googleapis.com`；调用不同 GCP API 时按官方要求正确处理 `X-Goog-User-Project` 头。
- **Compute Engine 强制使用 `aggregatedList`**：
  - 使用 `GET /compute/v1/projects/{project}/aggregated/instances`、`aggregated/disks`、`aggregated/addresses`，每类资源每个项目仅需 1 次分页请求，严禁按全球 100+ Zone 逐个循环查询。
  - 若目标项目未启用 `compute.googleapis.com` 返回 `403 accessNotConfigured / SERVICE_DISABLED`，视为正常的“未启用计算服务”，标记为 `not_configured` 而不计为同步错误。
- **BigQuery Billing Export 强制防扣费护栏**：
  - 必须由用户在设置中显式填写导出的 `project.dataset.table`；
  - 查询 SQL **必须**带有分区裁剪过滤（如 `_PARTITIONTIME >= TIMESTAMP_SUB(...)`）；
  - 执行前先调 `dryRun: true` 校验预计扫描量，并在正式查询中硬性设置 `maximumBytesBilled`（默认 `100 MB`），超限直接中止并提示用户。

### 3.3 消费级页面采集策略（V0.2 可选扩展）

由于本应用为原生 macOS App 且多账号在**同一浏览器内混登**，若在 V0.2 引入浏览器辅助采集（例如读取 Google One 分项容量或 Payments 地区）：

1. **通信方式**：优先采用 **Chrome Native Messaging**（`~/Library/Application Support/Google/Chrome/NativeMessagingHosts/` + 极轻量原生宿主桥接程序），无需在 `127.0.0.1` 开放本地 HTTP 端口，天然绕开 Google 页面 CSP 与 Chrome Private Network Access (PNA) 拦截。
2. **身份防串号铁律**：**绝不信任 URL 中的 `/u/0`、`/u/1` 序号**（混登浏览器退出重登后序号会漂移）。扩展在用户手动点击“同步当前页”时，必须同时提取当前页面顶栏活跃账号的真实邮箱并与本地已验证账号唯一匹配；识别不到邮箱或无法唯一匹配时直接拒绝写入。
3. **绝不内嵌 `WKWebView` 登录 Google**：Google 明确封禁内嵌 WebView 登录（`403 disallowed_useragent`），且会破坏用户现有浏览器会话体验。

---

## 4. 参考项目审计与官方资料

前期候选仓库已完成实时存在性与许可证核查。**严禁从无许可证、CC BY-NC-SA 或 GPL-3.0 仓库复制任何代码**（仅可查阅公开思路；AGY 相关仓库当前全部搁置）：

| 项目 | 许可证（已核实） | 本项目态度 | 链接 |
| --- | --- | --- | --- |
| `zenhosta/9drive` | Apache-2.0（安全） | 仅参考多 Drive OAuth 交互细节 | [GitHub](https://github.com/zenhosta/9drive) |
| `shuv1337/shuvquota` | MIT（安全） | 后续做 AGY 时可参考配额快照结构 | [GitHub](https://github.com/shuv1337/shuvquota) |
| `Draculabo/AntigravityManager` | **CC BY-NC-SA 4.0** | **禁止复用代码**（非标准开源软件许可） | [GitHub](https://github.com/Draculabo/AntigravityManager) |
| `wusimpl/AntigravityQuotaWatcherDesktop` | **无许可证（保留所有权利）** | **禁止复用代码**（且依赖高危特权 Token） | [GitHub](https://github.com/wusimpl/AntigravityQuotaWatcherDesktop) |
| `hfatih/ai-usage-hub` | **GPL-3.0** | **禁止复用代码**（强传染性 Copyleft） | [GitHub](https://github.com/hfatih/ai-usage-hub) |

官方技术资料入口：

- [Google OAuth 2.0 for Native Apps (Loopback + PKCE)](https://developers.google.com/identity/protocols/oauth2/native-app)
- [Google Drive API v3: `about.get`](https://developers.google.com/workspace/drive/api/reference/rest/v3/about/get)
- [Google Drive API Scopes (Non-Sensitive vs Restricted)](https://developers.google.com/workspace/drive/api/guides/api-specific-auth)
- [Cloud Resource Manager REST API](https://cloud.google.com/resource-manager/docs/reference/rest)
- [Cloud Billing REST API](https://cloud.google.com/billing/docs/reference/rest)
- [Cloud Billing Export to BigQuery](https://cloud.google.com/billing/docs/how-to/export-data-bigquery)
- [Compute Engine REST API (`aggregatedList`)](https://cloud.google.com/compute/docs/reference/rest/v1)
- [Apple SwiftUI Documentation](https://developer.apple.com/documentation/swiftui)
- [GRDB.swift (SQLite Toolkit for Swift)](https://github.com/groue/GRDB.swift)
- [Chrome Native Messaging](https://developer.chrome.com/docs/apps/nativeMessaging)

---

## 5. 原生 macOS 系统架构

### 5.1 架构总览

采用**单进程原生 macOS 应用架构**：无本地常驻 Web 服务器、无 Python Sidecar、无跨语言序列化开销。所有核心逻辑下沉到可独立单测的纯 Swift Core 模块（`GoogleAccountHubCore`），UI 层（`GoogleAccountHubApp`）通过 `@Observable` Store 与 GRDB `ValueObservation` 响应数据变更。

```mermaid
flowchart TD
    UI["SwiftUI App (NavigationSplitView + Table + MenuBarExtra)"] --> Store["AppStore / ViewModels (@Observable)"]
    Store --> Manual["ManualEntryService (CRUD)"]
    Store --> Sync["SyncOrchestrator (Swift actor)"]
    Store --> Links["OfficialLinkRouter (?authuser=email)"]

    Sync --> Drive["DriveAdapter"]
    Sync --> GCP["GCPAdapter (V0.3)"]
    Sync --> AGY["AGYAdapter (Placeholder / Pending Spec)"]

    Drive --> OAuth["OAuthManager (PKCE + Ephemeral NWListener)"]
    GCP --> OAuth
    OAuth --> Browser["System Default Browser (Multi-Login Session)"]
    OAuth --> Vault["CredentialVault (Keychain Master Key + CryptoKit AES-GCM)"]

    Drive --> GAPI["Official Google REST APIs (URLSession)"]
    GCP --> GAPI

    Sync --> DB[("GRDB SQLite (WAL)")]
    Manual --> DB
    Vault --> DB
    DB --> Store

    Sync --> Alerts["AlertEngine -> UNUserNotificationCenter"]
    Ext["Chrome Extension (V0.2 Optional)"] -.->|"Native Messaging"| Manual
```

### 5.2 技术选型

| 层级 | 推荐方案 | 理由 |
| --- | --- | --- |
| 运行平台 | macOS 15.0+（Apple Silicon / Universal） | 贴合本机环境（macOS 15.8.1 + Swift 6.2），直接利用现代 SwiftUI 特性 |
| 语言与构建 | Swift 6 + Swift Package Manager (`Package.swift`) | 无需安装完整 Xcode 即可 `swift build` / `swift test`；配合打包脚本生成标准 `.app` |
| UI 框架 | SwiftUI + Swift Charts + AppKit 少量桥接 | 原生 `NavigationSplitView`、`Table`、`MenuBarExtra`、明暗主题与系统快捷键 |
| 本地数据库 | **GRDB.swift**（SQLite + WAL） | 显式 SQL 迁移、支持复合唯一约束、纯 SwiftPM 编译（不依赖 Xcode SwiftData 宏插件）、响应式 `ValueObservation` |
| 网络与并发 | `URLSession` + Swift `async/await` & `actor` | 原生异步无阻塞，内置结构化并发限流与超时取消 |
| OAuth 回环 | `Network.framework` (`NWListener` 临时监听 `127.0.0.1`) + `CryptoKit` PKCE | 仅在用户点击授权时临时开启、收到回调立即关闭，零常驻端口暴露面 |
| 凭证保护 | **信封加密**：Keychain 存 1 把 256-bit 主密钥 + `CryptoKit` (`AES.GCM`) 加密各账号 Token 存库 | 数据库零明文凭证；避免多账号定时刷新在本地 ad-hoc 签名下频繁触发 macOS Keychain 授权弹窗 |
| 系统通知 | `UserNotifications` (`UNUserNotificationCenter`) | 原生 macOS 通知中心推送（需通过 `.app` Bundle 启动以具备 `CFBundleIdentifier`） |
| 后台调度 | `Task` 调度器 + App 启动补扫（`MenuBarExtra` 常驻时持续运行） | 轻量可控，支持并发上限、指数退避与 `Retry-After` |
| 测试 | Swift Testing / XCTest + 内存 GRDB (`DatabaseQueue()`) + `URLProtocol` Mock | 毫秒级运行单元测试与 Adapter 集成测试 |

> [!NOTE]
> **无完整 Xcode 环境说明**：当前开发机装有 Apple Swift 6.2.3 Command Line Tools（未装 Xcode.app）。工程采用纯 SwiftPM 结构 + `scripts/bundle_app.sh`（将编译产物组装为带 `Info.plist` 与本地 ad-hoc `codesign` 的 `GoogleAccountHub.app`），即可正常运行 `UNUserNotificationCenter`、Keychain 与原生窗口；后续如安装了 Xcode，也可直接打开 `Package.swift` 使用 Preview 或做 Developer ID 签名。

### 5.3 统一 Adapter 协议设计

```swift
public enum MetricStatus: String, Codable, Sendable {
    case ok
    case stale
    case notConfigured = "not_configured"
    case authRequired = "auth_required"
    case permissionDenied = "permission_denied"
    case rateLimited = "rate_limited"
    case unavailable
    case parseError = "parse_error"
    case unknown
}

public enum SharingScope: String, Codable, Sendable {
    case individual
    case sharedPool = "shared_pool"
    case unknown
}

public struct MetricObservation: Codable, Sendable {
    public let accountID: UUID
    public let resourceType: String      // e.g. "account", "storage_pool", "gcp_project"
    public let resourceID: String
    public let metricKey: String         // e.g. "drive.storage.usage_bytes"
    public let valueJSON: String
    public let unit: String?             // e.g. "bytes", "count", "percent"
    public let currency: String?         // ISO 4217 when applicable
    public let source: String            // "drive_api", "gcp_api", "manual", "browser_ext"
    public let observedAt: Date          // UTC
    public let status: MetricStatus
    public let sharingScope: SharingScope
    public let resetAt: Date?
    public let expiresAt: Date?
    public let errorCode: String?        // Safe error code only, never secrets
}

public protocol ServiceAdapter: Sendable {
    var providerKey: String { get }
    func capabilities(for accountID: UUID) async -> AdapterCapabilities
    func fetch(for accountID: UUID) async -> AdapterFetchResult
}
```

---

## 6. 数据模型（SQLite / GRDB Schema）

所有连接强制开启：`PRAGMA journal_mode = WAL; PRAGMA busy_timeout = 5000; PRAGMA foreign_keys = ON;`。

| 表名 | 核心字段 | 用途与约束 |
| --- | --- | --- |
| `accounts` | `id`, `google_sub` (UNIQUE, nullable), `email`, `alias`, `tags_json`, `notes`, `payments_country`, `play_country`, `is_verified`, `status`, `created_at`, `updated_at` | 账号主档案；手工未验证档案允许 `google_sub` 为空，OAuth 绑定后写入并去重 |
| `connections` | `id`, `account_id`, `provider` (`google_base`, `google_gcp`, `agy`), `granted_scopes_json`, `status`, `last_error_code`, `last_ok_at`, `updated_at` | 按功能模块独立维护增量授权状态；唯一约束 `(account_id, provider)` |
| `encrypted_credentials` | `connection_id` (PK/FK), `ciphertext_blob`, `nonce`, `key_version`, `access_token_expires_at`, `updated_at` | 仅存储 `AES.GCM` 加密后的 OAuth Token 密文；导出与日志严禁访问此表 |
| `subscriptions` | `id`, `payer_account_id`, `product`, `plan_name`, `channel`, `billing_cycle`, `regular_amount_minor`, `promo_amount_minor`, `promo_ends_at`, `currency`, `renewal_at`, `status`, `source`, `notes` | 订阅记录（原币种最小整数单位，如分/日元，不做跨币种换算） |
| `family_groups` | `id`, `external_id` (nullable), `manager_account_id`, `label`, `notes` | 家庭组主表 |
| `family_members` | `family_id`, `account_id`, `role` (`manager`/`member`), `status`, `joined_at` | 家庭成员映射 |
| `resource_pools` | `id`, `provider`, `resource_type` (`storage`/`ai_quota`/`billing`), `external_id`, `owner_account_id`, `sharing_scope`, `label` | 独立或共享资源池，用于全局去重统计 |
| `entitlements` | `id`, `account_id`, `subscription_id`, `pool_id`, `product`, `sharing_scope`, `confirmed_by_user` | 账号与产品权益及资源池关联 |
| `gcp_projects` | `project_number` (PK), `project_id` (UNIQUE), `display_name`, `billing_account_id`, `lifecycle_state`, `updated_at` | 全局去重的 GCP 项目表 |
| `gcp_billing_accounts` | `billing_account_id` (PK), `display_name`, `currency`, `open`, `bigquery_export_table` (nullable), `updated_at` | 全局去重的 GCP 结算账号表 |
| `gcp_resources` | `id`, `project_number`, `resource_type` (`vm`/`gpu`/`disk`/`static_ip`), `external_name`, `zone_or_region`, `status`, `attached_to`, `is_idle_candidate`, `observed_at` | 计算资源及闲置成本风险清单 |
| `gcp_credits` | `id`, `billing_account_id`, `label`, `original_amount_minor`, `remaining_amount_minor`, `currency`, `expires_at`, `scope_note`, `source`, `updated_at` | 免费试用与促销赠金台账 |
| `account_resources` | `account_id`, `resource_type`, `resource_id`, `access_role`, `last_seen_at` | 多账号访问同一资源的联合映射，主键 `(account_id, resource_type, resource_id)` |
| `metric_latest` | `account_id`, `resource_type`, `resource_id`, `metric_key`, `last_ok_value_json`, `unit`, `currency`, `last_ok_source`, `last_ok_at`, `last_sync_status`, `last_sync_at`, `last_error_code`, `sharing_scope`, `reset_at`, `expires_at` | **物化当前态表**：保留上次成功值并叠加最新同步/过期状态，仪表盘 `O(1)` 查询 |
| `metric_snapshots` | `id`, `account_id`, `resource_type`, `resource_id`, `metric_key`, `value_json`, `unit`, `currency`, `source`, `status`, `observed_at` | Append-only 历史快照流水，用于趋势图与审计 |
| `sync_runs` | `id`, `account_id`, `provider`, `trigger` (`manual`/`scheduled`/`startup`), `started_at`, `finished_at`, `status`, `error_code` | 同步执行日志 |
| `alert_rules` | `id`, `scope_type`, `resource_id`, `metric_key`, `condition_json`, `cooldown_seconds`, `enabled` | 提醒规则配置 |
| `alert_events` | `id`, `rule_id`, `event_key` (去重键), `title`, `body`, `severity`, `created_at`, `acknowledged_at` | 通知事件历史与冷却去重 |

关键数据规则：
- 时间统一存 ISO-8601 UTC / Unix Timestamp，UI 层按系统本地时区格式化展示。
- 金额统一存 `Int64` 最小货币单位（如 `1999` 表示 `$19.99`，`2900` 表示 `¥2,900`）；不同币种绝不相加。
- 刷新失败只更新 `metric_latest.last_sync_status` 与 `last_error_code`，**绝不覆写 `last_ok_value_json` 与 `last_ok_at`**，UI 自动展示“上次成功数据 + 陈旧/错误标记”。

---

## 7. 核心领域服务接口（取代原 Web REST API）

由于本应用为原生 macOS App，UI 直接通过本地 Swift 领域服务操作数据，无需暴露 HTTP 接口。所有模块均提供完整读写闭环（包括手工录入）：

| 服务模块 | 核心方法 | 说明 |
| --- | --- | --- |
| `AccountService` | `listAccounts`, `createManualAccount`, `updateAccountMetadata`, `mergeManualIntoVerified`, `deleteAccount(keepHistory:revokeRemote:)` | 账号 CRUD、手工档案合并与安全清理 |
| `OAuthService` | `startAuthorization(accountID:provider:)`, `buildAuthorizationURL(...)`, `handleLoopbackCallback(...)`, `validAccessToken(for:)`, `disconnect(accountID:provider:revokeRemote:)` | 系统浏览器 OAuth + PKCE + 自动刷新 + 防串号 `sub` 校验 |
| `SyncOrchestrator` (`actor`) | `syncAll()`, `syncAccount(id:)`, `syncProvider(accountID:provider:)`, `cancelAll()` | 有界并发（默认 2–3）、防重入、遵守 `Retry-After`、指数退避 |
| `ManualEntryService` | `upsertSubscription`, `deleteSubscription`, `upsertGCPCredit`, `upsertFamilyGroup`, `upsertFamilyMember`, `upsertResourcePool`, `recordManualMetric` | 支撑所有无公开 API 模块的完整手工录入与编辑 |
| `DashboardQueryService` | `fetchOverviewSummary()`, `fetchAccountRows(filter:sort:)`, `fetchMetricHistory(...)` | 基于 `metric_latest`、资源池去重规则与原币种分组输出视图模型 |
| `OfficialLinkRouter` | `url(for:accountEmail:)`, `openInDefaultBrowser(portal:email:)` | 构造带 `?authuser=<email>` 的官方跳转链接（白名单 `*.google.com`） |
| `AlertEngine` | `evaluateAllRules()`, `acknowledge(eventID:)`, `dispatchSystemNotification(...)` | 规则评估、冷却去重、启动补扫与 `UNUserNotificationCenter` 推送 |
| `ExportService` | `exportSanitizedJSON(to:)`, `exportCSV(to:)` | 导出脱敏备份与报表（显式排除 `encrypted_credentials` 表） |

---

## 8. 原生 macOS UI 与交互规划

采用标准 macOS 三栏/双栏 `NavigationSplitView` 管理后台风格：

```text
侧边栏导航 (Sidebar):
├── Overview        总览仪表盘、原币种订阅汇总、存储总览、异常提醒条
├── Accounts        多账号档案、OAuth 连接状态、快捷官方入口 (?authuser=)
├── Subscriptions   套餐、付款人/受益人、优惠到期日、原币种分组汇总（手工 CRUD）
├── Storage         独立/共享存储池、Drive 用量进度条、Swift Charts 历史趋势
├── Cloud (GCP)     去重项目列表、VM/盘/IP 清单、赠金台账、BigQuery 费用（V0.3）
├── Family          家庭组关系、共享池确认与去重（V0.4）
├── AI Quota (AGY)  [占位视图：待接入方案，支持后续插件化挂载]
└── Alerts          提醒事件流、已读确认、规则配置

辅助入口:
├── Settings (⌘,)   Google OAuth Client 配置、同步频率、通知静默时段、导出/备份
└── MenuBarExtra    可选菜单栏常驻图标：一键刷新、快速查看告警数与即将到期续费
```

交互与视觉规范：
- 高密度信息表设计，完整适配 macOS 明暗主题、字体缩放与原生快捷键（`⌘R` 刷新全部、`⌘N` 添加账号、`⌘F` 搜索、`⌘,` 设置）。
- 每项数据清晰展示来源徽章（`API` / `手工` / `页面`）与相对更新时间（如 `12 分钟前`）；对 `stale`、`auth_required`、`not_configured`、`unknown` 使用图标 + 明确中文标签，不只靠颜色区分。
- 账号行内置右键菜单与快捷操作栏：一键「用该账号打开 Google One / Payments / Drive / Families / GCP Console」（自动拼 `?authuser=<email>`）、「立即刷新」、「编辑备注」、「重新授权」。

---

## 9. 同步策略与安全规范

### 9.1 建议默认同步频率

| 模块 | 默认频率 | 说明 |
| --- | --- | --- |
| Drive 存储 | 每 6 小时 + 启动补扫 | 官方低频只读 API，几乎无配额压力 |
| GCP 资源（V0.3） | 每 1 小时（仅对已授权 GCP 的账号） | `aggregatedList` 低请求数扫描 |
| GCP 账单（V0.3） | 每 6 小时或每日 | BigQuery 账单有延迟，严格控频与控扫描量 |
| 订阅 / 家庭组 / 赠金 | 手动更新（或 V0.2 用户手动触发页面采集） | 消费级页面不后台静默抓爬 |
| AGY 额度 | 关闭（待后续方案） | 暂不轮询 |

调度规则：全局最大并发 2–3；同账号同 Provider 同步互斥不重叠；网络超时/5xx 指数退避；遇到 `401 / invalid_grant` 立即标记 `auth_required`、停止自动重试并发送系统通知。

### 9.2 安全要求

- **OAuth 2.0**：仅使用系统浏览器 + `PKCE (S256)` + `state` + 临时回环 `127.0.0.1` 监听（收到回调或超时 180 秒后立即销毁监听器）；支持用户自行在设置页填入自己的 Google Desktop OAuth `client_id` / `client_secret`（不将个人凭证硬编码进源码或 Git）。
- **凭证信封加密**：应用首次启动在 macOS Keychain 创建 1 把 256-bit 随机主密钥（`SecItemAdd`，`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`）；各账号 Token 经 `CryptoKit.AES.GCM` 加密后存入 `encrypted_credentials` 表。日志、崩溃堆栈、导出的 JSON/CSV 与 Git 仓库严禁出现任何 Token、密钥或授权码。
- **身份防串号**：对已有 `google_sub` 的账号重新授权时，若回调 `sub` 不一致直接拒绝落库并弹窗提示“你在浏览器中选择了另一个 Google 账号”。
- **官方链接安全**：快捷跳转路由仅允许白名单 `*.google.com` 域名，严禁注入任意 URL。
- **账号删除**：断开或删除账号时立即清除对应 `encrypted_credentials` 记录，提供一键调用 Google OAuth Revoke 端点（`https://oauth2.googleapis.com/revoke`）选项，历史快照保留或销毁由用户勾选决定。

---

## 10. 推荐项目目录（SwiftPM 原生结构）

```text
google_hub/
├── README.md
├── Google_Account_Hub_Development_Plan.md
├── Package.swift
├── .gitignore
├── docs/
│   ├── data-sources.md            # Phase 0 实测验证报告
│   └── oauth-setup.md             # 自建个人 Desktop OAuth Client (In Production) 图文步骤
├── Sources/
│   ├── GoogleAccountHubCore/      # 纯逻辑与数据层（可独立 swift test）
│   │   ├── Models/                # GRDB Records & Domain Structs
│   │   ├── Database/              # DatabaseManager, Migrations (WAL)
│   │   ├── Security/              # KeychainMasterKey, AES-GCM CredentialVault
│   │   ├── Auth/                  # OAuthManager, PKCE, LoopbackListener
│   │   ├── Adapters/
│   │   │   ├── ServiceAdapter.swift
│   │   │   ├── DriveAdapter.swift
│   │   │   ├── GCPAdapter.swift           # V0.3
│   │   │   └── AntigravityAdapterStub.swift # 占位槽位，等用户方案
│   │   ├── Services/              # SyncOrchestrator, ManualEntryService, AlertEngine, ExportService, OfficialLinkRouter
│   │   └── Fixtures/              # 虚构脱敏演示/测试数据
│   ├── GoogleAccountHubCLI/       # Phase 0 验证工具（独立验证双账号 OAuth + Drive about.get）
│   └── GoogleAccountHubApp/       # SwiftUI 原生 macOS 主应用
│       ├── GoogleAccountHubApp.swift
│       ├── State/                 # @Observable Stores
│       ├── Views/
│       │   ├── Overview/
│       │   ├── Accounts/
│       │   ├── Subscriptions/
│       │   ├── Storage/
│       │   ├── Cloud/
│       │   ├── Family/
│       │   ├── AIQuota/           # Placeholder
│       │   ├── Alerts/
│       │   └── Settings/
│       └── Resources/
│           └── Info.plist.template
├── Tests/
│   └── GoogleAccountHubCoreTests/ # 内存 GRDB + Mock URLProtocol 单元/集成测试
└── scripts/
    └── bundle_app.sh              # swift build + 组装 build/GoogleAccountHub.app + ad-hoc codesign
```

---

## 11. 开发里程碑

### Phase 0 — OAuth 与 Drive 实测验证（需人工配合建 OAuth Client）

- [ ] 编写 `docs/oauth-setup.md`：指导在个人 GCP 项目创建 `Desktop app` OAuth Client、启用 Drive API、并将 Consent Screen 设为 `In Production`（验证 Non-Sensitive Scope 下免审核且无 7 天过期）。
- [ ] 构建最小验证命令行工具 `GoogleAccountHubCLI`：实现系统浏览器 Loopback + PKCE 授权、`id_token.sub` 校验、以及使用 `drive.appdata`（次选 `drive.file`）调用 `drive/v3/about?fields=user,storageQuota`。
- [ ] 使用用户自己的 **2 个真实 Google 账号**（在同一浏览器混登环境中）依次授权并查询容量，验证不串号、能返回 `refresh_token`、且可正确刷新 `access_token`。
- [ ] 输出 `docs/data-sources.md` 记录实测响应结构与结论。

**退出条件：** 两个真实账号在混登浏览器下无串号完成授权；确认 `drive.appdata`（或 `drive.file`）可在 `In Production` 状态稳定返回 `storageQuota` 且拿到长期有效 `refresh_token`。

### V0.1 — 原生 macOS MVP（账号 + Drive + 手工资产闭环）

- [ ] 搭建 `Package.swift`（集成 `GRDB.swift`）、数据库迁移（WAL + `metric_latest` / `metric_snapshots` 分离）与信封加密 `CredentialVault`。
- [ ] 实现多账号档案管理、系统浏览器 OAuth + PKCE 绑定、账号重新授权与安全断开。
- [ ] 实现 `SyncOrchestrator`（有界并发、错误隔离、失败保留上次成功值）与 `DriveAdapter`。
- [ ] 实现原生 SwiftUI 界面：`Overview`、`Accounts`（含 `?authuser=<email>` 一键官方跳转）、`Storage`、`Subscriptions`（原币种手工录入与按币种分组汇总）、`AI Quota`（占位槽位）、`Alerts`、`Settings`。
- [ ] 提供 `scripts/bundle_app.sh` 组装可双击运行的 `GoogleAccountHub.app` 与脱敏导出功能。
- [ ] 补全核心层单元测试（内存 SQLite、防串号校验、失败不覆盖上次观测、导出脱敏检查）。

**退出条件：** 可双击运行原生 macOS App；至少 2 个真实账号独立刷新 Drive 容量；订阅可按原币种录入与汇总；点击任意官方快捷入口准确跳转到对应账号；任意单账号报错不阻塞其余账号；磁盘与导出文件无明文 Token。

### V0.2 — 订阅深化与可选页面采集

- [ ] 完善订阅优惠期到期提醒、年付月度折算与当月实际扣款双视图、账单历史记录。
- [ ] 完善 Google One 分类存储（Drive / Gmail / Photos）手工录入与历史趋势图（Swift Charts）。
- [ ] （可选）评估并原型化 Chrome MV3 扩展 + Native Messaging 宿主桥接，实现用户手动触发读取当前页可见订阅/地区/分项用量，并基于 DOM 活跃邮箱防串号。

### V0.3 — GCP 管理模块

- [ ] 按账号增量授权 GCP 只读 Scope，接入 `Cloud Resource Manager` 与 `Cloud Billing` REST API，实现多账号同项目/同结算账号全局去重。
- [ ] 接入 Compute Engine `aggregatedList`，列出 VM、GPU、磁盘与静态 IP，自动标记闲置未挂载盘与未绑定 IP。
- [ ] 支持用户配置 BigQuery Billing Export 表路径，实现带分区过滤 + `dryRun` + `maximumBytesBilled` 的安全只读消费查询。
- [ ] 实现 GCP 免费试用/促销赠金台账与到期前 7 天/1 天原生通知提醒。

### V0.4 — 家庭组与共享资源池去重

- [ ] 家庭组、管理员与成员视图及变更记录。
- [ ] 订阅付款人与受益人关联、共享存储池绑定与全局容量去重。
- [ ] 未确认共享关系显示 `unknown` 并在总览中明确提示，支持用户一键确认归池。

### V0.5 — 自动化、菜单栏常驻与备份

- [ ] 定时后台刷新、开机自启选项与 `MenuBarExtra` 菜单栏快速状态视图。
- [ ] 原生 `UNUserNotificationCenter` 提醒引擎完善（去重、冷却、静默时段、启动补扫）。
- [ ] 本地数据库一键安全备份与恢复指引。

### V0.6+ — AGY / AI 额度模块接入

- [ ] 根据用户后续提供的 AGY 数据源方案，实现 `AntigravityAdapter` 并挂载至预留的 UI 视图与提醒引擎。

---

## 12. 验收标准与测试用例

| 测试场景 | 预期结果 |
| --- | --- |
| 混登浏览器中依次授权 2 个 Google 账号 | 返回的 `google_sub`、邮箱与 Drive 容量严格对应，互不串号 |
| 重授权账号 A 时在浏览器误选了账号 B | 校验 `sub` 不一致，立即拒绝写入并提示选错账号，不污染账号 A |
| `In Production` + `drive.appdata` 授权 | 正常获取 `refresh_token` 与 `storageQuota`，无 Restricted 拦截、无 7 天强制过期 |
| 点击账号 B 的「打开 Google Payments」 | 通过 `?authuser=<B_email>` 在当前浏览器中直接打开账号 B 的付款页 |
| OAuth 撤销或失效 | 仅该账号标为 `auth_required` 并保留上次成功容量（标为 `stale`），其余账号正常 |
| Drive API 缺失 `limit` 字段 | 展示官方对应状态，不计算虚假百分比 |
| 多币种订阅（如 1 个 USD + 1 个 JPY） | 汇总卡按原币种分别显示，绝不相加 |
| 多个账号访问同一 GCP 项目 | 全局项目表按 `project_number` 去重，仅统计一次 |
| BigQuery 账单查询超出扫描上限 | `dryRun` / `maximumBytesBilled` 拦截并提示，不产生意外查询费用 |
| 重启 App 后查看账号与导出 JSON | 账号、历史快照完整保留；凭证正常从 Keychain 主密钥解密；日志与导出文件零明文 Token |

---

## 13. Coding Agent 分阶段执行指令

> 请分两轮执行，不要在尚未完成人工 OAuth 配置验证前一次性跳过 Phase 0。

### Prompt A — 执行 Phase 0（OAuth 与 Drive 实测验证）

```text
阅读 Google_Account_Hub_Development_Plan.md (v0.2)。
当前只需执行 Phase 0，不要急于开发完整 GUI：
1. 初始化 SwiftPM 工程骨架（Package.swift，目标 macOS 15+，Swift 6），创建 GoogleAccountHubCore 与 GoogleAccountHubCLI 两个 target。
2. 编写 docs/oauth-setup.md，给出清晰步骤让我在 GCP Console 创建 Desktop app OAuth Client、启用 Drive API、并将 Consent Screen 设为 In Production。
3. 在 GoogleAccountHubCLI 实现一个极简本地命令：
   - 使用系统默认浏览器 + PKCE (S256) + 临时 127.0.0.1 NWListener 完成 OAuth 授权（携带 prompt=select_account consent 与 access_type=offline）；
   - 请求 scope: openid email profile https://www.googleapis.com/auth/drive.appdata（支持 --scope 参数切换 drive.file 对照测试）；
   - 解析 id_token.sub 与 email，调用 Drive v3 about.get?fields=user,storageQuota 打印脱敏结果（不打印任何 Token），并验证 refresh_token 是否返回成功。
4. 完成后停下来等待我提供 OAuth Client 配置并实测两个真实账号。
```

### Prompt B — 执行 V0.1（原生 macOS SwiftUI MVP）

```text
Phase 0 已验证通过并记录于 docs/data-sources.md。现在按 Google_Account_Hub_Development_Plan.md (v0.2) 构建 V0.1 原生 macOS App MVP：
1. 在 GoogleAccountHubCore 接入 GRDB.swift，实现 SQLite WAL 迁移（含 accounts、connections、encrypted_credentials、subscriptions、resource_pools、metric_latest、metric_snapshots、sync_runs、alert_rules、alert_events）。
2. 实现 Keychain 主密钥 + CryptoKit AES.GCM 的 CredentialVault，确保磁盘、日志和导出绝无明文凭证。
3. 实现 OAuthService（复用 Phase 0 验证通过的 Scope 与 Loopback+PKCE 逻辑，严格校验 sub 防串号）、SyncOrchestrator（actor 隔离、并发 2-3、失败保留 metric_latest 上次成功值）与 DriveAdapter。
4. 实现 ManualEntryService 与 OfficialLinkRouter（自动拼接 ?authuser=<email> 跳转官方页面）。
5. 实现 GoogleAccountHubApp 原生 SwiftUI 界面（NavigationSplitView + Table + 明暗主题），覆盖 Overview、Accounts、Subscriptions（仅原币种分组汇总，不做汇率换算）、Storage、AI Quota（暂留未配置占位视图）、Alerts 与 Settings。
6. 编写 scripts/bundle_app.sh 生成带 Info.plist 与本地 ad-hoc 签名的 GoogleAccountHub.app，并编写核心单元测试（内存 GRDB + Mock URLProtocol）通过 swift test。
```

---

## 14. 待后续补充的决策项

- **AGY 模块方案**：待用户确定具体接入方式后再补写 `AntigravityAdapter` 规格与开发排期。
- **多币种统一折算**：当前明确不做；若未来需要，再以独立的 `fx_rates` 表与只读参考汇率源增量加入。
- **V0.2 浏览器辅助采集**：是否在纯手工维护订阅/Google One 分项之外引入 Chrome Native Messaging 扩展，可在 V0.1 上线体验后再决定。
- **未来分发签名**：个人本机运行使用 ad-hoc 签名即可；若未来需要跨机器分发或长期免系统提示，再考虑安装 Xcode 并配置 Apple Developer ID 签名与公证。
