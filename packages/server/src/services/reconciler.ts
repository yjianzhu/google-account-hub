import crypto from "node:crypto";
import type {
  DriveStorageQuota,
  ExtractedGCPConsoleData,
  ExtractedSubscription,
  FullWebExtractionBundle,
  GoogleOneStorageBreakdown,
  MetricStatus,
} from "@gahub/shared";
import type { HubDatabase } from "../db/database.js";

export const METRIC_KEY_DRIVE_QUOTA = "drive.storage.quota";
export const METRIC_KEY_GOOGLE_ONE_BREAKDOWN = "google_one.storage.breakdown";

export interface ReconcileSummary {
  accountId: string;
  email: string;
  subscriptionsUpserted: number;
  familyMembersUpserted: number;
  gcpProjectsUpserted: number;
  gcpCreditsUpserted: number;
  updatedRegions: boolean;
  updatedStorage: boolean;
  autoPooled: boolean;
}

export class UnifiedReconciler {
  private readonly hubDb: HubDatabase;

  constructor(hubDb: HubDatabase) {
    this.hubDb = hubDb;
  }

  public upsertAccountFromSession(params: {
    targetAccountId: string | null;
    profileId: string;
    email: string;
    displayName?: string | null;
    avatarUrl?: string | null;
  }): { accountId: string; email: string; alias: string } {
    const normEmail = params.email.trim().toLowerCase();
    const now = new Date().toISOString();

    return this.hubDb.transaction(() => {
      let existing: { id: string; alias: string; email: string } | undefined;

      if (params.targetAccountId) {
        existing = this.hubDb.db
          .prepare("SELECT id, alias, email FROM accounts WHERE id = ?")
          .get(params.targetAccountId) as { id: string; alias: string; email: string } | undefined;
      }

      const byEmail = this.hubDb.db
        .prepare("SELECT id, alias, email FROM accounts WHERE LOWER(email) = ? AND is_demo = 0")
        .get(normEmail) as { id: string; alias: string; email: string } | undefined;

      if (existing && byEmail && existing.id !== byEmail.id) {
        throw new Error(`登录的账号（${normEmail}）已绑定到其他本地档案，为防串号已拒绝覆盖。`);
      }

      const target = existing ?? byEmail;
      if (target) {
        const alias = target.alias.trim() || params.displayName?.trim() || normEmail.split("@")[0] || "Google 账号";
        this.hubDb.db
          .prepare(
            `UPDATE accounts
             SET email = ?, alias = ?, avatar_url = COALESCE(?, avatar_url),
                 session_profile_id = ?, session_status = 'active', session_last_verified_at = ?,
                 is_verified = 1, status = 'active', updated_at = ?
             WHERE id = ?`
          )
          .run(normEmail, alias, params.avatarUrl ?? null, params.profileId, now, now, target.id);

        this.upsertConnection(target.id, "chrome_session", ["browser_session"], "ok", null, now);
        return { accountId: target.id, email: normEmail, alias };
      }

      const newId = crypto.randomUUID();
      const alias = params.displayName?.trim() || normEmail.split("@")[0] || "Google 账号";
      this.hubDb.db
        .prepare(
          `INSERT INTO accounts (
             id, email, alias, avatar_url, session_profile_id, session_status,
             session_last_verified_at, is_verified, status, is_demo, created_at, updated_at
           ) VALUES (?, ?, ?, ?, ?, 'active', ?, 1, 'active', 0, ?, ?)`
        )
        .run(newId, normEmail, alias, params.avatarUrl ?? null, params.profileId, now, now, now);

      this.upsertConnection(newId, "chrome_session", ["browser_session"], "ok", null, now);
      return { accountId: newId, email: normEmail, alias };
    });
  }

  public markSessionStatus(accountId: string, status: "active" | "syncing" | "auth_required" | "error", errorCode?: string | null): void {
    const now = new Date().toISOString();
    this.hubDb.transaction(() => {
      this.hubDb.db
        .prepare("UPDATE accounts SET session_status = ?, updated_at = ? WHERE id = ?")
        .run(status, now, accountId);

      const metricStatus: MetricStatus =
        status === "auth_required" ? "auth_required" : status === "error" ? "unavailable" : "ok";
      this.upsertConnection(accountId, "chrome_session", ["browser_session"], metricStatus, errorCode ?? null, status === "active" ? now : null);

      if (status === "auth_required") {
        // Preserve last_ok_value_json and last_ok_at strictly!
        this.hubDb.db
          .prepare(
            `UPDATE metric_latest
             SET last_sync_status = 'auth_required', last_sync_at = ?, last_error_code = ?
             WHERE account_id = ?`
          )
          .run(now, errorCode ?? "session_auth_required", accountId);
      }
    });
  }

