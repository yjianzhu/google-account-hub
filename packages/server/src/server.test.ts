import { describe, expect, it } from "vitest";
import os from "node:os";
import path from "node:path";
import fs from "node:fs";
import type { FullWebExtractionBundle } from "@gahub/shared";
import { HubDatabase } from "./db/database.js";
import { CredentialVault } from "./security/vault.js";
import {
  extractEmailFromWizGlobalData,
  isVerificationOrLoginPrompt,
  parseFamilyData,
  parseGCPConsoleData,
  parseGoogleOneData,
  parseRegionFromText,
  parseSubscriptionsFromText,
} from "./extractors/text-parsers.js";
import { UnifiedReconciler } from "./services/reconciler.js";
import { DashboardQueryService } from "./services/dashboard-query.js";
import { AlertEngine } from "./services/alert-engine.js";
import { ExportService } from "./services/export-service.js";
import { DemoFixtures } from "./services/demo-fixtures.js";
import { createHubServer } from "./app.js";

const MOCK_ENV = {
  platform: "linux",
  hasDisplay: false,
  recommendedLoginMode: "remote_viewport" as const,
  chromeDetected: true,
  chromePath: "/usr/bin/google-chrome",
  chromeName: "Google Chrome",
  dataDir: ":memory:",
  oauthClientConfigured: false,
  oauthClientIdPreview: null,
  syncIntervalMinutes: 360,
  webhookUrlConfigured: false,
};

describe("CredentialVault AES-256-GCM", () => {
  it("encrypts and decrypts OAuth tokens without storing plaintext", () => {
    const db = HubDatabase.openInMemory();
    const vault = new CredentialVault(db, null);
    const reconciler = new UnifiedReconciler(db);
    const { accountId } = reconciler.upsertAccountFromSession({
      targetAccountId: null,
      profileId: "acc_test_01",
      email: "alice@example.com",
    });
    const connId = reconciler.upsertConnection(accountId, "google_base", ["drive.file"], "ok", null, new Date().toISOString());

    const secretAccess = "ya29.super_secret_access_token_xyz";
    const secretRefresh = "1//super_secret_refresh_token_abc";
    vault.saveToken(connId, {
      accessToken: secretAccess,
      refreshToken: secretRefresh,
      idToken: null,
      grantedScopes: ["drive.file"],
      expiresAt: new Date(Date.now() + 3600_000).toISOString(),
    });

    const rawRow = db.db
      .prepare("SELECT combined_ciphertext FROM encrypted_credentials WHERE connection_id = ?")
      .get(connId) as { combined_ciphertext: Uint8Array };
    const rawStr = Buffer.from(rawRow.combined_ciphertext).toString("utf8");
    expect(rawStr).not.toContain(secretAccess);
    expect(rawStr).not.toContain(secretRefresh);

    const loaded = vault.loadToken(connId);
    expect(loaded?.accessToken).toBe(secretAccess);
    expect(loaded?.refreshToken).toBe(secretRefresh);
    db.close();
  });
});

