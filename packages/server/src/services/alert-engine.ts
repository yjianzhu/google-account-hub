import crypto from "node:crypto";
import {
  formatCurrencyMinor,
  formatGoogleOneBytes,
  type AlertEventRecord,
  type AlertSeverity,
  type DriveStorageQuota,
} from "@gahub/shared";
import type { HubDatabase } from "../db/database.js";
import { METRIC_KEY_DRIVE_QUOTA } from "./reconciler.js";

const DEFAULT_COOLDOWN_MS = 24 * 3600 * 1000;

export class AlertEngine {
  private readonly hubDb: HubDatabase;

  constructor(hubDb: HubDatabase) {
    this.hubDb = hubDb;
  }

  public async evaluateAllRules(now: Date = new Date()): Promise<AlertEventRecord[]> {
    const created: AlertEventRecord[] = [];
    const nowIso = now.toISOString();
    const db = this.hubDb.db;

    const accounts = db
      .prepare("SELECT id, alias, email, session_status FROM accounts")
      .all() as Array<{ id: string; alias: string; email: string; session_status: string }>;
    const accMap = new Map(accounts.map((a) => [a.id, a]));

    // 1. Session / OAuth auth_required alerts
    for (const acc of accounts) {
      if (acc.session_status === "auth_required") {
        const ev = this.emitIfNotInCooldown(
          `session_auth_required:${acc.id}`,
          `${acc.alias || acc.email} 需要重新验证`,
          `账号 ${acc.email} 的会话已失效或 Google 要求二次验证，已保留上次有效数据。点击「重新验证」即可恢复后台同步。`,
          "warning",
          nowIso
        );
        if (ev) created.push(ev);
      }
    }

    // 2. Storage usage >= 80% / >= 90%
    const quotas = db
      .prepare("SELECT account_id, last_ok_value_json FROM metric_latest WHERE metric_key = ?")
      .all(METRIC_KEY_DRIVE_QUOTA) as Array<{ account_id: string; last_ok_value_json: string | null }>;

    for (const row of quotas) {
      if (!row.last_ok_value_json) continue;
      let quota: DriveStorageQuota | null = null;
      try {
        quota = JSON.parse(row.last_ok_value_json) as DriveStorageQuota;
      } catch {
        continue;
      }
      if (!quota?.limitBytes || quota.limitBytes <= 0 || quota.usageBytes == null) continue;
      const pct = (quota.usageBytes / quota.limitBytes) * 100;
      const acc = accMap.get(row.account_id);
      const label = acc ? acc.alias || acc.email : row.account_id;
      if (pct >= 90) {
        const ev = this.emitIfNotInCooldown(
          `storage_critical:${row.account_id}`,
          `${label} 存储即将满载（${pct.toFixed(1)}%）`,
          `已用 ${formatGoogleOneBytes(quota.usageBytes)} / 共 ${formatGoogleOneBytes(quota.limitBytes)}，请及时清理或扩容。`,
          "critical",
          nowIso
        );
        if (ev) created.push(ev);
      } else if (pct >= 80) {
        const ev = this.emitIfNotInCooldown(
          `storage_warning:${row.account_id}`,
          `${label} 存储使用率偏高（${pct.toFixed(1)}%）`,
          `已用 ${formatGoogleOneBytes(quota.usageBytes)} / 共 ${formatGoogleOneBytes(quota.limitBytes)}。`,
          "warning",
          nowIso
        );
        if (ev) created.push(ev);
      }
    }

    // 3. Subscriptions renewal & promo expiry (7 days / 1 day)
    const subs = db
      .prepare("SELECT * FROM subscriptions WHERE status = 'active'")
      .all() as Array<Record<string, unknown>>;

    for (const sub of subs) {
      const acc = accMap.get(String(sub.payer_account_id));
      const accLabel = acc ? acc.alias || acc.email : "";
      const product = String(sub.product);
      const currency = String(sub.currency);

      const checkDeadline = (iso: unknown, kind: "renewal" | "promo", titleWord: string) => {
        if (typeof iso !== "string" || !iso) return;
        const days = Math.ceil((new Date(iso).getTime() - now.getTime()) / 86_400_000);
        if (days < 0 || days > 7) return;
        const bucket = days <= 1 ? "1d" : "7d";
        const sev: AlertSeverity = days <= 1 ? "critical" : "warning";
        const amount = formatCurrencyMinor(Number(sub.regular_amount_minor), currency);
        const ev = this.emitIfNotInCooldown(
          `sub_${kind}:${sub.id}:${bucket}`,
          `${accLabel} · ${product} ${titleWord}（剩余 ${days} 天）`,
          `常规价 ${amount}，请确认是否继续续费或取消。`,
          sev,
          nowIso
        );
        if (ev) created.push(ev);
      };

      checkDeadline(sub.renewal_at, "renewal", "即将续费");
      checkDeadline(sub.promo_ends_at, "promo", "优惠即将到期");
    }

    // 4. GCP Credits expiring within 7 days / 1 day
    const credits = db.prepare("SELECT * FROM gcp_credits").all() as Array<Record<string, unknown>>;
    for (const cred of credits) {
      if (typeof cred.expires_at !== "string" || !cred.expires_at) continue;
      const days = Math.ceil((new Date(cred.expires_at).getTime() - now.getTime()) / 86_400_000);
      if (days < 0 || days > 7) continue;
      const bucket = days <= 1 ? "1d" : "7d";
      const sev: AlertSeverity = days <= 1 ? "critical" : "warning";
      const rem =
        cred.remaining_amount_minor != null
          ? formatCurrencyMinor(Number(cred.remaining_amount_minor), String(cred.currency))
          : "余额未知";
      const ev = this.emitIfNotInCooldown(
        `gcp_credit_expiry:${cred.id}:${bucket}`,
        `GCP 赠金「${cred.label}」即将到期（剩余 ${days} 天）`,
        `当前剩余 ${rem}，请注意控制赠金到期后的计费风险。`,
        sev,
        nowIso
      );
      if (ev) created.push(ev);
    }

    // 5. Idle GCP resources alert
    const idleResources = db
      .prepare(
        `SELECT r.id, r.external_name, r.resource_type, r.zone_or_region, p.project_id
         FROM gcp_resources r
         JOIN gcp_projects p ON p.project_number = r.project_number
         WHERE r.is_idle_candidate = 1`
      )
      .all() as Array<{
      id: string;
      external_name: string;
      resource_type: string;
      zone_or_region: string;
      project_id: string;
    }>;

    for (const idle of idleResources) {
      const ev = this.emitIfNotInCooldown(
        `gcp_idle:${idle.id}`,
        `发现闲置 GCP 计费资源：${idle.external_name}`,
        `项目 ${idle.project_id}（${idle.zone_or_region}）存在未挂载/未绑定的 ${idle.resource_type} 资源，可能持续产生闲置费用。`,
        "warning",
        nowIso
      );
      if (ev) created.push(ev);
    }

    // Optional sanitized webhook delivery
    if (created.length > 0) {
      await this.dispatchWebhookIfConfigured(created).catch(() => {});
    }

    return created;
  }