  public reconcileWebBundle(bundle: FullWebExtractionBundle, sourceLabel: string = "chrome_session"): ReconcileSummary {
    const now = bundle.capturedAt || new Date().toISOString();
    let subscriptionsUpserted = 0;
    let familyMembersUpserted = 0;
    let gcpProjectsUpserted = 0;
    let gcpCreditsUpserted = 0;
    let updatedRegions = false;
    let updatedStorage = false;
    let autoPooled = false;

    const email = this.hubDb.transaction(() => {
      const account = this.hubDb.db
        .prepare("SELECT * FROM accounts WHERE id = ?")
        .get(bundle.accountId) as Record<string, unknown> | undefined;
      if (!account) {
        throw new Error(`Account not found: ${bundle.accountId}`);
      }

      const accountEmail = (bundle.detectedEmail || String(account.email || "")).toLowerCase();

      // Anti-mix-up check
      if (account.email && bundle.detectedEmail && String(account.email).toLowerCase() !== bundle.detectedEmail.toLowerCase()) {
        throw new Error(`账号身份不匹配：预期 ${account.email}，页面实际为 ${bundle.detectedEmail}`);
      }

      // 1. Identity & session health
      if (bundle.identity?.status === "auth_required") {
        this.hubDb.db
          .prepare("UPDATE accounts SET session_status = 'auth_required', updated_at = ? WHERE id = ?")
          .run(now, bundle.accountId);
        this.upsertConnection(bundle.accountId, "chrome_session", ["browser_session"], "auth_required", "session_expired", null);
        this.hubDb.db
          .prepare(
            `UPDATE metric_latest
             SET last_sync_status = 'auth_required', last_sync_at = ?, last_error_code = 'session_expired'
             WHERE account_id = ?`
          )
          .run(now, bundle.accountId);
        return accountEmail;
      }

      let paymentsCountry = String(account.payments_country || "");
      let playCountry = String(account.play_country || "");
      let aiPlanTier = String(account.ai_plan_tier || "");
      let aiPlanRole = String(account.ai_plan_role || "unknown");
      let aiCreditsInfo = String(account.ai_credits_info || "");
      let avatarUrl = (account.avatar_url as string | null) ?? null;

      if (bundle.identity?.status === "ok" && bundle.identity.data) {
        if (bundle.identity.data.avatarUrl) avatarUrl = bundle.identity.data.avatarUrl;
      }

      if (bundle.paymentsCountry?.status === "ok" && bundle.paymentsCountry.data?.paymentsCountry) {
        paymentsCountry = bundle.paymentsCountry.data.paymentsCountry;
        updatedRegions = true;
      }
      if (bundle.playCountry?.status === "ok" && bundle.playCountry.data?.playCountry) {
        playCountry = bundle.playCountry.data.playCountry;
        updatedRegions = true;
      }

      if (bundle.googleOne?.status === "ok" && bundle.googleOne.data) {
        if (bundle.googleOne.data.aiPlanTier) aiPlanTier = bundle.googleOne.data.aiPlanTier;
        if (bundle.googleOne.data.aiPlanRole && bundle.googleOne.data.aiPlanRole !== "unknown") {
          aiPlanRole = bundle.googleOne.data.aiPlanRole;
        }
        if (bundle.googleOne.data.aiCreditsInfo) aiCreditsInfo = bundle.googleOne.data.aiCreditsInfo;
      }

      this.hubDb.db
        .prepare(
          `UPDATE accounts
           SET email = COALESCE(NULLIF(?, ''), email),
               avatar_url = COALESCE(?, avatar_url),
               payments_country = ?,
               play_country = ?,
               ai_plan_tier = ?,
               ai_plan_role = ?,
               ai_credits_info = ?,
               session_status = 'active',
               session_last_verified_at = ?,
               is_verified = 1,
               updated_at = ?
           WHERE id = ?`
        )
        .run(
          accountEmail,
          avatarUrl,
          paymentsCountry,
          playCountry,
          aiPlanTier,
          aiPlanRole,
          aiCreditsInfo,
          now,
          now,
          bundle.accountId
        );

      this.upsertConnection(bundle.accountId, "chrome_session", ["browser_session"], "ok", null, now);

      // 2. Google One Storage Breakdown + synthesize Drive Quota if Drive API hasn't populated it
      if (bundle.googleOne?.status === "ok" && bundle.googleOne.data?.breakdown) {
        const bd = bundle.googleOne.data.breakdown;
        this.saveGoogleOneBreakdown(bundle.accountId, bd, sourceLabel, now);
        updatedStorage = true;

        if (bd.totalUsedBytes != null || bd.totalLimitBytes != null) {
          const existingQuotaRow = this.hubDb.db
            .prepare(
              "SELECT last_ok_source, last_ok_value_json FROM metric_latest WHERE account_id = ? AND metric_key = ?"
            )
            .get(bundle.accountId, METRIC_KEY_DRIVE_QUOTA) as
            | { last_ok_source: string | null; last_ok_value_json: string | null }
            | undefined;

          // Keep official Drive API's exact byte quota if already present; otherwise populate from Google One!
          if (!existingQuotaRow || existingQuotaRow.last_ok_source !== "drive_api") {
            const prev = existingQuotaRow?.last_ok_value_json
              ? (JSON.parse(existingQuotaRow.last_ok_value_json) as DriveStorageQuota)
              : null;
            const synthQuota: DriveStorageQuota = {
              limitBytes: bd.totalLimitBytes ?? prev?.limitBytes ?? null,
              usageBytes: bd.totalUsedBytes ?? prev?.usageBytes ?? null,
              usageInDriveBytes: bd.driveBytes ?? prev?.usageInDriveBytes ?? null,
              usageInDriveTrashBytes: prev?.usageInDriveTrashBytes ?? null,
            };
            this.saveDriveQuotaMetric(bundle.accountId, synthQuota, sourceLabel, now);
          }
        }
      }

      // 3. Subscriptions across Payments + Play + YouTube + Google One
      const allSubs: ExtractedSubscription[] = [
        ...(bundle.paymentsSubscriptions?.data ?? []),
        ...(bundle.playSubscriptions?.data ?? []),
        ...(bundle.youtube?.data ?? []),
        ...(bundle.googleOne?.data?.subscriptions ?? []),
      ];
      subscriptionsUpserted = this.upsertSubscriptions(bundle.accountId, allSubs, sourceLabel, now);

      // 4. Family Group + Auto-link Hub accounts + Auto Shared Storage Pool deduplication
      if (bundle.family?.status === "ok" && bundle.family.data?.inFamily && bundle.family.data.members.length > 0) {
        const famResult = this.upsertFamilyAndAutoPool(
          bundle.accountId,
          accountEmail,
          bundle.family.data.groupLabel ?? `${String(account.alias || accountEmail)} 的家庭组`,
          bundle.family.data.members,
          bundle.googleOne?.data?.breakdown ?? null,
          sourceLabel,
          now
        );
        familyMembersUpserted = famResult.membersUpserted;
        autoPooled = famResult.autoPooled;
      }

      // 5. GCP Console (Projects, Billing Accounts, Promotional Credits)
      if (bundle.gcpConsole?.status === "ok" && bundle.gcpConsole.data) {
        const gcpRes = this.upsertGCPData(bundle.accountId, bundle.gcpConsole.data, sourceLabel, now);
        gcpProjectsUpserted = gcpRes.projects;
        gcpCreditsUpserted = gcpRes.credits;
      }

      // 6. Audit Log
      const totalItems =
        subscriptionsUpserted +
        familyMembersUpserted +
        gcpProjectsUpserted +
        gcpCreditsUpserted +
        (updatedRegions ? 1 : 0) +
        (updatedStorage ? 1 : 0);

      this.hubDb.db
        .prepare(
          `INSERT INTO ingest_logs (id, account_id, page_type, source, matched_email, items_imported, status, created_at)
           VALUES (?, ?, 'full_web_sync', ?, ?, ?, 'ok', ?)`
        )
        .run(crypto.randomUUID(), bundle.accountId, sourceLabel, accountEmail, totalItems, now);

      return accountEmail;
    });

    return {
      accountId: bundle.accountId,
      email,
      subscriptionsUpserted,
      familyMembersUpserted,
      gcpProjectsUpserted,
      gcpCreditsUpserted,
      updatedRegions,
      updatedStorage,
      autoPooled,
    };
  }

