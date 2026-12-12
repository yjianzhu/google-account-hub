# 数据源可行性与 Phase 0 实测验证记录

> 状态：**Phase 0 已通过真实双账号联调验收**（2026-12-09）  
> 结论：`Desktop app` + `In Production` + Non-Sensitive Scope **`https://www.googleapis.com/auth/drive.file`** 在同一浏览器混登环境下完美通过双账号防串号授权、Refresh Token 签发、刷新复查与真实 Drive 存储容量读取。

---

## 1. 数据源可行性总表（v0.2 原生 macOS 版）

| 模块 | 目标数据 | 计划数据源 | 权限 / 前置条件 | 自动化程度 | 当前状态 |
| --- | --- | --- | --- | --- | --- |
| 账号身份 | `sub`、邮箱、显示名 | Google OAuth 2.0 + OIDC `userinfo` | `openid email profile`（Non-Sensitive） | 全自动 | **已实测通过** |
| Drive 存储容量 | 总上限、总用量、Drive 用量、回收站用量、推算非 Drive 用量（Gmail+Photos） | Drive API v3 `about.get?fields=user,storageQuota` | **`drive.file`（Non-Sensitive）**；实测 `drive.appdata` 对 `about.get` 返回 403 | 全自动 | **已实测通过** |
| Google One 细分类容量 | Gmail / Photos 各自精确拆项 | V0.1 展示官方 `usage - usageInDrive` 推算非 Drive 占用 + 手工录入 + `?authuser=` 跳转；V0.2 可选扩展 | 无官方公开分项 API | 半自动 / 手工 | 方案确定 |
| 订阅与付款地区 | 套餐、周期、原币种金额、优惠到期、付款/Play 地区 | V0.1 手工录入 + `?authuser=` 跳转；V0.2 可选扩展 | 无统一公开 API | 手工 / 半自动 | 方案确定 |
| GCP 项目与结算 | 项目清单、结算账号关联 | Cloud Resource Manager + Cloud Billing REST API | 按账号增量授权只读 Scope | 全自动（V0.3） | 待 V0.3 接入 |
| GCP 计算资源 | VM、GPU、磁盘、静态 IP、闲置检查 | Compute Engine REST `aggregatedList` | `compute.readonly`，跳过未启用 Compute API 的项目 | 全自动（V0.3） | 待 V0.3 接入 |
| GCP 实际消费 | 当月/历史费用 | 已配置的 BigQuery Billing Export 表 | `bigquery.readonly` + 强制分区过滤 + `dryRun` + `maximumBytesBilled` | 半自动（V0.3） | 待 V0.3 接入 |
| GCP 促销赠金 | 原始金额、剩余金额、到期日 | 手工录入（Console Credits 无稳定公开余额 API） | 无公开余额 API | 手工 | 方案确定 |
| 家庭组与共享池 | 管理员、成员、共享存储/订阅归属 | 手工维护 + `?authuser=` 跳转 | 无公开 API；不信任 `/u/N` 序号 | 手工 / 半自动 | 方案确定 |
| [AGY 额度](ai-quota-sync.md) | 各模型组 5 小时和每周剩余额度、重置时间 | Antigravity 桌面 App / IDE | 需能核对账号归属的只读数据源 | 仅自动同步 | 数据源待验证，尚未接入 |

---

## 2. Phase 0 实测记录（2026-12-09 真实执行结果，已脱敏）

### 2.1 OAuth 应用配置与关键发现

- **GCP 宿主项目**：`youtubeapi-306307`（已启用 `drive.googleapis.com`）
- **OAuth Client 类型**：`Desktop app` (`installed`) — `GoogleAccountHub-macOS`
- **OAuth Consent Screen 状态**：`External` + **`In Production`（未提交 CASA/品牌审核）**
- **Scope 对照实测结论**：
  - `https://www.googleapis.com/auth/drive.appdata`（Non-Sensitive）：OAuth 授权成功，但调用 `drive/v3/about?fields=user(...),storageQuota` 返回 **`HTTP 403 insufficientPermissions`**，**不可用于容量监控**。
  - **`https://www.googleapis.com/auth/drive.file`（Non-Sensitive）**：OAuth 授权成功（无 Restricted 拦截），`drive/v3/about` **返回完整 `user` 与 `storageQuota`**，且签发了长期可刷新的 `refresh_token`。**正式锁定为 V0.1 默认 Drive Scope！**
