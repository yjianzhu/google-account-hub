import type { BrowserContext, Page, Response } from "playwright-core";
import type {
  ExtractedFamilyData,
  ExtractedGCPConsoleData,
  ExtractedGoogleOneData,
  ExtractedIdentityData,
  ExtractedRegionData,
  ExtractedSubscription,
  FullWebExtractionBundle,
  ModuleExtractionResult,
  SyncModuleKey,
  SyncModuleStatus,
} from "@gahub/shared";
import {
  extractEmailFromWizGlobalData,
  extractFirstEmail,
  isExplicitEmptySubscriptions,
  isVerificationOrLoginPrompt,
  parseFamilyData,
  parseGCPConsoleData,
  parseGoogleOneData,
  parseRegionFromText,
  parseSubscriptionsFromText,
} from "./text-parsers.js";

export interface ModuleProgressCallback {
  (module: SyncModuleKey, status: SyncModuleStatus, detail?: string): void;
}

interface PageCaptureEnvelope {
  finalUrl: string;
  title: string;
  detectedEmail: string | null;
  displayName: string | null;
  avatarUrl: string | null;
  visibleText: string;
  afPayloads: unknown[];
  networkPayloads: unknown[];
  authRequired: boolean;
}

const AF_CAPTURE_INIT_SCRIPT = `
(() => {
  if (window.__gahubHooked) return;
  window.__gahubHooked = true;
  window.__gahubAfData = [];
  let orig = window.AF_initDataCallback;
  const record = (arg) => {
    try {
      if (arg && typeof arg === 'object' && 'data' in arg) {
        window.__gahubAfData.push({ key: arg.key || '', data: arg.data });
      }
    } catch {}
  };
  Object.defineProperty(window, 'AF_initDataCallback', {
    configurable: true,
    get() {
      return function(arg) {
        record(arg);
        if (typeof orig === 'function') return orig.apply(this, arguments);
      };
    },
    set(fn) {
      orig = fn;
    }
  });
})();
`;

function tryParseGoogleJsonPayload(raw: string): unknown | null {
  let trimmed = raw.trim();
  if (!trimmed) return null;
  // Strip Google XSSI prefix ")]}'\n"
  if (trimmed.startsWith(")]}'")) {
    const nl = trimmed.indexOf("\n");
    trimmed = nl >= 0 ? trimmed.slice(nl + 1).trim() : trimmed.slice(4).trim();
  }
  if (!trimmed.startsWith("{") && !trimmed.startsWith("[")) return null;
  try {
    return JSON.parse(trimmed);
  } catch {
    return null;
  }
}