  public saveDriveQuotaMetric(
    accountId: string,
    quota: DriveStorageQuota,
    source: string,
    now: string = new Date().toISOString()
  ): void {
    const json = JSON.stringify(quota);
    this.hubDb.db
      .prepare(
        `INSERT INTO metric_latest (
           account_id, resource_type, resource_id, metric_key,
           last_ok_value_json, unit, currency, last_ok_source, last_ok_at,
           last_sync_status, last_sync_at, last_error_code, sharing_scope
         ) VALUES (?, 'account', ?, ?, ?, 'bytes', NULL, ?, ?, 'ok', ?, NULL, 'unknown')
         ON CONFLICT(account_id, resource_type, resource_id, metric_key) DO UPDATE SET
           last_ok_value_json = excluded.last_ok_value_json,
           last_ok_source = excluded.last_ok_source,
           last_ok_at = excluded.last_ok_at,
           last_sync_status = 'ok',
           last_sync_at = excluded.last_sync_at,
           last_error_code = NULL`
      )
      .run(accountId, accountId, METRIC_KEY_DRIVE_QUOTA, json, source, now, now);

    this.hubDb.db
      .prepare(
        `INSERT INTO metric_snapshots (
           id, account_id, resource_type, resource_id, metric_key, value_json, unit, currency, source, status, observed_at
         ) VALUES (?, ?, 'account', ?, ?, ?, 'bytes', NULL, ?, 'ok', ?)`
      )
      .run(crypto.randomUUID(), accountId, accountId, METRIC_KEY_DRIVE_QUOTA, json, source, now);
  }

