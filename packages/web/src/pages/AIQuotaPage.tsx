import React from "react";
import type { DashboardSnapshot } from "@gahub/shared";
import { Plug, Sparkles } from "lucide-react";
import { AccountAvatar, Card } from "../components/SharedUI.js";

export function AIQuotaPage({ snapshot }: { snapshot: DashboardSnapshot }) {
  return (
    <div className="space-y-6">
      <div>
        <h2 className="text-base font-bold text-slate-900 dark:text-white">Google AI 套餐权益 & AGY 插件槽位</h2>
        <p className="text-xs text-slate-500">
          自动同步各账号的 Google AI Ultra / AI Pro 套餐等级、共享角色与 AI Credits；保留 AGY 独立 Adapter 插件槽位
        </p>
      </div>

      <div className="grid grid-cols-1 gap-4 md:grid-cols-2 xl:grid-cols-3">
        {snapshot.accountRows.map((row) => {
          const tier = row.account.aiPlanTier || "Free";
          const isUltra = /ultra/i.test(tier);
          const isPro = /pro|premium/i.test(tier);
          return (
            <Card key={row.id} className="space-y-3">
              <div className="flex items-center justify-between gap-2">
                <div className="flex min-w-0 items-center gap-2.5">
                  <AccountAvatar
                    name={row.account.alias || row.account.email}
                    seed={row.account.email || row.id}
                    avatarUrl={row.account.avatarUrl}
                    verified={row.account.isVerified}
                    size="sm"
                  />
                  <div className="min-w-0">
                    <p className="truncate text-xs font-semibold">{row.account.alias || row.account.email}</p>
                    <p className="truncate text-[11px] text-slate-400">{row.account.email}</p>
                  </div>
                </div>
                <span
                  className={`inline-flex items-center gap-1 rounded-full px-2.5 py-0.5 text-[11px] font-semibold ${
                    isUltra
                      ? "bg-purple-500/15 text-purple-600 dark:text-purple-400"
                      : isPro
                      ? "bg-indigo-500/15 text-indigo-600 dark:text-indigo-400"
                      : "bg-slate-100 text-slate-500 dark:bg-slate-800"
                  }`}
                >
                  <Sparkles className="h-3 w-3" />
                  {tier}
                </span>
              </div>
              <div className="space-y-1 rounded-xl bg-slate-50 p-3 text-xs dark:bg-slate-800/50">
                <div className="flex justify-between">
                  <span className="text-slate-500">权益角色</span>
                  <span className="font-medium">
                    {row.account.aiPlanRole === "payer"
                      ? "实际付款人"
                      : row.account.aiPlanRole === "shared"
                      ? "家庭组共享受益"
                      : row.account.aiPlanRole === "free"
                      ? "免费账号"
                      : "未知"}
                  </span>
                </div>
                <div className="flex justify-between">
                  <span className="text-slate-500">AI Credits / 说明</span>
                  <span className="font-medium text-slate-700 dark:text-slate-200">
                    {row.account.aiCreditsInfo || "—"}
                  </span>
                </div>
                <div className="flex justify-between">
                  <span className="text-slate-500">AGY 插件额度</span>
                  <span className="text-slate-400">待配置方案</span>
                </div>
              </div>
            </Card>
          );
        })}
      </div>

      <Card className="flex items-start gap-3 border-dashed">
        <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl bg-indigo-500/10 text-indigo-500">
          <Plug className="h-4 w-4" />
        </div>
        <div className="text-xs leading-relaxed text-slate-600 dark:text-slate-400">
          <p className="font-semibold text-slate-900 dark:text-white">AGY / 第三方 AI 模型额度 Adapter 槽位已就绪</p>
          <p className="mt-1">
            当前架构保留了标准 `AIQuotaAdapter` 协议与 `metric_latest` 指标表，后续确定具体额度数据源方案后可直接热插拔接入，无需改动账务与存储表结构。
          </p>
        </div>
      </Card>
    </div>
  );
}
