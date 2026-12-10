import React, { useState } from "react";
import type { DashboardSnapshot } from "@gahub/shared";
import { Bell, CheckCheck, RefreshCw } from "lucide-react";
import { Card, formatRelativeTime, SeverityBadge } from "../components/SharedUI.js";
import { api } from "../lib/api.js";

export function AlertsPage({
  snapshot,
  onToast,
}: {
  snapshot: DashboardSnapshot;
  onToast: (level: "info" | "success" | "warning" | "error", msg: string) => void;
}) {
  const [unreadOnly, setUnreadOnly] = useState(false);

  const list = unreadOnly ? snapshot.alerts.filter((a) => !a.acknowledgedAt) : snapshot.alerts;

  const handleEvaluate = async () => {
    const res = await api.evaluateAlerts();
    onToast("info", res.createdCount > 0 ? `扫描完成，新增 ${res.createdCount} 条提醒` : "检查完成，无新增提醒");
  };

  return (
    <div className="space-y-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-base font-bold text-slate-900 dark:text-white">提醒中心</h2>
          <p className="text-xs text-slate-500">自动监控续费、优惠到期、GCP 赠金到期、存储超 80%/90%、闲置云资源与会话失效</p>
        </div>
        <div className="flex items-center gap-2">
          <label className="inline-flex cursor-pointer items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium dark:border-slate-700 dark:bg-slate-900">
            <input type="checkbox" checked={unreadOnly} onChange={(e) => setUnreadOnly(e.target.checked)} />
            仅看未读
          </label>
          <button
            type="button"
            onClick={handleEvaluate}
            className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium hover:bg-slate-50 dark:border-slate-700 dark:bg-slate-900"
          >
            <RefreshCw className="h-3.5 w-3.5" />
            立即检查
          </button>
          <button
            type="button"
            disabled={snapshot.summary.unacknowledgedAlertCount === 0}
            onClick={() => api.ackAllAlerts()}
            className="inline-flex items-center gap-1.5 rounded-lg bg-slate-900 px-3 py-1.5 text-xs font-semibold text-white disabled:opacity-40 dark:bg-white dark:text-slate-900"
          >
            <CheckCheck className="h-3.5 w-3.5" />
            全部已读
          </button>
        </div>
      </div>

      {list.length === 0 ? (
        <Card className="py-16 text-center">
          <Bell className="mx-auto h-10 w-10 text-slate-300 dark:text-slate-600" />
          <p className="mt-3 text-sm font-medium text-slate-500">
            {unreadOnly ? "暂无未读提醒" : "暂无提醒记录"}
          </p>
        </Card>
      ) : (
        <Card className="p-0 overflow-hidden divide-y divide-slate-100 dark:divide-slate-800">
          {list.map((a) => (
            <div
              key={a.id}
              className={`flex items-center justify-between gap-4 px-5 py-3.5 transition ${
                a.acknowledgedAt ? "opacity-55" : ""
              }`}
            >
              <div className="flex min-w-0 items-start gap-3">
                <SeverityBadge severity={a.severity} />
                <div className="min-w-0">
                  <p className="text-xs font-semibold text-slate-900 dark:text-white">{a.title}</p>
                  <p className="mt-0.5 text-xs text-slate-500">{a.body}</p>
                </div>
              </div>
              <div className="flex shrink-0 items-center gap-3">
                <span className="text-[11px] text-slate-400">{formatRelativeTime(a.createdAt)}</span>
                {!a.acknowledgedAt && (
                  <button
                    type="button"
                    onClick={() => api.ackAlert(a.id)}
                    className="rounded-lg border border-slate-200 px-2.5 py-1 text-xs font-medium hover:bg-slate-50 dark:border-slate-700 dark:hover:bg-slate-800"
                  >
                    已读
                  </button>
                )}
              </div>
            </div>
          ))}
        </Card>
      )}
    </div>
  );
}
