import React from "react";
import {
  buildOfficialPortalUrl,
  formatGoogleOneBytes,
  GOOGLE_PORTALS,
  metricStatusLabel,
  type AlertSeverity,
  type DriveStorageQuota,
  type GoogleOneStorageBreakdown,
  type MetricStatus,
} from "@gahub/shared";
import { Cell, Pie, PieChart, ResponsiveContainer, Tooltip } from "recharts";
import { ExternalLink, X } from "lucide-react";

const AVATAR_GRADIENTS = [
  "from-blue-500 to-indigo-600",
  "from-violet-500 to-purple-600",
  "from-emerald-500 to-teal-600",
  "from-amber-500 to-orange-600",
  "from-rose-500 to-pink-600",
  "from-cyan-500 to-sky-600",
];

function hashSeed(seed: string): number {
  let h = 0;
  for (let i = 0; i < seed.length; i++) h = (h * 31 + seed.charCodeAt(i)) | 0;
  return Math.abs(h);
}

export function AccountAvatar({
  name,
  seed,
  avatarUrl,
  verified,
  size = "md",
}: {
  name: string;
  seed: string;
  avatarUrl?: string | null;
  verified?: boolean;
  size?: "sm" | "md" | "lg";
}) {
  const dims = size === "sm" ? "h-8 w-8 text-xs" : size === "lg" ? "h-12 w-12 text-base" : "h-9 w-9 text-xs";
  const gradient = AVATAR_GRADIENTS[hashSeed(seed || name) % AVATAR_GRADIENTS.length];
  const initials = (name || "G").trim().slice(0, 2).toUpperCase();

  return (
    <div className="relative inline-flex shrink-0">
      {avatarUrl ? (
        <img
          src={avatarUrl}
          alt={name}
          className={`${dims} rounded-full object-cover ring-1 ring-slate-200 dark:ring-slate-700`}
        />
      ) : (
        <div
          className={`${dims} flex items-center justify-center rounded-full bg-gradient-to-br ${gradient} font-semibold text-white shadow-sm`}
        >
          {initials}
        </div>
      )}
      {verified && (
        <span
          title="已验证身份"
          className="absolute -bottom-0.5 -right-0.5 h-3 w-3 rounded-full border-2 border-white bg-emerald-500 dark:border-slate-900"
        />
      )}
    </div>
  );
}

export function StatusBadge({ status }: { status: MetricStatus }) {
  const styles: Record<MetricStatus, string> = {
    ok: "bg-emerald-500/12 text-emerald-700 dark:text-emerald-400 border-emerald-500/20",
    stale: "bg-amber-500/12 text-amber-700 dark:text-amber-400 border-amber-500/20",
    rate_limited: "bg-amber-500/12 text-amber-700 dark:text-amber-400 border-amber-500/20",
    auth_required: "bg-rose-500/12 text-rose-700 dark:text-rose-400 border-rose-500/20",
    permission_denied: "bg-rose-500/12 text-rose-700 dark:text-rose-400 border-rose-500/20",
    unavailable: "bg-rose-500/12 text-rose-700 dark:text-rose-400 border-rose-500/20",
    parse_error: "bg-rose-500/12 text-rose-700 dark:text-rose-400 border-rose-500/20",
    not_configured: "bg-slate-500/10 text-slate-600 dark:text-slate-400 border-slate-500/20",
    unknown: "bg-slate-500/10 text-slate-600 dark:text-slate-400 border-slate-500/20",
  };
  const dot: Record<MetricStatus, string> = {
    ok: "bg-emerald-500",
    stale: "bg-amber-500",
    rate_limited: "bg-amber-500",
    auth_required: "bg-rose-500",
    permission_denied: "bg-rose-500",
    unavailable: "bg-rose-500",
    parse_error: "bg-rose-500",
    not_configured: "bg-slate-400",
    unknown: "bg-slate-400",
  };

  return (
    <span
      className={`inline-flex items-center gap-1.5 rounded-full border px-2.5 py-0.5 text-xs font-medium ${styles[status]}`}
    >
      <span className={`h-1.5 w-1.5 rounded-full ${dot[status]}`} />
      {metricStatusLabel(status)}
    </span>
  );
}

