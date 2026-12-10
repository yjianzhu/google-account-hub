# Google Account Hub — 跨平台 WebUI 多账号资源管理平台开发规划（v1.0）

> 版本：v1.0（Cross-Platform WebUI 版）· 2026-12-10  
> 变更说明（相对 v0.2/v0.4）：放弃失效的 Chrome MV3 扩展静态 HTML 抓取与 macOS 单平台 SwiftUI 绑定，全面重构为跨平台全栈 TypeScript（Node.js 22 + Fastify + SQLite WAL + React 19 / Vite WebUI），采用「单账号隔离正版 Chrome Profile + 无头 CDP/Playwright 双层提取 + 可选官方 API」双轨引擎，实现登录后真正无感知自动获取全部账号信息。

---

## 1. 架构核心原则

1. **跨平台 & 本地优先**：一套代码无缝运行于 macOS / Linux / Windows，默认仅绑定 `127.0.0.1:47820`，凭证经 AES-256-GCM 信封加密存本地 SQLite WAL。
2. **物理隔离防串号**：`1 账号 = 1 独立隔离目录 (~/.local/share/google-account-hub/profiles/<id> 或 macOS/Windows 等效数据目录)`，彻底消除 `/u/0` `/u/1` 混登串号，不读取用户日常浏览器 Cookie。
3. **双登录模式自适应**：
   - 桌面环境：启动 100% 纯净无修饰正版 Chrome 完成一次登录（支持 Passkey / 2FA），结束后立即进入热会话窗口全量无头首扫；
   - 无头服务器（无 `DISPLAY`）：WebUI 提供实时 CDP Screencast 安全登录视口，登录成功后自动关闭视口并复用同一热会话实例完成全量采集。
4. **双层结构化提取 + 失败保底**：
   - Layer 1：`WIZ_global_data` 精确校验邮箱、`AF_initDataCallback` 载荷与白名单同源 JSON 响应；
   - Layer 2：等待 SPA 水合及嵌入 iframe 渲染后的中英双语语义文本解析；
   - 任何模块遇到验证或异常时**绝不覆写 `metric_latest.last_ok_value_json`**，仅标记状态并保留上次有效值。
5. **严格账务与资源去重**：
   - 所有订阅与赠金按原币种（ISO 4217）最小整数单位存储，绝不跨币种相加；
   - 家庭共享存储自动创建/归并 `resource_pools` 去重；
   - 多账号可见的同一 GCP 项目 / 结算账号按 `project_number` / `billing_account_id` 全局去重。

## 2. 技术栈与模块划分

- `packages/shared`：领域类型、原币种/Google One 1024 进制格式化器、官方链接白名单路由器。
- `packages/server`：
  - `db/database.ts`：Node 22 原生 `node:sqlite`（WAL + 外键 + 21 张业务表，零 C++ 本地编译依赖）。
  - `security/vault.ts`：AES-256-GCM 信封加密（`0600` 本地主密钥隔离）。
  - `browser/`：`chrome-locator.ts`、`profile-manager.ts`、`chrome-launcher.ts`、`login-coordinator.ts`。
  - `extractors/`：`text-parsers.ts`、`page-collector.ts`（9 路提取器：身份 / Google One 存储与 AI 套餐 / Payments 订阅 / Payments 地区 / Play 订阅 / Play 地区 / YouTube / Family / GCP Console）。
  - `services/`：`reconciler.ts`、`sync-orchestrator.ts`、`oauth-service.ts`（可选 Drive API v3 + GCP REST API `aggregatedList`）、`dashboard-query.ts`、`alert-engine.ts`、`manual-entry.ts`、`export-service.ts`、`demo-fixtures.ts`。
- `packages/web`：React 19 + Vite + Tailwind CSS v4 + Recharts + Lucide，完整实现总览、账号、存储、订阅、云资源 GCP、家庭组、AI 额度、提醒中心、设置 9 大视图 + 远程登录画布弹窗 + SSE 实时进度卡片 + 右侧详情抽屉。