async function captureGooglePage(
  context: BrowserContext,
  url: string,
  options: { waitMs?: number; timeoutMs?: number; captureJsonHosts?: string[] } = {}
): Promise<PageCaptureEnvelope> {
  const page: Page = await context.newPage();
  const networkPayloads: unknown[] = [];
  const allowedHosts = new Set(options.captureJsonHosts ?? []);

  const onResponse = async (res: Response) => {
    try {
      if (networkPayloads.length >= 25) return;
      const resUrl = new URL(res.url());
      if (allowedHosts.size > 0 && !allowedHosts.has(resUrl.hostname)) return;
      if (res.status() < 200 || res.status() >= 300) return;
      const ct = (res.headers()["content-type"] || "").toLowerCase();
      if (!ct.includes("json") && !ct.includes("javascript") && !ct.includes("text/plain")) return;
      const len = Number(res.headers()["content-length"] || "0");
      if (len > 1_500_000) return;
      const body = await res.text().catch(() => "");
      if (!body || body.length > 1_500_000) return;
      const parsed = tryParseGoogleJsonPayload(body);
      if (parsed != null) networkPayloads.push(parsed);
    } catch {
      // ignore noisy network errors
    }
  };

  try {
    await page.addInitScript(AF_CAPTURE_INIT_SCRIPT);
    page.on("response", onResponse);

    await page.goto(url, {
      waitUntil: "domcontentloaded",
      timeout: options.timeoutMs ?? 25_000,
    });

    await page.waitForLoadState("networkidle", { timeout: 7_000 }).catch(() => {});
    if (options.waitMs && options.waitMs > 0) {
      await page.waitForTimeout(options.waitMs);
    }

    const finalUrl = page.url();
    const title = await page.title().catch(() => "");

    const mainExtract = await page.evaluate(() => {
      const wiz = (window as unknown as { WIZ_global_data?: Record<string, unknown> }).WIZ_global_data ?? null;
      const afData = (window as unknown as { __gahubAfData?: unknown[] }).__gahubAfData ?? [];

      // Try header aria-label for Google Account email
      const headerEmails: string[] = [];
      for (const el of document.querySelectorAll('a[aria-label], button[aria-label], [role="button"][aria-label]')) {
        const label = el.getAttribute("aria-label") || "";
        if (/google\s+(account|账号|帐号|帳戶|账户)/i.test(label)) {
          headerEmails.push(label);
        }
      }

      // Extract profile avatar & display name if visible
      let avatarUrl: string | null = null;
      const avatarImg = document.querySelector<HTMLImageElement>('img[src*="googleusercontent.com/a"]');
      if (avatarImg?.src) avatarUrl = avatarImg.src;

      const text = document.body?.innerText || "";
      return { wiz, afData, headerEmails, avatarUrl, text };
    });

    // Also harvest visible text from accessible child iframes (critical for payments.google.com!)
    const frameTexts: string[] = [mainExtract.text];
    for (const frame of page.frames()) {
      if (frame === page.mainFrame()) continue;
      try {
        const fText = await frame.evaluate(() => document.body?.innerText || "").catch(() => "");
        if (fText.trim().length > 20) {
          frameTexts.push(fText);
        }
      } catch {
        // cross-origin restricted frame
      }
    }

    const visibleText = frameTexts.join("\n\n");
    let detectedEmail = extractEmailFromWizGlobalData(mainExtract.wiz);
    if (!detectedEmail) {
      for (const label of mainExtract.headerEmails) {
        const found = extractFirstEmail(label);
        if (found) {
          detectedEmail = found;
          break;
        }
      }
    }

    let displayName: string | null = null;
    for (const label of mainExtract.headerEmails) {
      // e.g. "Google Account: Alice Chen (alice@gmail.com)"
      const m = label.match(/(?:Account|账号|帐号|帳戶|账户)\s*[:：]\s*([^(\n<]+?)(?:\s*\(|$)/i);
      if (m && m[1]?.trim()) {
        displayName = m[1].trim();
        break;
      }
    }

    const authRequired = isVerificationOrLoginPrompt(finalUrl, visibleText);

    return {
      finalUrl,
      title,
      detectedEmail,
      displayName,
      avatarUrl: mainExtract.avatarUrl,
      visibleText,
      afPayloads: Array.isArray(mainExtract.afData) ? mainExtract.afData : [],
      networkPayloads,
      authRequired,
    };
  } finally {
    page.off("response", onResponse);
    await page.close().catch(() => {});
  }
}

function verifyEmailMatches(expectedEmail: string | null, detectedEmail: string | null): boolean {
  if (!expectedEmail) return true;
  if (!detectedEmail) return true;
  return expectedEmail.toLowerCase() === detectedEmail.toLowerCase();
}

export async function detectAuthenticatedIdentity(
  context: BrowserContext
): Promise<ModuleExtractionResult<ExtractedIdentityData>> {
  try {
    const env = await captureGooglePage(context, "https://myaccount.google.com/personal-info", {
      waitMs: 1200,
    });
    if (env.authRequired) {
      return {
        module: "identity",
        status: "auth_required",
        detectedEmail: env.detectedEmail,
        pageUrl: env.finalUrl,
        detail: "需要重新登录或验证 Google 账号",
      };
    }
    const email = env.detectedEmail ?? extractFirstEmail(env.visibleText);
    if (!email) {
      return {
        module: "identity",
        status: "auth_required",
        detectedEmail: null,
        pageUrl: env.finalUrl,
        detail: "未识别到已登录的 Google 账号邮箱",
      };
    }
    return {
      module: "identity",
      status: "ok",
      detectedEmail: email,
      pageUrl: env.finalUrl,
      data: {
        email,
        displayName: env.displayName,
        avatarUrl: env.avatarUrl,
      },
      detail: `已确认身份 ${email}`,
    };
  } catch (err) {
    return {
      module: "identity",
      status: "error",
      detectedEmail: null,
      detail: err instanceof Error ? err.message : String(err),
    };
  }
}

/**
 * Runs the complete dual-layer extraction pipeline across all Google portals inside
 * a single authenticated isolated headless Chrome context.
 */
export async function collectFullAccountWebBundle(
  context: BrowserContext,
  accountId: string,
  expectedEmail: string | null,
  onProgress?: ModuleProgressCallback
): Promise<FullWebExtractionBundle> {
  const report = (mod: SyncModuleKey, status: SyncModuleStatus, detail?: string) => {
    onProgress?.(mod, status, detail);
  };

  // Step 1: Identity check first (guards every subsequent module against mix-up or logged-out session)
  report("identity", "running", "正在验证账号会话身份…");
  const identity = await detectAuthenticatedIdentity(context);
  report("identity", identity.status, identity.detail);

  const bundle: FullWebExtractionBundle = {
    accountId,
    expectedEmail,
    detectedEmail: identity.detectedEmail,
    identity,
    capturedAt: new Date().toISOString(),
  };

  if (identity.status !== "ok" || !identity.detectedEmail) {
    const rest: SyncModuleKey[] = [
      "google_one",
      "payments_subscriptions",
      "payments_country",
      "play_subscriptions",
      "play_country",
      "youtube",
      "family",
      "gcp_console",
    ];
    for (const m of rest) report(m, "auth_required", "会话未登录或已过期");
    return bundle;
  }

  if (!verifyEmailMatches(expectedEmail, identity.detectedEmail)) {
    report("identity", "error", `身份不匹配：预期 ${expectedEmail}，实际 ${identity.detectedEmail}`);
    return bundle;
  }

  const activeEmail = identity.detectedEmail;

  // Step 2: Run independent module groups with bounded concurrency (2 at a time to stay light & polite)
  const runGoogleOne = async () => {
    report("google_one", "running", "正在获取 Google One 存储分项与 AI 套餐…");
    try {
      const storageEnv = await captureGooglePage(context, "https://one.google.com/storage", {
        waitMs: 1800,
        captureJsonHosts: ["one.google.com"],
      });
      if (storageEnv.authRequired) {
        bundle.googleOne = { module: "google_one", status: "auth_required", detectedEmail: storageEnv.detectedEmail };
        report("google_one", "auth_required", "Google One 需要验证");
        return;
      }
      const settingsEnv = await captureGooglePage(context, "https://one.google.com/settings", {
        waitMs: 1200,
        captureJsonHosts: ["one.google.com"],
      }).catch(() => null);

      const combinedText = [storageEnv.visibleText, settingsEnv?.visibleText || ""].join("\n\n");
      const combinedPayloads = [
        ...storageEnv.afPayloads,
        ...storageEnv.networkPayloads,
        ...(settingsEnv?.afPayloads ?? []),
      ];
      const parsed: ExtractedGoogleOneData | null = parseGoogleOneData(combinedText, combinedPayloads);
      bundle.googleOne = {
        module: "google_one",
        status: parsed ? "ok" : "empty",
        detectedEmail: storageEnv.detectedEmail ?? activeEmail,
        pageUrl: storageEnv.finalUrl,
        data: parsed ?? undefined,
        detail: parsed
          ? `已提取存储分项${parsed.aiPlanTier ? ` · ${parsed.aiPlanTier}` : ""}`
          : "未解析到 Google One 细项",
      };
      report("google_one", bundle.googleOne.status, bundle.googleOne.detail);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      bundle.googleOne = { module: "google_one", status: "error", detectedEmail: activeEmail, detail: msg };
      report("google_one", "error", msg);
    }
  };

  const runPaymentsSubs = async () => {
    report("payments_subscriptions", "running", "正在获取 Google Payments 订阅…");
    try {
      const env = await captureGooglePage(
        context,
        "https://payments.google.com/gp/w/home/subscriptionsandservices",
        { waitMs: 2200, captureJsonHosts: ["payments.google.com"] }
      );
      if (env.authRequired) {
        // Fallback to myaccount.google.com/payments-and-subscriptions (rarely asks for re-auth!)
        const fallback = await captureGooglePage(context, "https://myaccount.google.com/payments-and-subscriptions", {
          waitMs: 1500,
        });
        if (!fallback.authRequired) {
          const subs = parseSubscriptionsFromText(fallback.visibleText, "Google");
          bundle.paymentsSubscriptions = {
            module: "payments_subscriptions",
            status: subs.length > 0 ? "ok" : isExplicitEmptySubscriptions(fallback.visibleText) ? "empty" : "auth_required",
            detectedEmail: fallback.detectedEmail ?? activeEmail,
            pageUrl: fallback.finalUrl,
            data: subs,
            detail: subs.length > 0 ? `提取到 ${subs.length} 项订阅` : "Payments 需验证，已从账户总览检查",
          };
          report("payments_subscriptions", bundle.paymentsSubscriptions.status, bundle.paymentsSubscriptions.detail);
          return;
        }
        bundle.paymentsSubscriptions = {
          module: "payments_subscriptions",
          status: "auth_required",
          detectedEmail: env.detectedEmail ?? activeEmail,
          detail: "Payments 页面需要验证身份",
        };
        report("payments_subscriptions", "auth_required", "Payments 页面需要验证身份");
        return;
      }

      const subs = parseSubscriptionsFromText(env.visibleText, "Google");
      const status: SyncModuleStatus =
        subs.length > 0 ? "ok" : isExplicitEmptySubscriptions(env.visibleText) ? "empty" : "empty";
      bundle.paymentsSubscriptions = {
        module: "payments_subscriptions",
        status,
        detectedEmail: env.detectedEmail ?? activeEmail,
        pageUrl: env.finalUrl,
        data: subs,
        detail: subs.length > 0 ? `已提取 ${subs.length} 项订阅` : "无活跃 Payments 订阅",
      };
      report("payments_subscriptions", status, bundle.paymentsSubscriptions.detail);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      bundle.paymentsSubscriptions = { module: "payments_subscriptions", status: "error", detectedEmail: activeEmail, detail: msg };
      report("payments_subscriptions", "error", msg);
    }
  };

  const runPaymentsCountry = async () => {
    report("payments_country", "running", "正在获取付款资料国家/地区…");
    try {
      const env = await captureGooglePage(context, "https://payments.google.com/gp/w/home/settings", {
        waitMs: 2200,
        captureJsonHosts: ["payments.google.com"],
      });
      if (env.authRequired) {
        bundle.paymentsCountry = {
          module: "payments_country",
          status: "auth_required",
          detectedEmail: env.detectedEmail ?? activeEmail,
          detail: "付款资料设置需要验证（保留上次已确认地区）",
        };
        report("payments_country", "auth_required", bundle.paymentsCountry.detail);
        return;
      }
      const country = parseRegionFromText(env.visibleText);
      const data: ExtractedRegionData = { paymentsCountry: country };
      bundle.paymentsCountry = {
        module: "payments_country",
        status: country ? "ok" : "empty",
        detectedEmail: env.detectedEmail ?? activeEmail,
        pageUrl: env.finalUrl,
        data,
        detail: country ? `付款地区：${country}` : "未发现已设置的付款资料地区",
      };
      report("payments_country", bundle.paymentsCountry.status, bundle.paymentsCountry.detail);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      bundle.paymentsCountry = { module: "payments_country", status: "error", detectedEmail: activeEmail, detail: msg };
      report("payments_country", "error", msg);
    }
  };

  const runPlaySubs = async () => {
    report("play_subscriptions", "running", "正在获取 Google Play 订阅…");
    try {
      const env = await captureGooglePage(context, "https://play.google.com/store/account/subscriptions", {
        waitMs: 1600,
        captureJsonHosts: ["play.google.com"],
      });
      if (env.authRequired) {
        bundle.playSubscriptions = { module: "play_subscriptions", status: "auth_required", detectedEmail: activeEmail };
        report("play_subscriptions", "auth_required", "Play 订阅页需要验证");
        return;
      }
      const subs: ExtractedSubscription[] = parseSubscriptionsFromText(env.visibleText, "Google Play");
      const status: SyncModuleStatus = subs.length > 0 ? "ok" : "empty";
      bundle.playSubscriptions = {
        module: "play_subscriptions",
        status,
        detectedEmail: env.detectedEmail ?? activeEmail,
        pageUrl: env.finalUrl,
        data: subs,
        detail: subs.length > 0 ? `已提取 ${subs.length} 项 Play 订阅` : "无活跃 Play 订阅",
      };
      report("play_subscriptions", status, bundle.playSubscriptions.detail);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      bundle.playSubscriptions = { module: "play_subscriptions", status: "error", detectedEmail: activeEmail, detail: msg };
      report("play_subscriptions", "error", msg);
    }
  };

  const runPlayCountry = async () => {
    report("play_country", "running", "正在获取 Google Play 地区…");
    try {
      const env = await captureGooglePage(context, "https://play.google.com/settings", {
        waitMs: 1400,
      });
      if (env.authRequired) {
        bundle.playCountry = { module: "play_country", status: "auth_required", detectedEmail: activeEmail };
        report("play_country", "auth_required", "Play 设置需要验证");
        return;
      }
      const playCountry = parseRegionFromText(env.visibleText);
      bundle.playCountry = {
        module: "play_country",
        status: playCountry ? "ok" : "empty",
        detectedEmail: env.detectedEmail ?? activeEmail,
        pageUrl: env.finalUrl,
        data: { playCountry },
        detail: playCountry ? `Play 地区：${playCountry}` : "未检测到 Play 地区设置",
      };
      report("play_country", bundle.playCountry.status, bundle.playCountry.detail);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      bundle.playCountry = { module: "play_country", status: "error", detectedEmail: activeEmail, detail: msg };
      report("play_country", "error", msg);
    }
  };

  const runYouTube = async () => {
    report("youtube", "running", "正在检查 YouTube 会员…");
    try {
      const env = await captureGooglePage(context, "https://www.youtube.com/paid_memberships", {
        waitMs: 1800,
      });
      if (env.authRequired) {
        bundle.youtube = { module: "youtube", status: "auth_required", detectedEmail: activeEmail };
        report("youtube", "auth_required", "YouTube 需要验证");
        return;
      }
      const subs = parseSubscriptionsFromText(env.visibleText, "YouTube");
      const status: SyncModuleStatus = subs.length > 0 ? "ok" : "empty";
      bundle.youtube = {
        module: "youtube",
        status,
        detectedEmail: env.detectedEmail ?? activeEmail,
        pageUrl: env.finalUrl,
        data: subs,
        detail: subs.length > 0 ? `已提取 ${subs.length} 项 YouTube 会员` : "无活跃 YouTube 会员",
      };
      report("youtube", status, bundle.youtube.detail);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      bundle.youtube = { module: "youtube", status: "error", detectedEmail: activeEmail, detail: msg };
      report("youtube", "error", msg);
    }
  };

  const runFamily = async () => {
    report("family", "running", "正在获取 Google 家庭组成员…");
    try {
      const env = await captureGooglePage(context, "https://myaccount.google.com/family/details", {
        waitMs: 1600,
        captureJsonHosts: ["myaccount.google.com"],
      });
      if (env.authRequired) {
        bundle.family = { module: "family", status: "auth_required", detectedEmail: activeEmail };
        report("family", "auth_required", "家庭组页需要验证");
        return;
      }
      const family: ExtractedFamilyData | null = parseFamilyData(env.visibleText);
      const status: SyncModuleStatus = family ? (family.inFamily ? "ok" : "empty") : "empty";
      bundle.family = {
        module: "family",
        status,
        detectedEmail: env.detectedEmail ?? activeEmail,
        pageUrl: env.finalUrl,
        data: family ?? undefined,
        detail: family?.inFamily ? `已提取 ${family.members.length} 名家庭成员` : "未加入家庭组",
      };
      report("family", status, bundle.family.detail);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      bundle.family = { module: "family", status: "error", detectedEmail: activeEmail, detail: msg };
      report("family", "error", msg);
    }
  };

  const runGCPConsole = async () => {
    report("gcp_console", "running", "正在扫描 GCP 项目、结算与促销赠金…");
    try {
      const billingEnv = await captureGooglePage(context, "https://console.cloud.google.com/billing", {
        waitMs: 2600,
        timeoutMs: 28_000,
        captureJsonHosts: ["console.cloud.google.com", "cloudbilling.clients6.google.com", "cloudresourcemanager.clients6.google.com"],
      });
      if (billingEnv.authRequired) {
        bundle.gcpConsole = { module: "gcp_console", status: "auth_required", detectedEmail: activeEmail };
        report("gcp_console", "auth_required", "GCP Console 需要验证");
        return;
      }
      const crmEnv = await captureGooglePage(context, "https://console.cloud.google.com/cloud-resource-manager", {
        waitMs: 2200,
        timeoutMs: 25_000,
        captureJsonHosts: ["console.cloud.google.com", "cloudresourcemanager.clients6.google.com"],
      }).catch(() => null);

      const combinedText = [billingEnv.visibleText, crmEnv?.visibleText || ""].join("\n\n");
      const combinedPayloads = [
        ...billingEnv.networkPayloads,
        ...(crmEnv?.networkPayloads ?? []),
      ];
      const parsed: ExtractedGCPConsoleData = parseGCPConsoleData(combinedText, combinedPayloads);
      const hasData = parsed.projects.length > 0 || parsed.billingAccounts.length > 0 || parsed.credits.length > 0;
      bundle.gcpConsole = {
        module: "gcp_console",
        status: hasData ? "ok" : "empty",
        detectedEmail: billingEnv.detectedEmail ?? activeEmail,
        pageUrl: billingEnv.finalUrl,
        data: parsed,
        detail: hasData
          ? `${parsed.projects.length} 项目 · ${parsed.billingAccounts.length} 结算账号 · ${parsed.credits.length} 项赠金`
          : "未发现 GCP 项目或结算账号",
      };
      report("gcp_console", bundle.gcpConsole.status, bundle.gcpConsole.detail);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      bundle.gcpConsole = { module: "gcp_console", status: "error", detectedEmail: activeEmail, detail: msg };
      report("gcp_console", "error", msg);
    }
  };

  // Run in pairs to keep CPU/RAM low while finishing full sweep in ~10-15s
  await Promise.all([runGoogleOne(), runPaymentsSubs()]);
  await Promise.all([runPaymentsCountry(), runFamily()]);
  await Promise.all([runPlaySubs(), runPlayCountry()]);
  await Promise.all([runYouTube(), runGCPConsole()]);

  return bundle;
}
