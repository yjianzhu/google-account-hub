import React, { useCallback, useEffect, useState } from "react";
import type { DashboardSnapshot, RemoteLoginSessionInfo, SyncJobProgress } from "@gahub/shared";
import {
  Bell,
  Cloud,
  CreditCard,
  HardDrive,
  LayoutGrid,
  Moon,
  PanelRight,
  Plus,
  RefreshCw,
  Settings,
  Sparkles,
  Sun,
  UserCircle2,
  Users,
} from "lucide-react";
import { api, subscribeServerEvents } from "./lib/api.js";
import { LoginModal } from "./components/LoginModal.js";
import { SyncProgressTray } from "./components/SyncProgressTray.js";
import { AccountInspectorDrawer } from "./components/AccountInspectorDrawer.js";
import { OverviewPage } from "./pages/OverviewPage.js";
import { AccountsPage } from "./pages/AccountsPage.js";
import { StoragePage } from "./pages/StoragePage.js";
import { SubscriptionsPage } from "./pages/SubscriptionsPage.js";
import { CloudPage } from "./pages/CloudPage.js";
import { FamilyPage } from "./pages/FamilyPage.js";
import { AIQuotaPage } from "./pages/AIQuotaPage.js";
import { AlertsPage } from "./pages/AlertsPage.js";
import { SettingsPage } from "./pages/SettingsPage.js";

type SectionKey =
  | "overview"
  | "accounts"
  | "storage"
  | "subscriptions"
  | "cloud"
  | "family"
  | "ai_quota"
  | "alerts"
  | "settings";

const NAV_ITEMS: Array<{ key: SectionKey; label: string; icon: React.ComponentType<{ className?: string }> }> = [
  { key: "overview", label: "总览", icon: LayoutGrid },
  { key: "accounts", label: "账号中心", icon: UserCircle2 },
  { key: "storage", label: "存储空间", icon: HardDrive },
  { key: "subscriptions", label: "订阅与账单", icon: CreditCard },
  { key: "cloud", label: "云资源 GCP", icon: Cloud },
  { key: "family", label: "家庭组", icon: Users },
  { key: "ai_quota", label: "AI 额度", icon: Sparkles },
  { key: "alerts", label: "提醒中心", icon: Bell },
  { key: "settings", label: "设置", icon: Settings },
];

