import crypto from "node:crypto";
import type {
  BillingCycle,
  DriveStorageQuota,
  FullWebExtractionBundle,
  SharingScope,
} from "@gahub/shared";
import type { HubDatabase } from "../db/database.js";
import type { IsolatedProfileManager } from "../browser/profile-manager.js";
import {
  extractFirstEmail,
  parseFamilyData,
  parseGCPConsoleData,
  parseGoogleOneData,
  parseRegionFromText,
  parseSubscriptionsFromText,
} from "../extractors/text-parsers.js";
import type { UnifiedReconciler } from "./reconciler.js";

export class ManualEntryService {
  private readonly hubDb: HubDatabase;
  private readonly reconciler: UnifiedReconciler;
  private readonly profiles: IsolatedProfileManager;

  constructor(hubDb: HubDatabase, reconciler: UnifiedReconciler, profiles: IsolatedProfileManager) {
    this.hubDb = hubDb;
    this.reconciler = reconciler;
    this.profiles = profiles;
  }

  public createAccount(input: {
    alias: string;
    email: string;
    paymentsCountry?: string;
    playCountry?: string;
    tags?: string[];
    notes?: string;
  }): string {
    const id = crypto.randomUUID();
    const now = new Date().toISOString();
    this.hubDb.db
      .prepare(
        `INSERT INTO accounts (
           id, email, alias, tags_json, notes, payments_country, play_country,
           session_status, is_verified, status, is_demo, created_at, updated_at
         ) VALUES (?, ?, ?, ?, ?, ?, ?, 'unlinked', 0, 'active', 0, ?, ?)`
      )
      .run(
        id,
        input.email.trim().toLowerCase(),
        input.alias.trim() || input.email.trim(),
        JSON.stringify(input.tags ?? []),
        input.notes ?? "",
        input.paymentsCountry ?? "",
        input.playCountry ?? "",
        now,
        now
      );
    return id;
  }

  public updateAccount(
    accountId: string,
    input: {
      alias?: string;
      email?: string;
      paymentsCountry?: string;
      playCountry?: string;
      aiPlanTier?: string;
      aiCreditsInfo?: string;
      tags?: string[];
      notes?: string;
    }
  ): void {
    const existing = this.hubDb.db
      .prepare("SELECT * FROM accounts WHERE id = ?")
      .get(accountId) as Record<string, unknown> | undefined;
    if (!existing) throw new Error("账号不存在");
    const now = new Date().toISOString();

    this.hubDb.db
      .prepare(
        `UPDATE accounts
         SET alias = ?, email = ?, payments_country = ?, play_country = ?,
             ai_plan_tier = ?, ai_credits_info = ?, tags_json = ?, notes = ?, updated_at = ?
         WHERE id = ?`
      )
      .run(
        input.alias ?? String(existing.alias),
        existing.is_verified ? String(existing.email) : (input.email?.trim().toLowerCase() ?? String(existing.email)),
        input.paymentsCountry ?? String(existing.payments_country),
        input.playCountry ?? String(existing.play_country),
        input.aiPlanTier ?? String(existing.ai_plan_tier),
        input.aiCreditsInfo ?? String(existing.ai_credits_info),
        input.tags ? JSON.stringify(input.tags) : String(existing.tags_json),
        input.notes ?? String(existing.notes),
        now,
        accountId
      );
  }

  public deleteAccount(accountId: string, deleteBrowserProfile: boolean = true): void {
    const row = this.hubDb.db
      .prepare("SELECT session_profile_id FROM accounts WHERE id = ?")
      .get(accountId) as { session_profile_id: string | null } | undefined;

    if (deleteBrowserProfile && row?.session_profile_id) {
      this.profiles.deleteProfile(row.session_profile_id);
    }
    this.hubDb.db.prepare("DELETE FROM accounts WHERE id = ?").run(accountId);
  }

