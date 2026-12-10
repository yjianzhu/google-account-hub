import { formatGoogleOneBytes, maskSub, type DashboardSnapshot } from "@gahub/shared";

/**
 * Exports strictly sanitized JSON backup and CSV reports.
 * Explicitly omits `encrypted_credentials`, `app_secrets`, tokens, cookies, and profile directory paths.
 */
export class ExportService {
  public exportSanitizedJson(snapshot: DashboardSnapshot): string {
    const sanitized = {
      schemaVersion: "1.0-sanitized",
      exportedAt: new Date().toISOString(),
      summary: snapshot.summary,
      accounts: snapshot.accountRows.map((row) => ({
        id: row.account.id,
        alias: row.account.alias,
        email: row.account.email,
        googleSubMasked: maskSub(row.account.googleSub),
        paymentsCountry: row.account.paymentsCountry,
        playCountry: row.account.playCountry,
        aiPlanTier: row.account.aiPlanTier,
        aiPlanRole: row.account.aiPlanRole,
        tags: row.account.tags,
        notes: row.account.notes,
        sessionStatus: row.account.sessionStatus,
        overallStatus: row.overallStatus,
        driveQuota: row.driveQuota,
        googleOneBreakdown: row.googleOneBreakdown,
        storagePoolLabel: row.storagePoolLabel,
        familyLabel: row.familyLabel,
        familyRole: row.familyRole,
      })),
      subscriptions: snapshot.subscriptions,
      storagePools: snapshot.storagePools,
      familyGroups: snapshot.familyGroups,
      familyDirectoryMembers: snapshot.familyDirectoryMembers,
      gcpBillingAccounts: snapshot.gcpBillingAccounts,
      gcpProjects: snapshot.gcpProjects,
      gcpResources: snapshot.gcpResources,
      gcpCredits: snapshot.gcpCredits,
      alerts: snapshot.alerts,
    };
    return JSON.stringify(sanitized, null, 2);
  }

  public exportAccountsCsv(snapshot: DashboardSnapshot): string {
    const escape = (val: string) => {
      if (val.includes(",") || val.includes('"') || val.includes("\n")) {
        return `"${val.replace(/"/g, '""')}"`;
      }
      return val;
    };

    const header = [
      "Alias",
      "Email",
      "Payments Country",
      "Play Country",
      "AI Plan",
      "Active Subscriptions",
      "Storage Used",
      "Storage Limit",
      "Storage Pool",
      "Family Group",
      "GCP Projects",
      "Status",
    ];

    const rows = snapshot.accountRows.map((r) => [
      r.account.alias,
      r.account.email,
      r.account.paymentsCountry,
      r.account.playCountry,
      r.account.aiPlanTier,
      r.activeSubscriptions.map((s) => `${s.product} (${s.currency})`).join("; "),
      formatGoogleOneBytes(r.driveQuota?.usageBytes ?? r.googleOneBreakdown?.totalUsedBytes),
      formatGoogleOneBytes(r.driveQuota?.limitBytes ?? r.googleOneBreakdown?.totalLimitBytes),
      r.storagePoolLabel ?? "Independent",
      r.familyLabel ? `${r.familyLabel} (${r.familyRole ?? "member"})` : "",
      String(r.gcpProjectCount),
      r.overallStatus,
    ]);

    return [header, ...rows].map((line) => line.map(escape).join(",")).join("\n");
  }
}
