import React, { useState } from "react";
import {
  formatCurrencyMinor,
  formatGoogleOneBytes,
  maskSub,
  type AccountDashboardRow,
} from "@gahub/shared";
import {
  ClipboardPaste,
  KeyRound,
  RefreshCw,
  SlidersHorizontal,
  Sparkles,
  X,
} from "lucide-react";
import {
  AccountAvatar,
  CountryPill,
  formatRelativeTime,
  Modal,
  OfficialPortalGrid,
  StatusBadge,
  StorageDonutChart,
} from "./SharedUI.js";
import { api } from "../lib/api.js";

export function AccountInspectorDrawer({
  row,
  onClose,
  onSync,
  onReverify,
  onEdit,
  onToast,
}: {
  row: AccountDashboardRow;
  onClose: () => void;
  onSync: (accountId: string) => void;
  onReverify: (accountId: string) => void;
  onEdit: (accountId: string) => void;
  onToast: (level: "info" | "success" | "warning" | "error", msg: string) => void;
}) {
  const [showImport, setShowImport] = useState(false);
  const [rawText, setRawText] = useState("");
  const [importing, setImporting] = useState(false);

  const handleImport = async () => {
    if (!rawText.trim()) return;
    setImporting(true);
    try {
      await api.smartImport(row.id, rawText);
      onToast("success", "已智能解析并写入账号信息");
      setRawText("");
      setShowImport(false);
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "解析失败");
    } finally {
      setImporting(false);
    }
  };

  return (
    <aside className="flex h-full w-96 shrink-0 flex-col border-l border-slate-200 bg-white dark:border-slate-800 dark:bg-slate-900">
      <div className="flex items-start justify-between border-b border-slate-200 p-4 dark:border-slate-800">
        <div className="flex min-w-0 items-center gap-3">
          <AccountAvatar
            name={row.account.alias || row.account.email}
            seed={row.account.email || row.id}
            avatarUrl={row.account.avatarUrl}
            verified={row.account.isVerified}
            size="lg"
          />
          <div className="min-w-0">
            <h3 className="truncate text-sm font-semibold text-slate-900 dark:text-white">
              {row.account.alias || row.account.email}
            </h3>
            <p className="truncate text-xs text-slate-500">{row.account.email || "未绑定邮箱"}</p>
            <div className="mt-1.5 flex flex-wrap items-center gap-1.5">
              <StatusBadge status={row.overallStatus} />
              {row.account.aiPlanTier && (
                <span className="inline-flex items-center gap-1 rounded-full bg-indigo-500/12 px-2 py-0.5 text-[11px] font-medium text-indigo-600 dark:text-indigo-400">
                  <Sparkles className="h-3 w-3" />
                  {row.account.aiPlanTier}
                </span>
              )}
            </div>
          </div>
        </div>
        <button
          type="button"
          onClick={onClose}
          className="rounded-lg p-1 text-slate-400 hover:bg-slate-100 hover:text-slate-700 dark:hover:bg-slate-800"
        >
          <X className="h-4 w-4" />
        </button>
      </div>

      <div className="flex-1 space-y-5 overflow-y-auto p-4">
        {/* Actions */}
        <div className="grid grid-cols-2 gap-2">
          <button
            type="button"
            disabled={row.account.isDemo}
            onClick={() => onSync(row.id)}
            className="inline-flex items-center justify-center gap-1.5 rounded-xl bg-blue-600 px-3 py-2 text-xs font-semibold text-white hover:bg-blue-700 disabled:opacity-40"
          >
            <RefreshCw className="h-3.5 w-3.5" />
            立即全量同步
          </button>
          <button
            type="button"
            disabled={row.account.isDemo}
            onClick={() => onReverify(row.id)}
            className="inline-flex items-center justify-center gap-1.5 rounded-xl border border-slate-200 px-3 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-40 dark:border-slate-700 dark:text-slate-200 dark:hover:bg-slate-800"
          >
            <KeyRound className="h-3.5 w-3.5" />
            {row.account.sessionProfileId ? "重新验证会话" : "绑定 Chrome 登录"}
          </button>
          <button
            type="button"
            onClick={() => onEdit(row.id)}
            className="inline-flex items-center justify-center gap-1.5 rounded-xl border border-slate-200 px-3 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50 dark:border-slate-700 dark:text-slate-200 dark:hover:bg-slate-800"
          >
            <SlidersHorizontal className="h-3.5 w-3.5" />
            编辑档案
          </button>
          <button
            type="button"
            disabled={row.account.isDemo}
            onClick={() => setShowImport(true)}
            className="inline-flex items-center justify-center gap-1.5 rounded-xl border border-slate-200 px-3 py-2 text-xs font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-40 dark:border-slate-700 dark:text-slate-200 dark:hover:bg-slate-800"
          >
            <ClipboardPaste className="h-3.5 w-3.5" />
            智能粘贴导入
          </button>
        </div>

        {/* Storage Breakdown */}
        {(row.driveQuota || row.googleOneBreakdown) && (
          <div className="space-y-3 rounded-xl border border-slate-200/80 p-3.5 dark:border-slate-800">
            <div className="flex items-center justify-between">
              <span className="text-xs font-semibold text-slate-900 dark:text-white">存储空间构成</span>
              {row.storagePoolLabel && (
                <span className="rounded-md bg-indigo-500/10 px-2 py-0.5 text-[11px] font-medium text-indigo-600 dark:text-indigo-400">
                  {row.storagePoolLabel}
                </span>
              )}
            </div>
            <StorageDonutChart quota={row.driveQuota} breakdown={row.googleOneBreakdown} height={150} />
            <div className="space-y-1.5 text-xs tabular-nums">
              <div className="flex justify-between">
                <span className="flex items-center gap-1.5 text-slate-500">
                  <span className="h-2 w-2 rounded-full bg-blue-500" /> Google Drive
                </span>
                <span className="font-medium">
                  {formatGoogleOneBytes(row.googleOneBreakdown?.driveBytes ?? row.driveQuota?.usageInDriveBytes)}
                </span>
              </div>
              {row.googleOneBreakdown?.gmailBytes != null && (
                <div className="flex justify-between">
                  <span className="flex items-center gap-1.5 text-slate-500">
                    <span className="h-2 w-2 rounded-full bg-rose-500" /> Gmail
                  </span>
                  <span className="font-medium">{formatGoogleOneBytes(row.googleOneBreakdown.gmailBytes)}</span>
                </div>
              )}
              {row.googleOneBreakdown?.photosBytes != null && (
                <div className="flex justify-between">
                  <span className="flex items-center gap-1.5 text-slate-500">
                    <span className="h-2 w-2 rounded-full bg-emerald-500" /> Google 相册
                  </span>
                  <span className="font-medium">{formatGoogleOneBytes(row.googleOneBreakdown.photosBytes)}</span>
                </div>
              )}
            </div>
          </div>
        )}

        {/* Active Subscriptions */}
        {row.activeSubscriptions.length > 0 && (
          <div className="space-y-2 rounded-xl border border-slate-200/80 p-3.5 dark:border-slate-800">
            <span className="text-xs font-semibold text-slate-900 dark:text-white">活跃订阅（付款人）</span>
            <div className="space-y-2">
              {row.activeSubscriptions.map((sub) => (
                <div key={sub.id} className="flex items-center justify-between text-xs">
                  <div>
                    <p className="font-medium text-slate-800 dark:text-slate-200">{sub.product}</p>
                    {sub.planName && <p className="text-[11px] text-slate-400">{sub.planName}</p>}
                  </div>
                  <span className="font-semibold tabular-nums text-slate-900 dark:text-white">
                    {formatCurrencyMinor(sub.regularAmountMinor, sub.currency)}
                  </span>
                </div>
              ))}
            </div>
          </div>
        )}

        {/* Metadata */}
        <div className="space-y-2 rounded-xl border border-slate-200/80 p-3.5 text-xs dark:border-slate-800">
          <span className="font-semibold text-slate-900 dark:text-white">基础档案</span>
          <div className="flex items-center justify-between">
            <span className="text-slate-500">付款资料地区</span>
            {row.account.paymentsCountry ? <CountryPill country={row.account.paymentsCountry} /> : <span className="text-slate-400">—</span>}
          </div>
          <div className="flex items-center justify-between">
            <span className="text-slate-500">Play 商店地区</span>
            {row.account.playCountry ? <CountryPill country={row.account.playCountry} /> : <span className="text-slate-400">—</span>}
          </div>
          <div className="flex items-center justify-between">
            <span className="text-slate-500">家庭组</span>
            <span className="font-medium">{row.familyLabel || "未加入"}</span>
          </div>
          <div className="flex items-center justify-between">
            <span className="text-slate-500">GCP 项目</span>
            <span className="font-medium">{row.gcpProjectCount > 0 ? `${row.gcpProjectCount} 个项目` : "无"}</span>
          </div>
          <div className="flex items-center justify-between">
            <span className="text-slate-500">AI 权益</span>
            <span className="font-medium">{row.account.aiCreditsInfo || row.account.aiPlanTier || "未配置"}</span>
          </div>
          {row.account.googleSub && (
            <div className="flex items-center justify-between">
              <span className="text-slate-500">OIDC 指纹</span>
              <span className="font-mono text-[11px] text-slate-500">{maskSub(row.account.googleSub)}</span>
            </div>
          )}
          <div className="flex items-center justify-between">
            <span className="text-slate-500">上次同步</span>
            <span className="text-slate-600 dark:text-slate-300">{formatRelativeTime(row.driveLastOkAt)}</span>
          </div>
        </div>

        {/* Official Portals */}
        <div className="space-y-2">
          <span className="text-xs font-semibold text-slate-900 dark:text-white">官方页面直达（?authuser）</span>
          <OfficialPortalGrid email={row.account.email} />
        </div>
      </div>

      {showImport && (
        <Modal
          title={`智能粘贴导入 — ${row.account.alias || row.account.email}`}
          subtitle="可粘贴来自 Google One、Payments、Play、Families 或 GCP Billing 页面的可见文本自动解析"
          onClose={() => setShowImport(false)}
        >
          <div className="space-y-4">
            <textarea
              rows={8}
              value={rawText}
              onChange={(e) => setRawText(e.target.value)}
              placeholder="在此粘贴页面文本（例如 Google One 存储分项、订阅价格与续费日期、家庭组成员列表、付款地区或 GCP 赠金信息）…"
              className="w-full rounded-xl border border-slate-200 bg-slate-50 p-3 text-xs outline-none focus:border-blue-500 dark:border-slate-700 dark:bg-slate-950"
            />
            <div className="flex justify-end gap-2">
              <button
                type="button"
                onClick={() => setShowImport(false)}
                className="rounded-lg border border-slate-200 px-3.5 py-2 text-xs font-medium dark:border-slate-700"
              >
                取消
              </button>
              <button
                type="button"
                disabled={importing || !rawText.trim()}
                onClick={handleImport}
                className="rounded-lg bg-blue-600 px-4 py-2 text-xs font-semibold text-white hover:bg-blue-700 disabled:opacity-50"
              >
                {importing ? "解析中…" : "解析并写入"}
              </button>
            </div>
          </div>
        </Modal>
      )}
    </aside>
  );
}