export function App() {
  const [snapshot, setSnapshot] = useState<DashboardSnapshot | null>(null);
  const [section, setSection] = useState<SectionKey>("overview");
  const [selectedAccountId, setSelectedAccountId] = useState<string | null>(null);
  const [inspectorOpen, setInspectorOpen] = useState(false);
  const [loginSession, setLoginSession] = useState<RemoteLoginSessionInfo | null>(null);
  const [jobs, setJobs] = useState<SyncJobProgress[]>([]);
  const [toast, setToast] = useState<{ level: string; message: string } | null>(null);
  const [dark, setDark] = useState(() => window.matchMedia?.("(prefers-color-scheme: dark)").matches ?? false);
  const [syncingAll, setSyncingAll] = useState(false);

  const showToast = useCallback((level: "info" | "success" | "warning" | "error", message: string) => {
    setToast({ level, message });
    setTimeout(() => {
      setToast((prev) => (prev?.message === message ? null : prev));
    }, 4000);
  }, []);

  const loadSnapshot = useCallback(async () => {
    try {
      const snap = await api.getSnapshot();
      setSnapshot(snap);
      if (snap.activeJobs.length > 0) {
        setJobs(snap.activeJobs);
      }
      setSelectedAccountId((prev) => {
        if (prev && snap.accountRows.some((r) => r.id === prev)) return prev;
        return snap.accountRows[0]?.id ?? null;
      });
    } catch (err) {
      showToast("error", err instanceof Error ? err.message : "无法连接到本地 Hub 服务");
    }
  }, [showToast]);

  useEffect(() => {
    document.documentElement.classList.toggle("dark", dark);
  }, [dark]);

  useEffect(() => {
    void loadSnapshot();
    const unsub = subscribeServerEvents((ev) => {
      if (ev.type === "snapshot_updated") {
        void loadSnapshot();
      } else if (ev.type === "sync_progress") {
        setJobs((prev) => {
          const next = prev.filter((j) => j.jobId !== ev.job.jobId);
          return [ev.job, ...next];
        });
      } else if (ev.type === "login_status") {
        setLoginSession(ev.session);
        if (ev.session.status === "completed") {
          setTimeout(() => {
            setLoginSession((cur) => (cur?.loginId === ev.session.loginId ? null : cur));
          }, 1200);
        }
      } else if (ev.type === "toast") {
        showToast(ev.level, ev.message);
      }
    });
    return unsub;
  }, [loadSnapshot, showToast]);

  const handleStartLogin = async (targetAccountId: string | null = null) => {
    try {
      const res = await api.startLogin({ targetAccountId, preferredMode: "auto" });
      setLoginSession(res.session);
    } catch (err) {
      showToast("error", err instanceof Error ? err.message : "启动登录失败");
    }
  };

  const handleSyncAll = async () => {
    setSyncingAll(true);
    try {
      await api.syncAll();
      showToast("info", "已启动全账号后台无感知同步");
    } catch (err) {
      showToast("error", err instanceof Error ? err.message : "启动同步失败");
    } finally {
      setTimeout(() => setSyncingAll(false), 1200);
    }
  };

  const handleSyncAccount = async (id: string) => {
    try {
      await api.syncAccount(id);
    } catch (err) {
      showToast("error", err instanceof Error ? err.message : "启动同步失败");
    }
  };

  const selectedRow = snapshot?.accountRows.find((r) => r.id === selectedAccountId) ?? null;

  return (
    <div className="flex h-screen w-screen overflow-hidden bg-slate-50 text-slate-900 dark:bg-slate-950 dark:text-slate-100">
      {/* Sidebar */}
      <aside className="flex w-60 shrink-0 flex-col border-r border-slate-200 bg-white dark:border-slate-800 dark:bg-slate-900">
        <div className="flex items-center gap-2.5 border-b border-slate-100 px-5 py-4 dark:border-slate-800">
          <div className="flex h-8 w-8 items-center justify-center rounded-xl bg-gradient-to-br from-blue-600 to-indigo-600 text-sm font-bold text-white shadow-sm">
            G
          </div>
          <div className="min-w-0">
            <h1 className="truncate text-sm font-bold tracking-tight">Google Account Hub</h1>
            <p className="text-[10px] font-medium text-slate-400">Cross-Platform WebUI · v1.0</p>
          </div>
        </div>

        <nav className="flex-1 space-y-1 overflow-y-auto px-3 py-4">
          {NAV_ITEMS.map((item) => {
            const Icon = item.icon;
            const active = section === item.key;
            const badge =
              item.key === "alerts" && (snapshot?.summary.unacknowledgedAlertCount ?? 0) > 0
                ? snapshot!.summary.unacknowledgedAlertCount
                : item.key === "accounts" && (snapshot?.summary.totalAccounts ?? 0) > 0
                ? snapshot!.summary.totalAccounts
                : null;
            return (
              <button
                key={item.key}
                type="button"
                onClick={() => setSection(item.key)}
                className={`flex w-full items-center justify-between rounded-xl px-3 py-2 text-xs font-medium transition ${
                  active
                    ? "bg-blue-600/10 text-blue-700 dark:bg-blue-500/15 dark:text-blue-300"
                    : "text-slate-600 hover:bg-slate-100 hover:text-slate-900 dark:text-slate-400 dark:hover:bg-slate-800/70 dark:hover:text-slate-100"
                }`}
              >
                <span className="flex items-center gap-2.5">
                  <Icon className="h-4 w-4" />
                  {item.label}
                </span>
                {badge != null && (
                  <span
                    className={`rounded-full px-1.5 py-0.5 text-[10px] font-semibold tabular-nums ${
                      item.key === "alerts"
                        ? "bg-rose-500 text-white"
                        : "bg-slate-100 text-slate-500 dark:bg-slate-800 dark:text-slate-400"
                    }`}
                  >
                    {badge}
                  </span>
                )}
              </button>
            );
          })}
        </nav>

        <div className="border-t border-slate-100 p-3 text-[11px] text-slate-400 dark:border-slate-800">
          <div className="flex items-center justify-between">
            <span className="flex items-center gap-1.5">
              <span
                className={`h-2 w-2 rounded-full ${
                  snapshot?.environment.chromeDetected ? "bg-emerald-500" : "bg-amber-500"
                }`}
              />
              {snapshot?.environment.chromeDetected ? "Chrome 引擎就绪" : "未检测到 Chrome"}
            </span>
            <button
              type="button"
              onClick={() => setDark((d) => !d)}
              className="rounded-lg p-1 text-slate-400 hover:bg-slate-100 hover:text-slate-700 dark:hover:bg-slate-800"
              title="切换浅色/深色主题"
            >
              {dark ? <Sun className="h-3.5 w-3.5" /> : <Moon className="h-3.5 w-3.5" />}
            </button>
          </div>
        </div>
      </aside>

      {/* Main Column */}
      <div className="flex min-w-0 flex-1 flex-col">
        {/* Top Toolbar */}
        <header className="flex h-14 shrink-0 items-center justify-between border-b border-slate-200 bg-white/85 px-6 backdrop-blur-sm dark:border-slate-800 dark:bg-slate-900/85">
          <h2 className="text-sm font-bold text-slate-900 dark:text-white">
            {NAV_ITEMS.find((n) => n.key === section)?.label}
          </h2>
          <div className="flex items-center gap-2.5">
            <button
              type="button"
              onClick={() => handleStartLogin(null)}
              className="inline-flex items-center gap-1.5 rounded-xl bg-blue-600 px-3.5 py-1.5 text-xs font-semibold text-white shadow-xs hover:bg-blue-700"
            >
              <Plus className="h-3.5 w-3.5" />
              登录添加账号
            </button>
            <button
              type="button"
              disabled={syncingAll}
              onClick={handleSyncAll}
              className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-40 dark:border-slate-700 dark:bg-slate-800 dark:text-slate-200"
            >
              <RefreshCw className={`h-3.5 w-3.5 ${syncingAll ? "animate-spin" : ""}`} />
              全部刷新
            </button>
            {selectedRow && (
              <button
                type="button"
                onClick={() => setInspectorOpen((o) => !o)}
                className={`rounded-xl border p-1.5 transition ${
                  inspectorOpen
                    ? "border-blue-500/40 bg-blue-50 text-blue-600 dark:bg-blue-950/50 dark:text-blue-400"
                    : "border-slate-200 bg-white text-slate-500 hover:text-slate-800 dark:border-slate-700 dark:bg-slate-800"
                }`}
                title="切换右侧详情面板"
              >
                <PanelRight className="h-4 w-4" />
              </button>
            )}
          </div>
        </header>

        <div className="flex min-h-0 flex-1 overflow-hidden">
          <main className="flex-1 overflow-y-auto p-6">
            {!snapshot ? (
              <div className="flex h-full items-center justify-center text-sm text-slate-400">
                正在连接本地 Google Account Hub 服务…
              </div>
            ) : section === "overview" ? (
              <OverviewPage
                snapshot={snapshot}
                selectedAccountId={selectedAccountId}
                onSelectAccount={(id) => {
                  setSelectedAccountId(id);
                  setInspectorOpen(true);
                }}
                onStartLogin={handleStartLogin}
                onSyncAccount={handleSyncAccount}
                onLoadDemo={async () => {
                  await api.loadDemo();
                  showToast("success", "已载入演示数据");
                }}
                onNavigate={(k) => setSection(k as SectionKey)}
              />
            ) : section === "accounts" ? (
              <AccountsPage
                snapshot={snapshot}
                selectedAccountId={selectedAccountId}
                onSelectAccount={setSelectedAccountId}
                onStartLogin={handleStartLogin}
                onSyncAccount={handleSyncAccount}
                onToast={showToast}
              />
            ) : section === "storage" ? (
              <StoragePage
                snapshot={snapshot}
                selectedAccountId={selectedAccountId}
                onSelectAccount={setSelectedAccountId}
                onToast={showToast}
              />
            ) : section === "subscriptions" ? (
              <SubscriptionsPage snapshot={snapshot} onToast={showToast} />
            ) : section === "cloud" ? (
              <CloudPage snapshot={snapshot} onToast={showToast} />
            ) : section === "family" ? (
              <FamilyPage snapshot={snapshot} onToast={showToast} />
            ) : section === "ai_quota" ? (
              <AIQuotaPage snapshot={snapshot} />
            ) : section === "alerts" ? (
              <AlertsPage snapshot={snapshot} onToast={showToast} />
            ) : (
              <SettingsPage snapshot={snapshot} onToast={showToast} />
            )}
          </main>

          {inspectorOpen && selectedRow && (
            <AccountInspectorDrawer
              row={selectedRow}
              onClose={() => setInspectorOpen(false)}
              onSync={handleSyncAccount}
              onReverify={(id) => handleStartLogin(id)}
              onEdit={(id) => {
                setSelectedAccountId(id);
                setSection("accounts");
              }}
              onToast={showToast}
            />
          )}
        </div>
      </div>

      {/* Modals, Progress Tray & Toast */}
      {loginSession && snapshot && (
        <LoginModal
          session={loginSession}
          env={snapshot.environment}
          onClose={() => setLoginSession(null)}
          onToast={showToast}
        />
      )}

      <SyncProgressTray
        jobs={jobs}
        onDismiss={(jobId) => setJobs((prev) => prev.filter((j) => j.jobId !== jobId))}
      />

      {toast && (
        <div
          className={`fixed left-1/2 top-4 z-50 -translate-x-1/2 rounded-full px-4 py-2 text-xs font-medium text-white shadow-lg ${
            toast.level === "error"
              ? "bg-rose-600"
              : toast.level === "warning"
              ? "bg-amber-600"
              : toast.level === "success"
              ? "bg-emerald-600"
              : "bg-slate-900 dark:bg-slate-700"
          }`}
        >
          {toast.message}
        </div>
      )}
    </div>
  );
}
