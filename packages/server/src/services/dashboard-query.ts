import {
  effectiveSubscriptionAmountMinor,
  monthlyEquivalentMinor,
  type AccountDashboardRow,
  type AccountRecord,
  type AccountResourceLink,
  type AlertEventRecord,
  type BrowserEnvironmentInfo,
  type ConnectionRecord,
  type CurrencyCreditTotal,
  type CurrencyMonthlyTotal,
  type DashboardSnapshot,
  type DriveStorageQuota,
  type FamilyDirectoryMemberRecord,
  type FamilyGroupRecord,
  type FamilyMemberRecord,
  type GCPBillingAccountRecord,
  type GCPCreditRecord,
  type GCPProjectRecord,
  type GCPResourceRecord,
  type GoogleOneStorageBreakdown,
  type IngestLogRecord,
  type MetricStatus,
  type OverviewSummary,
  type ResourcePoolRecord,
  type StorageHistoryPoint,
  type StoragePoolOverview,
  type SubscriptionRecord,
  type SyncJobProgress,
  type SyncRunRecord,
} from "@gahub/shared";
import type { HubDatabase } from "../db/database.js";
import { METRIC_KEY_DRIVE_QUOTA, METRIC_KEY_GOOGLE_ONE_BREAKDOWN } from "./reconciler.js";

function parseJsonSafe<T>(raw: unknown, fallback: T): T {
  if (typeof raw !== "string" || !raw) return fallback;
  try {
    return JSON.parse(raw) as T;
  } catch {
    return fallback;
  }
}

export class DashboardQueryService {
  private readonly hubDb: HubDatabase;

  constructor(hubDb: HubDatabase) {
    this.hubDb = hubDb;
  }

  public getSetting(key: string): string | null {
    const row = this.hubDb.db
      .prepare("SELECT value FROM app_settings WHERE key = ?")
      .get(key) as { value: string } | undefined;
    return row?.value ?? null;
  }

  public setSetting(key: string, value: string): void {
    const now = new Date().toISOString();
    this.hubDb.db
      .prepare(
        `INSERT INTO app_settings (key, value, updated_at) VALUES (?, ?, ?)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`
      )
      .run(key, value, now);
  }

