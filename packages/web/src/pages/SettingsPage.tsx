import React, { useState } from "react";
import type { DashboardSnapshot } from "@gahub/shared";
import { CheckCircle2, Database, Download, Key, Monitor, Trash2, Upload } from "lucide-react";
import { Card } from "../components/SharedUI.js";
import { api } from "../lib/api.js";

export function SettingsPage({
  snapshot,
  onToast,
}: {
  snapshot: DashboardSnapshot;
  onToast: (level: "info" | "success" | "warning" | "error", msg: string) => void;
}) {
  const env = snapshot.environment;
  const [syncInterval, setSyncInterval] = useState(String(env.syncIntervalMinutes));
  const [webhookUrl, setWebhookUrl] = useState("");
  const [oauthJson, setOauthJson] = useState("");
  const [clientId, setClientId] = useState("");
  const [clientSecret, setClientSecret] = useState("");
  const hasDemo = snapshot.accountRows.some((r) => r.account.isDemo);

  const handleSavePrefs = async (e: React.FormEvent) => {
    e.preventDefault();
    try {
      await api.updateSettings({
        syncIntervalMinutes: Number(syncInterval) || 360,
        ...(webhookUrl.trim() ? { webhookUrl: webhookUrl.trim() } : {}),
      });
      onToast("success", "同步与通知设置已更新");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "保存失败");
    }
  };

  const handleUploadOAuthFile = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    const text = await file.text();
    try {
      await api.saveOAuthConfig({ rawJson: text });
      onToast("success", "已加密保存 Google OAuth 客户端配置");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "解析 JSON 失败");
    }
  };

  const handleSaveOAuthManual = async (e: React.FormEvent) => {
    e.preventDefault();
    try {
      if (oauthJson.trim()) {
        await api.saveOAuthConfig({ rawJson: oauthJson });
      } else {
        await api.saveOAuthConfig({ clientId, clientSecret });
      }
      setOauthJson("");
      setClientId("");
      setClientSecret("");
      onToast("success", "已加密保存 OAuth 客户端配置");
    } catch (err) {
      onToast("error", err instanceof Error ? err.message : "保存失败");
    }
  };

  return (
    <div className="mx-auto max-w-4xl space-y-6">
      {/* Runtime & Browser Engine */}
      <Card className="space-y-4">
        <div className="flex items-center gap-2">
          <Monitor className="h-4 w-4 text-blue-500" />
          <h3 className="text-sm font-semibold">跨平台运行环境与隔离 Chrome 引擎</h3>
        </div>
        <div className="grid grid-cols-1 gap-3 text-xs sm:grid-cols-2">
          <InfoTile label="运行平台" value={env.platform} />
          <InfoTile
            label="推荐登录模式"
            value={env.hasDisplay ? "桌面本地正版 Chrome 窗口" : "无头服务器远程安全视口 (WebSocket Screencast)"}
          />
          <InfoTile
            label="已检测浏览器"
            value={env.chromeDetected ? `${env.chromeName} (${env.chromePath})` : "未检测到（请安装 Chrome 或设 GAHUB_CHROME_PATH）"}
          />
          <InfoTile label="本地数据与隔离 Profile 目录" value={env.dataDir} mono />
        </div>
      </Card>

      {/* Sync Frequency & Webhook */}
      <Card className="space-y-4">
        <h3 className="text-sm font-semibold">后台无感知调度 & 通知 Webhook</h3>
        <form onSubmit={handleSavePrefs} className="grid grid-cols-1 gap-4 text-xs sm:grid-cols-2">
          <label className="space-y-1">
            <span className="text-slate-500">自动后台刷新间隔（分钟，最低 15）</span>
            <input
              type="number"
              min={15}
              max={10080}
              value={syncInterval}
              onChange={(e) => setSyncInterval(e.target.value)}
              className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950"
            />
          </label>
          <label className="space-y-1">
            <span className="text-slate-500">
              告警 Webhook URL（可选，支持 Bark / Slack / 飞书 / 自定义）{env.webhookUrlConfigured ? " · 已配置" : ""}
            </span>
            <input
              type="url"
              value={webhookUrl}
              onChange={(e) => setWebhookUrl(e.target.value)}
              placeholder="https://..."
              className="w-full rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950"
            />
          </label>
          <div className="sm:col-span-2 flex justify-end">
            <button type="submit" className="rounded-xl bg-blue-600 px-4 py-2 font-semibold text-white hover:bg-blue-700">
              保存调度与通知配置
            </button>
          </div>
        </form>
      </Card>

      {/* Optional Official Google OAuth */}
      <Card className="space-y-4">
        <div className="flex items-center justify-between">
          <div className="flex items-center gap-2">
            <Key className="h-4 w-4 text-indigo-500" />
            <h3 className="text-sm font-semibold">可选：Google 官方 API OAuth 客户端（加速 Drive / GCP 资源扫描）</h3>
          </div>
          {env.oauthClientConfigured && (
            <span className="inline-flex items-center gap-1 rounded-full bg-emerald-500/12 px-2.5 py-0.5 text-xs font-medium text-emerald-600">
              <CheckCircle2 className="h-3.5 w-3.5" />
              已加密配置
            </span>
          )}
        </div>
        <p className="text-xs text-slate-500">
          不配置 OAuth 也能正常使用隔离 Chrome 登录同步全部信息；如希望启用官方 Drive API v3（毫秒级容量同步）与 GCP Compute 闲置资源扫描，可在此导入 `client_secret_*.json`。
        </p>

        {env.oauthClientIdPreview && (
          <div className="flex items-center justify-between rounded-xl bg-slate-50 px-3 py-2 text-xs dark:bg-slate-800/60">
            <span className="truncate font-mono text-slate-600 dark:text-slate-300">
              Client ID: {env.oauthClientIdPreview}
            </span>
            <button
              type="button"
              onClick={async () => {
                await api.deleteOAuthConfig();
                onToast("info", "已清除 OAuth 客户端配置");
              }}
              className="inline-flex items-center gap-1 text-rose-500 hover:underline"
            >
              <Trash2 className="h-3.5 w-3.5" /> 清除
            </button>
          </div>
        )}

        <div className="flex flex-wrap items-center gap-3">
          <label className="inline-flex cursor-pointer items-center gap-1.5 rounded-xl border border-slate-200 px-3.5 py-2 text-xs font-medium hover:bg-slate-50 dark:border-slate-700 dark:hover:bg-slate-800">
            <Upload className="h-3.5 w-3.5" />
            导入 client_secret_*.json 文件
            <input type="file" accept=".json,application/json" onChange={handleUploadOAuthFile} className="hidden" />
          </label>
        </div>

        <form onSubmit={handleSaveOAuthManual} className="grid grid-cols-1 gap-3 text-xs sm:grid-cols-2">
          <input
            value={clientId}
            onChange={(e) => setClientId(e.target.value)}
            placeholder="或手工填写 Client ID"
            className="rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950"
          />
          <input
            type="password"
            value={clientSecret}
            onChange={(e) => setClientSecret(e.target.value)}
            placeholder="Client Secret（可选）"
            className="rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-700 dark:bg-slate-950"
          />
          <div className="sm:col-span-2 flex justify-end">
            <button
              type="submit"
              disabled={!clientId.trim() && !oauthJson.trim()}
              className="rounded-xl border border-slate-200 px-4 py-2 font-medium hover:bg-slate-50 disabled:opacity-40 dark:border-slate-700 dark:hover:bg-slate-800"
            >
              加密保存手工配置
            </button>
          </div>
        </form>
      </Card>

      {/* Export & Demo Data */}
      <Card className="space-y-4">
        <div className="flex items-center gap-2">
          <Database className="h-4 w-4 text-teal-500" />
          <h3 className="text-sm font-semibold">脱敏导出 & 演示数据</h3>
        </div>
        <div className="flex flex-wrap items-center gap-3 text-xs">
          <a
            href="/api/export/json"
            className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 px-3.5 py-2 font-medium hover:bg-slate-50 dark:border-slate-700 dark:hover:bg-slate-800"
          >
            <Download className="h-3.5 w-3.5" />
            导出脱敏 JSON 备份（零凭据）
          </a>
          <a
            href="/api/export/csv"
            className="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 px-3.5 py-2 font-medium hover:bg-slate-50 dark:border-slate-700 dark:hover:bg-slate-800"
          >
            <Download className="h-3.5 w-3.5" />
            导出账号总览 CSV
          </a>
          <div className="flex-1" />
          <button
            type="button"
            onClick={async () => {
              await api.loadDemo();
              onToast("success", "已载入全模块演示数据");
            }}
            className="rounded-xl border border-slate-200 px-3.5 py-2 font-medium hover:bg-slate-50 dark:border-slate-700 dark:hover:bg-slate-800"
          >
            载入演示数据
          </button>
          {hasDemo && (
            <button
              type="button"
              onClick={async () => {
                await api.clearDemo();
                onToast("info", "已清除演示数据");
              }}
              className="rounded-xl border border-rose-200 px-3.5 py-2 font-medium text-rose-600 hover:bg-rose-50 dark:border-rose-900/60"
            >
              清除演示数据
            </button>
          )}
        </div>
      </Card>
    </div>
  );
}

function InfoTile({ label, value, mono }: { label: string; value: string; mono?: boolean }) {
  return (
    <div className="rounded-xl bg-slate-50 p-3 dark:bg-slate-800/50">
      <p className="text-[11px] text-slate-400">{label}</p>
      <p className={`mt-1 break-all font-medium text-slate-800 dark:text-slate-200 ${mono ? "font-mono text-[11px]" : ""}`}>
        {value}
      </p>
    </div>
  );
}