describe("Dual-layer bilingual Google extractors", () => {
  it("extracts email from WIZ_global_data and detects verification prompts", () => {
    expect(extractEmailFromWizGlobalData({ oPEP7c: "user.one@gmail.com" })).toBe("user.one@gmail.com");
    expect(isVerificationOrLoginPrompt("https://accounts.google.com/v3/signin/identifier", "")).toBe(true);
    expect(isVerificationOrLoginPrompt("https://payments.google.com/gp/w/home/settings", "Verify it's you")).toBe(true);
    expect(isVerificationOrLoginPrompt("https://one.google.com/storage", "Google Drive 12 GB")).toBe(false);
  });

  it("parses Google One breakdown, AI Ultra plan, and family member usage", () => {
    const sample = `
      Google AI Ultra
      已用 1.50 TB（共 30 TB）
      与家庭群组共享存储空间
      25,000 AI Credits 每月
      Google 云端硬盘
      900 GB
      Gmail
      100 GB
      Google 相册
      500 GB
      家庭成员
      Alice
      1.1 TB
      Bob
      400 GB
    `;
    const parsed = parseGoogleOneData(sample);
    expect(parsed).not.toBeNull();
    expect(parsed?.aiPlanTier).toBe("Google AI Ultra");
    expect(parsed?.aiPlanRole).toBe("payer");
    expect(parsed?.breakdown.isFamilyShared).toBe(true);
    expect(parsed?.breakdown.totalLimitBytes).toBe(30 * 1_099_511_627_776);
    expect(parsed?.breakdown.driveBytes).toBe(900 * 1_073_741_824);
    expect(parsed?.breakdown.gmailBytes).toBe(100 * 1_073_741_824);
    expect(parsed?.breakdown.photosBytes).toBe(500 * 1_073_741_824);
    expect(parsed?.breakdown.familyMembersUsage.length).toBeGreaterThanOrEqual(2);
  });

  it("parses multi-currency subscriptions including promo pricing & regions", () => {
    const subsText = `
      Google AI Pro (2 TB)
      US$9.99/mo promo until Dec 25, 2026, then US$19.99/mo
      Next billing date: Dec 25, 2026

      YouTube Premium
      ¥1,280/月
      下次续费：2026年12月20日
    `;
    const subs = parseSubscriptionsFromText(subsText, "Google");
    expect(subs.length).toBe(2);
    expect(subs[0].product).toBe("Google AI Pro");
    expect(subs[0].currency).toBe("USD");
    expect(subs[0].regularAmountMinor).toBe(1999);
    expect(subs[0].promoAmountMinor).toBe(999);
    expect(subs[1].product).toBe("YouTube Premium");
    expect(subs[1].currency).toBe("JPY");
    expect(subs[1].regularAmountMinor).toBe(1280);

    expect(parseRegionFromText("付款资料\n国家/地区\n日本")).toBe("日本");
    expect(parseRegionFromText("Country/Region\nUnited States")).toBe("美国");
  });

  it("parses family members and explicit empty family state", () => {
    expect(parseFamilyData("You're not in a family group.")?.inFamily).toBe(false);
    const fam = parseFamilyData(`
      你的家庭组
      Alice
      家庭组管理员
      alice@gmail.com
      Bob
      家庭成员
      bob@gmail.com
    `);
    expect(fam?.inFamily).toBe(true);
    expect(fam?.members.length).toBe(2);
    expect(fam?.members[0].role).toBe("manager");
    expect(fam?.members[1].email).toBe("bob@gmail.com");
  });

  it("parses GCP projects from JSON payloads and billing credits from console text", () => {
    const gcp = parseGCPConsoleData(
      `
      My Billing Account
      01AB23-CD45EF-678901
      $18.40
      Free Trial Credit
      Remaining $210.50 of $300.00
      Expires Dec 30, 2026
      `,
      [{ projects: [{ projectId: "my-prod-app", projectNumber: "9988776655", name: "My Prod App", lifecycleState: "ACTIVE" }] }]
    );
    expect(gcp.projects.length).toBe(1);
    expect(gcp.projects[0].projectId).toBe("my-prod-app");
    expect(gcp.billingAccounts.length).toBe(1);
    expect(gcp.billingAccounts[0].billingAccountId).toBe("01AB23-CD45EF-678901");
    expect(gcp.credits.length).toBe(1);
    expect(gcp.credits[0].originalAmountMinor).toBe(30000);
    expect(gcp.credits[0].remainingAmountMinor).toBe(21050);
  });
});