export function SeverityBadge({ severity }: { severity: AlertSeverity }) {
  const map: Record<AlertSeverity, { label: string; cls: string }> = {
    info: { label: "提示", cls: "bg-blue-500/12 text-blue-700 dark:text-blue-400" },
    warning: { label: "警告", cls: "bg-amber-500/15 text-amber-700 dark:text-amber-400" },
    critical: { label: "紧急", cls: "bg-rose-500/15 text-rose-700 dark:text-rose-400" },
  };
  return (
    <span className={`inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-semibold ${map[severity].cls}`}>
      {map[severity].label}
    </span>
  );
}

export function CountryPill({ country, prefix }: { country: string; prefix?: string }) {
  if (!country.trim()) return null;
  const lower = country.toLowerCase();
  let flag = "🌐";
  if (lower.includes("美") || lower === "us") flag = "🇺🇸";
  else if (lower.includes("日") || lower === "jp") flag = "🇯🇵";
  else if (lower.includes("港") || lower === "hk") flag = "🇭🇰";
  else if (lower.includes("台") || lower === "tw") flag = "🇹🇼";
  else if (lower.includes("新") || lower === "sg") flag = "🇸🇬";
  else if (lower.includes("英") || lower === "uk") flag = "🇬🇧";
  else if (lower.includes("土") || lower === "tr") flag = "🇹🇷";
  else if (lower.includes("印") || lower === "in") flag = "🇮🇳";
  else if (lower.includes("韩") || lower === "kr") flag = "🇰🇷";
  else if (lower.includes("德") || lower === "de") flag = "🇩🇪";
  else if (lower.includes("中") || lower === "cn") flag = "🇨🇳";

  return (
    <span className="inline-flex items-center gap-1 rounded-md bg-slate-100 px-2 py-0.5 text-xs font-medium text-slate-700 dark:bg-slate-800 dark:text-slate-300">
      <span>{flag}</span>
      {prefix && <span className="text-slate-400">{prefix}</span>}
      <span>{country}</span>
    </span>
  );
}

export function CompactStorageBar({
  quota,
  breakdown,
}: {
  quota: DriveStorageQuota | null;
  breakdown?: GoogleOneStorageBreakdown | null;
}) {
  const used = quota?.usageBytes ?? breakdown?.totalUsedBytes ?? null;
  const limit = quota?.limitBytes ?? breakdown?.totalLimitBytes ?? null;
  const drive = breakdown?.driveBytes ?? quota?.usageInDriveBytes ?? 0;
  const gmail = breakdown?.gmailBytes ?? 0;
  const photos = breakdown?.photosBytes ?? 0;

  if (used == null && limit == null) {
    return <span className="text-xs text-slate-400">未同步存储</span>;
  }

  const pct = limit && limit > 0 && used != null ? Math.min(100, (used / limit) * 100) : 0;
  const drivePct = limit && limit > 0 ? Math.min(100, (drive / limit) * 100) : 0;
  const gmailPct = limit && limit > 0 ? Math.min(100 - drivePct, (gmail / limit) * 100) : 0;
  const photosPct = limit && limit > 0 ? Math.min(100 - drivePct - gmailPct, (photos / limit) * 100) : 0;
  const fallbackOtherPct =
    gmail === 0 && photos === 0 && limit && limit > 0 && used != null
      ? Math.max(0, Math.min(100 - drivePct, ((used - drive) / limit) * 100))
      : 0;

  return (
    <div className="w-full min-w-[170px] space-y-1.5">
      <div className="flex h-2 w-full overflow-hidden rounded-full bg-slate-200 dark:bg-slate-800">
        {drivePct > 0 && <div className="bg-blue-500" style={{ width: `${Math.max(1.5, drivePct)}%` }} />}
        {gmailPct > 0 && <div className="bg-rose-500" style={{ width: `${Math.max(1.5, gmailPct)}%` }} />}
        {photosPct > 0 && <div className="bg-emerald-500" style={{ width: `${Math.max(1.5, photosPct)}%` }} />}
        {fallbackOtherPct > 0 && <div className="bg-indigo-500" style={{ width: `${Math.max(1.5, fallbackOtherPct)}%` }} />}
      </div>
      <div className="flex items-center justify-between text-xs tabular-nums">
        <span className="font-medium text-slate-800 dark:text-slate-200">
          {formatGoogleOneBytes(used)}{" "}
          <span className="font-normal text-slate-400">
            / {limit ? formatGoogleOneBytes(limit) : "无固定上限"}
          </span>
        </span>
        {limit != null && limit > 0 && (
          <span
            className={`font-medium ${
              pct >= 90 ? "text-rose-600 dark:text-rose-400" : pct >= 80 ? "text-amber-600 dark:text-amber-400" : "text-slate-400"
            }`}
          >
            {pct.toFixed(1)}%
          </span>
        )}
      </div>
    </div>
  );
}