  public saveGoogleOneBreakdown(
    accountId: string,
    observed: GoogleOneStorageBreakdown,
    source: string,
    now: string = new Date().toISOString()
  ): void {
    const prevRow = this.hubDb.db
      .prepare("SELECT last_ok_value_json FROM metric_latest WHERE account_id = ? AND metric_key = ?")
      .get(accountId, METRIC_KEY_GOOGLE_ONE_BREAKDOWN) as { last_ok_value_json: string | null } | undefined;

    const prev = prevRow?.last_ok_value_json
      ? (JSON.parse(prevRow.last_ok_value_json) as GoogleOneStorageBreakdown)
      : null;

    const merged: GoogleOneStorageBreakdown = {
      totalLimitBytes: observed.totalLimitBytes ?? prev?.totalLimitBytes ?? null,
      totalUsedBytes: observed.totalUsedBytes ?? prev?.totalUsedBytes ?? null,
      driveBytes: observed.driveBytes ?? prev?.driveBytes ?? null,
      gmailBytes: observed.gmailBytes ?? prev?.gmailBytes ?? null,
      photosBytes: observed.photosBytes ?? prev?.photosBytes ?? null,
      otherBytes: observed.otherBytes ?? prev?.otherBytes ?? null,
      familyMembersUsage:
        observed.familyMembersUsage.length > 0 ? observed.familyMembersUsage : prev?.familyMembersUsage ?? [],
      planName: observed.planName ?? prev?.planName ?? null,
      isFamilyShared: observed.isFamilyShared ?? prev?.isFamilyShared ?? false,
    };

    const json = JSON.stringify(merged);
    this.hubDb.db
      .prepare(
        `INSERT INTO metric_latest (
           account_id, resource_type, resource_id, metric_key,
           last_ok_value_json, unit, currency, last_ok_source, last_ok_at,
           last_sync_status, last_sync_at, last_error_code, sharing_scope
         ) VALUES (?, 'account', ?, ?, ?, 'bytes', NULL, ?, ?, 'ok', ?, NULL, ?)
         ON CONFLICT(account_id, resource_type, resource_id, metric_key) DO UPDATE SET
           last_ok_value_json = excluded.last_ok_value_json,
           last_ok_source = excluded.last_ok_source,
           last_ok_at = excluded.last_ok_at,
           last_sync_status = 'ok',
           last_sync_at = excluded.last_sync_at,
           last_error_code = NULL,
           sharing_scope = excluded.sharing_scope`
      )
      .run(
        accountId,
        accountId,
        METRIC_KEY_GOOGLE_ONE_BREAKDOWN,
        json,
        source,
        now,
        now,
        merged.isFamilyShared ? "shared_pool" : "individual"
      );

    this.hubDb.db
      .prepare(
        `INSERT INTO metric_snapshots (
           id, account_id, resource_type, resource_id, metric_key, value_json, unit, currency, source, status, observed_at
         ) VALUES (?, ?, 'account', ?, ?, ?, 'bytes', NULL, ?, 'ok', ?)`
      )
      .run(crypto.randomUUID(), accountId, accountId, METRIC_KEY_GOOGLE_ONE_BREAKDOWN, json, source, now);
  }

