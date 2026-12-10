import crypto from "node:crypto";
import type { SyncJobProgress, SyncModuleKey, SyncModuleProgress, SyncModuleStatus } from "@gahub/shared";
import type { HubDatabase } from "../db/database.js";
import { launchIsolatedChrome, type LaunchedChromeSession } from "../browser/chrome-launcher.js";
import type { IsolatedProfileManager } from "../browser/profile-manager.js";
import { collectFullAccountWebBundle } from "../extractors/page-collector.js";
import type { AlertEngine } from "./alert-engine.js";
import type { GoogleOAuthService } from "./oauth-service.js";
import type { UnifiedReconciler } from "./reconciler.js";

const MODULE_LABELS: Record<SyncModuleKey, string> = {
  identity: "账号身份校验",
  google_one: "Google One 存储与 AI 套餐",
  payments_subscriptions: "Google Payments 订阅",
  payments_country: "付款资料国家/地区",
  play_subscriptions: "Google Play 订阅",
  play_country: "Google Play 地区",
  youtube: "YouTube 会员",
  family: "Google 家庭组",
  gcp_console: "GCP 项目与赠金",
  drive_api: "Drive 官方 API 配额",
  gcp_api: "GCP 官方资源 API",
};

const WEB_MODULES: SyncModuleKey[] = [
  "identity",
  "google_one",
  "payments_subscriptions",
  "payments_country",
  "play_subscriptions",
  "play_country",
  "youtube",
  "family",
  "gcp_console",
];

export interface SyncOrchestratorHooks {
  onProgress: (job: SyncJobProgress) => void;
  onDataChanged: (reason: string) => void;
}

export class SyncOrchestrator {
  private readonly hubDb: HubDatabase;
  private readonly profiles: IsolatedProfileManager;
  private readonly reconciler: UnifiedReconciler;
  private readonly oauthService: GoogleOAuthService;
  private readonly alertEngine: AlertEngine;
  private readonly hooks: SyncOrchestratorHooks;

  private readonly inFlightAccounts = new Set<string>();
  private readonly activeJobs = new Map<string, SyncJobProgress>();
  private schedulerTimer: ReturnType<typeof setInterval> | null = null;

  constructor(params: {
    hubDb: HubDatabase;
    profiles: IsolatedProfileManager;
    reconciler: UnifiedReconciler;
    oauthService: GoogleOAuthService;
    alertEngine: AlertEngine;
    hooks: SyncOrchestratorHooks;
  }) {
    this.hubDb = params.hubDb;
    this.profiles = params.profiles;
    this.reconciler = params.reconciler;
    this.oauthService = params.oauthService;
    this.alertEngine = params.alertEngine;
    this.hooks = params.hooks;
  }

  public listActiveJobs(): SyncJobProgress[] {
    return [...this.activeJobs.values()];
  }

  public startScheduler(intervalMinutes: number = 360): void {
    this.stopScheduler();
    const intervalMs = Math.max(15, intervalMinutes) * 60_000;
    this.schedulerTimer = setInterval(() => {
      void this.syncAll("scheduled");
    }, intervalMs);
  }

  public stopScheduler(): void {
    if (this.schedulerTimer) {
      clearInterval(this.schedulerTimer);
      this.schedulerTimer = null;
    }
  }

