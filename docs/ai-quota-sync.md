# AGY 额度展示与自动同步

2026-12-12 · 方案与 Gemini 评审合并稿 · 数据源待验证，尚未接入

**下次从验证桌面端数据源开始。** 目标是在现有账号卡片中自动展示 Antigravity 桌面 App 或 IDE 的额度。只有读数能可靠归属到账号，才接入 Hub。首版不要求用户安装 CLI、切换账号或手工录入。

## 在账号卡片里看剩余额度

在「AI 额度」页按模型组展示剩余值、本地重置时间和最后更新时间。以下为示例。

| AGY · 10 分钟前更新 | 5 小时剩余 | 每周剩余 |
| --- | --- | --- |
| Gemini | 85% · 16:30 重置 | 62% · 周一 10:00 重置 |
| Claude / GPT | 23% · 15:20 重置 | 41% · 周四 18:00 重置 |

没有读数的账号不显示空表。所有账号都没有数据时，页面只提示一次「暂未获取 AGY 额度，可在 Antigravity 的设置 → 模型中查看」。Google One 积分独立展示，不折算成模型额度。

## 数据源评审

| 途径 | 结论 |
| --- | --- |
| 桌面 App / IDE | [官方设置](https://antigravity.google/docs/settings/)可查看额度。尚未确认是否有供第三方读取、带账号标识的只读导出或独立本地快照。优先验证这一点 |
| 独立云端查询 | [Google 的只读额度答复](https://discuss.ai.google.dev/t/is-there-a-supported-read-only-quota-api-for-antigravity-personal-accounts/203171)说明个人账号没有公开额度 API 或 OAuth 授权范围。[服务条款第 6 条](https://antigravity.google/terms/)限制第三方直接使用 AGY 凭证，违规可能暂停 AGY 访问。排除该方案 |
| 内部语言服务 | [官方项目答复](https://github.com/google-antigravity/antigravity-cli/issues/2053)明确不建议第三方调用内部语言服务或读取凭证文件。Hub 不读取钥匙串、令牌或私有接口 |
| 官方 CLI | [`statusLine`](https://antigravity.google/docs/cli/statusline/) 只在交互式 CLI 中提供邮箱和额度。[CodexBar](https://github.com/steipete/CodexBar/blob/main/docs/antigravity.md) 也指出 `agy usage --json` 不能可靠确认账号。首版不启动子进程，不轮询，不做版本分支 |

## 恢复开发时的检查清单

1. [ ] 先查桌面 App 和 IDE 是否提供受支持的只读来源。若存在，取脱敏样本，对照客户端确认账号标识、模型组、窗口、剩余值、重置时间和采集时间。未确认前不建采集服务或后台任务。
2. [ ] 用两个账号交替验证。只接受唯一匹配的已验证非演示账号。按完整邮箱匹配时仅去首尾空格并转小写。缺失、重名或冲突时跳过，不能靠当前选中的卡片猜测。若只提供活跃账号的额度，其余账号保留原读数和时间。
3. [ ] 在 [共享类型](../packages/shared/src/types.ts) 中按窗口表达额度。每个账号在现有 `metric_latest` 中保存一份 `agy.quota`，复用现有快照刷新[账号卡片](../packages/web/src/pages/AIQuotaPage.tsx)。首版不新增表、历史趋势或提醒。
4. [ ] 检查 [reconciler.ts](../packages/server/src/services/reconciler.ts) 中的 `markSessionStatus` 和 `reconcileWebBundle`。Chrome 失效时只更新所属指标，特别要测试 `last_ok_source` 为空的 AGY 记录。AGY 失败不能触发整号重验。

### 额度验收规则

- 按来源给出的窗口 ID 区分模型组及周期。保留未知 ID，不跨组平均。百分比取 `remainingFraction`，计数取 `remainingAmount`。有效零值如实显示，缺失或非法值用「—」。
- `disabled` 优先于数值。周额度已耗尽且 5 小时窗口停用时，即使返回 99% 也显示「暂停」。见 [T3 Code 的实际案例](https://github.com/pingdotgg/t3code/issues/48279)。
- 每个窗口独立记录 `observedAt` 和 `resetAt`。过重置点显示「待更新」，不能自动补满。无重置时间时保留采集时间，不设 30 分钟硬过期。
- 重复、乱序或失败的报告不得覆盖有效值。部分缺项保留原值、原时间并注明上次读数，不能把旧值标成刚更新。

## 评审保留的备选方向

- **Google One AI Credits**　评审建议优先验证多账号积分余额。这是独立需求。后续可用 [probe.ts](../packages/server/src/cli/probe.ts) 先检查现有设置和存储页面，再核对[积分活动页](https://one.google.com/ai/activity)。仅采信明确的余额，区分个人和家庭共享，避免把同一家庭的可见余额重复相加。
- **交互式 CLI**　若以后需要，评审建议让状态行回调只裁剪邮箱、套餐、版本、额度和时间，非空时原子写入私有目录下的 `agy-inbox/<邮箱摘要>.json`。Hub 启动时读取并监听变化，集中完成身份核验、去重与合并。无需逐账号绑定表、脚本端合并或定时扫盘。
