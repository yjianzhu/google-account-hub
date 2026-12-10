import crypto from "node:crypto";
import { sanitizeSecretText, type DriveStorageQuota } from "@gahub/shared";
import type { HubDatabase } from "../db/database.js";
import type { CredentialVault, GoogleOAuthClientConfig, StoredOAuthToken } from "../security/vault.js";
import type { UnifiedReconciler } from "./reconciler.js";

export const BASE_DRIVE_SCOPES = [
  "openid",
  "email",
  "profile",
  "https://www.googleapis.com/auth/drive.file",
];

export const GCP_READONLY_SCOPES = [
  "openid",
  "email",
  "profile",
  "https://www.googleapis.com/auth/cloudplatformprojects.readonly",
  "https://www.googleapis.com/auth/cloud-billing.readonly",
  "https://www.googleapis.com/auth/compute.readonly",
  "https://www.googleapis.com/auth/bigquery.readonly",
];

interface PendingPKCE {
  state: string;
  codeVerifier: string;
  redirectUri: string;
  targetAccountId: string | null;
  provider: "google_base" | "google_gcp";
  createdAt: number;
}

function base64Url(buf: Buffer): string {
  return buf.toString("base64").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

export class GoogleOAuthService {
  private readonly hubDb: HubDatabase;
  private readonly vault: CredentialVault;
  private readonly reconciler: UnifiedReconciler;
  private readonly pending = new Map<string, PendingPKCE>();

  constructor(hubDb: HubDatabase, vault: CredentialVault, reconciler: UnifiedReconciler) {
    this.hubDb = hubDb;
    this.vault = vault;
    this.reconciler = reconciler;
  }

  public parseCredentialsJson(rawJson: string): GoogleOAuthClientConfig {
    const parsed = JSON.parse(rawJson) as {
      installed?: { client_id?: string; client_secret?: string };
      web?: { client_id?: string; client_secret?: string };
    };
    const block = parsed.installed ?? parsed.web;
    if (!block?.client_id) {
      throw new Error("无效的 Google OAuth JSON：未找到 installed/web 中的 client_id。");
    }
    return {
      clientId: block.client_id.trim(),
      clientSecret: block.client_secret?.trim() || null,
    };
  }

  public startAuthorizationUrl(params: {
    redirectUri: string;
    targetAccountId?: string | null;
    provider?: "google_base" | "google_gcp";
    loginHint?: string | null;
  }): { authUrl: string; state: string } {
    const config = this.vault.loadOAuthClientConfig();
    if (!config) {
      throw new Error("尚未配置 Google OAuth 客户端，请在「设置」中导入 client_secret_*.json 或手动填写。");
    }

    // Purge stale states > 10m
    const now = Date.now();
    for (const [k, v] of this.pending.entries()) {
      if (now - v.createdAt > 600_000) this.pending.delete(k);
    }

    const state = base64Url(crypto.randomBytes(24));
    const codeVerifier = base64Url(crypto.randomBytes(48));
    const codeChallenge = base64Url(crypto.createHash("sha256").update(codeVerifier).digest());
    const provider = params.provider ?? "google_base";
    const scopes = provider === "google_gcp" ? GCP_READONLY_SCOPES : BASE_DRIVE_SCOPES;

    this.pending.set(state, {
      state,
      codeVerifier,
      redirectUri: params.redirectUri,
      targetAccountId: params.targetAccountId ?? null,
      provider,
      createdAt: now,
    });

    const url = new URL("https://accounts.google.com/o/oauth2/v2/auth");
    url.searchParams.set("client_id", config.clientId);
    url.searchParams.set("redirect_uri", params.redirectUri);
    url.searchParams.set("response_type", "code");
    url.searchParams.set("scope", scopes.join(" "));
    url.searchParams.set("state", state);
    url.searchParams.set("code_challenge", codeChallenge);
    url.searchParams.set("code_challenge_method", "S256");
    url.searchParams.set("access_type", "offline");
    url.searchParams.set("prompt", "select_account consent");
    url.searchParams.set("include_granted_scopes", "true");
    if (params.loginHint) {
      url.searchParams.set("login_hint", params.loginHint);
    }

    return { authUrl: url.toString(), state };
  }

  public async handleCallback(params: {
    state?: string;
    code?: string;
    error?: string;
  }): Promise<{ accountId: string; email: string; provider: "google_base" | "google_gcp" }> {
    if (params.error) {
      throw new Error(`Google OAuth 返回错误：${params.error}`);
    }
    if (!params.state || !params.code) {
      throw new Error("缺少 state 或 authorization code。");
    }
    const pending = this.pending.get(params.state);
    if (!pending) {
      throw new Error("OAuth state 无效或已过期，请重新发起授权。");
    }
    this.pending.delete(params.state);

    const config = this.vault.loadOAuthClientConfig();
    if (!config) throw new Error("OAuth 客户端配置已丢失。");

    const form = new URLSearchParams({
      grant_type: "authorization_code",
      client_id: config.clientId,
      code: params.code,
      redirect_uri: pending.redirectUri,
      code_verifier: pending.codeVerifier,
    });
    if (config.clientSecret) form.set("client_secret", config.clientSecret);

    const tokenRes = await fetch("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded", Accept: "application/json" },
      body: form.toString(),
      signal: AbortSignal.timeout(15_000),
    });
    const tokenText = await tokenRes.text();
    if (!tokenRes.ok) {
      throw new Error(`Token 交换失败 (${tokenRes.status}): ${sanitizeSecretText(tokenText)}`);
    }
    const tokenJson = JSON.parse(tokenText) as {
      access_token: string;
      expires_in: number;
      refresh_token?: string;
      scope?: string;
      id_token?: string;
    };

    const userRes = await fetch("https://openidconnect.googleapis.com/v1/userinfo", {
      headers: { Authorization: `Bearer ${tokenJson.access_token}` },
      signal: AbortSignal.timeout(12_000),
    });
    if (!userRes.ok) {
      throw new Error(`无法验证 Google OIDC 用户信息 (${userRes.status})`);
    }
    const userInfo = (await userRes.json()) as { sub: string; email?: string; name?: string; picture?: string };
    const email = (userInfo.email || "").toLowerCase();
    const now = new Date().toISOString();

    const accountId = this.hubDb.transaction(() => {
      const existingBySub = this.hubDb.db
        .prepare("SELECT id, email, alias FROM accounts WHERE google_sub = ?")
        .get(userInfo.sub) as { id: string; email: string; alias: string } | undefined;

      const existingByTarget = pending.targetAccountId
        ? (this.hubDb.db
            .prepare("SELECT id, google_sub, email, alias FROM accounts WHERE id = ?")
            .get(pending.targetAccountId) as { id: string; google_sub: string | null; email: string; alias: string } | undefined)
        : undefined;

      if (existingByTarget?.google_sub && existingByTarget.google_sub !== userInfo.sub) {
        throw new Error("在浏览器中选择了另一个 Google 账号（sub 不一致），已拒绝覆盖以防串号。");
      }
      if (existingByTarget && existingBySub && existingByTarget.id !== existingBySub.id) {
        throw new Error(`该 Google 账号（${email}）已绑定到其他档案，已拒绝覆盖。`);
      }

      const byEmail = !existingByTarget && !existingBySub && email
        ? (this.hubDb.db
            .prepare("SELECT id, email, alias FROM accounts WHERE LOWER(email) = ? AND is_demo = 0")
            .get(email) as { id: string; email: string; alias: string } | undefined)
        : undefined;

      const target = existingByTarget ?? existingBySub ?? byEmail;
      let accId: string;
      if (target) {
        accId = target.id;
        const alias = target.alias.trim() || userInfo.name?.trim() || email.split("@")[0] || "Google 账号";
        this.hubDb.db
          .prepare(
            `UPDATE accounts
             SET google_sub = ?, email = COALESCE(NULLIF(?, ''), email), alias = ?,
                 avatar_url = COALESCE(?, avatar_url), is_verified = 1, updated_at = ?
             WHERE id = ?`
          )
          .run(userInfo.sub, email, alias, userInfo.picture ?? null, now, accId);
      } else {
        accId = crypto.randomUUID();
        const alias = userInfo.name?.trim() || email.split("@")[0] || "Google 账号";
        this.hubDb.db
          .prepare(
            `INSERT INTO accounts (id, google_sub, email, alias, avatar_url, is_verified, status, is_demo, created_at, updated_at)
             VALUES (?, ?, ?, ?, ?, 1, 'active', 0, ?, ?)`
          )
          .run(accId, userInfo.sub, email, alias, userInfo.picture ?? null, now, now);
      }

      const grantedScopes = (tokenJson.scope || "").split(/\s+/).filter(Boolean);
      const connId = this.reconciler.upsertConnection(accId, pending.provider, grantedScopes, "ok", null, now);
      const prevToken = this.vault.loadToken(connId);
      const stored: StoredOAuthToken = {
        accessToken: tokenJson.access_token,
        refreshToken: tokenJson.refresh_token ?? prevToken?.refreshToken ?? null,
        idToken: tokenJson.id_token ?? prevToken?.idToken ?? null,
        grantedScopes,
        expiresAt: new Date(Date.now() + (tokenJson.expires_in || 3600) * 1000).toISOString(),
      };
      this.vault.saveToken(connId, stored);
      return accId;
    });

    return { accountId, email, provider: pending.provider };
  }

  public async getValidAccessToken(accountId: string, provider: "google_base" | "google_gcp"): Promise<string | null> {
    const conn = this.hubDb.db
      .prepare("SELECT id, status FROM connections WHERE account_id = ? AND provider = ?")
      .get(accountId, provider) as { id: string; status: string } | undefined;
    if (!conn) return null;

    const stored = this.vault.loadToken(conn.id);
    if (!stored) return null;
    if (new Date(stored.expiresAt).getTime() > Date.now() + 120_000) {
      return stored.accessToken;
    }
    if (!stored.refreshToken) {
      this.reconciler.upsertConnection(accountId, provider, stored.grantedScopes, "auth_required", "missing_refresh_token", null);
      return null;
    }

    const config = this.vault.loadOAuthClientConfig();
    if (!config) return null;

    const form = new URLSearchParams({
      grant_type: "refresh_token",
      client_id: config.clientId,
      refresh_token: stored.refreshToken,
    });
    if (config.clientSecret) form.set("client_secret", config.clientSecret);

    const res = await fetch("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded", Accept: "application/json" },
      body: form.toString(),
      signal: AbortSignal.timeout(15_000),
    });
    const text = await res.text();
    if (!res.ok) {
      if (res.status === 400 || res.status === 401) {
        const code = text.includes("invalid_grant") ? "invalid_grant" : `oauth_refresh_${res.status}`;
        this.reconciler.upsertConnection(accountId, provider, stored.grantedScopes, "auth_required", code, null);
      }
      return null;
    }
    const refreshed = JSON.parse(text) as {
      access_token: string;
      expires_in: number;
      refresh_token?: string;
      scope?: string;
      id_token?: string;
    };
    const updated: StoredOAuthToken = {
      accessToken: refreshed.access_token,
      refreshToken: refreshed.refresh_token ?? stored.refreshToken,
      idToken: refreshed.id_token ?? stored.idToken,
      grantedScopes: refreshed.scope ? refreshed.scope.split(/\s+/).filter(Boolean) : stored.grantedScopes,
      expiresAt: new Date(Date.now() + (refreshed.expires_in || 3600) * 1000).toISOString(),
    };
    this.vault.saveToken(conn.id, updated);
    this.reconciler.upsertConnection(accountId, provider, updated.grantedScopes, "ok", null, new Date().toISOString());
    return updated.accessToken;
  }

  public async syncDriveApi(accountId: string): Promise<DriveStorageQuota | null> {
    const token = await this.getValidAccessToken(accountId, "google_base");
    if (!token) return null;
    const res = await fetch("https://www.googleapis.com/drive/v3/about?fields=user(emailAddress,displayName),storageQuota", {
      headers: { Authorization: `Bearer ${token}`, Accept: "application/json" },
      signal: AbortSignal.timeout(15_000),
    });
    if (!res.ok) {
      if (res.status === 401) {
        this.reconciler.upsertConnection(accountId, "google_base", BASE_DRIVE_SCOPES, "auth_required", "drive_401", null);
      }
      throw new Error(`Drive API HTTP ${res.status}`);
    }
    const json = (await res.json()) as {
      storageQuota?: { limit?: string; usage?: string; usageInDrive?: string; usageInDriveTrash?: string };
    };
    const sq = json.storageQuota ?? {};
    const quota: DriveStorageQuota = {
      limitBytes: sq.limit != null ? Number(sq.limit) : null,
      usageBytes: sq.usage != null ? Number(sq.usage) : null,
      usageInDriveBytes: sq.usageInDrive != null ? Number(sq.usageInDrive) : null,
      usageInDriveTrashBytes: sq.usageInDriveTrash != null ? Number(sq.usageInDriveTrash) : null,
    };
    this.reconciler.saveDriveQuotaMetric(accountId, quota, "drive_api");
    return quota;
  }

  /**
   * Optional Official GCP REST API sync:
   * - Cloud Resource Manager v3 projects.search
   * - Cloud Billing v1 billingAccounts.list + project billingInfo
   * - Compute Engine v1 aggregatedList (instances, disks, addresses) with idle detection
   */
  public async syncGcpOfficialApi(accountId: string): Promise<{ projects: number; resources: number } | null> {
    const token = await this.getValidAccessToken(accountId, "google_gcp");
    if (!token) return null;
    const now = new Date().toISOString();
    const headers = { Authorization: `Bearer ${token}`, Accept: "application/json" };

    // 1. Billing Accounts
    const billingAccounts: Array<{ billingAccountId: string; displayName: string; currency: string; open: boolean }> = [];
    const baRes = await fetch("https://cloudbilling.googleapis.com/v1/billingAccounts", {
      headers,
      signal: AbortSignal.timeout(15_000),
    });
    if (baRes.ok) {
      const baJson = (await baRes.json()) as {
        billingAccounts?: Array<{ name?: string; displayName?: string; open?: boolean; currencyCode?: string }>;
      };
      for (const ba of baJson.billingAccounts ?? []) {
        if (!ba.name) continue;
        billingAccounts.push({
          billingAccountId: ba.name.replace("billingAccounts/", ""),
          displayName: ba.displayName || ba.name,
          currency: ba.currencyCode || "USD",
          open: ba.open ?? true,
        });
      }
    }

    // 2. Projects
    const projects: Array<{
      projectId: string;
      projectNumber: string;
      displayName: string;
      billingAccountId?: string | null;
      lifecycleState?: string;
    }> = [];
    const projRes = await fetch("https://cloudresourcemanager.googleapis.com/v3/projects:search", {
      headers,
      signal: AbortSignal.timeout(15_000),
    });
    if (projRes.ok) {
      const pJson = (await projRes.json()) as {
        projects?: Array<{ name?: string; projectId?: string; displayName?: string; state?: string }>;
      };
      for (const p of pJson.projects ?? []) {
        if (!p.projectId || !p.name) continue;
        const pNum = p.name.replace("projects/", "");
        let billingAccountId: string | null = null;
        const biRes = await fetch(`https://cloudbilling.googleapis.com/v1/projects/${encodeURIComponent(p.projectId)}/billingInfo`, {
          headers,
          signal: AbortSignal.timeout(10_000),
        }).catch(() => null);
        if (biRes?.ok) {
          const biJson = (await biRes.json()) as { billingAccountName?: string };
          if (biJson.billingAccountName) {
            billingAccountId = biJson.billingAccountName.replace("billingAccounts/", "");
          }
        }
        projects.push({
          projectNumber: pNum,
          projectId: p.projectId,
          displayName: p.displayName || p.projectId,
          billingAccountId,
          lifecycleState: p.state || "ACTIVE",
        });
      }
    }

    this.hubDb.transaction(() => {
      this.reconciler.upsertGCPData(
        accountId,
        { projects, billingAccounts, credits: [] },
        "gcp_api",
        now
      );
    });

    // 3. Compute Engine aggregatedList (instances, disks, addresses) per active project
    let totalResources = 0;
    for (const proj of projects.filter((p) => p.lifecycleState === "ACTIVE")) {
      const resources: Array<{
        id: string;
        resourceType: "vm" | "gpu" | "disk" | "static_ip";
        externalName: string;
        zoneOrRegion: string;
        status: string;
        attachedTo: string | null;
        isIdleCandidate: boolean;
      }> = [];

      const fetchAgg = async (kind: "instances" | "disks" | "addresses") => {
        const url = `https://compute.googleapis.com/compute/v1/projects/${encodeURIComponent(proj.projectId)}/aggregated/${kind}`;
        const r = await fetch(url, { headers, signal: AbortSignal.timeout(15_000) }).catch(() => null);
        if (!r || !r.ok) return null; // 403 SERVICE_DISABLED is normal when Compute API isn't enabled
        return (await r.json()) as { items?: Record<string, Record<string, Array<Record<string, unknown>>>> };
      };

      const [instAgg, diskAgg, addrAgg] = await Promise.all([
        fetchAgg("instances"),
        fetchAgg("disks"),
        fetchAgg("addresses"),
      ]);

      for (const [scopeKey, scopeVal] of Object.entries(instAgg?.items ?? {})) {
        const zone = scopeKey.replace("zones/", "");
        for (const inst of scopeVal.instances ?? []) {
          const hasGpu = Array.isArray(inst.guestAccelerators) && inst.guestAccelerators.length > 0;
          resources.push({
            id: `${proj.projectNumber}:vm:${zone}:${String(inst.name)}`,
            resourceType: hasGpu ? "gpu" : "vm",
            externalName: String(inst.name),
            zoneOrRegion: zone,
            status: String(inst.status || "UNKNOWN"),
            attachedTo: null,
            isIdleCandidate: String(inst.status) === "TERMINATED",
          });
        }
      }

      for (const [scopeKey, scopeVal] of Object.entries(diskAgg?.items ?? {})) {
        const zone = scopeKey.replace("zones/", "");
        for (const disk of scopeVal.disks ?? []) {
          const users = Array.isArray(disk.users) ? (disk.users as string[]) : [];
          resources.push({
            id: `${proj.projectNumber}:disk:${zone}:${String(disk.name)}`,
            resourceType: "disk",
            externalName: String(disk.name),
            zoneOrRegion: zone,
            status: String(disk.status || "READY"),
            attachedTo: users[0] ? users[0].split("/").pop() ?? null : null,
            isIdleCandidate: users.length === 0,
          });
        }
      }

      for (const [scopeKey, scopeVal] of Object.entries(addrAgg?.items ?? {})) {
        const region = scopeKey.replace("regions/", "");
        for (const addr of scopeVal.addresses ?? []) {
          const users = Array.isArray(addr.users) ? (addr.users as string[]) : [];
          resources.push({
            id: `${proj.projectNumber}:ip:${region}:${String(addr.name)}`,
            resourceType: "static_ip",
            externalName: `${String(addr.name)} (${String(addr.address || "")})`,
            zoneOrRegion: region,
            status: String(addr.status || "RESERVED"),
            attachedTo: users[0] ? users[0].split("/").pop() ?? null : null,
            isIdleCandidate: String(addr.status) === "RESERVED" && users.length === 0,
          });
        }
      }

      if (resources.length > 0) {
        this.hubDb.transaction(() => {
          this.hubDb.db.prepare("DELETE FROM gcp_resources WHERE project_number = ?").run(proj.projectNumber);
          for (const resItem of resources) {
            this.hubDb.db
              .prepare(
                `INSERT INTO gcp_resources (
                   id, project_number, resource_type, external_name, zone_or_region, status, attached_to, is_idle_candidate, observed_at
                 ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`
              )
              .run(
                resItem.id,
                proj.projectNumber,
                resItem.resourceType,
                resItem.externalName,
                resItem.zoneOrRegion,
                resItem.status,
                resItem.attachedTo,
                resItem.isIdleCandidate ? 1 : 0,
                now
              );
          }
        });
        totalResources += resources.length;
      }
    }

    return { projects: projects.length, resources: totalResources };
  }
}