  private upsertSubscriptions(
    payerAccountId: string,
    candidates: ExtractedSubscription[],
    source: string,
    now: string
  ): number {
    if (candidates.length === 0) return 0;

    // Deduplicate within batch by canonical product + currency + regularAmountMinor
    const deduped = new Map<string, ExtractedSubscription>();
    for (const c of candidates) {
      const k = `${c.product.toLowerCase()}|${c.currency.toUpperCase()}`;
      const existing = deduped.get(k);
      if (!existing || (c.renewalAt && !existing.renewalAt) || (c.promoAmountMinor && !existing.promoAmountMinor)) {
        deduped.set(k, c);
      }
    }

    const existingRows = this.hubDb.db
      .prepare("SELECT * FROM subscriptions WHERE payer_account_id = ?")
      .all(payerAccountId) as Array<Record<string, unknown>>;

    let count = 0;
    for (const cand of deduped.values()) {
      const match = existingRows.find(
        (r) => String(r.product).toLowerCase() === cand.product.toLowerCase()
      );
      const id = match ? String(match.id) : crypto.randomUUID();
      const planName = cand.planName || (match ? String(match.plan_name || "") : "");
      const channel = cand.channel === "Google" && match ? String(match.channel || "Google") : cand.channel;
      const cycle = cand.billingCycle === "other" && match ? String(match.billing_cycle || "other") : cand.billingCycle;
      const promoMinor = cand.promoAmountMinor ?? (match?.promo_amount_minor as number | null) ?? null;
      const promoEnds = cand.promoEndsAt ?? (match?.promo_ends_at as string | null) ?? null;
      const renewalAt = cand.renewalAt ?? (match?.renewal_at as string | null) ?? null;
      const status = cand.status === "unknown" && match ? String(match.status || "active") : cand.status;
      const scope =
        cand.beneficiaryScope && cand.beneficiaryScope !== "unknown"
          ? cand.beneficiaryScope
          : match
          ? String(match.beneficiary_scope || "unknown")
          : "unknown";
      const notes = match ? String(match.notes || "") : "";

      this.hubDb.db
        .prepare(
          `INSERT INTO subscriptions (
             id, payer_account_id, product, plan_name, channel, billing_cycle,
             regular_amount_minor, promo_amount_minor, promo_ends_at, currency,
             renewal_at, status, beneficiary_scope, source, notes, updated_at
           ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(id) DO UPDATE SET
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
             source = excluded.source,
             updated_at = excluded.updated_at`
        )
        .run(
          id,
          payerAccountId,
          cand.product,
          planName,
          channel,
          cycle,
          cand.regularAmountMinor,
          promoMinor,
          promoEnds,
          cand.currency.toUpperCase(),
          renewalAt,
          status,
          scope,
          source,
          notes,
          now
        );
      count++;
    }
    return count;
  }

