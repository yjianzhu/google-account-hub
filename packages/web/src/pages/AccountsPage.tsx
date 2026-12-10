import React, { useEffect, useState } from "react";
import type { DashboardSnapshot } from "@gahub/shared";
import { Cloud, KeyRound, Plus, RefreshCw, ShieldCheck, Trash2, UserPlus } from "lucide-react";
import {
  AccountAvatar,
  Card,
  CountryPill,
  Modal,
  OfficialPortalGrid,
  StatusBadge,
  StorageDonutChart,
} from "../components/SharedUI.js";
import { api } from "../lib/api.js";

export function AccountsPage({
  snapshot,
  selectedAccountId,
  onSelectAccount,
  onStartLogin,
  onSyncAccount,
  onToast,
}: {
  snapshot: DashboardSnapshot;
  selectedAccountId: string | null;
  onSelectAccount: (id: string) => void;
  onStartLogin: (targetAccountId?: string | null) => void;
  onSyncAccount: (id: string) => void;
  onToast: (level: "info" | "success" | "warning" | "error", msg: string) => void;
}) {
  const activeRow =
    snapshot.accountRows.find((r) => r.id === selectedAccountId) ?? snapshot.accountRows[0] ?? null;

  const [alias, setAlias] = useState("");
  const [paymentsCountry, setPaymentsCountry] = useState("");
  const [playCountry, setPlayCountry] = useState("");
  const [aiPlanTier, setAiPlanTier] = useState("");
  const [tagsText, setTagsText] = useState("");
  const [notes, setNotes] = useState("");
  const [showManualModal, setShowManualModal] = useState(false);

  // Manual account creation state
  const [newAlias, setNewAlias] = useState("");
  const [newEmail, setNewEmail] = useState("");
  const [newRegion, setNewRegion] = useState("");

  useEffect(() => {
    if (!activeRow) return;
    setAlias(activeRow.account.alias);
    setPaymentsCountry(activeRow.account.paymentsCountry);
    setPlayCountry(activeRow.account.playCountry);
    setAiPlanTier(activeRow.account.aiPlanTier);
    setTagsText(activeRow.account.tags.join(", "));
    setNotes(activeRow.account.notes);
  }, [activeRow?.id, activeRow?.account.updatedAt]);

  const handleSave = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!activeRow) return;
    try {
      await api.updateAccount(activeRow.id, {
        alias,
        paymentsCountry,
        playCountry,
        aiPlanTier,
        tags: tagsText
          .split(/[,，]/)
          .map((t) => t.trim())
          .filter(Boolean),
        notes,
      });
      onToast("success", "账号档案已保存");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "保存失败");
    }
  };

  const handleCreateManual = async (e: React.FormEvent) => {
    e.preventDefault();
    try {
      const res = await api.createAccount({
        alias: newAlias,
        email: newEmail,
        paymentsCountry: newRegion,
      });
      onSelectAccount(res.id);
      setShowManualModal(false);
      setNewAlias("");
      setNewEmail("");
      setNewRegion("");
      onToast("success", "已创建本地账号档案");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "创建失败");
    }
  };

  const handleStartOAuth = async (provider: "google_base" | "google_gcp") => {
    if (!activeRow) return;
    try {
      const res = await api.startOAuth({ targetAccountId: activeRow.id, provider });
      window.open(res.authUrl, "_blank", "noopener,noreferrer");
      onToast("info", "已打开 Google OAuth 授权页，授权完成后自动回写");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "启动 OAuth 失败");
    }
  };

  const handleDelete = async () => {
    if (!activeRow) return;
    if (!window.confirm(`确认删除账号「${activeRow.account.alias || activeRow.account.email}」及其隔离 Chrome 会话目录？`)) {
      return;
    }
    try {
      await api.deleteAccount(activeRow.id, false);
      onToast("success", "已删除账号档案并彻底清理隔离浏览器会话");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "删除失败");
    }
  };

  return (
    <div className="grid grid-cols-1 gap-6 lg:grid-cols-12">
      {/* Left List */}
      <div className="space-y-3 lg:col-span-4">
        <div className="flex items-center justify-between gap-2">
          <button
            type="button"
            onClick={() => onStartLogin(null)}
            className="inline-flex flex-1 items-center justify-center gap-1.5 rounded-xl bg-blue-600 px-3 py-2 text-xs font-semibold text-white hover:bg-blue-700"
          >
            <Plus className="h-3.5 w-3.5" />
            登录添加账号
          </button>
          <button
            type="button"
            onClick={() => setShowManualModal(true)}
            className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 bg-white px-3 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50 dark:border-slate-700 dark:bg-slate-900 dark:text-slate-200"
          >
            <UserPlus className="h-3.5 w-3.5" />
            手工建档
          </button>
        </div>

        <Card className="p-2">
          <div className="space-y-1">
            {snapshot.accountRows.map((row) => {
              const selected = activeRow?.id === row.id;
              return (
                <button
                  key={row.id}
                  type="button"
                  onClick={() => onSelectAccount(row.id)}
                  className={`flex w-full items-center gap-3 rounded-xl px-3 py-2.5 text-left transition ${
                    selected
                      ? "bg-blue-600/10 text-blue-700 dark:bg-blue-500/15 dark:text-blue-300"
                      : "hover:bg-slate-100/80 dark:hover:bg-slate-800/60"
                  }`}
                >
                  <AccountAvatar
                    name={row.account.alias || row.account.email}
                    seed={row.account.email || row.id}
                    avatarUrl={row.account.avatarUrl}
                    verified={row.account.isVerified}
                    size="sm"
                  />
                  <div className="min-w-0 flex-1">
                    <p className="truncate text-xs font-semibold">{row.account.alias || row.account.email}</p>
                    <p className="truncate text-[11px] text-slate-500">{row.account.email || "未绑定邮箱"}</p>
                  </div>
                  <span
                    className={`h-2 w-2 shrink-0 rounded-full ${
                      row.overallStatus === "ok"
                        ? "bg-emerald-500"
                        : row.overallStatus === "auth_required"
                        ? "bg-rose-500"
                        : "bg-slate-300"
                    }`}
                  />
                </button>
              );
            })}
            {snapshot.accountRows.length === 0 && (
              <p className="py-8 text-center text-xs text-slate-400">暂无账号</p>
            )}
          </div>
        </Card>
      </div>

      {/* Right Workspace */}
      <div className="space-y-5 lg:col-span-8">
        {activeRow ? (
          <>
            <Card>
              <div className="flex flex-wrap items-center justify-between gap-4">
                <div className="flex items-center gap-3.5">
                  <AccountAvatar
                    name={activeRow.account.alias || activeRow.account.email}
                    seed={activeRow.account.email || activeRow.id}
                    avatarUrl={activeRow.account.avatarUrl}
                    verified={activeRow.account.isVerified}
                    size="lg"
                  />
                  <div>
                    <div className="flex flex-wrap items-center gap-2">
                      <h2 className="text-lg font-bold text-slate-900 dark:text-white">
                        {activeRow.account.alias || activeRow.account.email}
                      </h2>
                      <StatusBadge status={activeRow.overallStatus} />
                      {activeRow.account.paymentsCountry && <CountryPill country={activeRow.account.paymentsCountry} />}
                    </div>
                    <p className="text-xs text-slate-500">{activeRow.account.email}</p>
                  </div>
                </div>
                <div className="flex flex-wrap items-center gap-2">
                  <button
                    type="button"
                    disabled={activeRow.account.isDemo}
                    onClick={() => onSyncAccount(activeRow.id)}
                    className="inline-flex items-center gap-1.5 rounded-xl bg-blue-600 px-3.5 py-2 text-xs font-semibold text-white hover:bg-blue-700 disabled:opacity-40"
                  >
                    <RefreshCw className="h-3.5 w-3.5" />
                    后台全量同步
                  </button>
                  <button
                    type="button"
                    disabled={activeRow.account.isDemo}
                    onClick={() => onStartLogin(activeRow.id)}
                    className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 px-3 py-2 text-xs font-medium hover:bg-slate-50 disabled:opacity-40 dark:border-slate-700 dark:hover:bg-slate-800"
                  >
                    <KeyRound className="h-3.5 w-3.5" />
                    {activeRow.account.sessionProfileId ? "重新验证" : "登录绑定会话"}
                  </button>
                  <button
                    type="button"
                    onClick={handleDelete}
                    className="inline-flex items-center gap-1 rounded-xl border border-rose-200 px-3 py-2 text-xs font-medium text-rose-600 hover:bg-rose-50 dark:border-rose-900/60 dark:hover:bg-rose-950/40"
                  >
                    <Trash2 className="h-3.5 w-3.5" />
                    删除
                  </button>
                </div>
              </div>

              {/* Connection tracks */}
              <div className="mt-5 grid grid-cols-1 gap-3 border-t border-slate-100 pt-4 sm:grid-cols-3 dark:border-slate-800">
                <div className="rounded-xl bg-slate-50 p-3 dark:bg-slate-800/60">
                  <div className="flex items-center justify-between text-xs">
                    <span className="font-semibold">主轨：隔离 Chrome 会话</span>
                    <ShieldCheck
                      className={`h-4 w-4 ${activeRow.account.sessionProfileId ? "text-emerald-500" : "text-slate-400"}`}
                    />
                  </div>
                  <p className="mt-1 text-[11px] text-slate-500">
                    {activeRow.account.sessionProfileId
                      ? `已隔离绑定 (${activeRow.account.sessionStatus})`
                      : "未绑定隔离会话"}
                  </p>
                </div>

                <div className="rounded-xl bg-slate-50 p-3 dark:bg-slate-800/60">
                  <div className="flex items-center justify-between text-xs">
                    <span className="font-semibold">可选：Drive 官方 API</span>
                    <button
                      type="button"
                      disabled={activeRow.account.isDemo || !snapshot.environment.oauthClientConfigured}
                      onClick={() => handleStartOAuth("google_base")}
                      className="text-[11px] font-medium text-blue-600 hover:underline disabled:opacity-40"
                    >
                      授权加速
                    </button>
                  </div>
                  <p className="mt-1 text-[11px] text-slate-500">
                    {activeRow.connections.some((c) => c.provider === "google_base")
                      ? "已授权 drive.file 精确字节查询"
                      : "可选（在设置配置 OAuth 后可用）"}
                  </p>
                </div>

                <div className="rounded-xl bg-slate-50 p-3 dark:bg-slate-800/60">
                  <div className="flex items-center justify-between text-xs">
                    <span className="font-semibold">可选：GCP 官方 API</span>
                    <button
                      type="button"
                      disabled={activeRow.account.isDemo || !snapshot.environment.oauthClientConfigured}
                      onClick={() => handleStartOAuth("google_gcp")}
                      className="inline-flex items-center gap-0.5 text-[11px] font-medium text-blue-600 hover:underline disabled:opacity-40"
                    >
                      <Cloud className="h-3 w-3" /> 增量授权
                    </button>
                  </div>
                  <p className="mt-1 text-[11px] text-slate-500">
                    {activeRow.connections.some((c) => c.provider === "google_gcp")
                      ? "已授权 Compute/Billing 只读扫描"
                      : "默认由控制台无头采集项目与赠金"}
                  </p>
                </div>
              </div>
            </Card>

            <div className="grid grid-cols-1 gap-5 md:grid-cols-2">
              <Card>
                <h3 className="mb-3 text-sm font-semibold">存储构成快照</h3>
                <StorageDonutChart quota={activeRow.driveQuota} breakdown={activeRow.googleOneBreakdown} height={175} />
              </Card>
              <Card>
                <h3 className="mb-3 text-sm font-semibold">官方页面一键直达（?authuser）</h3>
                <OfficialPortalGrid email={activeRow.account.email} />
              </Card>
            </div>

            <Card>
              <h3 className="mb-4 text-sm font-semibold">档案编辑</h3>
              <form onSubmit={handleSave} className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                <Field label="自定义别名" value={alias} onChange={setAlias} />
                <Field label="AI 套餐等级" value={aiPlanTier} onChange={setAiPlanTier} placeholder="例如 Google AI Ultra" />
                <Field label="付款资料地区" value={paymentsCountry} onChange={setPaymentsCountry} placeholder="例如 美国 / 日本" />
                <Field label="Google Play 地区" value={playCountry} onChange={setPlayCountry} placeholder="例如 美国 / 日本" />
                <Field label="标签（逗号分隔）" value={tagsText} onChange={setTagsText} />
                <Field label="备注" value={notes} onChange={setNotes} />
                <div className="sm:col-span-2 flex justify-end">
                  <button
                    type="submit"
                    className="rounded-xl bg-slate-900 px-4 py-2 text-xs font-semibold text-white hover:bg-slate-800 dark:bg-white dark:text-slate-900"
                  >
                    保存更改
                  </button>
                </div>
              </form>
            </Card>
          </>
        ) : (
          <Card className="py-16 text-center text-sm text-slate-400">请选择或添加一个 Google 账号</Card>
        )}
      </div>

      {showManualModal && (
        <Modal title="手工建立账号档案" onClose={() => setShowManualModal(false)}>
          <form onSubmit={handleCreateManual} className="space-y-4">
            <Field label="显示别名" value={newAlias} onChange={setNewAlias} placeholder="例如 Google-01" />
            <Field label="Google 邮箱" value={newEmail} onChange={setNewEmail} placeholder="user@gmail.com" />
            <Field label="付款地区" value={newRegion} onChange={setNewRegion} placeholder="美国 / 日本 / 香港" />
            <div className="flex justify-end gap-2 pt-2">
              <button
                type="button"
                onClick={() => setShowManualModal(false)}
                className="rounded-lg border border-slate-200 px-3.5 py-2 text-xs font-medium dark:border-slate-700"
              >
                取消
              </button>
              <button
                type="submit"
                disabled={!newAlias.trim() && !newEmail.trim()}
                className="rounded-lg bg-blue-600 px-4 py-2 text-xs font-semibold text-white hover:bg-blue-700 disabled:opacity-40"
              >
                创建档案
              </button>
            </div>
          </form>
        </Modal>
      )}
    </div>
  );
}

function Field({
  label,
  value,
  onChange,
  placeholder,
}: {
  label: string;
  value: string;
  onChange: (v: string) => void;
  placeholder?: string;
}) {
  return (
    <label className="block space-y-1">
      <span className="text-xs font-medium text-slate-600 dark:text-slate-400">{label}</span>
      <input
        type="text"
        value={value}
        onChange={(e) => onChange(e.target.value)}
        placeholder={placeholder}
        className="w-full rounded-xl border border-slate-200 bg-white px-3 py-2 text-xs outline-none focus:border-blue-500 dark:border-slate-700 dark:bg-slate-950"
      />
    </label>
  );
}