export function StorageDonutChart({
  quota,
  breakdown,
  height = 170,
}: {
  quota: DriveStorageQuota | null;
  breakdown?: GoogleOneStorageBreakdown | null;
  height?: number;
}) {
  const used = quota?.usageBytes ?? breakdown?.totalUsedBytes ?? 0;
  const limit = quota?.limitBytes ?? breakdown?.totalLimitBytes ?? null;
  const drive = breakdown?.driveBytes ?? quota?.usageInDriveBytes ?? 0;
  const gmail = breakdown?.gmailBytes ?? 0;
  const photos = breakdown?.photosBytes ?? 0;

  const slices: Array<{ name: string; value: number; color: string }> = [];
  if (gmail > 0 || photos > 0) {
    if (drive > 0) slices.push({ name: "Google Drive", value: drive, color: "#3b82f6" });
    if (gmail > 0) slices.push({ name: "Gmail", value: gmail, color: "#f43f5e" });
    if (photos > 0) slices.push({ name: "Google 相册", value: photos, color: "#10b981" });
    const rest = Math.max(0, used - drive - gmail - photos);
    if (rest > 0) slices.push({ name: "其他", value: rest, color: "#8b5cf6" });
  } else {
    if (drive > 0) slices.push({ name: "Google Drive", value: drive, color: "#3b82f6" });
    const other = Math.max(0, used - drive);
    if (other > 0) slices.push({ name: "Gmail / 相册等", value: other, color: "#6366f1" });
  }
  const free = limit ? Math.max(0, limit - used) : 0;
  if (free > 0) slices.push({ name: "剩余空间", value: free, color: "#e2e8f0" });
  if (slices.length === 0) slices.push({ name: "空", value: 1, color: "#e2e8f0" });

  return (
    <div className="relative" style={{ height }}>
      <ResponsiveContainer width="100%" height="100%">
        <PieChart>
          <Pie
            data={slices}
            dataKey="value"
            nameKey="name"
            cx="50%"
            cy="50%"
            innerRadius="64%"
            outerRadius="88%"
            paddingAngle={1.5}
            strokeWidth={0}
          >
            {slices.map((s) => (
              <Cell key={s.name} fill={s.color} />
            ))}
          </Pie>
          <Tooltip
            formatter={(value: number) => formatGoogleOneBytes(value)}
            contentStyle={{
              borderRadius: 10,
              border: "1px solid rgba(148,163,184,0.25)",
              fontSize: 12,
            }}
          />
        </PieChart>
      </ResponsiveContainer>
      <div className="pointer-events-none absolute inset-0 flex flex-col items-center justify-center">
        <span className="text-sm font-bold tabular-nums text-slate-900 dark:text-white">
          {formatGoogleOneBytes(used)}
        </span>
        {limit != null && (
          <span className="text-[11px] tabular-nums text-slate-400">共 {formatGoogleOneBytes(limit)}</span>
        )}
      </div>
    </div>
  );
}

