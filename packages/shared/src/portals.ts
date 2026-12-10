export type GooglePortalKey =
  | "account"
  | "google_one"
  | "google_one_storage"
  | "drive"
  | "payments_subscriptions"
  | "payments_settings"
  | "play_subscriptions"
  | "play_settings"
  | "youtube_memberships"
  | "families"
  | "gcp_console"
  | "gcp_billing";

export interface GooglePortalDef {
  key: GooglePortalKey;
  label: string;
  baseUrl: string;
}

const ALLOWED_HOSTS = new Set([
  "myaccount.google.com",
  "one.google.com",
  "drive.google.com",
  "payments.google.com",
  "play.google.com",
  "families.google.com",
  "console.cloud.google.com",
  "www.youtube.com",
]);

export const GOOGLE_PORTALS: GooglePortalDef[] = [
  { key: "account", label: "Google Account", baseUrl: "https://myaccount.google.com/payments-and-subscriptions" },
  { key: "google_one_storage", label: "Google One 存储", baseUrl: "https://one.google.com/storage" },
  { key: "google_one", label: "Google One 套餐", baseUrl: "https://one.google.com/settings" },
  { key: "drive", label: "Google Drive", baseUrl: "https://drive.google.com/drive/my-drive" },
  { key: "payments_subscriptions", label: "Payments 订阅", baseUrl: "https://payments.google.com/gp/w/home/subscriptionsandservices" },
  { key: "payments_settings", label: "付款资料地区", baseUrl: "https://payments.google.com/gp/w/home/settings" },
  { key: "play_subscriptions", label: "Play 订阅", baseUrl: "https://play.google.com/store/account/subscriptions" },
  { key: "play_settings", label: "Play 商店设置", baseUrl: "https://play.google.com/settings" },
  { key: "youtube_memberships", label: "YouTube 会员", baseUrl: "https://www.youtube.com/paid_memberships" },
  { key: "families", label: "Google 家庭组", baseUrl: "https://myaccount.google.com/family/details" },
  { key: "gcp_console", label: "GCP 控制台", baseUrl: "https://console.cloud.google.com/home/dashboard" },
  { key: "gcp_billing", label: "GCP 结算与赠金", baseUrl: "https://console.cloud.google.com/billing" },
];

export function buildOfficialPortalUrl(key: GooglePortalKey, accountEmail?: string | null): string | null {
  const portal = GOOGLE_PORTALS.find((p) => p.key === key);
  if (!portal) return null;
  const url = new URL(portal.baseUrl);
  if (!ALLOWED_HOSTS.has(url.hostname.toLowerCase())) return null;
  const email = accountEmail?.trim();
  if (email) {
    url.searchParams.set("authuser", email);
  }
  return url.toString();
}
