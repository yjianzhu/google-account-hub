import type {
  BillingCycle,
  DashboardSnapshot,
  RemoteLoginSessionInfo,
  ServerSSEEvent,
  SharingScope,
  StorageHistoryPoint,
} from "@gahub/shared";

async function request<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(path, {
    ...init,
    headers: {
      "Content-Type": "application/json",
      ...(init?.headers ?? {}),
    },
  });
  const text = await res.text();
  let json: unknown = {};
  try {
    json = text ? JSON.parse(text) : {};
  } catch {
    json = { error: text };
  }
  if (!res.ok) {
    const errMsg =
      typeof json === "object" && json && "error" in json
        ? String((json as { error: unknown }).error)
        : `HTTP ${res.status}`;
    throw new Error(errMsg);
  }
  return json as T;
}

export const api = {
  getSnapshot: () => request<DashboardSnapshot>("/api/snapshot"),
  getAccountHistory: (id: string) => request<{ points: StorageHistoryPoint[] }>(`/api/accounts/${id}/history`),

  // Login & Remote Viewport
  getActiveLogin: () => request<{ session: RemoteLoginSessionInfo | null }>("/api/login/active"),
  startLogin: (body: { targetAccountId?: string | null; preferredMode?: "auto" | "desktop" | "remote_viewport" }) =>
    request<{ ok: boolean; session: RemoteLoginSessionInfo }>("/api/login/start", {
      method: "POST",
      body: JSON.stringify(body),
    }),
  confirmLogin: (loginId: string) =>
    request<{ ok: boolean; session: RemoteLoginSessionInfo }>(`/api/login/${loginId}/confirm`, {
      method: "POST",
      body: JSON.stringify({}),
    }),
  cancelLogin: (loginId: string) =>
    request<{ ok: boolean }>(`/api/login/${loginId}/cancel`, {
      method: "POST",
      body: JSON.stringify({}),
    }),

  // Sync
  syncAll: () => request<{ ok: boolean }>("/api/sync/all", { method: "POST", body: JSON.stringify({}) }),
  syncAccount: (id: string) =>
    request<{ ok: boolean }>(`/api/accounts/${id}/sync`, { method: "POST", body: JSON.stringify({}) }),

  // Optional Official OAuth
  saveOAuthConfig: (body: { rawJson?: string; clientId?: string; clientSecret?: string }) =>
    request<{ ok: boolean }>("/api/oauth/config", { method: "POST", body: JSON.stringify(body) }),
  deleteOAuthConfig: () => request<{ ok: boolean }>("/api/oauth/config", { method: "DELETE" }),
  startOAuth: (body: { targetAccountId?: string | null; provider?: "google_base" | "google_gcp" }) =>
    request<{ ok: boolean; authUrl: string }>("/api/oauth/start", { method: "POST", body: JSON.stringify(body) }),

  // Accounts CRUD
  createAccount: (body: {
    alias: string;
    email: string;
    paymentsCountry?: string;
    playCountry?: string;
    tags?: string[];
    notes?: string;
  }) => request<{ ok: boolean; id: string }>("/api/accounts", { method: "POST", body: JSON.stringify(body) }),
  updateAccount: (
    id: string,
    body: {
      alias?: string;
      email?: string;
      paymentsCountry?: string;
      playCountry?: string;
      aiPlanTier?: string;
      aiCreditsInfo?: string;
      tags?: string[];
      notes?: string;
    }
  ) => request<{ ok: boolean }>(`/api/accounts/${id}`, { method: "PATCH", body: JSON.stringify(body) }),
  deleteAccount: (id: string, keepProfile = false) =>
    request<{ ok: boolean }>(`/api/accounts/${id}${keepProfile ? "?keepProfile=1" : ""}`, { method: "DELETE" }),
  recordManualStorage: (
    id: string,
    body: { limitBytes: number | null; usageBytes: number; usageInDriveBytes: number | null }
  ) => request<{ ok: boolean }>(`/api/accounts/${id}/storage`, { method: "POST", body: JSON.stringify(body) }),
  smartImport: (id: string, rawText: string) =>
    request<{ ok: boolean; summary: Record<string, unknown> }>(`/api/accounts/${id}/smart-import`, {
      method: "POST",
      body: JSON.stringify({ rawText }),
    }),

  // Subscriptions
  saveSubscription: (body: {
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
  }) => request<{ ok: boolean; id: string }>("/api/subscriptions", { method: "POST", body: JSON.stringify(body) }),
  deleteSubscription: (id: string) => request<{ ok: boolean }>(`/api/subscriptions/${id}`, { method: "DELETE" }),

  // Storage Pools
  saveStoragePool: (body: {
    id?: string;
    label: string;
    ownerAccountId?: string | null;
    sharingScope?: SharingScope;
    capacityBytes?: number | null;
  }) => request<{ ok: boolean; id: string }>("/api/storage-pools", { method: "POST", body: JSON.stringify(body) }),
  deleteStoragePool: (id: string) => request<{ ok: boolean }>(`/api/storage-pools/${id}`, { method: "DELETE" }),
  assignAccountPool: (accountId: string, poolId: string | null) =>
    request<{ ok: boolean }>(`/api/accounts/${accountId}/storage-pool`, {
      method: "POST",
      body: JSON.stringify({ poolId }),
    }),

  // Family
  saveFamilyGroup: (body: { id?: string; label: string; managerAccountId?: string | null; notes?: string }) =>
    request<{ ok: boolean; id: string }>("/api/families", { method: "POST", body: JSON.stringify(body) }),
  deleteFamilyGroup: (id: string) => request<{ ok: boolean }>(`/api/families/${id}`, { method: "DELETE" }),
  saveFamilyMember: (familyId: string, body: { accountId: string; role: string }) =>
    request<{ ok: boolean }>(`/api/families/${familyId}/members`, { method: "POST", body: JSON.stringify(body) }),
  removeFamilyMember: (familyId: string, accountId: string) =>
    request<{ ok: boolean }>(`/api/families/${familyId}/members/${accountId}`, { method: "DELETE" }),

  // GCP Credits
  saveGcpCredit: (body: {
    id?: string;
    accountId?: string | null;
    billingAccountId?: string | null;
    label: string;
    originalAmountMinor: number;
    remainingAmountMinor?: number | null;
    currency: string;
    expiresAt?: string | null;
    scopeNote?: string;
  }) => request<{ ok: boolean; id: string }>("/api/gcp/credits", { method: "POST", body: JSON.stringify(body) }),
  deleteGcpCredit: (id: string) => request<{ ok: boolean }>(`/api/gcp/credits/${id}`, { method: "DELETE" }),

  // Alerts, Settings, Demo
  evaluateAlerts: () =>
    request<{ ok: boolean; createdCount: number }>("/api/alerts/evaluate", { method: "POST", body: JSON.stringify({}) }),
  ackAlert: (id: string) =>
    request<{ ok: boolean }>(`/api/alerts/${id}/ack`, { method: "POST", body: JSON.stringify({}) }),
  ackAllAlerts: () =>
    request<{ ok: boolean }>("/api/alerts/ack-all", { method: "POST", body: JSON.stringify({}) }),
  updateSettings: (body: { syncIntervalMinutes?: number; webhookUrl?: string }) =>
    request<{ ok: boolean }>("/api/settings", { method: "PATCH", body: JSON.stringify(body) }),
  loadDemo: () => request<{ ok: boolean }>("/api/demo/load", { method: "POST", body: JSON.stringify({}) }),
  clearDemo: () => request<{ ok: boolean }>("/api/demo/clear", { method: "POST", body: JSON.stringify({}) }),
};

export function subscribeServerEvents(onEvent: (event: ServerSSEEvent) => void): () => void {
  const es = new EventSource("/api/events");
  const types: ServerSSEEvent["type"][] = ["snapshot_updated", "sync_progress", "login_status", "toast"];
  for (const t of types) {
    es.addEventListener(t, (e) => {
      try {
        const parsed = JSON.parse((e as MessageEvent).data) as ServerSSEEvent;
        onEvent(parsed);
      } catch {
        // ignore
      }
    });
  }
  return () => es.close();
}

export function buildWebSocketUrl(wsPath: string): string {
  const proto = window.location.protocol === "https:" ? "wss:" : "ws:";
  return `${proto}//${window.location.host}${wsPath}`;
}