  private upsertFamilyAndAutoPool(
    accountId: string,
    accountEmail: string,
    groupLabel: string,
    members: Array<{ name: string; email: string; role: string; status: string; storageUsedBytes?: number | null }>,
    googleOneBreakdown: GoogleOneStorageBreakdown | null,
    source: string,
    now: string
  ): { membersUpserted: number; autoPooled: boolean } {
    const allAccounts = this.hubDb.db
      .prepare("SELECT id, email, alias FROM accounts WHERE is_demo = 0 AND email != ''")
      .all() as Array<{ id: string; email: string; alias: string }>;

    const emailToAccount = new Map<string, { id: string; email: string; alias: string }>();
    for (const a of allAccounts) {
      emailToAccount.set(a.email.toLowerCase(), a);
    }

    const manager = members.find((m) => m.role === "manager");
    const managerAccount = manager ? emailToAccount.get(manager.email.toLowerCase()) ?? null : null;

    // Locate existing family group
    let familyId: string | null = null;
    if (managerAccount) {
      const r = this.hubDb.db
        .prepare("SELECT id FROM family_groups WHERE manager_account_id = ?")
        .get(managerAccount.id) as { id: string } | undefined;
      if (r) familyId = r.id;
    }
    if (!familyId) {
      const r = this.hubDb.db
        .prepare("SELECT family_id FROM family_members WHERE account_id = ?")
        .get(accountId) as { family_id: string } | undefined;
      if (r) familyId = r.family_id;
    }
    if (!familyId && accountEmail) {
      const r = this.hubDb.db
        .prepare("SELECT family_id FROM family_directory_members WHERE member_email = ?")
        .get(accountEmail.toLowerCase()) as { family_id: string } | undefined;
      if (r) familyId = r.family_id;
    }

    if (familyId) {
      this.hubDb.db
        .prepare(
          `UPDATE family_groups
           SET manager_account_id = COALESCE(manager_account_id, ?), updated_at = ?
           WHERE id = ?`
        )
        .run(managerAccount?.id ?? null, now, familyId);
    } else {
      familyId = crypto.randomUUID();
      this.hubDb.db
        .prepare(
          `INSERT INTO family_groups (id, external_id, manager_account_id, label, notes, updated_at)
           VALUES (?, NULL, ?, ?, ?, ?)`
        )
        .run(familyId, managerAccount?.id ?? null, groupLabel, `自动同步 (${source})`, now);
    }

    // Map per-member storage usage from Google One breakdown if captured
    const usageByEmail = new Map<string, number>();
    const usageByName = new Map<string, number>();
    for (const u of googleOneBreakdown?.familyMembersUsage ?? []) {
      if (u.memberEmail) usageByEmail.set(u.memberEmail.toLowerCase(), u.usedBytes);
      if (u.memberName) usageByName.set(u.memberName.toLowerCase(), u.usedBytes);
    }

    const linkedAccountIds: string[] = [];
    let membersUpserted = 0;

    for (const m of members) {
      const norm = m.email.trim().toLowerCase();
      const linked = emailToAccount.get(norm) ?? null;
      const storageUsed =
        m.storageUsedBytes ??
        usageByEmail.get(norm) ??
        (m.name ? usageByName.get(m.name.toLowerCase()) ?? null : null);

      const existingDir = this.hubDb.db
        .prepare("SELECT id, storage_used_bytes, member_name FROM family_directory_members WHERE family_id = ? AND member_email = ?")
        .get(familyId, norm) as { id: string; storage_used_bytes: number | null; member_name: string } | undefined;

      const dirId = existingDir?.id ?? crypto.randomUUID();
      this.hubDb.db
        .prepare(
          `INSERT INTO family_directory_members (
             id, family_id, linked_account_id, member_email, member_name, role, status, storage_used_bytes, source, updated_at
           ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(family_id, member_email) DO UPDATE SET
             linked_account_id = excluded.linked_account_id,
             member_name = CASE WHEN excluded.member_name != '' THEN excluded.member_name ELSE family_directory_members.member_name END,
             role = excluded.role,
             status = excluded.status,
             storage_used_bytes = COALESCE(excluded.storage_used_bytes, family_directory_members.storage_used_bytes),
             source = excluded.source,
             updated_at = excluded.updated_at`
        )
        .run(
          dirId,
          familyId,
          linked?.id ?? null,
          norm,
          m.name || existingDir?.member_name || "",
          m.role,
          m.status,
          storageUsed ?? existingDir?.storage_used_bytes ?? null,
          source,
          now
        );
      membersUpserted++;

      if (linked) {
        linkedAccountIds.push(linked.id);
        this.hubDb.db
          .prepare(
            `INSERT INTO family_members (family_id, account_id, role, status, joined_at)
             VALUES (?, ?, ?, ?, ?)
             ON CONFLICT(family_id, account_id) DO UPDATE SET
               role = excluded.role,
               status = excluded.status`
          )
          .run(familyId, linked.id, m.role === "manager" ? "manager" : "member", m.status, now);
      }
    }

    // Auto-create/update a shared Google One storage pool if Google One storage is shared with family
    let autoPooled = false;
    if (googleOneBreakdown?.isFamilyShared && linkedAccountIds.length > 0) {
      const poolExternalId = `family-storage:${familyId}`;
      const existingPool = this.hubDb.db
        .prepare("SELECT id, capacity_bytes FROM resource_pools WHERE external_id = ?")
        .get(poolExternalId) as { id: string; capacity_bytes: number | null } | undefined;

      const poolId = existingPool?.id ?? crypto.randomUUID();
      const cap = googleOneBreakdown.totalLimitBytes ?? existingPool?.capacity_bytes ?? null;
      const poolLabel = `${groupLabel} · 共享存储池`;

      this.hubDb.db
        .prepare(
          `INSERT INTO resource_pools (
             id, provider, resource_type, external_id, owner_account_id, sharing_scope, label, capacity_bytes, created_at, updated_at
           ) VALUES (?, 'google_one', 'storage', ?, ?, 'shared_pool', ?, ?, ?, ?)
           ON CONFLICT(id) DO UPDATE SET
             owner_account_id = COALESCE(excluded.owner_account_id, resource_pools.owner_account_id),
             capacity_bytes = COALESCE(excluded.capacity_bytes, resource_pools.capacity_bytes),
             updated_at = excluded.updated_at`
        )
        .run(poolId, poolExternalId, managerAccount?.id ?? accountId, poolLabel, cap, now, now);

      for (const accId of linkedAccountIds) {
        const existingEnt = this.hubDb.db
          .prepare("SELECT id FROM entitlements WHERE account_id = ? AND product = 'google_one_storage'")
          .get(accId) as { id: string } | undefined;
        if (existingEnt) {
          this.hubDb.db
            .prepare("UPDATE entitlements SET pool_id = ?, sharing_scope = 'shared_pool', updated_at = ? WHERE id = ?")
            .run(poolId, now, existingEnt.id);
        } else {
          this.hubDb.db
            .prepare(
              `INSERT INTO entitlements (id, account_id, subscription_id, pool_id, product, sharing_scope, confirmed_by_user, updated_at)
               VALUES (?, ?, NULL, ?, 'google_one_storage', 'shared_pool', 0, ?)`
            )
            .run(crypto.randomUUID(), accId, poolId, now);
        }
      }
      autoPooled = true;
    }

    return { membersUpserted, autoPooled };
  }