  public upsertSubscription(input: {
    id?: string;
    payerAccountId: string;
    product: string;
    planName?: string;
    channel?: string;
    billingCycle?: BillingCycle;
    regularAmountMinor: number;
    promoAmountMinor?: number | null;
    promoEndsAt?: string | null;
    currency: string;
    renewalAt?: string | null;
    status?: string;
    beneficiaryScope?: "individual" | "family_shared" | "unknown";
    notes?: string;
  }): string {
    const id = input.id || crypto.randomUUID();
    const now = new Date().toISOString();
    this.hubDb.db
      .prepare(
        `INSERT INTO subscriptions (
           id, payer_account_id, product, plan_name, channel, billing_cycle,
           regular_amount_minor, promo_amount_minor, promo_ends_at, currency,
           renewal_at, status, beneficiary_scope, source, notes, updated_at
         ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'manual', ?, ?)
         ON CONFLICT(id) DO UPDATE SET
           payer_account_id = excluded.payer_account_id,
           product = excluded.product,
           plan_name = excluded.plan_name,
           channel = excluded.channel,
           billing_cycle = excluded.billing_cycle,
           regular_amount_minor = excluded.regular_amount_minor,
           promo_amount_minor = excluded.promo_amount_minor,
           promo_ends_at = excluded.promo_ends_at,
           currency = excluded.currency,
           renewal_at = excluded.renewal_at,
           status = excluded.status,
           beneficiary_scope = excluded.beneficiary_scope,
           notes = excluded.notes,
           updated_at = excluded.updated_at`
      )
      .run(
        id,
        input.payerAccountId,
        input.product.trim(),
        input.planName?.trim() ?? "",
        input.channel?.trim() || "Google",
        input.billingCycle ?? "monthly",
        input.regularAmountMinor,
        input.promoAmountMinor ?? null,
        input.promoEndsAt ?? null,
        input.currency.trim().toUpperCase(),
        input.renewalAt ?? null,
        input.status ?? "active",
        input.beneficiaryScope ?? "unknown",
        input.notes ?? "",
        now
      );
    return id;
  }

  public deleteSubscription(id: string): void {
    this.hubDb.db.prepare("DELETE FROM subscriptions WHERE id = ?").run(id);
  }

  public upsertResourcePool(input: {
    id?: string;
    label: string;
    ownerAccountId?: string | null;
    sharingScope?: SharingScope;
    capacityBytes?: number | null;
  }): string {
    const id = input.id || crypto.randomUUID();
    const now = new Date().toISOString();
    this.hubDb.db
      .prepare(
        `INSERT INTO resource_pools (
           id, provider, resource_type, owner_account_id, sharing_scope, label, capacity_bytes, created_at, updated_at
         ) VALUES (?, 'google_one', 'storage', ?, ?, ?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET
           owner_account_id = excluded.owner_account_id,
           sharing_scope = excluded.sharing_scope,
           label = excluded.label,
           capacity_bytes = excluded.capacity_bytes,
           updated_at = excluded.updated_at`
      )
      .run(
        id,
        input.ownerAccountId ?? null,
        input.sharingScope ?? "shared_pool",
        input.label.trim(),
        input.capacityBytes ?? null,
        now,
        now
      );
    return id;
  }

  public deleteResourcePool(id: string): void {
    this.hubDb.db.prepare("DELETE FROM resource_pools WHERE id = ?").run(id);
  }

  public assignAccountToStoragePool(accountId: string, poolId: string | null): void {
    const now = new Date().toISOString();
    this.hubDb.transaction(() => {
      this.hubDb.db
        .prepare("DELETE FROM entitlements WHERE account_id = ? AND product = 'google_one_storage'")
        .run(accountId);
      if (poolId) {
        this.hubDb.db
          .prepare(
            `INSERT INTO entitlements (id, account_id, subscription_id, pool_id, product, sharing_scope, confirmed_by_user, updated_at)
             VALUES (?, ?, NULL, ?, 'google_one_storage', 'shared_pool', 1, ?)`
          )
          .run(crypto.randomUUID(), accountId, poolId, now);
      }
    });
  }

  public recordManualStorage(accountId: string, quota: DriveStorageQuota): void {
    this.reconciler.saveDriveQuotaMetric(accountId, quota, "manual");
  }

  public upsertFamilyGroup(input: { id?: string; label: string; managerAccountId?: string | null; notes?: string }): string {
    const id = input.id || crypto.randomUUID();
    const now = new Date().toISOString();
    this.hubDb.transaction(() => {
      this.hubDb.db
        .prepare(
          `INSERT INTO family_groups (id, manager_account_id, label, notes, updated_at)
           VALUES (?, ?, ?, ?, ?)
           ON CONFLICT(id) DO UPDATE SET
             manager_account_id = excluded.manager_account_id,
             label = excluded.label,
             notes = excluded.notes,
             updated_at = excluded.updated_at`
        )
        .run(id, input.managerAccountId ?? null, input.label.trim(), input.notes ?? "", now);

      if (input.managerAccountId) {
        this.hubDb.db
          .prepare(
            `INSERT INTO family_members (family_id, account_id, role, status, joined_at)
             VALUES (?, ?, 'manager', 'active', ?)
             ON CONFLICT(family_id, account_id) DO UPDATE SET role = 'manager', status = 'active'`
          )
          .run(id, input.managerAccountId, now);
      }
    });
    return id;
  }

