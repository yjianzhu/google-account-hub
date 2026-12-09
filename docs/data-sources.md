# 数据源可行性与 Phase 0 实测验证记录

> 状态：**待执行真实双账号联调**（工具已就绪，请按 [oauth-setup.md](oauth-setup.md) 配置个人 OAuth Client 后运行 `gahub-phase0` 并回填结果）  
> 最后更新：2026-12-09

---

## 1. 数据源可行性总表（v0.2 原生 macOS 版）

| 模块 | 目标数据 | 计划数据源 | 权限 / 前置条件 | 自动化程度 | 当前状态 |
| --- | --- | --- | --- | --- | --- |
| 账号身份 | `sub`、邮箱、显示名 | Google OAuth 2.0 + OIDC `userinfo` | `openid email profile`（Non-Sensitive） | 全自动 | 待实测 |
| Drive 存储容量 | 总上限、总用量、Drive 用量、回收站用量 | Drive API v3 `about.get?fields=user,storageQuota` | 优先 `drive.appdata`，次选 `drive.file`（均为 Non-Sensitive） | 全自动 | 待实测 |
| Google One 分类容量 | Gmail / Google Photos 分项 | V0.1 手工录入 + `?authuser=` 跳转；V0.2 可选 Chrome Native Messaging | 无官方公开 API | 手工 / 半自动 | 降级方案确定 |
| 订阅与付款地区 | 套餐、周期、原币种金额、优惠到期、付款/Play 地区 | V0.1 手工录入 + `?authuser=` 跳转；V0.2 可选扩展提取 | 无统一公开 API（Apple 等渠道不可从 Google 获取） | 手工 / 半自动 | 降级方案确定 |
| GCP 项目与结算 | 项目清单、结算账号关联 | Cloud Resource Manager + Cloud Billing REST API | 按账号增量授权只读 Scope | 全自动（V0.3） | 待 V0.3 接入 |
| GCP 计算资源 | VM、GPU、磁盘、静态 IP、闲置检查 | Compute Engine REST `aggregatedList` | `compute.readonly`，跳过未启用 Compute API 的项目 | 全自动（V0.3） | 待 V0.3 接入 |
| GCP 实际消费 | 当月/历史费用 | 已配置的 BigQuery Billing Export 表 | `bigquery.readonly` + 强制分区过滤 + `dryRun` + `maximumBytesBilled` | 半自动（V0.3） | 待 V0.3 接入 |
| GCP 促销赠金 | 原始金额、剩余金额、到期日 | 手工录入（Console Credits 无稳定公开余额 API） | 无公开余额 API | 手工 | 降级方案确定 |
| 家庭组与共享池 | 管理员、成员、共享存储/订阅归属 | 手工维护 + `?authuser=` 跳转 | 无公开 API；不信任 `/u/N` 序号 | 手工 / 半自动 | 降级方案确定 |
| AGY / AI 额度 | 模型额度与重置时间 | **暂缓（预留 `ServiceAdapter` 槽位，待用户提供方案）** | N/A | 暂缓 | 搁置 |

---

## 2. Phase 0 实测记录模板（运行 `gahub-phase0` 后填写）

### 2.1 OAuth 应用配置

- OAuth Client 类型：`Desktop app` (`installed`)
- OAuth Consent Screen 状态：`[ ] Testing` / `[ ] In Production (未提交验证)`
- 实测最终选用的 Drive Scope：`[ ] drive.appdata` / `[ ] drive.file`
- 是否遇到 Google “Unverified App” 或 “This app is blocked” 提示：_待填写_

### 2.2 双账号实测核验（同一浏览器混登环境）

| 检查项 | 账号 #1 | 账号 #2 | 备注 |
| --- | --- | --- | --- |
| 浏览器内选号是否顺畅（免重新输密码） | 待测 | 待测 | `prompt=select_account consent` |
| 返回 `sub` 指纹独立不串号 | 待测 | 待测 | 由 CLI Anti-Mix-Up Audit 校验 |
| `refresh_token` 是否成功返回 | 待测 | 待测 | `access_type=offline` |
| `refresh_token` 换新 `access_token` 复测 `about.get` | 待测 | 待测 | `--test-refresh` |
| `storageQuota.limit` 是否返回 | 待测 | 待测 | 若缺失按 `nil` 处理 |
| `storageQuota.usage` / `usageInDrive` / `usageInDriveTrash` | 待测 | 待测 | 核对与 Google One 页面口径差异 |
| `?authuser=<email>` 官方页面跳转是否落到正确账号 | 待测 | 待测 | 测试 Google One / Payments |

### 2.3 Phase 0 退出条件确认

- [ ] 两个真实账号独立完成 OAuth 授权与 Drive `about.get` 只读查询，确认不串号。
- [ ] 确认 Non-Sensitive Scope（`drive.appdata` 或 `drive.file`）在 `In Production` 模式下可用且正常返回可刷新 `refresh_token`。
- [ ] 全过程无任何明文 Token 写入文件、日志或终端输出。