describe("UnifiedReconciler, Deduplication, Alerts, and Sanitized Export", () => {
  it("deduplicates shared family storage pools & cross-account GCP projects, preserves last-ok on auth failure, and strips secrets on export", async () => {
    const db = HubDatabase.openInMemory();
    const vault = new CredentialVault(db, null);
    const reconciler = new UnifiedReconciler(db);
    const query = new DashboardQueryService(db);
    const alerts = new AlertEngine(db);
    const exporter = new ExportService();

    const a1 = reconciler.upsertAccountFromSession({ targetAccountId: null, profileId: "acc_p1", email: "alice@example.com", displayName: "Alice" });
    const a2 = reconciler.upsertAccountFromSession({ targetAccountId: null, profileId: "acc_p2", email: "bob@example.com", displayName: "Bob" });

    // Store a real secret to ensure export never leaks it
    const connId = reconciler.upsertConnection(a1.accountId, "google_base", ["drive.file"], "ok", null, new Date().toISOString());
    vault.saveToken(connId, {
      accessToken: "ya29.NEVER_LEAK_ME",
      refreshToken: "1//NEVER_LEAK_REFRESH",
      idToken: null,
      grantedScopes: ["drive.file"],
      expiresAt: new Date(Date.now() + 3600_000).toISOString(),
    });

    const nowIso = new Date().toISOString();
    const soonIso = new Date(Date.now() + 3 * 86_400_000).toISOString();

    const bundle1: FullWebExtractionBundle = {
      accountId: a1.accountId,
      expectedEmail: "alice@example.com",
      detectedEmail: "alice@example.com",
      capturedAt: nowIso,
      identity: { module: "identity", status: "ok", detectedEmail: "alice@example.com", data: { email: "alice@example.com" } },
      googleOne: {
        module: "google_one",
        status: "ok",
        detectedEmail: "alice@example.com",
        data: {
          aiPlanTier: "Google AI Ultra",
          aiPlanRole: "payer",
          breakdown: {
            totalLimitBytes: 30 * 1_099_511_627_776,
            totalUsedBytes: 2 * 1_099_511_627_776,
            driveBytes: 1_099_511_627_776,
            gmailBytes: 100 * 1_073_741_824,
            photosBytes: 900 * 1_073_741_824,
            otherBytes: 0,
            familyMembersUsage: [],
            isFamilyShared: true,
          },
        },
      },
      paymentsSubscriptions: {
        module: "payments_subscriptions",
        status: "ok",
        detectedEmail: "alice@example.com",
        data: [
          {
            product: "Google AI Ultra",
            planName: "30 TB",
            channel: "Google",
            billingCycle: "monthly",
            regularAmountMinor: 24999,
            currency: "USD",
            renewalAt: soonIso,
            status: "active",
            beneficiaryScope: "family_shared",
          },
        ],
      },
      paymentsCountry: { module: "payments_country", status: "ok", detectedEmail: "alice@example.com", data: { paymentsCountry: "美国" } },
      family: {
        module: "family",
        status: "ok",
        detectedEmail: "alice@example.com",
        data: {
          inFamily: true,
          groupLabel: "Alice 家庭组",
          members: [
            { name: "Alice", email: "alice@example.com", role: "manager", status: "active" },
            { name: "Bob", email: "bob@example.com", role: "member", status: "active" },
          ],
        },
      },
      gcpConsole: {
        module: "gcp_console",
        status: "ok",
        detectedEmail: "alice@example.com",
        data: {
          projects: [{ projectId: "shared-gcp", projectNumber: "1234567890", displayName: "Shared GCP" }],
          billingAccounts: [{ billingAccountId: "001122-334455-667788", displayName: "Main BA", currency: "USD", open: true }],
          credits: [{ label: "Free Trial", originalAmountMinor: 30000, remainingAmountMinor: 12000, currency: "USD", expiresAt: soonIso }],
        },
      },
    };

    const res1 = reconciler.reconcileWebBundle(bundle1);
    expect(res1.autoPooled).toBe(true);
    expect(res1.familyMembersUpserted).toBe(2);

    // Bob also sees the SAME 30 TB shared storage and SAME GCP project + has a JPY subscription
    const bundle2: FullWebExtractionBundle = {
      accountId: a2.accountId,
      expectedEmail: "bob@example.com",
      detectedEmail: "bob@example.com",
      capturedAt: nowIso,
      identity: { module: "identity", status: "ok", detectedEmail: "bob@example.com", data: { email: "bob@example.com" } },
      googleOne: {
        module: "google_one",
        status: "ok",
        detectedEmail: "bob@example.com",
        data: {
          aiPlanTier: "Google AI Ultra",
          aiPlanRole: "shared",
          breakdown: {
            totalLimitBytes: 30 * 1_099_511_627_776,
            totalUsedBytes: 2 * 1_099_511_627_776,
            driveBytes: 200 * 1_073_741_824,
            gmailBytes: 50 * 1_073_741_824,
            photosBytes: 100 * 1_073_741_824,
            otherBytes: 0,
            familyMembersUsage: [],
            isFamilyShared: true,
          },
        },
      },
      paymentsSubscriptions: {
        module: "payments_subscriptions",
        status: "ok",
        detectedEmail: "bob@example.com",
        data: [
          {
            product: "YouTube Premium",
            planName: "个人",
            channel: "YouTube",
            billingCycle: "monthly",
            regularAmountMinor: 1280,
            currency: "JPY",
            status: "active",
          },
        ],
      },
      gcpConsole: {
        module: "gcp_console",
        status: "ok",
        detectedEmail: "bob@example.com",
        data: {
          projects: [{ projectId: "shared-gcp", projectNumber: "1234567890", displayName: "Shared GCP" }],
          billingAccounts: [],
          credits: [],
        },
      },
    };
    reconciler.reconcileWebBundle(bundle2);

    // Anti-mix-up: submitting Bob's page into Alice's account MUST throw
    expect(() =>
      reconciler.reconcileWebBundle({
        ...bundle2,
        accountId: a1.accountId,
        expectedEmail: "alice@example.com",
      })
    ).toThrow(/不匹配/);

    // Verify deduplication & original currency grouping
    const snap = query.fetchSnapshot(MOCK_ENV);
    expect(snap.summary.distinctStoragePoolCount).toBe(1);
    expect(snap.summary.deduplicatedCapacityBytes).toBe(30 * 1_099_511_627_776);
    expect(snap.summary.gcpProjectCount).toBe(1);
    expect(snap.summary.currencyMonthlyTotals.map((c) => c.currency)).toEqual(["JPY", "USD"]);

    // Verify failure preserves last_ok_value_json
    reconciler.markSessionStatus(a1.accountId, "auth_required", "session_expired");
    const snapAfterFail = query.fetchSnapshot(MOCK_ENV);
    const aliceRow = snapAfterFail.accountRows.find((r) => r.id === a1.accountId)!;
    expect(aliceRow.overallStatus).toBe("auth_required");
    expect(aliceRow.driveQuota?.limitBytes).toBe(30 * 1_099_511_627_776);

    // Verify AlertEngine deduplication
    const firstAlerts = await alerts.evaluateAllRules();
    expect(firstAlerts.length).toBeGreaterThanOrEqual(3); // auth_required + renewal + credit expiry
    const secondAlerts = await alerts.evaluateAllRules();
    expect(secondAlerts.length).toBe(0);

    // Verify Sanitized Export leaks ZERO secrets
    const jsonExport = exporter.exportSanitizedJson(snapAfterFail);
    expect(jsonExport).not.toContain("NEVER_LEAK_ME");
    expect(jsonExport).not.toContain("NEVER_LEAK_REFRESH");
    const csvExport = exporter.exportAccountsCsv(snapAfterFail);
    expect(csvExport).toContain("alice@example.com");
    db.close();
  });
});

