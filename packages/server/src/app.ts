import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import Fastify, { type FastifyInstance } from "fastify";
import fastifyCors from "@fastify/cors";
import fastifyStatic from "@fastify/static";
import fastifyWebsocket from "@fastify/websocket";
import { z } from "zod";
import type { BrowserEnvironmentInfo, ServerSSEEvent } from "@gahub/shared";
import { ensureAppPaths } from "./paths.js";
import { HubDatabase } from "./db/database.js";
import { CredentialVault } from "./security/vault.js";
import { detectInstalledChrome, hasDesktopDisplay } from "./browser/chrome-locator.js";
import { IsolatedProfileManager } from "./browser/profile-manager.js";
import { launchIsolatedChrome } from "./browser/chrome-launcher.js";
import { LoginCoordinator, type ViewportInputCommand } from "./browser/login-coordinator.js";
import { detectAuthenticatedIdentity } from "./extractors/page-collector.js";
import { UnifiedReconciler } from "./services/reconciler.js";
import { GoogleOAuthService } from "./services/oauth-service.js";
import { AlertEngine } from "./services/alert-engine.js";
import { DashboardQueryService } from "./services/dashboard-query.js";
import { SyncOrchestrator } from "./services/sync-orchestrator.js";
import { ManualEntryService } from "./services/manual-entry.js";
import { ExportService } from "./services/export-service.js";
import { DemoFixtures } from "./services/demo-fixtures.js";

export interface HubServerOptions {
  dataDir?: string;
  inMemory?: boolean;
  host?: string;
  port?: number;
  disableScheduler?: boolean;
}

export interface HubServerContext {
  app: FastifyInstance;
  hubDb: HubDatabase;
  vault: CredentialVault;
  profiles: IsolatedProfileManager;
  reconciler: UnifiedReconciler;
  oauthService: GoogleOAuthService;
  alertEngine: AlertEngine;
  queryService: DashboardQueryService;
  syncOrchestrator: SyncOrchestrator;
  manualService: ManualEntryService;
  exportService: ExportService;
  loginCoordinator: LoginCoordinator;
  close: () => Promise<void>;
}

function isAllowedOrigin(origin: string | undefined, hostHeader?: string): boolean {
  if (!origin) return true;
  try {
    const u = new URL(origin);
    if (hostHeader && u.host.toLowerCase() === hostHeader.toLowerCase()) {
      return true;
    }
    const extraAllowed = (process.env.GAHUB_ALLOWED_ORIGIN || "")
      .split(",")
      .map((s) => s.trim())
      .filter(Boolean);
    return (
      u.hostname === "127.0.0.1" ||
      u.hostname === "localhost" ||
      u.hostname === "::1" ||
      extraAllowed.includes(origin)
    );
  } catch {
    return false;
  }
}

