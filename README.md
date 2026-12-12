# Google Account Hub（v1.0 跨平台 WebUI 版）

跨平台（macOS / Linux / Windows）、本地优先、只读监控的 **Google 多账号资源管理控制台**。

## 核心架构升级（v1.0）

- **彻底告别 Chrome 开发者扩展与静态 HTML 抓取**：采用「**1 账号 = 1 独立隔离正版 Chrome Profile + 无头后台 CDP/Playwright 双层采集**」，物理防串号、不碰日常浏览器 Cookie、完整执行 Google SPA 与嵌入 iframe。
- **登录一次，后续无感知全量同步**：
  - **桌面端（macOS / Windows / Linux 桌面）** 启动本机 Chrome，支持 Passkey 和双重验证。登录完成后立即复用会话并行采集已接入的模块。
  - **无头服务器（Linux / NAS / Docker，无 `DISPLAY`）**：WebUI 内置实时安全登录视口（CDP Screencast over WebSocket），登录完成自动关闭视口并在同一热会话实例上立即完成全量采集。
- **自动同步的账号信息**
  1. 账号身份与会话健康度（`WIZ_global_data` 强校验）
  2. Drive & Google One 细分类存储（Drive / Gmail / Google Photos / 家庭成员各自占用）
  3. Google AI Ultra / AI Pro 套餐等级、付款人/共享角色与 AI Credits 说明
  4. 全渠道订阅（Google Payments + Google Play + YouTube 会员），按原币种分组统计，区分优惠期与常规价
  5. 付款资料地区 (`payments_country`) 与 Google Play 地区 (`play_country`) 双维护
  6. Google 家庭组管理员/成员目录，自动关联 Hub 账号并自动创建共享存储池去重
  7. GCP 项目、结算账号、免费试用/促销赠金余额与到期倒计时（支持控制台无头采集 + 可选官方 REST API 扫描 VM/GPU/盘/IP 闲置风险）
- [AGY 额度展示与自动同步](docs/ai-quota-sync.md)（方案与评审，桌面 App / IDE 数据源待验证）
- **本地安全与隐私**：SQLite WAL 存储、AES-256-GCM 信封加密凭证库、默认仅监听 `127.0.0.1` + Origin 防护、脱敏 JSON/CSV 一键导出、删除账号一键彻底销毁隔离 Chrome Profile。

## 快速开始

环境要求：**Node.js >= 22.5** + 本机已安装 **Google Chrome**（或 Chromium / Edge / Brave，也可通过 `GAHUB_CHROME_PATH` 指定路径）。

```bash
# 1. 安装依赖
npm install

# 2. 开发模式启动（后端 :47820 + Vite 热更新前端 :5173）
npm run dev

# 或：编译生产包并由单进程直接托管 WebUI（http://127.0.0.1:47820）
npm run build
npm start
```

### 运行测试与无头 Chrome CDP 探针

```bash
# 全量单元测试 + API 集成测试
npm test

# 探测本机跨平台浏览器环境与无头 Chrome CDP 能力
npm run probe
```

## 目录结构

- `packages/shared/`：前后端共享领域类型、原币种与 Google One 1024 进制格式化器、白名单官方直达路由。
- `packages/server/`：Node.js 22 后端（SQLite WAL、AES-256-GCM Vault、隔离 Chrome 登录与无头 CDP 控制器、9 路双层 Google 提取器、可选 Drive/GCP 官方 API、提醒引擎与 SSE/WebSocket 接口）。
- `packages/web/`：React 19 + Vite + Tailwind CSS + Recharts 跨平台 WebUI 控制台。
- `docs/`：数据源可行性记录与可选 OAuth 客户端配置指引。
