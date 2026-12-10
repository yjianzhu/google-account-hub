import React, { useState } from "react";
import { formatCurrencyMinor, parseCurrencyMinor, type DashboardSnapshot } from "@gahub/shared";
import { AlertTriangle, Cloud, Cpu, Gift, Plus, Trash2 } from "lucide-react";
import { Card, formatDaysUntil, formatShortDate, Modal } from "../components/SharedUI.js";
import { api } from "../lib/api.js";

export function CloudPage({
  snapshot,
  onToast,
}: {
  snapshot: DashboardSnapshot;
  onToast: (level: "info" | "success" | "warning" | "error", msg: string) => void;
}) {
  const [showCreditModal, setShowCreditModal] = useState(false);
  const [accountId, setAccountId] = useState(snapshot.accountRows[0]?.id ?? "");
  const [label, setLabel] = useState("GCP 免费试用赠金");
  const [currency, setCurrency] = useState("USD");
  const [originalText, setOriginalText] = useState("300.00");
  const [remainingText, setRemainingText] = useState("300.00");
  const [expiresAt, setExpiresAt] = useState("");
  const [scopeNote, setScopeNote] = useState("");

  const accountMap = new Map(snapshot.accountRows.map((r) => [r.id, r.account]));
  const projectMap = new Map(snapshot.gcpProjects.map((p) => [p.projectNumber, p]));
  const billingMap = new Map(snapshot.gcpBillingAccounts.map((b) => [b.billingAccountId, b]));

  const handleSaveCredit = async (e: React.FormEvent) => {
    e.preventDefault();
    const orig = parseCurrencyMinor(originalText, currency);
    if (orig == null) {
      onToast("error", "请输入有效的原始赠金金额");
      return;
    }
    const rem = remainingText.trim() ? parseCurrencyMinor(remainingText, currency) : null;
    try {
      await api.saveGcpCredit({
        accountId: accountId || null,
        label,
        originalAmountMinor: orig,
        remainingAmountMinor: rem,
        currency: currency.toUpperCase(),
        expiresAt: expiresAt ? new Date(`${expiresAt}T12:00:00Z`).toISOString() : null,
        scopeNote,
      });
      setShowCreditModal(false);
      onToast("success", "已记录 GCP 赠金");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "保存失败");
    }
  };

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-base font-bold text-slate-900 dark:text-white">Google Cloud (GCP) 全局去重资源视图</h2>
          <p className="text-xs text-slate-500">
            同一项目或结算账号被多个 Google 账号访问时，按 project_number / billing_account_id 自动全局去重
          </p>
        </div>
        <button
          type="button"
          onClick={() => setShowCreditModal(true)}
          className="inline-flex items-center gap-1.5 rounded-xl bg-blue-600 px-3.5 py-2 text-xs font-semibold text-white hover:bg-blue-700"
        >
          <Plus className="h-3.5 w-3.5" />
          登记促销赠金
        </button>
      </div>

      {/* Billing Accounts + Credits Grid */}
      <div className="grid grid-cols-1 gap-5 lg:grid-cols-2">
        <Card className="space-y-3">
          <div className="flex items-center justify-between">
            <h3 className="flex items-center gap-2 text-sm font-semibold">
              <Gift className="h-4 w-4 text-blue-500" />
              免费试用与促销赠金（{snapshot.gcpCredits.length}）
            </h3>
          </div>
          {snapshot.gcpCredits.length === 0 ? (
            <p className="py-6 text-center text-xs text-slate-400">暂无赠金记录，登录同步 GCP Billing 后自动提取</p>
          ) : (
            <div className="space-y-2.5">
              {snapshot.gcpCredits.map((c) => {
                const acc = c.accountId ? accountMap.get(c.accountId) : null;
                const exp = formatDaysUntil(c.expiresAt);
                return (
                  <div
                    key={c.id}
                    className="flex items-center justify-between gap-3 rounded-xl border border-slate-100 bg-slate-50/70 p-3 dark:border-slate-800 dark:bg-slate-800/40"
                  >
                    <div className="min-w-0">
                      <p className="truncate text-xs font-semibold text-slate-900 dark:text-white">{c.label}</p>
                      <p className="mt-0.5 text-[11px] text-slate-500">
                        {[acc ? acc.alias || acc.email : null, c.expiresAt ? `到期 ${formatShortDate(c.expiresAt)}` : null]
                          .filter(Boolean)
                          .join(" · ")}
                      </p>
                      {exp && (
                        <span
                          className={`mt-1 inline-block rounded px-1.5 py-0.5 text-[10px] font-semibold ${
                            exp.urgent ? "bg-rose-500/15 text-rose-600" : "bg-amber-500/12 text-amber-600"
                          }`}
                        >
                          {exp.text}
                        </span>
                      )}
                    </div>
                    <div className="flex items-center gap-2">
                      <div className="text-right tabular-nums">
                        <p className="text-xs font-bold text-slate-900 dark:text-white">
                          {c.remainingAmountMinor != null
                            ? `剩余 ${formatCurrencyMinor(c.remainingAmountMinor, c.currency)}`
                            : "剩余未知"}
                        </p>
                        <p className="text-[11px] text-slate-400">
                          原始 {formatCurrencyMinor(c.originalAmountMinor, c.currency)}
                        </p>
                      </div>
                      <button
                        type="button"
                        onClick={() => api.deleteGcpCredit(c.id)}
                        className="rounded-lg p-1 text-slate-400 hover:bg-rose-50 hover:text-rose-600 dark:hover:bg-rose-950/40"
                      >
                        <Trash2 className="h-3.5 w-3.5" />
                      </button>
                    </div>
                  </div>
                );
              })}
            </div>
          )}
        </Card>

        <Card className="space-y-3">
          <h3 className="flex items-center gap-2 text-sm font-semibold">
            <Cloud className="h-4 w-4 text-sky-500" />
            结算账号（{snapshot.gcpBillingAccounts.length}）
          </h3>
          {snapshot.gcpBillingAccounts.length === 0 ? (
            <p className="py-6 text-center text-xs text-slate-400">暂未发现 GCP 结算账号</p>
          ) : (
            <div className="space-y-2.5">
              {snapshot.gcpBillingAccounts.map((ba) => (
                <div
                  key={ba.billingAccountId}
                  className="flex items-center justify-between gap-3 rounded-xl border border-slate-100 bg-slate-50/70 p-3 dark:border-slate-800 dark:bg-slate-800/40"
                >
                  <div className="min-w-0">
                    <p className="truncate text-xs font-semibold text-slate-900 dark:text-white">
                      {ba.displayName || ba.billingAccountId}
                    </p>
                    <p className="font-mono text-[11px] text-slate-400">{ba.billingAccountId}</p>
                  </div>
                  <div className="text-right text-xs tabular-nums">
                    {ba.estimatedMonthSpendMinor != null && (
                      <p className="font-bold text-slate-900 dark:text-white">
                        本月估算 {formatCurrencyMinor(ba.estimatedMonthSpendMinor, ba.currency)}
                      </p>
                    )}
                    <span
                      className={`inline-block rounded-full px-2 py-0.5 text-[10px] font-semibold ${
                        ba.open ? "bg-emerald-500/12 text-emerald-600" : "bg-slate-200 text-slate-500"
                      }`}
                    >
                      {ba.open ? "启用中" : "已关闭"} · {ba.currency}
                    </span>
                  </div>
                </div>
              ))}
            </div>
          )}
        </Card>
      </div>

      {/* Deduplicated Projects Table */}
      <Card className="p-0 overflow-hidden">
        <div className="border-b border-slate-100 px-5 py-3.5 dark:border-slate-800">
          <h3 className="text-sm font-semibold">全局去重 GCP 项目（{snapshot.gcpProjects.length}）</h3>
        </div>
        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead className="border-b border-slate-100 bg-slate-50/80 text-[11px] font-semibold uppercase text-slate-500 dark:border-slate-800 dark:bg-slate-900/60">
              <tr>
                <th className="px-5 py-2.5">项目名称 / ID</th>
                <th className="px-3 py-2.5">Project Number</th>
                <th className="px-3 py-2.5">绑定结算账号</th>
                <th className="px-3 py-2.5">可见账号（去重关联）</th>
                <th className="px-5 py-2.5">状态</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100 dark:divide-slate-800/80">
              {snapshot.gcpProjects.map((p) => {
                const viewers = snapshot.accountResourceLinks
                  .filter((l) => l.resourceType === "gcp_project" && l.resourceId === p.projectNumber)
                  .map((l) => accountMap.get(l.accountId)?.alias || accountMap.get(l.accountId)?.email || l.accountId);
                const ba = p.billingAccountId ? billingMap.get(p.billingAccountId) : null;
                return (
                  <tr key={p.projectNumber}>
                    <td className="px-5 py-3">
                      <p className="font-semibold text-slate-900 dark:text-white">{p.displayName || p.projectId}</p>
                      <p className="font-mono text-[11px] text-slate-400">{p.projectId}</p>
                    </td>
                    <td className="px-3 py-3 font-mono text-slate-500">{p.projectNumber}</td>
                    <td className="px-3 py-3 text-slate-600 dark:text-slate-300">
                      {ba ? ba.displayName : p.billingAccountId || "未绑定结算"}
                    </td>
                    <td className="px-3 py-3">
                      <div className="flex flex-wrap gap-1">
                        {viewers.map((v) => (
                          <span key={v} className="rounded bg-slate-100 px-2 py-0.5 text-[11px] dark:bg-slate-800">
                            {v}
                          </span>
                        ))}
                      </div>
                    </td>
                    <td className="px-5 py-3">
                      <span className="rounded-full bg-emerald-500/12 px-2 py-0.5 text-[11px] font-medium text-emerald-600">
                        {p.lifecycleState}
                      </span>
                    </td>
                  </tr>
                );
              })}
              {snapshot.gcpProjects.length === 0 && (
                <tr>
                  <td colSpan={5} className="py-10 text-center text-xs text-slate-400">
                    暂无已发现的 GCP 项目
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
      </Card>

      {/* Compute Resources & Idle Risk */}
      <Card className="p-0 overflow-hidden">
        <div className="flex items-center justify-between border-b border-slate-100 px-5 py-3.5 dark:border-slate-800">
          <h3 className="flex items-center gap-2 text-sm font-semibold">
            <Cpu className="h-4 w-4 text-indigo-500" />
            计算资源与闲置成本预警（{snapshot.gcpResources.length}）
          </h3>
          {snapshot.summary.gcpIdleResourceCount > 0 && (
            <span className="inline-flex items-center gap-1 rounded-full bg-amber-500/15 px-2.5 py-0.5 text-xs font-semibold text-amber-600">
              <AlertTriangle className="h-3.5 w-3.5" />
              发现 {snapshot.summary.gcpIdleResourceCount} 项闲置计费风险
            </span>
          )}
        </div>
        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead className="border-b border-slate-100 bg-slate-50/80 text-[11px] font-semibold uppercase text-slate-500 dark:border-slate-800 dark:bg-slate-900/60">
              <tr>
                <th className="px-5 py-2.5">资源名称</th>
                <th className="px-3 py-2.5">类型</th>
                <th className="px-3 py-2.5">所属项目</th>
                <th className="px-3 py-2.5">区域 / 可用区</th>
                <th className="px-5 py-2.5">状态 / 风险</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100 dark:divide-slate-800/80">
              {snapshot.gcpResources.map((r) => (
                <tr key={r.id}>
                  <td className="px-5 py-3 font-mono font-medium text-slate-900 dark:text-white">{r.externalName}</td>
                  <td className="px-3 py-3 uppercase text-slate-500">{r.resourceType}</td>
                  <td className="px-3 py-3 text-slate-600 dark:text-slate-300">
                    {projectMap.get(r.projectNumber)?.projectId || r.projectNumber}
                  </td>
                  <td className="px-3 py-3 font-mono text-slate-500">{r.zoneOrRegion}</td>
                  <td className="px-5 py-3">
                    <div className="flex items-center gap-2">
                      <span className="rounded bg-slate-100 px-2 py-0.5 text-[11px] dark:bg-slate-800">{r.status}</span>
                      {r.isIdleCandidate && (
                        <span className="rounded-full bg-amber-500/15 px-2 py-0.5 text-[11px] font-semibold text-amber-600">
                          疑似闲置计费
                        </span>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
              {snapshot.gcpResources.length === 0 && (
                <tr>
                  <td colSpan={5} className="py-10 text-center text-xs text-slate-400">
                    暂无计算实例/磁盘/静态 IP 记录（可在账号页为有云资源的账号开启可选 GCP 官方只读 API 自动扫描）
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
      </Card>

      {showCreditModal && (
        <Modal title="登记 GCP 赠金" onClose={() => setShowCreditModal(false)}>
          <form onSubmit={handleSaveCredit} className="grid grid-cols-2 gap-3 text-xs">
            <label className="col-span-2 space-y-1">
              <span className="text-slate-500">关联账号</span>
              <select value={accountId} onChange={(e) => setAccountId(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950">
                <option value="">不指定</option>
                {snapshot.accountRows.map((r) => (
                  <option key={r.id} value={r.id}>
                    {r.account.alias || r.account.email}
                  </option>
                ))}
              </select>
            </label>
            <label className="col-span-2 space-y-1">
              <span className="text-slate-500">赠金名称</span>
              <input value={label} onChange={(e) => setLabel(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">币种</span>
              <input value={currency} onChange={(e) => setCurrency(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">到期日</span>
              <input type="date" value={expiresAt} onChange={(e) => setExpiresAt(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">原始金额</span>
              <input value={originalText} onChange={(e) => setOriginalText(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">剩余金额（可选）</span>
              <input value={remainingText} onChange={(e) => setRemainingText(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="col-span-2 space-y-1">
              <span className="text-slate-500">适用范围备注</span>
              <input value={scopeNote} onChange={(e) => setScopeNote(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <div className="col-span-2 flex justify-end gap-2 pt-2">
              <button type="button" onClick={() => setShowCreditModal(false)} className="rounded-lg border border-slate-200 px-3.5 py-2 dark:border-slate-700">
                取消
              </button>
              <button type="submit" className="rounded-lg bg-blue-600 px-4 py-2 font-semibold text-white hover:bg-blue-700">
                保存
              </button>
            </div>
          </form>
        </Modal>
      )}
    </div>
  );
}