export async function createHubServer(options: HubServerOptions = {}): Promise<HubServerContext> {
  const paths = ensureAppPaths(options.dataDir);
  const hubDb = options.inMemory ? HubDatabase.openInMemory() : HubDatabase.openOnDisk(paths.dbPath);
  const vault = new CredentialVault(hubDb, options.inMemory ? null : paths.masterKeyPath);
  const profiles = new IsolatedProfileManager(paths.profilesDir);
  const reconciler = new UnifiedReconciler(hubDb);
  const oauthService = new GoogleOAuthService(hubDb, vault, reconciler);
  const alertEngine = new AlertEngine(hubDb);
  const queryService = new DashboardQueryService(hubDb);
  const manualService = new ManualEntryService(hubDb, reconciler, profiles);
  const exportService = new ExportService();

  // SSE subscribers
  const sseClients = new Set<(event: ServerSSEEvent) => void>();
  const broadcast = (event: ServerSSEEvent) => {
    for (const send of sseClients) {
      try {
        send(event);
      } catch {
        // ignore disconnected clients
      }
    }
  };

  const syncOrchestrator = new SyncOrchestrator({
    hubDb,
    profiles,
    reconciler,
    oauthService,
    alertEngine,
    hooks: {
      onProgress: (job) => broadcast({ type: "sync_progress", job }),
      onDataChanged: (reason) =>
        broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason }),
    },
  });

  const loginCoordinator = new LoginCoordinator(profiles, {
    onSessionUpdate: (session) => broadcast({ type: "login_status", session }),
    onLoginCompleted: async ({ profileId, targetAccountId, detectedEmail, warmChromeSession }) => {
      let email = detectedEmail;
      let displayName: string | null = null;
      let avatarUrl: string | null = null;
      let sessionToReuse = warmChromeSession;

      // If desktop login closed the visible window, launch headless immediately during the warm recent_auth window
      if (!email) {
        if (!sessionToReuse) {
          const profileDir = profiles.ensureProfileDir(profileId);
          sessionToReuse = await launchIsolatedChrome({
            profileDir,
            headless: true,
            startUrl: "about:blank",
          });
        }
        const identity = await detectAuthenticatedIdentity(sessionToReuse.context);
        if (identity.status !== "ok" || !identity.data?.email) {
          await sessionToReuse.close();
          throw new Error(identity.detail || "未检测到已登录的 Google 账号，请确认已在窗口中完成登录。");
        }
        email = identity.data.email;
        displayName = identity.data.displayName ?? null;
        avatarUrl = identity.data.avatarUrl ?? null;
      }

      const saved = reconciler.upsertAccountFromSession({
        targetAccountId,
        profileId,
        email,
        displayName,
        avatarUrl,
      });

      broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "login_completed" });
      broadcast({ type: "toast", level: "success", message: `已登录 ${saved.email}，正在后台无感知拉取全部信息…` });

      // Fire-and-forget immediate full warm-session sweep on the SAME authenticated Chrome instance!
      void syncOrchestrator.syncAccount(saved.accountId, "login", sessionToReuse).catch(async () => {
        await sessionToReuse?.close();
      });

      return { accountId: saved.accountId, email: saved.email };
    },
  });

  const buildEnvironmentInfo = (): BrowserEnvironmentInfo => {
    const chrome = detectInstalledChrome();
    const display = hasDesktopDisplay();
    const oauthCfg = vault.loadOAuthClientConfig();
    const intervalRaw = Number(queryService.getSetting("sync_interval_minutes") || "360");
    const webhook = queryService.getSetting("webhook_url") || "";
    return {
      platform: process.platform,
      hasDisplay: display,
      recommendedLoginMode: display ? "desktop" : "remote_viewport",
      chromeDetected: Boolean(chrome),
      chromePath: chrome?.executablePath ?? null,
      chromeName: chrome?.name ?? null,
      dataDir: options.inMemory ? ":memory:" : paths.dataDir,
      oauthClientConfigured: Boolean(oauthCfg),
      oauthClientIdPreview: oauthCfg?.clientId ?? null,
      syncIntervalMinutes: Number.isFinite(intervalRaw) && intervalRaw >= 15 ? intervalRaw : 360,
      webhookUrlConfigured: Boolean(webhook.trim()),
    };
  };

  const app = Fastify({ logger: false, bodyLimit: 2_000_000 });
  await app.register(fastifyCors, {
    origin: (origin, cb) => cb(null, isAllowedOrigin(origin)),
    credentials: false,
  });
  await app.register(fastifyWebsocket);

  // Origin guard for all mutating API requests (same-origin Tailscale/localhost allowed, external cross-origin rejected)
  app.addHook("preHandler", async (req, reply) => {
    if (req.url.startsWith("/api/") && ["POST", "PUT", "PATCH", "DELETE"].includes(req.method)) {
      const origin = req.headers.origin;
      if (origin && !isAllowedOrigin(origin, req.headers.host)) {
        return reply.code(403).send({ ok: false, error: "Forbidden origin" });
      }
    }
  });

  // --- Health & Snapshot ---

  app.get("/api/health", async () => ({
    ok: true,
    version: "1.0.0",
    environment: buildEnvironmentInfo(),
  }));

  app.get("/api/snapshot", async () => {
    return queryService.fetchSnapshot(buildEnvironmentInfo(), syncOrchestrator.listActiveJobs());
  });

  app.get("/api/accounts/:id/history", async (req) => {
    const { id } = req.params as { id: string };
    return { points: queryService.fetchStorageHistory(id) };
  });

  // --- SSE Real-Time Event Stream ---

  app.get("/api/events", async (req, reply) => {
    reply.raw.writeHead(200, {
      "Content-Type": "text/event-stream; charset=utf-8",
      "Cache-Control": "no-cache, no-transform",
      Connection: "keep-alive",
      "X-Accel-Buffering": "no",
    });

    const writeEvent = (ev: ServerSSEEvent) => {
      reply.raw.write(`event: ${ev.type}\ndata: ${JSON.stringify(ev)}\n\n`);
    };

    sseClients.add(writeEvent);
    reply.raw.write(`: connected\n\n`);

    const activeLogin = loginCoordinator.getActiveSession();
    if (activeLogin && !["completed", "cancelled"].includes(activeLogin.status)) {
      writeEvent({ type: "login_status", session: activeLogin });
    }
    for (const job of syncOrchestrator.listActiveJobs()) {
      writeEvent({ type: "sync_progress", job });
    }

    const heartbeat = setInterval(() => {
      reply.raw.write(`: ping ${Date.now()}\n\n`);
    }, 25_000);

    req.raw.on("close", () => {
      clearInterval(heartbeat);
      sseClients.delete(writeEvent);
    });

    return reply;
  });

  // --- Isolated Chrome Login & Remote Viewport Screencast ---

  app.get("/api/login/active", async () => ({
    session: loginCoordinator.getActiveSession(),
  }));

  app.post("/api/login/start", async (req, reply) => {
    const schema = z.object({
      targetAccountId: z.string().nullable().optional(),
      preferredMode: z.enum(["auto", "desktop", "remote_viewport"]).optional(),
    });
    const body = schema.parse(req.body ?? {});

    let existingProfileId: string | null = null;
    if (body.targetAccountId) {
      const row = hubDb.db
        .prepare("SELECT session_profile_id FROM accounts WHERE id = ?")
        .get(body.targetAccountId) as { session_profile_id: string | null } | undefined;
      existingProfileId = row?.session_profile_id ?? null;
    }

    try {
      const session = await loginCoordinator.startLogin({
        targetAccountId: body.targetAccountId ?? null,
        existingProfileId,
        preferredMode: body.preferredMode ?? "auto",
      });
      return { ok: true, session };
    } catch (err) {
      return reply.code(400).send({ ok: false, error: err instanceof Error ? err.message : String(err) });
    }
  });

  app.post("/api/login/:loginId/confirm", async (req, reply) => {
    const { loginId } = req.params as { loginId: string };
    try {
      const session = await loginCoordinator.confirmLoginNow(loginId);
      return { ok: true, session };
    } catch (err) {
      return reply.code(400).send({ ok: false, error: err instanceof Error ? err.message : String(err) });
    }
  });

  app.post("/api/login/:loginId/cancel", async (req) => {
    const { loginId } = req.params as { loginId: string };
    await loginCoordinator.cancelLogin(loginId);
    return { ok: true };
  });

  app.get("/api/login/:loginId/stream", { websocket: true }, (socket, req) => {
    const { loginId } = req.params as { loginId: string };
    const unsubscribe = loginCoordinator.subscribeFrames(loginId, (frame) => {
      if (socket.readyState === 1) {
        socket.send(JSON.stringify({ type: "frame", ...frame }));
      }
    });

    socket.on("message", async (raw: Buffer | string) => {
      try {
        const msg = JSON.parse(raw.toString()) as ViewportInputCommand;
        await loginCoordinator.sendViewportInput(loginId, msg);
      } catch {
        // ignore malformed input commands
      }
    });

    socket.on("close", () => {
      unsubscribe();
    });
  });

  // --- Sync Operations ---

  app.post("/api/sync/all", async () => {
    void syncOrchestrator.syncAll("manual");
    return { ok: true, message: "已启动全账号后台同步" };
  });

  app.post("/api/accounts/:id/sync", async (req, reply) => {
    const { id } = req.params as { id: string };
    try {
      void syncOrchestrator.syncAccount(id, "manual").catch((err) => {
        broadcast({
          type: "toast",
          level: "error",
          message: err instanceof Error ? err.message : "同步失败",
        });
      });
      return { ok: true };
    } catch (err) {
      return reply.code(400).send({ ok: false, error: err instanceof Error ? err.message : String(err) });
    }
  });

  // --- Optional Official OAuth 2.0 (Drive API + GCP REST API) ---

  app.post("/api/oauth/config", async (req, reply) => {
    const schema = z.object({
      rawJson: z.string().optional(),
      clientId: z.string().optional(),
      clientSecret: z.string().optional(),
    });
    const body = schema.parse(req.body ?? {});
    try {
      const cfg = body.rawJson
        ? oauthService.parseCredentialsJson(body.rawJson)
        : {
            clientId: (body.clientId || "").trim(),
            clientSecret: body.clientSecret?.trim() || null,
          };
      if (!cfg.clientId) throw new Error("Client ID 不能为空");
      vault.saveOAuthClientConfig(cfg);
      broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "oauth_config_saved" });
      return { ok: true };
    } catch (err) {
      return reply.code(400).send({ ok: false, error: err instanceof Error ? err.message : String(err) });
    }
  });

  app.delete("/api/oauth/config", async () => {
    vault.deleteOAuthClientConfig();
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "oauth_config_cleared" });
    return { ok: true };
  });

  app.post("/api/oauth/start", async (req, reply) => {
    const schema = z.object({
      targetAccountId: z.string().nullable().optional(),
      provider: z.enum(["google_base", "google_gcp"]).optional(),
    });
    const body = schema.parse(req.body ?? {});
    const hostHeader = req.headers.host || `127.0.0.1:${options.port ?? 47820}`;
    const redirectUri = `http://${hostHeader}/api/oauth/callback`;
    let loginHint: string | null = null;
    if (body.targetAccountId) {
      const row = hubDb.db
        .prepare("SELECT email FROM accounts WHERE id = ?")
        .get(body.targetAccountId) as { email: string } | undefined;
      loginHint = row?.email || null;
    }
    try {
      const res = oauthService.startAuthorizationUrl({
        redirectUri,
        targetAccountId: body.targetAccountId ?? null,
        provider: body.provider ?? "google_base",
        loginHint,
      });
      return { ok: true, authUrl: res.authUrl };
    } catch (err) {
      return reply.code(400).send({ ok: false, error: err instanceof Error ? err.message : String(err) });
    }
  });

  app.get("/api/oauth/callback", async (req, reply) => {
    const q = req.query as { state?: string; code?: string; error?: string };
    try {
      const result = await oauthService.handleCallback(q);
      broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "oauth_connected" });
      void syncOrchestrator.syncAccount(result.accountId, "manual");
      reply.type("text/html; charset=utf-8").send(`<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8"><title>授权已完成</title>
<style>body{font-family:system-ui,-apple-system,sans-serif;display:flex;align-items:center;justify-content:center;min-height:100vh;background:#0f172a;color:#f8fafc;margin:0}
.card{background:#1e293b;padding:32px 40px;border-radius:16px;text-align:center;box-shadow:0 20px 50px rgba(0,0,0,.35);max-width:420px}
h1{font-size:20px;margin:0 0 10px}p{color:#94a3b8;font-size:14px;margin:0}</style></head>
<body><div class="card"><h1>Google API 授权已完成</h1><p>账号 ${result.email} 已加密保存并正在同步，你可以安全关闭此标签页返回 Google Account Hub。</p></div></body></html>`);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      reply.code(400).type("text/html; charset=utf-8").send(`<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8"><title>授权失败</title></head>
<body style="font-family:system-ui;padding:40px;background:#0f172a;color:#fca5a5"><h2>授权失败</h2><p>${msg.replace(/</g, "&lt;")}</p></body></html>`);
    }
  });

  // --- Accounts CRUD & Smart Import ---

  app.post("/api/accounts", async (req) => {
    const schema = z.object({
      alias: z.string().default(""),
      email: z.string().default(""),
      paymentsCountry: z.string().optional(),
      playCountry: z.string().optional(),
      tags: z.array(z.string()).optional(),
      notes: z.string().optional(),
    });
    const body = schema.parse(req.body ?? {});
    const id = manualService.createAccount(body);
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "account_created" });
    return { ok: true, id };
  });

  app.patch("/api/accounts/:id", async (req) => {
    const { id } = req.params as { id: string };
    const schema = z.object({
      alias: z.string().optional(),
      email: z.string().optional(),
      paymentsCountry: z.string().optional(),
      playCountry: z.string().optional(),
      aiPlanTier: z.string().optional(),
      aiCreditsInfo: z.string().optional(),
      tags: z.array(z.string()).optional(),
      notes: z.string().optional(),
    });
    manualService.updateAccount(id, schema.parse(req.body ?? {}));
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "account_updated" });
    return { ok: true };
  });

  app.delete("/api/accounts/:id", async (req, reply) => {
    const { id } = req.params as { id: string };
    const q = req.query as { keepProfile?: string };
    try {
      manualService.deleteAccount(id, q.keepProfile !== "1");
      broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "account_deleted" });
      return { ok: true };
    } catch (err) {
      return reply.code(400).send({ ok: false, error: err instanceof Error ? err.message : String(err) });
    }
  });

  app.post("/api/accounts/:id/storage", async (req) => {
    const { id } = req.params as { id: string };
    const schema = z.object({
      limitBytes: z.number().nullable().optional(),
      usageBytes: z.number(),
      usageInDriveBytes: z.number().nullable().optional(),
    });
    const body = schema.parse(req.body ?? {});
    manualService.recordManualStorage(id, {
      limitBytes: body.limitBytes ?? null,
      usageBytes: body.usageBytes,
      usageInDriveBytes: body.usageInDriveBytes ?? null,
      usageInDriveTrashBytes: null,
    });
    await alertEngine.evaluateAllRules();
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "manual_storage" });
    return { ok: true };
  });

  app.post("/api/accounts/:id/smart-import", async (req, reply) => {
    const { id } = req.params as { id: string };
    const schema = z.object({ rawText: z.string().min(1) });
    const body = schema.parse(req.body ?? {});
    try {
      const summary = manualService.smartImportText(id, body.rawText);
      await alertEngine.evaluateAllRules();
      broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "smart_import" });
      return { ok: true, summary };
    } catch (err) {
      return reply.code(400).send({ ok: false, error: err instanceof Error ? err.message : String(err) });
    }
  });

  // --- Subscriptions CRUD ---

  app.post("/api/subscriptions", async (req) => {
    const schema = z.object({
      id: z.string().optional(),
      payerAccountId: z.string().min(1),
      product: z.string().min(1),
      planName: z.string().optional(),
      channel: z.string().optional(),
      billingCycle: z.enum(["monthly", "yearly", "other"]).optional(),
      regularAmountMinor: z.number().int().nonnegative(),
      promoAmountMinor: z.number().int().nonnegative().nullable().optional(),
      promoEndsAt: z.string().nullable().optional(),
      currency: z.string().min(3).max(5),
      renewalAt: z.string().nullable().optional(),
      status: z.string().optional(),
      beneficiaryScope: z.enum(["individual", "family_shared", "unknown"]).optional(),
      notes: z.string().optional(),
    });
    const id = manualService.upsertSubscription(schema.parse(req.body ?? {}));
    await alertEngine.evaluateAllRules();
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "subscription_saved" });
    return { ok: true, id };
  });

  app.delete("/api/subscriptions/:id", async (req) => {
    const { id } = req.params as { id: string };
    manualService.deleteSubscription(id);
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "subscription_deleted" });
    return { ok: true };
  });

  // --- Storage Pools ---

  app.post("/api/storage-pools", async (req) => {
    const schema = z.object({
      id: z.string().optional(),
      label: z.string().min(1),
      ownerAccountId: z.string().nullable().optional(),
      sharingScope: z.enum(["individual", "shared_pool", "unknown"]).optional(),
      capacityBytes: z.number().nullable().optional(),
    });
    const id = manualService.upsertResourcePool(schema.parse(req.body ?? {}));
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "pool_saved" });
    return { ok: true, id };
  });

  app.delete("/api/storage-pools/:id", async (req) => {
    const { id } = req.params as { id: string };
    manualService.deleteResourcePool(id);
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "pool_deleted" });
    return { ok: true };
  });

  app.post("/api/accounts/:id/storage-pool", async (req) => {
    const { id } = req.params as { id: string };
    const schema = z.object({ poolId: z.string().nullable() });
    manualService.assignAccountToStoragePool(id, schema.parse(req.body ?? {}).poolId);
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "pool_assigned" });
    return { ok: true };
  });

  // --- Family Groups ---

  app.post("/api/families", async (req) => {
    const schema = z.object({
      id: z.string().optional(),
      label: z.string().min(1),
      managerAccountId: z.string().nullable().optional(),
      notes: z.string().optional(),
    });
    const id = manualService.upsertFamilyGroup(schema.parse(req.body ?? {}));
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "family_saved" });
    return { ok: true, id };
  });

  app.delete("/api/families/:id", async (req) => {
    const { id } = req.params as { id: string };
    manualService.deleteFamilyGroup(id);
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "family_deleted" });
    return { ok: true };
  });

  app.post("/api/families/:id/members", async (req) => {
    const { id } = req.params as { id: string };
    const schema = z.object({ accountId: z.string().min(1), role: z.string().default("member") });
    const body = schema.parse(req.body ?? {});
    manualService.upsertFamilyMember({ familyId: id, accountId: body.accountId, role: body.role });
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "family_member_saved" });
    return { ok: true };
  });

  app.delete("/api/families/:id/members/:accountId", async (req) => {
    const { id, accountId } = req.params as { id: string; accountId: string };
    manualService.removeFamilyMember(id, accountId);
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "family_member_removed" });
    return { ok: true };
  });

  // --- GCP Credits ---

  app.post("/api/gcp/credits", async (req) => {
    const schema = z.object({
      id: z.string().optional(),
      accountId: z.string().nullable().optional(),
      billingAccountId: z.string().nullable().optional(),
      label: z.string().min(1),
      originalAmountMinor: z.number().int().nonnegative(),
      remainingAmountMinor: z.number().int().nonnegative().nullable().optional(),
      currency: z.string().min(3).max(5).default("USD"),
      expiresAt: z.string().nullable().optional(),
      scopeNote: z.string().optional(),
    });
    const id = manualService.upsertGCPCredit(schema.parse(req.body ?? {}));
    await alertEngine.evaluateAllRules();
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "gcp_credit_saved" });
    return { ok: true, id };
  });

  app.delete("/api/gcp/credits/:id", async (req) => {
    const { id } = req.params as { id: string };
    manualService.deleteGCPCredit(id);
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "gcp_credit_deleted" });
    return { ok: true };
  });

  // --- Alerts, Settings, Export, Demo ---

  app.post("/api/alerts/evaluate", async () => {
    const created = await alertEngine.evaluateAllRules();
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "alerts_evaluated" });
    return { ok: true, createdCount: created.length };
  });

  app.post("/api/alerts/:id/ack", async (req) => {
    const { id } = req.params as { id: string };
    alertEngine.acknowledge(id);
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "alert_acked" });
    return { ok: true };
  });

  app.post("/api/alerts/ack-all", async () => {
    alertEngine.acknowledgeAll();
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "alerts_acked" });
    return { ok: true };
  });

  app.patch("/api/settings", async (req) => {
    const schema = z.object({
      syncIntervalMinutes: z.number().int().min(15).max(10080).optional(),
      webhookUrl: z.string().optional(),
    });
    const body = schema.parse(req.body ?? {});
    if (body.syncIntervalMinutes != null) {
      queryService.setSetting("sync_interval_minutes", String(body.syncIntervalMinutes));
      if (!options.disableScheduler) {
        syncOrchestrator.startScheduler(body.syncIntervalMinutes);
      }
    }
    if (body.webhookUrl !== undefined) {
      queryService.setSetting("webhook_url", body.webhookUrl.trim());
    }
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "settings_updated" });
    return { ok: true };
  });

  app.get("/api/export/json", async (_req, reply) => {
    const snap = queryService.fetchSnapshot(buildEnvironmentInfo(), syncOrchestrator.listActiveJobs());
    const json = exportService.exportSanitizedJson(snap);
    reply
      .header("Content-Disposition", 'attachment; filename="google-account-hub-sanitized.json"')
      .type("application/json; charset=utf-8")
      .send(json);
  });

  app.get("/api/export/csv", async (_req, reply) => {
    const snap = queryService.fetchSnapshot(buildEnvironmentInfo(), syncOrchestrator.listActiveJobs());
    const csv = exportService.exportAccountsCsv(snap);
    reply
      .header("Content-Disposition", 'attachment; filename="google-account-hub-accounts.csv"')
      .type("text/csv; charset=utf-8")
      .send(csv);
  });

  app.post("/api/demo/load", async () => {
    DemoFixtures.load(hubDb);
    await alertEngine.evaluateAllRules();
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "demo_loaded" });
    return { ok: true };
  });

  app.post("/api/demo/clear", async () => {
    DemoFixtures.clear(hubDb);
    broadcast({ type: "snapshot_updated", timestamp: new Date().toISOString(), reason: "demo_cleared" });
    return { ok: true };
  });

  // Serve built React WebUI in production mode if packages/web/dist exists
  const __dirname = path.dirname(fileURLToPath(import.meta.url));
  const webDistDir = path.resolve(__dirname, "../../web/dist");
  if (fs.existsSync(path.join(webDistDir, "index.html"))) {
    await app.register(fastifyStatic, {
      root: webDistDir,
      prefix: "/",
    });
    app.setNotFoundHandler((req, reply) => {
      if (req.url.startsWith("/api/")) {
        return reply.code(404).send({ ok: false, error: "API route not found" });
      }
      return reply.sendFile("index.html");
    });
  }

  // Startup catch-up alert check & scheduler
  await alertEngine.evaluateAllRules().catch(() => {});
  if (!options.disableScheduler) {
    const interval = buildEnvironmentInfo().syncIntervalMinutes;
    syncOrchestrator.startScheduler(interval);
  }

  const close = async () => {
    syncOrchestrator.stopScheduler();
    await loginCoordinator.cancelLogin();
    await app.close();
    hubDb.close();
  };

  return {
    app,
    hubDb,
    vault,
    profiles,
    reconciler,
    oauthService,
    alertEngine,
    queryService,
    syncOrchestrator,
    manualService,
    exportService,
    loginCoordinator,
    close,
  };
}