  public upsertGCPData(
    accountId: string,
    data: ExtractedGCPConsoleData,
    source: string,
    now: string = new Date().toISOString()
  ): { projects: number; billingAccounts: number; credits: number } {
    let billingCount = 0;
    for (const ba of data.billingAccounts) {
      this.hubDb.db
        .prepare(
          `INSERT INTO gcp_billing_accounts (
             billing_account_id, display_name, currency, open, estimated_month_spend_minor, source, updated_at
           ) VALUES (?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(billing_account_id) DO UPDATE SET
             display_name = CASE WHEN excluded.display_name != '' THEN excluded.display_name ELSE gcp_billing_accounts.display_name END,
             currency = excluded.currency,
             open = excluded.open,
             estimated_month_spend_minor = COALESCE(excluded.estimated_month_spend_minor, gcp_billing_accounts.estimated_month_spend_minor),
             source = excluded.source,
             updated_at = excluded.updated_at`
        )
        .run(
          ba.billingAccountId,
          ba.displayName,
          ba.currency.toUpperCase(),
          ba.open ? 1 : 0,
          ba.estimatedMonthSpendMinor ?? null,
          source,
          now
        );
      this.linkAccountResource(accountId, "gcp_billing_account", ba.billingAccountId, "billing_viewer", now);
      billingCount++;
    }

    let projectCount = 0;
    for (const proj of data.projects) {
      const validBilling =
        proj.billingAccountId &&
        this.hubDb.db
          .prepare("SELECT 1 FROM gcp_billing_accounts WHERE billing_account_id = ?")
          .get(proj.billingAccountId)
          ? proj.billingAccountId
          : null;

      this.hubDb.db
        .prepare(
          `INSERT INTO gcp_projects (
             project_number, project_id, display_name, billing_account_id, lifecycle_state, source, updated_at
           ) VALUES (?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(project_number) DO UPDATE SET
             project_id = excluded.project_id,
             display_name = CASE WHEN excluded.display_name != '' THEN excluded.display_name ELSE gcp_projects.display_name END,
             billing_account_id = COALESCE(excluded.billing_account_id, gcp_projects.billing_account_id),
             lifecycle_state = excluded.lifecycle_state,
             source = excluded.source,
             updated_at = excluded.updated_at`
        )
        .run(
          proj.projectNumber,
          proj.projectId,
          proj.displayName,
          validBilling,
          proj.lifecycleState ?? "ACTIVE",
          source,
          now
        );
      this.linkAccountResource(accountId, "gcp_project", proj.projectNumber, "viewer", now);
      projectCount++;
    }

    let creditCount = 0;
    for (const cred of data.credits) {
      const validBilling =
        cred.billingAccountId &&
        this.hubDb.db
          .prepare("SELECT 1 FROM gcp_billing_accounts WHERE billing_account_id = ?")
          .get(cred.billingAccountId)
          ? cred.billingAccountId
          : null;

      const existing = this.hubDb.db
        .prepare(
          "SELECT id FROM gcp_credits WHERE account_id = ? AND LOWER(label) = ? AND currency = ?"
        )
        .get(accountId, cred.label.toLowerCase(), cred.currency.toUpperCase()) as { id: string } | undefined;

      const id = existing?.id ?? crypto.randomUUID();
      this.hubDb.db
        .prepare(
          `INSERT INTO gcp_credits (
             id, account_id, billing_account_id, label, original_amount_minor, remaining_amount_minor,
             currency, expires_at, scope_note, source, updated_at
           ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(id) DO UPDATE SET
             billing_account_id = COALESCE(excluded.billing_account_id, gcp_credits.billing_account_id),
             original_amount_minor = excluded.original_amount_minor,
             remaining_amount_minor = COALESCE(excluded.remaining_amount_minor, gcp_credits.remaining_amount_minor),
             expires_at = COALESCE(excluded.expires_at, gcp_credits.expires_at),
             scope_note = CASE WHEN excluded.scope_note != '' THEN excluded.scope_note ELSE gcp_credits.scope_note END,
             source = excluded.source,
             updated_at = excluded.updated_at`
        )
        .run(
          id,
          accountId,
          validBilling,
          cred.label,
          cred.originalAmountMinor,
          cred.remainingAmountMinor ?? null,
          cred.currency.toUpperCase(),
          cred.expiresAt ?? null,
          cred.scopeNote ?? "",
          source,
          now
        );
      creditCount++;
    }

    return { projects: projectCount, billingAccounts: billingCount, credits: creditCount };
  }

