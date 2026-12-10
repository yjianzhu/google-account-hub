import React from "react";
import type { SyncJobProgress, SyncModuleStatus } from "@gahub/shared";
import { AlertTriangle, CheckCircle2, Circle, Loader2, MinusCircle, X, XCircle } from "lucide-react";

function ModuleIcon({ status }: { status: SyncModuleStatus }) {
  switch (status) {
    case "running":
      return <Loader2 className="h-3.5 w-3.5 animate-spin text-blue-500" />;
    case "ok":
      return <CheckCircle2 className="h-3.5 w-3.5 text-emerald-500" />;
    case "empty":
      return <MinusCircle className="h-3.5 w-3.5 text-slate-400" />;
    case "auth_required":
      return <AlertTriangle className="h-3.5 w-3.5 text-amber-500" />;
    case "error":
      return <XCircle className="h-3.5 w-3.5 text-rose-500" />;
    default:
      return <Circle className="h-3.5 w-3.5 text-slate-300 dark:text-slate-600" />;
  }
}

export function SyncProgressTray({
  jobs,
  onDismiss,
}: {
  jobs: SyncJobProgress[];
  onDismiss: (jobId: string) => void;
}) {
  if (jobs.length === 0) return null;

  return (
    <div className="fixed bottom-4 right-4 z-40 flex w-96 max-w-[calc(100vw-2rem)] flex-col gap-2.5">
      {jobs.map((job) => {
        const completed = job.modules.filter((m) => !["pending", "running"].includes(m.status)).length;
        const pct = job.modules.length > 0 ? Math.round((completed / job.modules.length) * 100) : 0;
        return (
          <div
            key={job.jobId}
            className="overflow-hidden rounded-2xl border border-slate-200 bg-white/95 shadow-xl backdrop-blur-md dark:border-slate-700 dark:bg-slate-900/95"
          >
            <div className="flex items-center justify-between border-b border-slate-100 px-4 py-3 dark:border-slate-800">
              <div className="min-w-0">
                <div className="flex items-center gap-2">
                  {!job.done ? (
                    <Loader2 className="h-3.5 w-3.5 animate-spin text-blue-500" />
                  ) : (
                    <CheckCircle2 className="h-3.5 w-3.5 text-emerald-500" />
                  )}
                  <span className="truncate text-xs font-semibold text-slate-900 dark:text-white">
                    {job.accountAlias || job.accountEmail}
                  </span>
                </div>
                <p className="mt-0.5 text-[11px] text-slate-400">
                  {job.done ? "后台无感知同步已完成" : `正在后台无感知采集全部模块 (${pct}%)`}
                </p>
              </div>
              <button
                type="button"
                onClick={() => onDismiss(job.jobId)}
                className="rounded-lg p-1 text-slate-400 hover:bg-slate-100 hover:text-slate-600 dark:hover:bg-slate-800"
              >
                <X className="h-3.5 w-3.5" />
              </button>
            </div>
            <div className="h-1 w-full bg-slate-100 dark:bg-slate-800">
              <div
                className="h-full bg-blue-500 transition-all duration-300"
                style={{ width: `${job.done ? 100 : Math.max(8, pct)}%` }}
              />
            </div>
            <div className="max-h-52 space-y-1.5 overflow-y-auto px-4 py-3">
              {job.modules.map((m) => (
                <div key={m.module} className="flex items-center justify-between gap-2 text-xs">
                  <div className="flex min-w-0 items-center gap-2">
                    <ModuleIcon status={m.status} />
                    <span className="truncate text-slate-700 dark:text-slate-300">{m.label}</span>
                  </div>
                  <span className="shrink-0 truncate text-[11px] text-slate-400 max-w-[140px]">
                    {m.detail || m.status}
                  </span>
                </div>
              ))}
            </div>
          </div>
        );
      })}
    </div>
  );
}