  public fetchSnapshot(
    environment: BrowserEnvironmentInfo,
    activeJobs: SyncJobProgress[] = [],
    now: Date = new Date()
  ): DashboardSnapshot {
    const db = this.hubDb.db;

    const rawAccounts = db.prepare("SELECT * FROM accounts ORDER BY created_at ASC").all() as Array<Record<string, unknown>>;
    const accounts: AccountRecord[] = rawAccounts.map((r) => ({
      id: String(r.id),
      googleSub: (r.google_sub as string | null) ?? null,
      email: String(r.email ?? ""),
      alias: String(r.alias ?? ""),
      avatarUrl: (r.avatar_url as string | null) ?? null,
      tags: parseJsonSafe<string[]>(r.tags_json, []),
      notes: String(r.notes ?? ""),
      paymentsCountry: String(r.payments_country ?? ""),
      playCountry: String(r.play_country ?? ""),
      aiPlanTier: String(r.ai_plan_tier ?? ""),
      aiPlanRole: (String(r.ai_plan_role ?? "unknown") as AccountRecord["aiPlanRole"]),
      aiCreditsInfo: String(r.ai_credits_info ?? ""),
      sessionProfileId: (r.session_profile_id as string | null) ?? null,
      sessionStatus: String(r.session_status ?? "unlinked") as AccountRecord["sessionStatus"],
      sessionLastVerifiedAt: (r.session_last_verified_at as string | null) ?? null,
      isVerified: Boolean(r.is_verified),
      status: String(r.status ?? "active"),
      isDemo: Boolean(r.is_demo),
      createdAt: String(r.created_at),
      updatedAt: String(r.updated_at),
    }));

    const connections: ConnectionRecord[] = (
      db.prepare("SELECT * FROM connections").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      id: String(r.id),
      accountId: String(r.account_id),
      provider: String(r.provider) as ConnectionRecord["provider"],
      grantedScopes: parseJsonSafe<string[]>(r.granted_scopes_json, []),
      status: String(r.status) as MetricStatus,
      lastErrorCode: (r.last_error_code as string | null) ?? null,
      lastOkAt: (r.last_ok_at as string | null) ?? null,
      updatedAt: String(r.updated_at),
    }));

    const metrics = db.prepare("SELECT * FROM metric_latest").all() as Array<Record<string, unknown>>;

    const subscriptions: SubscriptionRecord[] = (
      db.prepare("SELECT * FROM subscriptions ORDER BY renewal_at ASC, product ASC").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      id: String(r.id),
      payerAccountId: String(r.payer_account_id),
      product: String(r.product),
      planName: String(r.plan_name ?? ""),
      channel: String(r.channel ?? "Google"),
      billingCycle: String(r.billing_cycle ?? "monthly") as SubscriptionRecord["billingCycle"],
      regularAmountMinor: Number(r.regular_amount_minor ?? 0),
      promoAmountMinor: r.promo_amount_minor != null ? Number(r.promo_amount_minor) : null,
      promoEndsAt: (r.promo_ends_at as string | null) ?? null,
      currency: String(r.currency ?? "USD"),
      renewalAt: (r.renewal_at as string | null) ?? null,
      status: String(r.status ?? "active"),
      beneficiaryScope: String(r.beneficiary_scope ?? "unknown") as SubscriptionRecord["beneficiaryScope"],
      source: String(r.source ?? "manual"),
      notes: String(r.notes ?? ""),
      updatedAt: String(r.updated_at),
    }));

    const resourcePools: ResourcePoolRecord[] = (
      db.prepare("SELECT * FROM resource_pools ORDER BY label ASC").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      id: String(r.id),
      provider: String(r.provider),
      resourceType: String(r.resource_type),
      externalId: (r.external_id as string | null) ?? null,
      ownerAccountId: (r.owner_account_id as string | null) ?? null,
      sharingScope: String(r.sharing_scope) as ResourcePoolRecord["sharingScope"],
      label: String(r.label),
      capacityBytes: r.capacity_bytes != null ? Number(r.capacity_bytes) : null,
      createdAt: String(r.created_at),
      updatedAt: String(r.updated_at),
    }));

    const entitlements = db.prepare("SELECT * FROM entitlements").all() as Array<Record<string, unknown>>;

    const familyGroups: FamilyGroupRecord[] = (
      db.prepare("SELECT * FROM family_groups ORDER BY label ASC").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      id: String(r.id),
      externalId: (r.external_id as string | null) ?? null,
      managerAccountId: (r.manager_account_id as string | null) ?? null,
      label: String(r.label),
      notes: String(r.notes ?? ""),
      updatedAt: String(r.updated_at),
    }));

    const familyMembers: FamilyMemberRecord[] = (
      db.prepare("SELECT * FROM family_members").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      familyId: String(r.family_id),
      accountId: String(r.account_id),
      role: String(r.role),
      status: String(r.status),
      joinedAt: (r.joined_at as string | null) ?? null,
    }));

    const familyDirectoryMembers: FamilyDirectoryMemberRecord[] = (
      db.prepare("SELECT * FROM family_directory_members ORDER BY role ASC, member_email ASC").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      id: String(r.id),
      familyId: String(r.family_id),
      linkedAccountId: (r.linked_account_id as string | null) ?? null,
      memberEmail: String(r.member_email),
      memberName: String(r.member_name ?? ""),
      role: String(r.role),
      status: String(r.status),
      storageUsedBytes: r.storage_used_bytes != null ? Number(r.storage_used_bytes) : null,
      source: String(r.source ?? "manual"),
      updatedAt: String(r.updated_at),
    }));

    const gcpBillingAccounts: GCPBillingAccountRecord[] = (
      db.prepare("SELECT * FROM gcp_billing_accounts ORDER BY display_name ASC").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      billingAccountId: String(r.billing_account_id),
      displayName: String(r.display_name ?? ""),
      currency: String(r.currency ?? "USD"),
      open: Boolean(r.open),
      estimatedMonthSpendMinor: r.estimated_month_spend_minor != null ? Number(r.estimated_month_spend_minor) : null,
      bigqueryExportTable: (r.bigquery_export_table as string | null) ?? null,
      source: String(r.source ?? "chrome_session"),
      updatedAt: String(r.updated_at),
    }));

    const gcpProjects: GCPProjectRecord[] = (
      db.prepare("SELECT * FROM gcp_projects ORDER BY display_name ASC").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      projectNumber: String(r.project_number),
      projectId: String(r.project_id),
      displayName: String(r.display_name ?? ""),
      billingAccountId: (r.billing_account_id as string | null) ?? null,
      lifecycleState: String(r.lifecycle_state ?? "ACTIVE"),
      source: String(r.source ?? "chrome_session"),
      updatedAt: String(r.updated_at),
    }));

    const gcpResources: GCPResourceRecord[] = (
      db.prepare("SELECT * FROM gcp_resources ORDER BY is_idle_candidate DESC, external_name ASC").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      id: String(r.id),
      projectNumber: String(r.project_number),
      resourceType: String(r.resource_type) as GCPResourceRecord["resourceType"],
      externalName: String(r.external_name),
      zoneOrRegion: String(r.zone_or_region),
      status: String(r.status),
      attachedTo: (r.attached_to as string | null) ?? null,
      isIdleCandidate: Boolean(r.is_idle_candidate),
      observedAt: String(r.observed_at),
    }));

    const gcpCredits: GCPCreditRecord[] = (
      db.prepare("SELECT * FROM gcp_credits ORDER BY expires_at ASC").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      id: String(r.id),
      accountId: (r.account_id as string | null) ?? null,
      billingAccountId: (r.billing_account_id as string | null) ?? null,
      label: String(r.label),
      originalAmountMinor: Number(r.original_amount_minor ?? 0),
      remainingAmountMinor: r.remaining_amount_minor != null ? Number(r.remaining_amount_minor) : null,
      currency: String(r.currency ?? "USD"),
      expiresAt: (r.expires_at as string | null) ?? null,
      scopeNote: String(r.scope_note ?? ""),
      source: String(r.source ?? "manual"),
      updatedAt: String(r.updated_at),
    }));

    const accountResourceLinks: AccountResourceLink[] = (
      db.prepare("SELECT * FROM account_resources").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      accountId: String(r.account_id),
      resourceType: String(r.resource_type),
      resourceId: String(r.resource_id),
      accessRole: String(r.access_role),
      lastSeenAt: String(r.last_seen_at),
    }));

    const alerts: AlertEventRecord[] = (
      db.prepare("SELECT * FROM alert_events ORDER BY created_at DESC LIMIT 120").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      id: String(r.id),
      ruleId: (r.rule_id as string | null) ?? null,
      eventKey: String(r.event_key),
      title: String(r.title),
      body: String(r.body),
      severity: String(r.severity) as AlertEventRecord["severity"],
      createdAt: String(r.created_at),
      acknowledgedAt: (r.acknowledged_at as string | null) ?? null,
    }));

    const recentSyncRuns: SyncRunRecord[] = (
      db.prepare("SELECT * FROM sync_runs ORDER BY started_at DESC LIMIT 50").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      id: String(r.id),
      accountId: (r.account_id as string | null) ?? null,
      provider: String(r.provider),
      trigger: String(r.trigger),
      startedAt: String(r.started_at),
      finishedAt: (r.finished_at as string | null) ?? null,
      status: String(r.status) as MetricStatus,
      errorCode: (r.error_code as string | null) ?? null,
    }));

    const recentIngestLogs: IngestLogRecord[] = (
      db.prepare("SELECT * FROM ingest_logs ORDER BY created_at DESC LIMIT 40").all() as Array<Record<string, unknown>>
    ).map((r) => ({
      id: String(r.id),
      accountId: (r.account_id as string | null) ?? null,
      pageType: String(r.page_type),
      source: String(r.source),
      matchedEmail: String(r.matched_email),
      itemsImported: Number(r.items_imported ?? 0),
      status: String(r.status),
      errorCode: (r.error_code as string | null) ?? null,
      createdAt: String(r.created_at),
    }));

    // Lookup maps
    const poolMap = new Map(resourcePools.map((p) => [p.id, p]));
    const familyMap = new Map(familyGroups.map((f) => [f.id, f]));
    const connsByAccount = new Map<string, ConnectionRecord[]>();
    for (const c of connections) {
      const list = connsByAccount.get(c.accountId) ?? [];
      list.push(c);
      connsByAccount.set(c.accountId, list);
    }

    const driveQuotaByAcc = new Map<string, Record<string, unknown>>();
    const oneBreakdownByAcc = new Map<string, Record<string, unknown>>();
    for (const m of metrics) {
      const aid = String(m.account_id);
      if (m.metric_key === METRIC_KEY_DRIVE_QUOTA) driveQuotaByAcc.set(aid, m);
      else if (m.metric_key === METRIC_KEY_GOOGLE_ONE_BREAKDOWN) oneBreakdownByAcc.set(aid, m);
    }

    const storageEntByAcc = new Map<string, string>();
    for (const e of entitlements) {
      if (e.product === "google_one_storage" && e.pool_id) {
        storageEntByAcc.set(String(e.account_id), String(e.pool_id));
      }
    }

    const famMemberByAcc = new Map<string, FamilyMemberRecord>();
    for (const fm of familyMembers) famMemberByAcc.set(fm.accountId, fm);

    const activeSubsByPayer = new Map<string, SubscriptionRecord[]>();
    for (const s of subscriptions) {
      if (s.status !== "active") continue;
      const list = activeSubsByPayer.get(s.payerAccountId) ?? [];
      list.push(s);
      activeSubsByPayer.set(s.payerAccountId, list);
    }

    const idleByProject = new Map<string, number>();
    for (const res of gcpResources) {
      if (res.isIdleCandidate) {
        idleByProject.set(res.projectNumber, (idleByProject.get(res.projectNumber) ?? 0) + 1);
      }
    }

    const accountRows: AccountDashboardRow[] = accounts.map((acc) => {
      const accConns = connsByAccount.get(acc.id) ?? [];
      const qMetric = driveQuotaByAcc.get(acc.id);
      const bdMetric = oneBreakdownByAcc.get(acc.id);
      const driveQuota = qMetric ? parseJsonSafe<DriveStorageQuota | null>(qMetric.last_ok_value_json, null) : null;
      const googleOneBreakdown = bdMetric
        ? parseJsonSafe<GoogleOneStorageBreakdown | null>(bdMetric.last_ok_value_json, null)
        : null;

      const driveSyncStatus: MetricStatus = qMetric
        ? (String(qMetric.last_sync_status) as MetricStatus)
        : acc.sessionStatus === "auth_required"
        ? "auth_required"
        : acc.sessionStatus === "active"
        ? "ok"
        : "not_configured";

      const poolId = storageEntByAcc.get(acc.id) ?? null;
      const pool = poolId ? poolMap.get(poolId) ?? null : null;
      const fm = famMemberByAcc.get(acc.id) ?? null;
      const fam = fm ? familyMap.get(fm.familyId) ?? null : null;

      const projIds = accountResourceLinks
        .filter((l) => l.accountId === acc.id && l.resourceType === "gcp_project")
        .map((l) => l.resourceId);
      const billCount = accountResourceLinks.filter(
        (l) => l.accountId === acc.id && l.resourceType === "gcp_billing_account"
      ).length;
      const idleCount = projIds.reduce((sum, pn) => sum + (idleByProject.get(pn) ?? 0), 0);

      let overallStatus: MetricStatus = "not_configured";
      if (acc.sessionStatus === "auth_required" || driveSyncStatus === "auth_required") {
        overallStatus = "auth_required";
      } else if (driveSyncStatus === "stale") {
        overallStatus = "stale";
      } else if (acc.sessionStatus === "active" || driveSyncStatus === "ok") {
        overallStatus = "ok";
      } else if (accConns.length > 0) {
        overallStatus = accConns[0].status;
      }

      return {
        id: acc.id,
        account: acc,
        connections: accConns,
        driveQuota,
        googleOneBreakdown,
        driveSyncStatus,
        driveSource: (qMetric?.last_ok_source as string | null) ?? (bdMetric?.last_ok_source as string | null) ?? null,
        driveLastOkAt: (qMetric?.last_ok_at as string | null) ?? acc.sessionLastVerifiedAt ?? null,
        driveErrorCode: (qMetric?.last_error_code as string | null) ?? null,
        storagePoolId: poolId,
        storagePoolLabel: pool?.label ?? null,
        activeSubscriptions: activeSubsByPayer.get(acc.id) ?? [],
        familyId: fam?.id ?? null,
        familyLabel: fam?.label ?? null,
        familyRole: fm?.role ?? null,
        gcpProjectCount: projIds.length,
        gcpBillingAccountCount: billCount,
        gcpIdleResourceCount: idleCount,
        agyStatus: "not_configured",
        overallStatus,
      };
    });

    // Original-currency subscription totals (strictly grouped by currency — NEVER mixed)
    const activeSubs = subscriptions.filter((s) => s.status === "active");
    const subGroups = new Map<string, SubscriptionRecord[]>();
    for (const s of activeSubs) {
      const code = s.currency.toUpperCase();
      const list = subGroups.get(code) ?? [];
      list.push(s);
      subGroups.set(code, list);
    }
    const thisMonth = now.getUTCMonth();
    const thisYear = now.getUTCFullYear();
    const currencyMonthlyTotals: CurrencyMonthlyTotal[] = [...subGroups.keys()].sort().map((currency) => {
      const list = subGroups.get(currency)!;
      const monthlyEquivalent = list.reduce((sum, s) => sum + (monthlyEquivalentMinor(s, now) ?? 0), 0);
      const actualDue = list.reduce((sum, s) => {
        if (s.billingCycle === "monthly") return sum + effectiveSubscriptionAmountMinor(s, now);
        if (s.billingCycle === "yearly" && s.renewalAt) {
          const rDate = new Date(s.renewalAt);
          if (rDate.getUTCFullYear() === thisYear && rDate.getUTCMonth() === thisMonth) {
            return sum + effectiveSubscriptionAmountMinor(s, now);
          }
        }
        return sum;
      }, 0);
      return {
        currency,
        monthlyEquivalentMinor: monthlyEquivalent,
        actualMonthlyDueMinor: actualDue,
        activeSubscriptionCount: list.length,
      };
    });

    // Storage pool deduplication
    const storagePools: StoragePoolOverview[] = [];
    const groupedIds = new Set<string>();
    const rowsByPool = new Map<string, AccountDashboardRow[]>();
    for (const row of accountRows) {
      if (row.storagePoolId) {
        const list = rowsByPool.get(row.storagePoolId) ?? [];
        list.push(row);
        rowsByPool.set(row.storagePoolId, list);
      }
    }

    for (const [poolId, members] of [...rowsByPool.entries()].sort((a, b) => a[0].localeCompare(b[0]))) {
      const pool = poolMap.get(poolId);
      const caps = members.map((m) => m.driveQuota?.limitBytes ?? m.googleOneBreakdown?.totalLimitBytes).filter((v): v is number => v != null);
      const useds = members.map((m) => m.driveQuota?.usageBytes ?? m.googleOneBreakdown?.totalUsedBytes).filter((v): v is number => v != null);
      const capacityBytes = pool?.capacityBytes ?? (caps.length > 0 ? Math.max(...caps) : null);
      const usedBytes = useds.length > 0 ? Math.max(...useds) : null;
      storagePools.push({
        id: poolId,
        label: pool?.label ?? "共享存储池",
        isShared: true,
        memberAccountIds: members.map((m) => m.id),
        memberLabels: members.map((m) => m.account.alias || m.account.email),
        capacityBytes,
        usedBytes,
        usagePercent: capacityBytes && capacityBytes > 0 && usedBytes != null ? (usedBytes / capacityBytes) * 100 : null,
      });
      for (const m of members) groupedIds.add(m.id);
    }

    for (const pool of resourcePools) {
      if (pool.resourceType === "storage" && !rowsByPool.has(pool.id)) {
        storagePools.push({
          id: pool.id,
          label: pool.label,
          isShared: pool.sharingScope === "shared_pool",
          memberAccountIds: [],
          memberLabels: [],
          capacityBytes: pool.capacityBytes,
          usedBytes: null,
          usagePercent: null,
        });
      }
    }

    for (const row of accountRows) {
      if (groupedIds.has(row.id)) continue;
      const cap = row.driveQuota?.limitBytes ?? row.googleOneBreakdown?.totalLimitBytes ?? null;
      const used = row.driveQuota?.usageBytes ?? row.googleOneBreakdown?.totalUsedBytes ?? null;
      if (cap != null || used != null) {
        storagePools.push({
          id: `individual-${row.id}`,
          label: `${row.account.alias || row.account.email}（独立）`,
          isShared: false,
          memberAccountIds: [row.id],
          memberLabels: [row.account.alias || row.account.email],
          capacityBytes: cap,
          usedBytes: used,
          usagePercent: cap && cap > 0 && used != null ? (used / cap) * 100 : null,
        });
      }
    }

    const poolsWithData = storagePools.filter((p) => p.capacityBytes != null || p.usedBytes != null);
    const deduplicatedCapacityBytes = poolsWithData.reduce((s, p) => s + (p.capacityBytes ?? 0), 0);
    const deduplicatedUsedBytes = poolsWithData.reduce((s, p) => s + (p.usedBytes ?? 0), 0);

    // Remaining GCP credits grouped by original currency
    const creditsByCurr = new Map<string, { remaining: number; count: number }>();
    for (const c of gcpCredits) {
      if (c.remainingAmountMinor == null) continue;
      const code = c.currency.toUpperCase();
      const prev = creditsByCurr.get(code) ?? { remaining: 0, count: 0 };
      prev.remaining += c.remainingAmountMinor;
      prev.count += 1;
      creditsByCurr.set(code, prev);
    }
    const gcpRemainingCreditsByCurrency: CurrencyCreditTotal[] = [...creditsByCurr.entries()]
      .sort((a, b) => a[0].localeCompare(b[0]))
      .map(([currency, v]) => ({
        currency,
        remainingMinor: v.remaining,
        creditCount: v.count,
      }));

    const fourteenDaysMs = 14 * 86_400_000;
    const upcomingRenewalCount = activeSubs.filter((s) => {
      const check = (iso: string | null) => {
        if (!iso) return false;
        const diff = new Date(iso).getTime() - now.getTime();
        return diff >= 0 && diff <= fourteenDaysMs;
      };
      return check(s.renewalAt) || check(s.promoEndsAt);
    }).length;

    const summary: OverviewSummary = {
      totalAccounts: accounts.length,
      connectedAccounts: accountRows.filter((r) => r.account.isVerified && r.overallStatus !== "not_configured").length,
      needsReauthAccounts: accountRows.filter((r) => r.overallStatus === "auth_required").length,
      activeSubscriptionCount: activeSubs.length,
      currencyMonthlyTotals,
      distinctStoragePoolCount: poolsWithData.length,
      deduplicatedCapacityBytes,
      deduplicatedUsedBytes,
      accountsWithoutFixedLimitCount: accountRows.filter((r) => r.driveQuota && r.driveQuota.limitBytes == null).length,
      gcpProjectCount: gcpProjects.length,
      gcpBillingAccountCount: gcpBillingAccounts.length,
      gcpIdleResourceCount: gcpResources.filter((r) => r.isIdleCandidate).length,
      gcpCreditsCount: gcpCredits.length,
      gcpRemainingCreditsByCurrency,
      familyGroupCount: familyGroups.length,
      unacknowledgedAlertCount: alerts.filter((a) => !a.acknowledgedAt).length,
      upcomingRenewalCount,
    };

    return {
      summary,
      accountRows,
      storagePools,
      resourcePools,
      subscriptions,
      familyGroups,
      familyMembers,
      familyDirectoryMembers,
      gcpBillingAccounts,
      gcpProjects,
      gcpResources,
      gcpCredits,
      accountResourceLinks,
      alerts,
      recentSyncRuns,
      recentIngestLogs,
      activeJobs,
      environment,
    };
  }

  public fetchStorageHistory(accountId: string, limit: number = 60): StorageHistoryPoint[] {
    const quotaSnaps = this.hubDb.db
      .prepare(
        `SELECT id, value_json, observed_at
         FROM metric_snapshots
         WHERE account_id = ? AND metric_key = ?
         ORDER BY observed_at ASC
         LIMIT ?`
      )
      .all(accountId, METRIC_KEY_DRIVE_QUOTA, limit) as Array<{
      id: string;
      value_json: string | null;
      observed_at: string;
    }>;

    const breakdownSnaps = this.hubDb.db
      .prepare(
        `SELECT value_json, observed_at
         FROM metric_snapshots
         WHERE account_id = ? AND metric_key = ?
         ORDER BY observed_at ASC`
      )
      .all(accountId, METRIC_KEY_GOOGLE_ONE_BREAKDOWN) as Array<{
      value_json: string | null;
      observed_at: string;
    }>;

    const points: StorageHistoryPoint[] = [];
    for (const s of quotaSnaps) {
      const q = parseJsonSafe<DriveStorageQuota | null>(s.value_json, null);
      if (!q || q.usageBytes == null) continue;
      // Find closest breakdown snapshot within 10 minutes
      const sTime = new Date(s.observed_at).getTime();
      let bd: GoogleOneStorageBreakdown | null = null;
      for (const b of breakdownSnaps) {
        if (Math.abs(new Date(b.observed_at).getTime() - sTime) <= 600_000) {
          bd = parseJsonSafe<GoogleOneStorageBreakdown | null>(b.value_json, null);
        }
      }
      const otherBytes =
        q.usageInDriveBytes != null ? Math.max(0, q.usageBytes - q.usageInDriveBytes) : null;
      points.push({
        id: s.id,
        observedAt: s.observed_at,
        usageBytes: q.usageBytes,
        driveBytes: bd?.driveBytes ?? q.usageInDriveBytes ?? null,
        gmailBytes: bd?.gmailBytes ?? null,
        photosBytes: bd?.photosBytes ?? null,
        otherServicesBytes: otherBytes,
        limitBytes: q.limitBytes ?? bd?.totalLimitBytes ?? null,
      });
    }
    return points;
  }
}