  public acknowledge(eventId: string): void {
    this.hubDb.db
      .prepare("UPDATE alert_events SET acknowledged_at = ? WHERE id = ?")
      .run(new Date().toISOString(), eventId);
  }

  public acknowledgeAll(): void {
    this.hubDb.db
      .prepare("UPDATE alert_events SET acknowledged_at = ? WHERE acknowledged_at IS NULL")
      .run(new Date().toISOString());
  }

  private emitIfNotInCooldown(
    eventKey: string,
    title: string,
    body: string,
    severity: AlertSeverity,
    nowIso: string
  ): AlertEventRecord | null {
    const latest = this.hubDb.db
      .prepare("SELECT created_at FROM alert_events WHERE event_key = ? ORDER BY created_at DESC LIMIT 1")
      .get(eventKey) as { created_at: string } | undefined;

    if (latest) {
      const age = new Date(nowIso).getTime() - new Date(latest.created_at).getTime();
      if (age < DEFAULT_COOLDOWN_MS) return null;
    }

    const ev: AlertEventRecord = {
      id: crypto.randomUUID(),
      ruleId: null,
      eventKey,
      title,
      body,
      severity,
      createdAt: nowIso,
      acknowledgedAt: null,
    };

    this.hubDb.db
      .prepare(
        `INSERT INTO alert_events (id, rule_id, event_key, title, body, severity, created_at, acknowledged_at)
         VALUES (?, NULL, ?, ?, ?, ?, ?, NULL)`
      )
      .run(ev.id, ev.eventKey, ev.title, ev.body, ev.severity, ev.createdAt);

    return ev;
  }

  private async dispatchWebhookIfConfigured(events: AlertEventRecord[]): Promise<void> {
    const row = this.hubDb.db
      .prepare("SELECT value FROM app_settings WHERE key = 'webhook_url'")
      .get() as { value: string } | undefined;
    const webhookUrl = row?.value?.trim();
    if (!webhookUrl) return;
    let parsed: URL;
    try {
      parsed = new URL(webhookUrl);
    } catch {
      return;
    }
    if (parsed.protocol !== "https:" && parsed.protocol !== "http:") return;

    const text = events.map((e) => `[${e.severity.toUpperCase()}] ${e.title}: ${e.body}`).join("\n");
    await fetch(parsed.toString(), {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        source: "google-account-hub",
        count: events.length,
        text,
        events: events.map((e) => ({
          id: e.id,
          severity: e.severity,
          title: e.title,
          body: e.body,
          createdAt: e.createdAt,
        })),
      }),
      signal: AbortSignal.timeout(8000),
    });
  }
}
