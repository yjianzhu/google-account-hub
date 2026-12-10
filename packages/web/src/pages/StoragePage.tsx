import React, { useEffect, useState } from "react";
import { formatGoogleOneBytes, type DashboardSnapshot, type StorageHistoryPoint } from "@gahub/shared";
import { Area, AreaChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { HardDrive, Plus, Trash2, Users } from "lucide-react";
import { Card, Modal, StorageDonutChart } from "../components/SharedUI.js";
import { api } from "../lib/api.js";

export function StoragePage({
  snapshot,
  selectedAccountId,
  onSelectAccount,
  onToast,
}: {
  snapshot: DashboardSnapshot;
  selectedAccountId: string | null;
  onSelectAccount: (id: string) => void;
  onToast: (level: "info" | "success" | "warning" | "error", msg: string) => void;
}) {
  const activeRow =
    snapshot.accountRows.find((r) => r.id === selectedAccountId) ?? snapshot.accountRows[0] ?? null;
  const [history, setHistory] = useState<StorageHistoryPoint[]>([]);
  const [showPoolModal, setShowPoolModal] = useState(false);
  const [poolLabel, setPoolLabel] = useState("家庭组共享存储池");
  const [poolCapacityTB, setPoolCapacityTB] = useState("2");

  useEffect(() => {
    if (!activeRow) {
      setHistory([]);
      return;
    }
    api
      .getAccountHistory(activeRow.id)
      .then((res) => setHistory(res.points))
      .catch(() => setHistory([]));
  }, [activeRow?.id, snapshot.summary.deduplicatedUsedBytes]);

  const handleCreatePool = async (e: React.FormEvent) => {
    e.preventDefault();
    const tb = Number(poolCapacityTB);
    const capBytes = Number.isFinite(tb) && tb > 0 ? Math.round(tb * 1_099_511_627_776) : null;
    try {
      await api.saveStoragePool({ label: poolLabel, capacityBytes: capBytes, sharingScope: "shared_pool" });
      setShowPoolModal(false);
      onToast("success", "已创建共享存储池");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "创建失败");
    }
  };

  const handleAssignPool = async (accountId: string, poolId: string) => {
    try {
      await api.assignAccountPool(accountId, poolId || null);
      onToast("success", poolId ? "已归入共享存储池并自动去重" : "已设为独立存储");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "操作失败");
    }
  };

  const chartData = history.map((pt) => ({
    date: pt.observedAt.slice(5, 10),
    usedGB: Number((pt.usageBytes / 1_073_741_824).toFixed(2)),
    driveGB: pt.driveBytes != null ? Number((pt.driveBytes / 1_073_741_824).toFixed(2)) : 0,
  }));

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-base font-bold text-slate-900 dark:text-white">去重存储池与空间构成</h2>
          <p className="text-xs text-slate-500">
            总已用 {formatGoogleOneBytes(snapshot.summary.deduplicatedUsedBytes)} / 去重总容量{" "}
            {formatGoogleOneBytes(snapshot.summary.deduplicatedCapacityBytes)}（按 1024 进制匹配 Google One 口径）
          </p>
        </div>
        <button
          type="button"
          onClick={() => setShowPoolModal(true)}
          className="inline-flex items-center gap-1.5 rounded-xl bg-blue-600 px-3.5 py-2 text-xs font-semibold text-white hover:bg-blue-700"
        >
          <Plus className="h-3.5 w-3.5" />
          新建共享存储池
        </button>
      </div>

      {/* Deduplicated Pools Grid */}
      <div className="grid grid-cols-1 gap-4 md:grid-cols-2 xl:grid-cols-3">
        {snapshot.storagePools.map((pool) => {
          const pct = pool.usagePercent ?? 0;
          return (
            <Card key={pool.id} className="space-y-3">
              <div className="flex items-start justify-between gap-2">
                <div className="flex items-center gap-2">
                  <div
                    className={`flex h-8 w-8 items-center justify-center rounded-xl ${
                      pool.isShared ? "bg-indigo-500/12 text-indigo-600" : "bg-blue-500/12 text-blue-600"
                    }`}
                  >
                    {pool.isShared ? <Users className="h-4 w-4" /> : <HardDrive className="h-4 w-4" />}
                  </div>
                  <div>
                    <h3 className="text-sm font-semibold text-slate-900 dark:text-white">{pool.label}</h3>
                    <p className="text-[11px] text-slate-400">
                      {pool.isShared ? `共享池 · ${pool.memberLabels.length} 个关联账号` : "独立存储"}
                    </p>
                  </div>
                </div>
                {pool.isShared && !pool.id.startsWith("individual-") && (
                  <button
                    type="button"
                    onClick={() => api.deleteStoragePool(pool.id)}
                    className="rounded-lg p-1 text-slate-400 hover:bg-rose-50 hover:text-rose-600 dark:hover:bg-rose-950/40"
                    title="删除共享存储池"
                  >
                    <Trash2 className="h-3.5 w-3.5" />
                  </button>
                )}
              </div>

              <div className="space-y-1.5">
                <div className="h-2.5 w-full overflow-hidden rounded-full bg-slate-100 dark:bg-slate-800">
                  <div
                    className={`h-full rounded-full ${
                      pct >= 90 ? "bg-rose-500" : pct >= 80 ? "bg-amber-500" : pool.isShared ? "bg-indigo-500" : "bg-blue-500"
                    }`}
                    style={{ width: `${Math.min(100, Math.max(2, pct))}%` }}
                  />
                </div>
                <div className="flex items-center justify-between text-xs tabular-nums">
                  <span className="font-semibold">
                    {formatGoogleOneBytes(pool.usedBytes)} / {formatGoogleOneBytes(pool.capacityBytes)}
                  </span>
                  <span className="text-slate-400">{pool.usagePercent != null ? `${pct.toFixed(1)}%` : "—"}</span>
                </div>
              </div>

              {pool.memberLabels.length > 0 && (
                <div className="flex flex-wrap gap-1 pt-1">
                  {pool.memberLabels.map((m) => (
                    <span
                      key={m}
                      className="rounded-md bg-slate-100 px-2 py-0.5 text-[11px] text-slate-600 dark:bg-slate-800 dark:text-slate-300"
                    >
                      {m}
                    </span>
                  ))}
                </div>
              )}
            </Card>
          );
        })}
      </div>

      {/* Selected Account Detailed Breakdown + Trend Chart */}
      {activeRow && (
        <div className="grid grid-cols-1 gap-5 lg:grid-cols-12">
          <Card className="space-y-4 lg:col-span-5">
            <div className="flex items-center justify-between gap-2">
              <h3 className="text-sm font-semibold">单账号构成明细</h3>
              <select
                value={activeRow.id}
                onChange={(e) => onSelectAccount(e.target.value)}
                className="rounded-lg border border-slate-200 bg-white px-2.5 py-1 text-xs dark:border-slate-700 dark:bg-slate-950"
              >
                {snapshot.accountRows.map((r) => (
                  <option key={r.id} value={r.id}>
                    {r.account.alias || r.account.email}
                  </option>
                ))}
              </select>
            </div>

            <StorageDonutChart quota={activeRow.driveQuota} breakdown={activeRow.googleOneBreakdown} height={190} />

            {/* Assign Storage Pool */}
            <div className="flex items-center justify-between gap-2 border-t border-slate-100 pt-3 text-xs dark:border-slate-800">
              <span className="text-slate-500">所属存储池</span>
              <select
                value={activeRow.storagePoolId ?? ""}
                onChange={(e) => handleAssignPool(activeRow.id, e.target.value)}
                className="rounded-lg border border-slate-200 bg-white px-2.5 py-1 text-xs dark:border-slate-700 dark:bg-slate-950"
              >
                <option value="">独立存储（不归池）</option>
                {snapshot.resourcePools
                  .filter((p) => p.resourceType === "storage")
                  .map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.label}
                    </option>
                  ))}
              </select>
            </div>

            {/* Family Members Usage Breakdown */}
            {(activeRow.googleOneBreakdown?.familyMembersUsage?.length ?? 0) > 0 && (
              <div className="space-y-2 border-t border-slate-100 pt-3 dark:border-slate-800">
                <p className="text-xs font-semibold text-slate-700 dark:text-slate-300">家庭成员各自占用</p>
                {activeRow.googleOneBreakdown!.familyMembersUsage.map((m) => (
                  <div key={m.memberName + (m.memberEmail ?? "")} className="flex items-center justify-between text-xs">
                    <span className="truncate text-slate-600 dark:text-slate-400">
                      {m.memberName} {m.memberEmail ? `(${m.memberEmail})` : ""}
                    </span>
                    <span className="font-semibold tabular-nums">{formatGoogleOneBytes(m.usedBytes)}</span>
                  </div>
                ))}
              </div>
            )}
          </Card>

          <Card className="lg:col-span-7">
            <div className="mb-4 flex items-center justify-between">
              <div>
                <h3 className="text-sm font-semibold">历史存储用量趋势（GB）</h3>
                <p className="text-xs text-slate-400">{activeRow.account.alias || activeRow.account.email}</p>
              </div>
            </div>
            {chartData.length > 0 ? (
              <div className="h-64">
                <ResponsiveContainer width="100%" height="100%">
                  <AreaChart data={chartData}>
                    <defs>
                      <linearGradient id="usedFill" x1="0" y1="0" x2="0" y2="1">
                        <stop offset="5%" stopColor="#3b82f6" stopOpacity={0.3} />
                        <stop offset="95%" stopColor="#3b82f6" stopOpacity={0.02} />
                      </linearGradient>
                    </defs>
                    <CartesianGrid strokeDasharray="3 3" stroke="rgba(148,163,184,0.18)" />
                    <XAxis dataKey="date" tick={{ fontSize: 11 }} stroke="#94a3b8" />
                    <YAxis tick={{ fontSize: 11 }} stroke="#94a3b8" />
                    <Tooltip
                      contentStyle={{ borderRadius: 10, border: "1px solid rgba(148,163,184,0.25)", fontSize: 12 }}
                    />
                    <Area type="monotone" dataKey="usedGB" name="总已用 (GB)" stroke="#3b82f6" strokeWidth={2} fill="url(#usedFill)" />
                    <Area type="monotone" dataKey="driveGB" name="Drive (GB)" stroke="#10b981" strokeWidth={2} fill="transparent" />
                  </AreaChart>
                </ResponsiveContainer>
              </div>
            ) : (
              <div className="flex h-64 items-center justify-center text-xs text-slate-400">
                暂无足够历史快照，后台定时同步后将自动绘制趋势图
              </div>
            )}
          </Card>
        </div>
      )}

      {showPoolModal && (
        <Modal title="新建共享存储池" onClose={() => setShowPoolModal(false)}>
          <form onSubmit={handleCreatePool} className="space-y-4">
            <label className="block space-y-1">
              <span className="text-xs font-medium text-slate-600 dark:text-slate-400">存储池名称</span>
              <input
                type="text"
                value={poolLabel}
                onChange={(e) => setPoolLabel(e.target.value)}
                className="w-full rounded-xl border border-slate-200 px-3 py-2 text-xs dark:border-slate-700 dark:bg-slate-950"
              />
            </label>
            <label className="block space-y-1">
              <span className="text-xs font-medium text-slate-600 dark:text-slate-400">总容量（TB，可选）</span>
              <input
                type="number"
                step="0.5"
                value={poolCapacityTB}
                onChange={(e) => setPoolCapacityTB(e.target.value)}
                className="w-full rounded-xl border border-slate-200 px-3 py-2 text-xs dark:border-slate-700 dark:bg-slate-950"
              />
            </label>
            <div className="flex justify-end gap-2">
              <button
                type="button"
                onClick={() => setShowPoolModal(false)}
                className="rounded-lg border border-slate-200 px-3.5 py-2 text-xs dark:border-slate-700"
              >
                取消
              </button>
              <button
                type="submit"
                className="rounded-lg bg-blue-600 px-4 py-2 text-xs font-semibold text-white hover:bg-blue-700"
              >
                创建
              </button>
            </div>
          </form>
        </Modal>
      )}
    </div>
  );
}