export function formatRelativeTime(iso: string | null | undefined): string {
  if (!iso) return "从未同步";
  const diffSec = Math.floor((Date.now() - new Date(iso).getTime()) / 1000);
  if (diffSec < 60) return "刚刚";
  if (diffSec < 3600) return `${Math.floor(diffSec / 60)} 分钟前`;
  if (diffSec < 86_400) return `${Math.floor(diffSec / 3600)} 小时前`;
  return `${Math.floor(diffSec / 86_400)} 天前`;
}

export function formatShortDate(iso: string | null | undefined): string {
  if (!iso) return "—";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "—";
  return d.toISOString().slice(0, 10);
}

export function formatDaysUntil(iso: string | null | undefined): { text: string; urgent: boolean } | null {
  if (!iso) return null;
  const days = Math.ceil((new Date(iso).getTime() - Date.now()) / 86_400_000);
  if (Number.isNaN(days)) return null;
  if (days < 0) return { text: `已过期 ${Math.abs(days)} 天`, urgent: true };
  if (days === 0) return { text: "今天到期", urgent: true };
  return { text: `${days} 天后`, urgent: days <= 7 };
}

export function OfficialPortalGrid({ email }: { email: string | null | undefined }) {
  return (
    <div className="grid grid-cols-2 gap-2">
      {GOOGLE_PORTALS.map((portal) => {
        const href = buildOfficialPortalUrl(portal.key, email);
        if (!href) return null;
        return (
          <a
            key={portal.key}
            href={href}
            target="_blank"
            rel="noreferrer"
            className="flex items-center justify-between gap-2 rounded-lg border border-slate-200 bg-white px-2.5 py-2 text-xs font-medium text-slate-700 transition hover:border-blue-400 hover:text-blue-600 dark:border-slate-800 dark:bg-slate-900 dark:text-slate-300 dark:hover:border-blue-500 dark:hover:text-blue-400"
          >
            <span className="truncate">{portal.label}</span>
            <ExternalLink className="h-3 w-3 shrink-0 opacity-60" />
          </a>
        );
      })}
    </div>
  );
}

export function Modal({
  title,
  subtitle,
  onClose,
  maxWidth = "max-w-lg",
  children,
}: {
  title: string;
  subtitle?: string;
  onClose: () => void;
  maxWidth?: string;
  children: React.ReactNode;
}) {
  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-950/60 p-4 backdrop-blur-xs">
      <div
        className={`w-full ${maxWidth} overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-2xl dark:border-slate-800 dark:bg-slate-900`}
      >
        <div className="flex items-start justify-between border-b border-slate-200 px-5 py-4 dark:border-slate-800">
          <div>
            <h3 className="text-base font-semibold text-slate-900 dark:text-white">{title}</h3>
            {subtitle && <p className="mt-0.5 text-xs text-slate-500 dark:text-slate-400">{subtitle}</p>}
          </div>
          <button
            type="button"
            onClick={onClose}
            className="rounded-lg p-1 text-slate-400 hover:bg-slate-100 hover:text-slate-700 dark:hover:bg-slate-800 dark:hover:text-slate-200"
          >
            <X className="h-4 w-4" />
          </button>
        </div>
        <div className="max-h-[82vh] overflow-y-auto p-5">{children}</div>
      </div>
    </div>
  );
}

export function Card({
  children,
  className = "",
}: {
  children: React.ReactNode;
  className?: string;
}) {
  return (
    <div
      className={`rounded-2xl border border-slate-200/80 bg-white p-5 shadow-xs dark:border-slate-800 dark:bg-slate-900 ${className}`}
    >
      {children}
    </div>
  );
}