  public async syncAccount(
    accountId: string,
    trigger: "login" | "manual" | "scheduled" | "startup" = "manual",
    warmChromeSession?: LaunchedChromeSession
  ): Promise<SyncJobProgress> {
    if (this.inFlightAccounts.has(accountId)) {
      await warmChromeSession?.close();
      const existing = [...this.activeJobs.values()].find((j) => j.accountId === accountId && !j.done);
      if (existing) return existing;
      throw new Error("该账号正在同步中，请稍候。");
    }

    const row = this.hubDb.db
      .prepare("SELECT id, email, alias, session_profile_id, is_demo FROM accounts WHERE id = ?")
      .get(accountId) as
      | { id: string; email: string; alias: string; session_profile_id: string | null; is_demo: number }
      | undefined;

    if (!row || row.is_demo) {
      await warmChromeSession?.close();
      throw new Error("无法同步演示账号或不存在的账号。");
    }

    const conns = this.hubDb.db
      .prepare("SELECT provider FROM connections WHERE account_id = ?")
      .all(accountId) as Array<{ provider: string }>;
    const hasDriveApi = conns.some((c) => c.provider === "google_base");
    const hasGcpApi = conns.some((c) => c.provider === "google_gcp");
    const hasProfile = Boolean(row.session_profile_id && this.profiles.profileExists(row.session_profile_id));

    const moduleKeys: SyncModuleKey[] = [];
    if (hasProfile || warmChromeSession) moduleKeys.push(...WEB_MODULES);
    if (hasDriveApi) moduleKeys.push("drive_api");
    if (hasGcpApi) moduleKeys.push("gcp_api");

    const jobId = crypto.randomUUID();
    const startedAt = new Date().toISOString();
    const job: SyncJobProgress = {
      jobId,
      accountId,
      accountEmail: row.email,
      accountAlias: row.alias || row.email,
      trigger,
      startedAt,
      done: false,
      modules: moduleKeys.map((m) => ({
        module: m,
        label: MODULE_LABELS[m],
        status: "pending",
        updatedAt: startedAt,
      })),
    };

    this.inFlightAccounts.add(accountId);
    this.activeJobs.set(jobId, job);
    this.emitProgress(job);

    const updateMod = (mod: SyncModuleKey, status: SyncModuleStatus, detail?: string) => {
      const target = job.modules.find((m) => m.module === mod);
      if (target) {
        target.status = status;
        target.detail = detail;
        target.updatedAt = new Date().toISOString();
      }
      this.emitProgress(job);
    };

    const runId = crypto.randomUUID();
    this.hubDb.db
      .prepare(
        `INSERT INTO sync_runs (id, account_id, provider, trigger, started_at, status)
         VALUES (?, ?, 'unified', ?, ?, 'unknown')`
      )
      .run(runId, accountId, trigger, startedAt);

    let overallStatus: "ok" | "auth_required" | "unavailable" = "ok";
    let errorCode: string | null = null;

    try {
      // Track 1: Optional Official Drive API & GCP API (fast, browser-independent)
      const apiTasks: Array<Promise<void>> = [];
      if (hasDriveApi) {
        apiTasks.push(
          (async () => {
            updateMod("drive_api", "running", "正在拉取 Drive 官方配额…");
            try {
              const q = await this.oauthService.syncDriveApi(accountId);
              updateMod("drive_api", q ? "ok" : "auth_required", q ? "Drive 官方配额已更新" : "OAuth 需重新授权");
            } catch (err) {
              updateMod("drive_api", "error", err instanceof Error ? err.message : String(err));
            }
          })()
        );
      }

      if (hasGcpApi) {
        apiTasks.push(
          (async () => {
            updateMod("gcp_api", "running", "正在扫描 GCP 官方计算资源…");
            try {
              const res = await this.oauthService.syncGcpOfficialApi(accountId);
              updateMod(
                "gcp_api",
                res ? "ok" : "auth_required",
                res ? `发现 ${res.projects} 个项目 · ${res.resources} 项计算资源` : "GCP OAuth 需重新授权"
              );
            } catch (err) {
              updateMod("gcp_api", "error", err instanceof Error ? err.message : String(err));
            }
          })()
        );
      }

      // Track 2: Isolated Headless Chrome Full Web Sweep
      const webTask = async () => {
        if (!hasProfile && !warmChromeSession) return;
        this.reconciler.markSessionStatus(accountId, "syncing");

        const runWithSession = async (session: LaunchedChromeSession) => {
          try {
            const bundle = await collectFullAccountWebBundle(
              session.context,
              accountId,
              row.email || null,
              (mod, status, detail) => updateMod(mod, status, detail)
            );
            this.reconciler.reconcileWebBundle(bundle, "chrome_session");
            if (bundle.identity?.status === "auth_required") {
              overallStatus = "auth_required";
              errorCode = "session_auth_required";
            }
          } finally {
            await session.close();
          }
        };

        if (warmChromeSession) {
          await runWithSession(warmChromeSession);
        } else if (row.session_profile_id) {
          await this.profiles.withProfileLock(row.session_profile_id, async (profileDir) => {
            const session = await launchIsolatedChrome({
              profileDir,
              headless: true,
              startUrl: "about:blank",
            });
            await runWithSession(session);
          });
        }
      };

      await Promise.all([...apiTasks, webTask()]);
      await this.alertEngine.evaluateAllRules();
    } catch (err) {
      overallStatus = "unavailable";
      errorCode = err instanceof Error ? err.message.slice(0, 120) : "sync_failed";
      await warmChromeSession?.close();
      this.reconciler.markSessionStatus(accountId, "error", errorCode);
    } finally {
      const finishedAt = new Date().toISOString();
      this.hubDb.db
        .prepare("UPDATE sync_runs SET finished_at = ?, status = ?, error_code = ? WHERE id = ?")
        .run(finishedAt, overallStatus, errorCode, runId);

      job.done = true;
      job.finishedAt = finishedAt;
      this.inFlightAccounts.delete(accountId);
      this.emitProgress(job);
      this.hooks.onDataChanged(`sync_${trigger}`);

      // Keep completed job visible briefly for UI progress pills, then prune
      setTimeout(() => {
        this.activeJobs.delete(jobId);
      }, 20_000);
    }

    return job;
  }

  public async syncAll(trigger: "manual" | "scheduled" | "startup" = "manual"): Promise<SyncJobProgress[]> {
    const accounts = this.hubDb.db
      .prepare(
        `SELECT id FROM accounts
         WHERE is_demo = 0 AND (session_profile_id IS NOT NULL OR is_verified = 1)
         ORDER BY created_at ASC`
      )
      .all() as Array<{ id: string }>;

    const maxConcurrency = 2;
    const queue = accounts.map((a) => a.id);
    const results: SyncJobProgress[] = [];

    const worker = async () => {
      while (queue.length > 0) {
        const nextId = queue.shift();
        if (!nextId) break;
        try {
          const res = await this.syncAccount(nextId, trigger);
          results.push(res);
        } catch {
          // continue remaining accounts
        }
      }
    };

    await Promise.all(Array.from({ length: Math.min(maxConcurrency, queue.length) }, () => worker()));
    return results;
  }

  private emitProgress(job: SyncJobProgress): void {
    this.hooks.onProgress({
      ...job,
      modules: job.modules.map((m) => ({ ...m })),
    });
  }
}