  public linkAccountResource(
    accountId: string,
    resourceType: string,
    resourceId: string,
    accessRole: string,
    now: string
  ): void {
    this.hubDb.db
      .prepare(
        `INSERT INTO account_resources (account_id, resource_type, resource_id, access_role, last_seen_at)
         VALUES (?, ?, ?, ?, ?)
         ON CONFLICT(account_id, resource_type, resource_id) DO UPDATE SET
           access_role = excluded.access_role,
           last_seen_at = excluded.last_seen_at`
      )
      .run(accountId, resourceType, resourceId, accessRole, now);
  }

  public upsertConnection(
    accountId: string,
    provider: string,
    scopes: string[],
    status: MetricStatus,
    errorCode: string | null,
    lastOkAt: string | null
  ): string {
    const now = new Date().toISOString();
    const existing = this.hubDb.db
      .prepare("SELECT id, last_ok_at FROM connections WHERE account_id = ? AND provider = ?")
      .get(accountId, provider) as { id: string; last_ok_at: string | null } | undefined;

    const id = existing?.id ?? crypto.randomUUID();
    const effectiveLastOk = lastOkAt ?? existing?.last_ok_at ?? null;
    this.hubDb.db
      .prepare(
        `INSERT INTO connections (id, account_id, provider, granted_scopes_json, status, last_error_code, last_ok_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(account_id, provider) DO UPDATE SET
           granted_scopes_json = excluded.granted_scopes_json,
           status = excluded.status,
           last_error_code = excluded.last_error_code,
           last_ok_at = COALESCE(excluded.last_ok_at, connections.last_ok_at),
           updated_at = excluded.updated_at`
      )
      .run(id, accountId, provider, JSON.stringify(scopes), status, errorCode, effectiveLastOk, now);

    return id;
  }
}