describe("Fastify API Server Integration", () => {
  it("handles demo lifecycle, smart import, sanitized export, and rejects untrusted CSRF origins", async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "gahub-api-test-"));
    const ctx = await createHubServer({ dataDir: tmpDir, inMemory: true, disableScheduler: true });
    try {
      const health = await ctx.app.inject({ method: "GET", url: "/api/health" });
      expect(health.statusCode).toBe(200);
      expect(health.json().ok).toBe(true);

      // CSRF Origin guard
      const evil = await ctx.app.inject({
        method: "POST",
        url: "/api/demo/load",
        headers: { origin: "https://evil.example.com" },
      });
      expect(evil.statusCode).toBe(403);

      // Load Demo Data
      const loadRes = await ctx.app.inject({ method: "POST", url: "/api/demo/load" });
      expect(loadRes.statusCode).toBe(200);

      const snapRes = await ctx.app.inject({ method: "GET", url: "/api/snapshot" });
      expect(snapRes.statusCode).toBe(200);
      const snap = snapRes.json();
      expect(snap.summary.totalAccounts).toBe(4);
      expect(snap.summary.gcpProjectCount).toBe(2);
      expect(snap.summary.gcpIdleResourceCount).toBe(2);
      expect(snap.summary.currencyMonthlyTotals.length).toBe(3); // HKD, JPY, USD

      // Export endpoints
      const expJson = await ctx.app.inject({ method: "GET", url: "/api/export/json" });
      expect(expJson.statusCode).toBe(200);
      expect(expJson.body).toContain("1.0-sanitized");

      const expCsv = await ctx.app.inject({ method: "GET", url: "/api/export/csv" });
      expect(expCsv.statusCode).toBe(200);
      expect(expCsv.body).toContain("alex.main@demo.example");

      // Clear Demo Data
      const clearRes = await ctx.app.inject({ method: "POST", url: "/api/demo/clear" });
      expect(clearRes.statusCode).toBe(200);
      const emptySnap = (await ctx.app.inject({ method: "GET", url: "/api/snapshot" })).json();
      expect(emptySnap.summary.totalAccounts).toBe(0);
    } finally {
      await ctx.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });
});

describe("DemoFixtures sanity", () => {
  it("loads and cleanly removes all demo records", () => {
    const db = HubDatabase.openInMemory();
    const query = new DashboardQueryService(db);
    DemoFixtures.load(db);
    expect(query.fetchSnapshot(MOCK_ENV).summary.totalAccounts).toBe(4);
    DemoFixtures.clear(db);
    expect(query.fetchSnapshot(MOCK_ENV).summary.totalAccounts).toBe(0);
    db.close();
  });
});
