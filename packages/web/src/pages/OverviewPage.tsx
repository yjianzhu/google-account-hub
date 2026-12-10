import React, { useMemo, useState } from "react";
import {
  formatCurrencyMinor,
  formatGoogleOneBytes,
  type AccountDashboardRow,
  type DashboardSnapshot,
} from "@gahub/shared";
import {
  AlertTriangle,
  Bell,
  Cloud,
  CreditCard,
  HardDrive,
  Plus,
  RefreshCw,
  Search,
  Sparkles,
  Users,
} from "lucide-react";
import {
  AccountAvatar,
  Card,
  CompactStorageBar,
  CountryPill,
  formatRelativeTime,
  StatusBadge,
} from "../components/SharedUI.js";

export function OverviewPage({
  snapshot,
  selectedAccountId,
  onSelectAccount,
  onStartLogin,
  onSyncAccount,
  onLoadDemo,
  onNavigate,
}: {
  snapshot: DashboardSnapshot;
  selectedAccountId: string | null;
  onSelectAccount: (id: string) => void;
  onStartLogin: (targetAccountId?: string | null) => void;
  onSyncAccount: (id: string) => void;
  onLoadDemo: () => void;
  onNavigate: (section: string) => void;
}) {
  const [search, setSearch] = useState("");
  const [filter, setFilter] = useState<"all" | "connected" | "attention">("all");

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase();
    return snapshot.accountRows.filter((r) => {
      if (filter === "connected" && !r.account.isVerified) return false;
      if (filter === "attention" && r.overallStatus === "ok") return false;
      if (!q) return true;
      return (
        r.account.alias.toLowerCase().includes(q) ||
        r.account.email.toLowerCase().includes(q) ||
        r.account.paymentsCountry.toLowerCase().includes(q) ||
        r.account.playCountry.toLowerCase().includes(q) ||
        r.account.aiPlanTier.toLowerCase().includes(q) ||
        r.account.tags.join(" ").toLowerCase().includes(q)
      );
    });
  }, [snapshot.accountRows, search, filter]);

  const s = snapshot.summary;
  const unreadAlerts = snapshot.alerts.filter((a) => !a.acknowledgedAt);

  if (snapshot.accountRows.length === 0) {
    return (
      <div className="mx-auto max-w-3xl py-12">
        <Card className="p-10 text-center">
          <div className="mx-auto flex h-16 w-16 items-center justify-center rounded-2xl bg-gradient-to-br from-blue-500/15 to-indigo-500/15 text-blue-600 dark:text-blue-400">
            <Users className="h-8 w-8" />
          </div>
          <h2 className="mt-5 text-2xl font-bold tracking-tight text-slate-900 dark:text-white">
            连接你的第一个 Google 账号
          </h2>
          <p className="mx-auto mt-2.5 max-w-lg text-sm leading-relaxed text-slate-500 dark:text-slate-400">
            无需安装 Chrome 扩展、无需提前配置 OAuth JSON。登录一次后，系统将通过隔离会话在后台无感知自动同步
            <strong> 存储分项、AI 套餐、全渠道订阅、双地区、家庭组与 GCP 赠金</strong>。
          </p>
          <div className="mt-7 flex flex-wrap items-center justify-center gap-3">
            <button
              type="button"
              onClick={() => onStartLogin(null)}
              className="inline-flex items-center gap-2 rounded-xl bg-blue-600 px-5 py-2.5 text-sm font-semibold text-white shadow-sm hover:bg-blue-700"
            >
              <Plus className="h-4 w-4" />
              登录 Google 账号并自动同步
            </button>
            <button
              type="button"
              onClick={onLoadDemo}
              className="inline-flex items-center gap-2 rounded-xl border border-slate-200 bg-white px-4 py-2.5 text-sm font-medium text-slate-700 hover:bg-slate-50 dark:border-slate-700 dark:bg-slate-800 dark:text-slate-200"
            >
              载入演示数据预览
            </button>
          </div>
          <p className="mt-5 text-xs text-slate-400">
            当前运行模式：{snapshot.environment.hasDisplay ? "桌面原生正版 Chrome 登录" : "无头服务器远程安全视口登录"} ·{" "}
            {snapshot.environment.chromeDetected
              ? `已检测到 ${snapshot.environment.chromeName}`
              : "未检测到 Chrome，请先安装 Google Chrome"}
          </p>
        </Card>
      </div>
    );
  }

  const subPrimary =
    s.currencyMonthlyTotals.length > 0
      ? formatCurrencyMinor(s.currencyMonthlyTotals[0].monthlyEquivalentMinor, s.currencyMonthlyTotals[0].currency)
      : "暂无";
  const subExtra =
    s.currencyMonthlyTotals.length > 1
      ? s.currencyMonthlyTotals
          .slice(1)
          .map((c) => formatCurrencyMinor(c.monthlyEquivalentMinor, c.currency))
          .join(" · ")
      : `${s.activeSubscriptionCount} 项活跃 · 原币种月均`;

  const gcpCreditText =
    s.gcpRemainingCreditsByCurrency.length > 0
      ? s.gcpRemainingCreditsByCurrency
          .map((c) => formatCurrencyMinor(c.remainingMinor, c.currency))
          .join(" · ")
      : `${s.gcpProjectCount} 个项目`;

  return (
    <div className="space-y-6">
      {/* KPI Strip */}
      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-5">
        <KpiCard
          icon={<Users className="h-4 w-4 text-blue-600 dark:text-blue-400" />}
          iconBg="bg-blue-500/12"
          title="Google 账号"
          value={String(s.totalAccounts)}
          subtitle={
            s.needsReauthAccounts > 0
              ? `已连接 ${s.connectedAccounts} · ${s.needsReauthAccounts} 需重验证`
              : `已连接 ${s.connectedAccounts} · 全部正常`
          }
          onClick={() => onNavigate("accounts")}
        />
        <KpiCard
          icon={<HardDrive className="h-4 w-4 text-indigo-600 dark:text-indigo-400" />}
          iconBg="bg-indigo-500/12"
          title="去重总存储"
          value={s.deduplicatedCapacityBytes > 0 ? formatGoogleOneBytes(s.deduplicatedUsedBytes) : "待同步"}
          subtitle={
            s.deduplicatedCapacityBytes > 0
              ? `共 ${formatGoogleOneBytes(s.deduplicatedCapacityBytes)} · ${s.distinctStoragePoolCount} 存储池`
              : "登录或刷新自动获取"
          }
          onClick={() => onNavigate("storage")}
        />
        <KpiCard
          icon={<CreditCard className="h-4 w-4 text-teal-600 dark:text-teal-400" />}
          iconBg="bg-teal-500/12"
          title="月度订阅（原币种）"
          value={subPrimary}
          subtitle={subExtra}
          onClick={() => onNavigate("subscriptions")}
        />
        <KpiCard
          icon={<Cloud className="h-4 w-4 text-sky-600 dark:text-sky-400" />}
          iconBg="bg-sky-500/12"
          title="GCP 资源与赠金"
          value={gcpCreditText}
          subtitle={
            s.gcpIdleResourceCount > 0
              ? `${s.gcpProjectCount} 项目 · ${s.gcpIdleResourceCount} 闲置风险`
              : `${s.gcpProjectCount} 项目 · ${s.gcpBillingAccountCount} 结算账号`
          }
          onClick={() => onNavigate("cloud")}
        />
        <KpiCard
          icon={<Bell className={`h-4 w-4 ${s.unacknowledgedAlertCount > 0 ? "text-rose-600" : "text-emerald-600"}`} />}
          iconBg={s.unacknowledgedAlertCount > 0 ? "bg-rose-500/12" : "bg-emerald-500/12"}
          title="待处理提醒"
          value={String(s.unacknowledgedAlertCount)}
          subtitle={s.upcomingRenewalCount > 0 ? `14 天内续费/优惠 ${s.upcomingRenewalCount} 项` : "近期无异常告警"}
          onClick={() => onNavigate("alerts")}
        />
      </div>

      {/* Alert Banner */}
      {unreadAlerts.length > 0 && (
        <div className="flex items-center justify-between gap-4 rounded-2xl border border-amber-500/30 bg-amber-500/8 px-4 py-3">
          <div className="flex min-w-0 items-center gap-3">
            <AlertTriangle className="h-5 w-5 shrink-0 text-amber-500" />
            <div className="min-w-0">
              <p className="truncate text-sm font-semibold text-slate-900 dark:text-white">{unreadAlerts[0].title}</p>
              <p className="truncate text-xs text-slate-600 dark:text-slate-400">
                {unreadAlerts.length > 1 ? `另有 ${unreadAlerts.length - 1} 条未读提醒` : unreadAlerts[0].body}
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={() => onNavigate("alerts")}
            className="shrink-0 rounded-lg border border-amber-500/30 bg-white px-3 py-1.5 text-xs font-semibold text-amber-700 hover:bg-amber-50 dark:bg-slate-900 dark:text-amber-400"
          >
            查看提醒
          </button>
        </div>
      )}

      {/* High-Density Accounts Table */}
      <Card className="p-0 overflow-hidden">
        <div className="flex flex-wrap items-center justify-between gap-3 border-b border-slate-200 px-5 py-4 dark:border-slate-800">
          <div className="flex items-center gap-2">
            <h3 className="text-sm font-semibold text-slate-900 dark:text-white">账号资产总览</h3>
            <span className="rounded-full bg-slate-100 px-2 py-0.5 text-xs font-medium text-slate-500 dark:bg-slate-800">
              {filtered.length}
            </span>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            <div className="inline-flex rounded-lg border border-slate-200 bg-slate-50 p-0.5 text-xs dark:border-slate-700 dark:bg-slate-800">
              {(
                [
                  ["all", "全部"],
                  ["connected", "已连接"],
                  ["attention", "需关注"],
                ] as const
              ).map(([key, label]) => (
                <button
                  key={key}
                  type="button"
                  onClick={() => setFilter(key)}
                  className={`rounded-md px-2.5 py-1 font-medium transition ${
                    filter === key
                      ? "bg-white text-slate-900 shadow-xs dark:bg-slate-900 dark:text-white"
                      : "text-slate-500 hover:text-slate-800 dark:text-slate-400"
                  }`}
                >
                  {label}
                </button>
              ))}
            </div>
            <div className="relative">
              <Search className="pointer-events-none absolute left-2.5 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-slate-400" />
              <input
                type="text"
                value={search}
                onChange={(e) => setSearch(e.target.value)}
                placeholder="搜索账号、邮箱、地区或套餐…"
                className="w-56 rounded-lg border border-slate-200 bg-white py-1.5 pl-8 pr-3 text-xs outline-none focus:border-blue-500 dark:border-slate-700 dark:bg-slate-950"
              />
            </div>
          </div>
        </div>

        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead className="border-b border-slate-100 bg-slate-50/80 text-[11px] font-semibold uppercase tracking-wide text-slate-500 dark:border-slate-800 dark:bg-slate-900/60">
              <tr>
                <th className="px-5 py-3">账号</th>
                <th className="px-3 py-3">双地区</th>
                <th className="px-3 py-3">套餐 / 订阅</th>
                <th className="px-3 py-3">存储用量</th>
                <th className="px-3 py-3">GCP / 家庭组</th>
                <th className="px-3 py-3">状态</th>
                <th className="px-5 py-3 text-right">操作</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100 dark:divide-slate-800/80">
              {filtered.map((row: AccountDashboardRow) => {
                const isSelected = selectedAccountId === row.id;
                return (
                  <tr
                    key={row.id}
                    onClick={() => onSelectAccount(row.id)}
                    className={`cursor-pointer transition ${
                      isSelected
                        ? "bg-blue-50/70 dark:bg-blue-950/30"
                        : "hover:bg-slate-50 dark:hover:bg-slate-800/40"
                    }`}
                  >
                    <td className="px-5 py-3.5">
                      <div className="flex items-center gap-3">
                        <AccountAvatar
                          name={row.account.alias || row.account.email}
                          seed={row.account.email || row.id}
                          avatarUrl={row.account.avatarUrl}
                          verified={row.account.isVerified}
                        />
                        <div className="min-w-0">
                          <div className="flex items-center gap-1.5">
                            <span className="truncate font-semibold text-slate-900 dark:text-white">
                              {row.account.alias || row.account.email}
                            </span>
                            {row.account.isDemo && (
                              <span className="rounded bg-slate-200/80 px-1.5 py-0.5 text-[10px] font-medium text-slate-600 dark:bg-slate-700 dark:text-slate-300">
                                演示
                              </span>
                            )}
                          </div>
                          <p className="truncate text-[11px] text-slate-500">{row.account.email}</p>
                        </div>
                      </div>
                    </td>
                    <td className="px-3 py-3.5">
                      <div className="flex flex-wrap gap-1">
                        {row.account.paymentsCountry ? (
                          <CountryPill country={row.account.paymentsCountry} />
                        ) : (
                          <span className="text-slate-400">—</span>
                        )}
                        {row.account.playCountry && row.account.playCountry !== row.account.paymentsCountry && (
                          <CountryPill country={row.account.playCountry} prefix="Play" />
                        )}
                      </div>
                    </td>
                    <td className="px-3 py-3.5">
                      <div className="space-y-0.5">
                        {row.account.aiPlanTier ? (
                          <div className="inline-flex items-center gap-1 font-medium text-indigo-600 dark:text-indigo-400">
                            <Sparkles className="h-3 w-3" />
                            <span>{row.account.aiPlanTier}</span>
                            {row.account.aiPlanRole === "shared" && (
                              <span className="rounded bg-indigo-500/10 px-1 text-[10px]">共享</span>
                            )}
                          </div>
                        ) : row.activeSubscriptions[0] ? (
                          <span className="font-medium text-slate-800 dark:text-slate-200">
                            {row.activeSubscriptions[0].product}
                          </span>
                        ) : (
                          <span className="text-slate-400">Free / 无记录</span>
                        )}
                        {row.activeSubscriptions.length > 0 && (
                          <p className="text-[11px] tabular-nums text-slate-400">
                            {row.activeSubscriptions.length} 项付费订阅
                          </p>
                        )}
                      </div>
                    </td>
                    <td className="px-3 py-3.5">
                      <CompactStorageBar quota={row.driveQuota} breakdown={row.googleOneBreakdown} />
                    </td>
                    <td className="px-3 py-3.5">
                      <div className="space-y-1 text-[11px]">
                        <div className="flex items-center gap-1.5">
                          <span className="text-slate-400">GCP:</span>
                          <span className="font-medium text-slate-700 dark:text-slate-300">
                            {row.gcpProjectCount > 0 ? `${row.gcpProjectCount} 项目` : "无"}
                          </span>
                          {row.gcpIdleResourceCount > 0 && (
                            <span className="rounded bg-amber-500/15 px-1 text-[10px] font-semibold text-amber-600">
                              {row.gcpIdleResourceCount} 闲置
                            </span>
                          )}
                        </div>
                        <div className="flex items-center gap-1.5">
                          <span className="text-slate-400">家庭:</span>
                          <span className="truncate max-w-[130px] text-slate-700 dark:text-slate-300">
                            {row.familyLabel
                              ? `${row.familyLabel} (${row.familyRole === "manager" ? "管理员" : "成员"})`
                              : "无"}
                          </span>
                        </div>
                      </div>
                    </td>
                    <td className="px-3 py-3.5">
                      <div className="space-y-1">
                        <StatusBadge status={row.overallStatus} />
                        <p className="text-[10px] text-slate-400">{formatRelativeTime(row.driveLastOkAt)}</p>
                      </div>
                    </td>
                    <td className="px-5 py-3.5 text-right" onClick={(e) => e.stopPropagation()}>
                      <button
                        type="button"
                        disabled={row.account.isDemo}
                        onClick={() => onSyncAccount(row.id)}
                        title="后台无感知刷新该账号全部信息"
                        className="inline-flex items-center gap-1 rounded-lg border border-slate-200 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:border-blue-400 hover:text-blue-600 disabled:opacity-35 dark:border-slate-700 dark:bg-slate-800 dark:text-slate-200"
                      >
                        <RefreshCw className="h-3 w-3" />
                        同步
                      </button>
                    </td>
                  </tr>
                );
              })}
              {filtered.length === 0 && (
                <tr>
                  <td colSpan={7} className="py-10 text-center text-xs text-slate-400">
                    没有匹配搜索条件的账号
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
      </Card>
    </div>
  );
}

function KpiCard({
  icon,
  iconBg,
  title,
  value,
  subtitle,
  onClick,
}: {
  icon: React.ReactNode;
  iconBg: string;
  title: string;
  value: string;
  subtitle: string;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      className="group flex flex-col justify-between rounded-2xl border border-slate-200/80 bg-white p-4 text-left shadow-xs transition hover:border-blue-400/60 hover:shadow-md dark:border-slate-800 dark:bg-slate-900"
    >
      <div className="flex items-center gap-2.5">
        <div className={`flex h-8 w-8 items-center justify-center rounded-xl ${iconBg}`}>{icon}</div>
        <span className="text-xs font-medium text-slate-500 dark:text-slate-400">{title}</span>
      </div>
      <div className="mt-3">
        <p className="truncate text-xl font-bold tracking-tight tabular-nums text-slate-900 dark:text-white">
          {value}
        </p>
        <p className="mt-0.5 truncate text-xs text-slate-500 dark:text-slate-400">{subtitle}</p>
      </div>
    </button>
  );
}