  public deleteFamilyGroup(id: string): void {
    this.hubDb.db.prepare("DELETE FROM family_groups WHERE id = ?").run(id);
  }

  public upsertFamilyMember(input: { familyId: string; accountId: string; role: string }): void {
    const now = new Date().toISOString();
    this.hubDb.db
      .prepare(
        `INSERT INTO family_members (family_id, account_id, role, status, joined_at)
         VALUES (?, ?, ?, 'active', ?)
         ON CONFLICT(family_id, account_id) DO UPDATE SET role = excluded.role, status = 'active'`
      )
      .run(input.familyId, input.accountId, input.role, now);
  }

  public removeFamilyMember(familyId: string, accountId: string): void {
    this.hubDb.db
      .prepare("DELETE FROM family_members WHERE family_id = ? AND account_id = ?")
      .run(familyId, accountId);
  }

  public upsertGCPCredit(input: {
    id?: string;
    accountId?: string | null;
    billingAccountId?: string | null;
    label: string;
    originalAmountMinor: number;
    remainingAmountMinor?: number | null;
    currency: string;
    expiresAt?: string | null;
    scopeNote?: string;
  }): string {
    const id = input.id || crypto.randomUUID();
    const now = new Date().toISOString();
    this.hubDb.db
      .prepare(
        `INSERT INTO gcp_credits (
           id, account_id, billing_account_id, label, original_amount_minor, remaining_amount_minor,
           currency, expires_at, scope_note, source, updated_at
         ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'manual', ?)
         ON CONFLICT(id) DO UPDATE SET
           account_id = excluded.account_id,
           billing_account_id = excluded.billing_account_id,
           label = excluded.label,
           original_amount_minor = excluded.original_amount_minor,
           remaining_amount_minor = excluded.remaining_amount_minor,
           currency = excluded.currency,
           expires_at = excluded.expires_at,
           scope_note = excluded.scope_note,
           updated_at = excluded.updated_at`
      )
      .run(
        id,
        input.accountId ?? null,
        input.billingAccountId ?? null,
        input.label.trim(),
        input.originalAmountMinor,
        input.remainingAmountMinor ?? null,
        input.currency.trim().toUpperCase(),
        input.expiresAt ?? null,
        input.scopeNote ?? "",
        now
      );
    return id;
  }

  public deleteGCPCredit(id: string): void {
    this.hubDb.db.prepare("DELETE FROM gcp_credits WHERE id = ?").run(id);
  }

  /**
   * Smart Text Import fallback: parses pasted text from any Google official page into structured entities.
   */
  public smartImportText(accountId: string, rawText: string) {
    const acc = this.hubDb.db
      .prepare("SELECT email FROM accounts WHERE id = ?")
      .get(accountId) as { email: string } | undefined;
    if (!acc) throw new Error("未找到目标账号");

    const now = new Date().toISOString();
    const googleOne = parseGoogleOneData(rawText);
    const subs = parseSubscriptionsFromText(rawText, "Google");
    const country = parseRegionFromText(rawText);
    const family = parseFamilyData(rawText);
    const gcp = parseGCPConsoleData(rawText);
    const detected = acc.email || extractFirstEmail(rawText);

    const bundle: FullWebExtractionBundle = {
      accountId,
      expectedEmail: acc.email || null,
      detectedEmail: detected,
      capturedAt: now,
      googleOne: googleOne ? { module: "google_one", status: "ok", detectedEmail: detected, data: googleOne } : undefined,
      paymentsSubscriptions:
        subs.length > 0 ? { module: "payments_subscriptions", status: "ok", detectedEmail: detected, data: subs } : undefined,
      paymentsCountry: country
        ? { module: "payments_country", status: "ok", detectedEmail: detected, data: { paymentsCountry: country } }
        : undefined,
      family: family ? { module: "family", status: family.inFamily ? "ok" : "empty", detectedEmail: detected, data: family } : undefined,
      gcpConsole:
        gcp.projects.length > 0 || gcp.billingAccounts.length > 0 || gcp.credits.length > 0
          ? { module: "gcp_console", status: "ok", detectedEmail: detected, data: gcp }
          : undefined,
    };

    return this.reconciler.reconcileWebBundle(bundle, "smart_import");
  }
}
