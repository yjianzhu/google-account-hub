import React, { useState } from "react";
import {
  billingCycleLabel,
  effectiveSubscriptionAmountMinor,
  formatCurrencyMinor,
  parseCurrencyMinor,
  type BillingCycle,
  type DashboardSnapshot,
} from "@gahub/shared";
import { CreditCard, Plus, Trash2 } from "lucide-react";
import { Card, formatDaysUntil, formatShortDate, Modal } from "../components/SharedUI.js";
import { api } from "../lib/api.js";

export function SubscriptionsPage({
  snapshot,
  onToast,
}: {
  snapshot: DashboardSnapshot;
  onToast: (level: "info" | "success" | "warning" | "error", msg: string) => void;
}) {
  const [showModal, setShowModal] = useState(false);
  const [payerAccountId, setPayerAccountId] = useState(snapshot.accountRows[0]?.id ?? "");
  const [product, setProduct] = useState("Google AI Pro");
  const [planName, setPlanName] = useState("2 TB");
  const [channel, setChannel] = useState("Google");
  const [billingCycle, setBillingCycle] = useState<BillingCycle>("monthly");
  const [currency, setCurrency] = useState("USD");
  const [regularAmount, setRegularAmount] = useState("19.99");
  const [promoAmount, setPromoAmount] = useState("");
  const [promoEndsAt, setPromoEndsAt] = useState("");
  const [renewalAt, setRenewalAt] = useState("");
  const [beneficiaryScope, setBeneficiaryScope] = useState<"individual" | "family_shared" | "unknown">("individual");

  const accountMap = new Map(snapshot.accountRows.map((r) => [r.id, r.account]));

  const handleCreate = async (e: React.FormEvent) => {
    e.preventDefault();
    const regMinor = parseCurrencyMinor(regularAmount, currency);
    if (regMinor == null || !payerAccountId) {
      onToast("error", "请填写有效金额并选择付款账号");
      return;
    }
    const promoMinor = promoAmount.trim() ? parseCurrencyMinor(promoAmount, currency) : null;
    try {
      await api.saveSubscription({
        payerAccountId,
        product,
        planName,
        channel,
        billingCycle,
        regularAmountMinor: regMinor,
        promoAmountMinor: promoMinor,
        promoEndsAt: promoEndsAt ? new Date(`${promoEndsAt}T12:00:00Z`).toISOString() : null,
        currency: currency.toUpperCase(),
        renewalAt: renewalAt ? new Date(`${renewalAt}T12:00:00Z`).toISOString() : null,
        beneficiaryScope,
      });
      setShowModal(false);
      onToast("success", "订阅已保存");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "保存失败");
    }
  };

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-base font-bold text-slate-900 dark:text-white">全渠道订阅与原币种账务</h2>
          <p className="text-xs text-slate-500">严格按原币种（ISO 4217）分组统计，绝不跨币种直接相加</p>
        </div>
        <button
          type="button"
          disabled={snapshot.accountRows.length === 0}
          onClick={() => {
            if (!payerAccountId && snapshot.accountRows[0]) setPayerAccountId(snapshot.accountRows[0].id);
            setShowModal(true);
          }}
          className="inline-flex items-center gap-1.5 rounded-xl bg-blue-600 px-3.5 py-2 text-xs font-semibold text-white hover:bg-blue-700 disabled:opacity-40"
        >
          <Plus className="h-3.5 w-3.5" />
          新增订阅
        </button>
      </div>

      {/* Original Currency Grouped Dual Summary Cards */}
      {snapshot.summary.currencyMonthlyTotals.length > 0 && (
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3">
          {snapshot.summary.currencyMonthlyTotals.map((c) => (
            <Card key={c.currency} className="space-y-2">
              <div className="flex items-center justify-between">
                <span className="inline-flex items-center gap-1.5 text-xs font-semibold text-slate-500">
                  <CreditCard className="h-3.5 w-3.5 text-teal-500" />
                  {c.currency} 汇总
                </span>
                <span className="rounded-full bg-slate-100 px-2 py-0.5 text-[11px] text-slate-500 dark:bg-slate-800">
                  {c.activeSubscriptionCount} 项活跃
                </span>
              </div>
              <p className="text-2xl font-bold tabular-nums text-slate-900 dark:text-white">
                {formatCurrencyMinor(c.monthlyEquivalentMinor, c.currency)}
                <span className="ml-1 text-xs font-normal text-slate-400">/ 月均</span>
              </p>
              <p className="text-xs tabular-nums text-slate-500">
                本月实际预计扣款：{formatCurrencyMinor(c.actualMonthlyDueMinor, c.currency)}
              </p>
            </Card>
          ))}
        </div>
      )}

      {/* Subscriptions Table */}
      <Card className="p-0 overflow-hidden">
        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead className="border-b border-slate-100 bg-slate-50/80 text-[11px] font-semibold uppercase text-slate-500 dark:border-slate-800 dark:bg-slate-900/60">
              <tr>
                <th className="px-5 py-3">产品 / 方案</th>
                <th className="px-3 py-3">付款账号 (Payer)</th>
                <th className="px-3 py-3">共享范围</th>
                <th className="px-3 py-3">当前价格 / 周期</th>
                <th className="px-3 py-3">续费 / 优惠到期</th>
                <th className="px-3 py-3">来源</th>
                <th className="px-5 py-3 text-right">操作</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100 dark:divide-slate-800/80">
              {snapshot.subscriptions.map((sub) => {
                const payer = accountMap.get(sub.payerAccountId);
                const effMinor = effectiveSubscriptionAmountMinor(sub);
                const inPromo = effMinor !== sub.regularAmountMinor;
                const renewalInfo = formatDaysUntil(sub.renewalAt);
                const promoInfo = formatDaysUntil(sub.promoEndsAt);

                return (
                  <tr key={sub.id} className="hover:bg-slate-50/70 dark:hover:bg-slate-800/30">
                    <td className="px-5 py-3.5">
                      <p className="font-semibold text-slate-900 dark:text-white">{sub.product}</p>
                      <p className="text-[11px] text-slate-400">
                        {[sub.planName, sub.channel].filter(Boolean).join(" · ")}
                      </p>
                    </td>
                    <td className="px-3 py-3.5">
                      <p className="font-medium text-slate-800 dark:text-slate-200">
                        {payer ? payer.alias || payer.email : sub.payerAccountId}
                      </p>
                      {payer?.email && <p className="text-[11px] text-slate-400">{payer.email}</p>}
                    </td>
                    <td className="px-3 py-3.5">
                      <span
                        className={`inline-flex rounded-full px-2 py-0.5 text-[11px] font-medium ${
                          sub.beneficiaryScope === "family_shared"
                            ? "bg-indigo-500/12 text-indigo-600 dark:text-indigo-400"
                            : "bg-slate-100 text-slate-600 dark:bg-slate-800 dark:text-slate-300"
                        }`}
                      >
                        {sub.beneficiaryScope === "family_shared" ? "家庭共享" : "个人独享"}
                      </span>
                    </td>
                    <td className="px-3 py-3.5 tabular-nums">
                      <div className="flex items-center gap-1.5">
                        <span className="font-semibold text-slate-900 dark:text-white">
                          {formatCurrencyMinor(effMinor, sub.currency)}
                        </span>
                        <span className="text-slate-400">/ {billingCycleLabel(sub.billingCycle)}</span>
                      </div>
                      {inPromo && (
                        <p className="text-[11px] text-emerald-600 dark:text-emerald-400">
                          优惠中（原价 {formatCurrencyMinor(sub.regularAmountMinor, sub.currency)}）
                        </p>
                      )}
                    </td>
                    <td className="px-3 py-3.5">
                      <div className="space-y-0.5">
                        <div className="flex items-center gap-1.5">
                          <span>{formatShortDate(sub.renewalAt)}</span>
                          {renewalInfo && (
                            <span
                              className={`rounded px-1.5 py-0.5 text-[10px] font-semibold ${
                                renewalInfo.urgent ? "bg-amber-500/15 text-amber-600" : "bg-slate-100 text-slate-500 dark:bg-slate-800"
                              }`}
                            >
                              {renewalInfo.text}
                            </span>
                          )}
                        </div>
                        {promoInfo && (
                          <p className="text-[11px] text-amber-600">优惠 {promoInfo.text}结束</p>
                        )}
                      </div>
                    </td>
                    <td className="px-3 py-3.5">
                      <span className="rounded bg-slate-100 px-2 py-0.5 text-[10px] font-medium text-slate-500 dark:bg-slate-800">
                        {sub.source === "chrome_session" ? "自动采集" : "手工"}
                      </span>
                    </td>
                    <td className="px-5 py-3.5 text-right">
                      <button
                        type="button"
                        onClick={() => api.deleteSubscription(sub.id)}
                        className="rounded-lg p-1.5 text-slate-400 hover:bg-rose-50 hover:text-rose-600 dark:hover:bg-rose-950/40"
                      >
                        <Trash2 className="h-3.5 w-3.5" />
                      </button>
                    </td>
                  </tr>
                );
              })}
              {snapshot.subscriptions.length === 0 && (
                <tr>
                  <td colSpan={7} className="py-12 text-center text-xs text-slate-400">
                    暂无订阅记录，登录账号自动同步或点击右上角手工添加
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
      </Card>

      {showModal && (
        <Modal title="新增 / 记录订阅" onClose={() => setShowModal(false)}>
          <form onSubmit={handleCreate} className="grid grid-cols-2 gap-3 text-xs">
            <label className="col-span-2 space-y-1">
              <span className="text-slate-500">实际付款账号 (Payer)</span>
              <select
                value={payerAccountId}
                onChange={(e) => setPayerAccountId(e.target.value)}
                className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950"
              >
                {snapshot.accountRows.map((r) => (
                  <option key={r.id} value={r.id}>
                    {r.account.alias || r.account.email} ({r.account.email})
                  </option>
                ))}
              </select>
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">产品名称</span>
              <input value={product} onChange={(e) => setProduct(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">方案 / 档位</span>
              <input value={planName} onChange={(e) => setPlanName(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">原币种 (ISO 4217)</span>
              <input value={currency} onChange={(e) => setCurrency(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">常规价格</span>
              <input value={regularAmount} onChange={(e) => setRegularAmount(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">周期</span>
              <select value={billingCycle} onChange={(e) => setBillingCycle(e.target.value as BillingCycle)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950">
                <option value="monthly">月付</option>
                <option value="yearly">年付</option>
                <option value="other">其他</option>
              </select>
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">共享模式</span>
              <select value={beneficiaryScope} onChange={(e) => setBeneficiaryScope(e.target.value as "individual" | "family_shared" | "unknown")} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950">
                <option value="individual">个人独享</option>
                <option value="family_shared">家庭共享</option>
              </select>
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">优惠价（可选）</span>
              <input value={promoAmount} onChange={(e) => setPromoAmount(e.target.value)} placeholder="留空无优惠" className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">优惠结束日（可选）</span>
              <input type="date" value={promoEndsAt} onChange={(e) => setPromoEndsAt(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">下次续费日</span>
              <input type="date" value={renewalAt} onChange={(e) => setRenewalAt(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <label className="space-y-1">
              <span className="text-slate-500">订阅渠道</span>
              <input value={channel} onChange={(e) => setChannel(e.target.value)} className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950" />
            </label>
            <div className="col-span-2 flex justify-end gap-2 pt-2">
              <button type="button" onClick={() => setShowModal(false)} className="rounded-lg border border-slate-200 px-3.5 py-2 dark:border-slate-700">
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