- **容量单位关键发现**：
  - 账号 #1 `limit = 32,985,348,833,280` 字节 = 精确 `30 × 1024⁴`（对应 30 TB 套餐）；
  - 账号 #2 `limit = 21,990,232,555,520` 字节 = 精确 `20 × 1024⁴`（对应 20 TB 套餐）。
  - 结论：Google Drive API `storageQuota` 实际以 **1024 进制**表达套餐上限，但在 Google One 页面标注为 `GB / TB`。V0.1 UI 使用 `ByteFormatter.formatGoogleOne` 按 1024 进制显示 `20 TB` / `30 TB` / `28.09 GB` 以与 Google One 保持完全一致。

### 2.2 双账号实测核验（同一浏览器混登环境）

| 检查项 | 账号 #1（`yjianzhucuhk@gmail.com`） | 账号 #2（`yjianzhu1997@gmail.com`） | 结论 |
| --- | --- | --- | --- |
| 浏览器内选号与 `login_hint` | 通过（免输密码） | 通过（免输密码） | 正常 |
| Google `sub` 脱敏指纹 | `1038…0574` (`sha256:1bb6bf170d5a`) | `1168…3526` (`sha256:ef853c3dbfb1`) | 完全独立，无串号 |
| 重复选同一账号防串号预警 | 实测触发 `WARN: Duplicate Google 'sub' detected` | — | 防串号审计生效 |
| `refresh_token` 签发 | **YES**（已脱敏） | **YES**（已脱敏） | 正常 |
| `refresh_token` 换新 `access_token` 复测 `about.get` | **YES** | **YES** | 刷新闭环验证通过 |
| `storageQuota.limit` | `32,985,348,833,280` B（`30 TB`） | `21,990,232,555,520` B（`20 TB`） | 精准匹配真实套餐 |
| `storageQuota.usage` / `usageInDrive` | `5.01 MB` / `0.65 MB` (`0.00%`) | `28.09 GB` / `473.00 MB` (`0.14%`) | 含非 Drive 占用可推算 |

### 2.3 Phase 0 退出条件确认

- [x] 两个独立真实账号完成 OAuth 授权与 Drive `about.get` 只读查询，确认 `sub` 独立且不串号。
- [x] 确认 Non-Sensitive Scope **`drive.file`** 在 **`In Production`** 模式下可用、无 Restricted 拦截、且成功验证 `refresh_token` 刷新复查。
- [x] 全过程无任何明文 Token 写入文件、日志、Git 或终端输出；`local/` 目录已加入 `.gitignore`。

---

## 3. v1.0 跨平台无头 Chrome CDP 引擎实测记录（2026-12-10）

- **测试环境**：Linux x86_64 · Node.js `v22.17.0` · `/usr/bin/google-chrome` (`152.0.7977.64`) · 无图形界面（`DISPLAY` 未设置）。
- **验证结论**：
  - 独立 `--user-data-dir` + `--headless=new --remote-debugging-port=0` 配合 `playwright-core.connectOverCDP` 启动、连接、读取 `window.WIZ_global_data`、捕获 CDP `Page.screencastFrame` 视频流以及退出释放进程全部实测通过，退出码 `0`，无残留僵尸 Chrome 进程。
  - 桌面有图形界面时，登录阶段采用 100% 纯净无调试参数的正版 Chrome（`launchStockDesktopChrome`），彻底避免 `HeadlessChrome` / `webdriver` 标识；无头服务器自动切换至 WebUI 实时安全视口（CDP Screencast over WebSocket），登录完成后直接复用同一热会话实例（`recent_auth` 窗口）完成 9 路并发采集。
