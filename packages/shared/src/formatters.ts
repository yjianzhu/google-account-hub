import type { BillingCycle, MetricStatus, SubscriptionRecord } from "./types.js";

const ZERO_DECIMAL_CURRENCIES = new Set(["JPY", "KRW", "VND", "CLP", "ISK", "HUF", "TWD"]);

export function minorUnitScale(currency: string): number {
  return ZERO_DECIMAL_CURRENCIES.has(currency.toUpperCase()) ? 1 : 100;
}

/**
 * Formats an integer minor-unit amount strictly in its original ISO 4217 currency.
 * Never performs cross-currency FX conversion.
 */
export function formatCurrencyMinor(minorAmount: number, currency: string): string {
  const code = currency.toUpperCase();
  const scale = minorUnitScale(code);
  if (scale === 1) {
    return `${code} ${Math.round(minorAmount).toLocaleString("en-US")}`;
  }
  const major = minorAmount / scale;
  return `${code} ${major.toLocaleString("en-US", {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  })}`;
}

export function parseCurrencyMinor(majorString: string, currency: string): number | null {
  const cleaned = majorString.trim().replace(/,/g, "");
  if (!cleaned || !/^-?\d+(?:\.\d+)?$/.test(cleaned)) return null;
  const num = Number(cleaned);
  if (!Number.isFinite(num)) return null;
  return Math.round(num * minorUnitScale(currency));
}

export function majorInputString(minorAmount: number, currency: string): string {
  const scale = minorUnitScale(currency);
  if (scale === 1) return String(Math.round(minorAmount));
  return (minorAmount / scale).toFixed(2);
}

export function effectiveSubscriptionAmountMinor(
  sub: Pick<SubscriptionRecord, "regularAmountMinor" | "promoAmountMinor" | "promoEndsAt">,
  now: Date = new Date()
): number {
  if (sub.promoAmountMinor != null && sub.promoEndsAt) {
    const ends = new Date(sub.promoEndsAt);
    if (!Number.isNaN(ends.getTime()) && ends.getTime() > now.getTime()) {
      return sub.promoAmountMinor;
    }
  }
  return sub.regularAmountMinor;
}

export function monthlyEquivalentMinor(
  sub: Pick<SubscriptionRecord, "billingCycle" | "regularAmountMinor" | "promoAmountMinor" | "promoEndsAt">,
  now: Date = new Date()
): number | null {
  const effective = effectiveSubscriptionAmountMinor(sub, now);
  if (sub.billingCycle === "monthly") return effective;
  if (sub.billingCycle === "yearly") return Math.round(effective / 12);
  return null;
}

/**
 * Formats byte counts using Google One's 1024-base convention (where 20 TB = 20 * 1024^4)
 * while labeling units as KB / MB / GB / TB to match Google One UI.
 */
export function formatGoogleOneBytes(bytes: number | null | undefined): string {
  if (bytes == null || !Number.isFinite(bytes)) return "—";
  const abs = Math.abs(bytes);
  const TB = 1_099_511_627_776;
  const GB = 1_073_741_824;
  const MB = 1_048_576;
  const KB = 1024;

  if (abs >= TB) {
    const v = bytes / TB;
    return Number.isInteger(Number(v.toFixed(2))) && Math.abs(v - Math.round(v)) < 0.005
      ? `${Math.round(v)} TB`
      : `${v.toFixed(2)} TB`;
  }
  if (abs >= GB) {
    const v = bytes / GB;
    return Math.abs(v - Math.round(v)) < 0.005 && v >= 10
      ? `${Math.round(v)} GB`
      : `${v.toFixed(2)} GB`;
  }
  if (abs >= MB) {
    return `${(bytes / MB).toFixed(2)} MB`;
  }
  if (abs >= KB) {
    return `${(bytes / KB).toFixed(1)} KB`;
  }
  return `${Math.round(bytes)} B`;
}

export function parseGoogleOneBytes(text: string): number | null {
  const match = text.match(/(\d+(?:[.,]\d+)?)\s*(TB|GB|MB|KB|TiB|GiB|MiB|KiB|B)\b/i);
  if (!match) return null;
  const value = Number(match[1].replace(",", "."));
  if (!Number.isFinite(value)) return null;
  const unit = match[2].toUpperCase();
  const multipliers: Record<string, number> = {
    TB: 1_099_511_627_776,
    TIB: 1_099_511_627_776,
    GB: 1_073_741_824,
    GIB: 1_073_741_824,
    MB: 1_048_576,
    MIB: 1_048_576,
    KB: 1024,
    KIB: 1024,
    B: 1,
  };
  const mult = multipliers[unit];
  if (!mult) return null;
  return Math.round(value * mult);
}

export function billingCycleLabel(cycle: BillingCycle): string {
  switch (cycle) {
    case "monthly":
      return "月付";
    case "yearly":
      return "年付";
    default:
      return "其他";
  }
}

export function metricStatusLabel(status: MetricStatus): string {
  switch (status) {
    case "ok":
      return "正常";
    case "stale":
      return "数据过期";
    case "not_configured":
      return "未配置";
    case "auth_required":
      return "需重验证";
    case "permission_denied":
      return "权限不足";
    case "rate_limited":
      return "限流中";
    case "unavailable":
      return "不可用";
    case "parse_error":
      return "解析异常";
    default:
      return "未知";
  }
}

export function maskSub(sub: string | null | undefined): string {
  if (!sub) return "—";
  if (sub.length <= 8) return `${sub.slice(0, 2)}…`;
  return `${sub.slice(0, 4)}…${sub.slice(-4)}`;
}

export function sanitizeSecretText(text: string): string {
  return text
    .replace(/ya29\.[A-Za-z0-9._-]+/g, "[REDACTED_ACCESS_TOKEN]")
    .replace(/1\/\/[A-Za-z0-9._-]+/g, "[REDACTED_REFRESH_TOKEN]")
    .replace(/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g, "[REDACTED_JWT]")
    .replace(/(client_secret|refresh_token|access_token|id_token|SAPISID|SID|HSID|SSID)["'=:\s]+[^\s"',;&}]+/gi, "$1=[REDACTED]")
    .slice(0, 400);
}
