import crypto from "node:crypto";
import type { CDPSession, Page } from "playwright-core";
import type { RemoteLoginSessionInfo } from "@gahub/shared";
import { hasDesktopDisplay } from "./chrome-locator.js";
import {
  launchIsolatedChrome,
  launchStockDesktopChrome,
  type LaunchedChromeSession,
  type StockDesktopChromeHandle,
} from "./chrome-launcher.js";
import type { IsolatedProfileManager } from "./profile-manager.js";
import { extractEmailFromWizGlobalData, extractFirstEmail } from "../extractors/text-parsers.js";

const LOGIN_START_URL = "https://accounts.google.com/ServiceLogin?continue=https%3A%2F%2Fmyaccount.google.com%2Fpersonal-info";

export interface ScreencastFramePacket {
  data: string; // base64 JPEG
  width: number;
  height: number;
  url: string;
}

export type ViewportInputCommand =
  | { type: "mouseMove" | "mouseDown" | "mouseUp"; x: number; y: number; button?: "left" | "right" | "middle"; clickCount?: number }
  | { type: "wheel"; x: number; y: number; deltaX: number; deltaY: number }
  | { type: "keyDown" | "keyUp"; key: string; code?: string; text?: string; modifiers?: number }
  | { type: "insertText"; text: string }
  | { type: "navigate"; url: string };

interface ActiveLoginHandle {
  info: RemoteLoginSessionInfo;
  profileId: string;
  targetAccountId: string | null;
  stockHandle?: StockDesktopChromeHandle;
  cdpSession?: LaunchedChromeSession;
  page?: Page;
  cdp?: CDPSession;
  frameListeners: Set<(frame: ScreencastFramePacket) => void>;
  pollTimer?: ReturnType<typeof setInterval>;
  cancelled: boolean;
}

export interface LoginCoordinatorCallbacks {
  onSessionUpdate: (info: RemoteLoginSessionInfo) => void;
  onLoginCompleted: (params: {
    profileId: string;
    targetAccountId: string | null;
    detectedEmail: string | null;
    warmChromeSession?: LaunchedChromeSession;
  }) => Promise<{ accountId: string; email: string }>;
}

export class LoginCoordinator {
  private readonly profiles: IsolatedProfileManager;
  private readonly callbacks: LoginCoordinatorCallbacks;
  private active: ActiveLoginHandle | null = null;

  constructor(profiles: IsolatedProfileManager, callbacks: LoginCoordinatorCallbacks) {
    this.profiles = profiles;
    this.callbacks = callbacks;
  }

  public getActiveSession(): RemoteLoginSessionInfo | null {
    return this.active?.info ?? null;
  }

  public async startLogin(options: {
    targetAccountId?: string | null;
    existingProfileId?: string | null;
    preferredMode?: "auto" | "desktop" | "remote_viewport";
  }): Promise<RemoteLoginSessionInfo> {
    if (this.active && !["completed", "failed", "cancelled"].includes(this.active.info.status)) {
      throw new Error("当前已有一个正在进行的账号登录流程，请先完成或取消。");
    }

    const desktopAvailable = hasDesktopDisplay();
    const mode: "desktop" | "remote_viewport" =
      options.preferredMode === "desktop" && desktopAvailable
        ? "desktop"
        : options.preferredMode === "remote_viewport"
        ? "remote_viewport"
        : desktopAvailable
        ? "desktop"
        : "remote_viewport";

    const profileId = options.existingProfileId || this.profiles.createProfileId();
    const profileDir = this.profiles.ensureProfileDir(profileId);
    const loginId = crypto.randomUUID();

    const info: RemoteLoginSessionInfo = {
      loginId,
      accountId: options.targetAccountId ?? null,
      mode,
      status: "starting",
      detectedEmail: null,
      currentUrl: LOGIN_START_URL,
      message: mode === "desktop" ? "正在启动独立正版 Chrome 登录窗口…" : "正在启动远程安全登录画布…",
      wsPath: mode === "remote_viewport" ? `/api/login/${loginId}/stream` : undefined,
      startedAt: new Date().toISOString(),
    };

    const handle: ActiveLoginHandle = {
      info,
      profileId,
      targetAccountId: options.targetAccountId ?? null,
      frameListeners: new Set(),
      cancelled: false,
    };
    this.active = handle;
    this.emit(handle);

    if (mode === "desktop") {
      try {
        const stock = launchStockDesktopChrome(profileDir, LOGIN_START_URL);
        handle.stockHandle = stock;
        handle.info.status = "waiting_for_login";
        handle.info.message = "请在弹出的独立正版 Chrome 窗口完成 Google 登录；登录完成后关闭该窗口或点击下方「我已完成登录」即自动开始后台全量同步。";
        this.emit(handle);

        void stock.exited.then(async () => {
          if (handle.cancelled || handle.info.status !== "waiting_for_login") return;
          await this.completeDesktopLogin(handle);
        });
      } catch (err) {
        handle.info.status = "failed";
        handle.info.message = err instanceof Error ? err.message : String(err);
        this.emit(handle);
        throw err;
      }
    } else {
      try {
        const launched = await launchIsolatedChrome({
          profileDir,
          headless: true,
          preferXvfb: true,
          startUrl: LOGIN_START_URL,
          windowSize: { width: 1024, height: 760 },
        });
        handle.cdpSession = launched;
        const page = launched.context.pages()[0] ?? (await launched.context.newPage());
        await page.setViewportSize({ width: 1024, height: 760 });
        handle.page = page;
        const cdp = await launched.context.newCDPSession(page);
        handle.cdp = cdp;

        cdp.on("Page.screencastFrame", async (params) => {
          await cdp.send("Page.screencastFrameAck", { sessionId: params.sessionId }).catch(() => {});
          const packet: ScreencastFramePacket = {
            data: params.data,
            width: params.metadata?.deviceWidth || 1024,
            height: params.metadata?.deviceHeight || 760,
            url: page.url(),
          };
          handle.info.currentUrl = packet.url;
          for (const listener of handle.frameListeners) {
            listener(packet);
          }
        });

        await cdp.send("Page.startScreencast", {
          format: "jpeg",
          quality: 72,
          maxWidth: 1024,
          maxHeight: 760,
        });

        handle.info.status = "waiting_for_login";
        handle.info.message = "请在下方安全登录视口完成 Google 登录，成功后将自动关闭视口并立即无感知抓取全部信息。";
        this.emit(handle);

        // Poll page URL & WIZ_global_data to auto-detect login completion without touching passwords
        handle.pollTimer = setInterval(() => {
          void this.checkRemoteLoginCompletion(handle);
        }, 1200);
      } catch (err) {
        handle.info.status = "failed";
        handle.info.message = err instanceof Error ? err.message : String(err);
        this.emit(handle);
        throw err;
      }
    }

    return handle.info;
  }

  public subscribeFrames(loginId: string, listener: (frame: ScreencastFramePacket) => void): () => void {
    if (!this.active || this.active.info.loginId !== loginId) {
      return () => {};
    }
    this.active.frameListeners.add(listener);
    return () => {
      this.active?.frameListeners.delete(listener);
    };
  }

  public async sendViewportInput(loginId: string, cmd: ViewportInputCommand): Promise<void> {
    const handle = this.active;
    if (!handle || handle.info.loginId !== loginId || !handle.cdp || !handle.page) return;
    if (handle.info.status !== "waiting_for_login") return;

    if (cmd.type === "navigate") {
      // Allow only safe Google sign-in / account URLs
      try {
        const parsed = new URL(cmd.url);
        if (parsed.protocol === "https:" && (parsed.hostname.endsWith(".google.com") || parsed.hostname === "google.com")) {
          await handle.page.goto(parsed.toString(), { waitUntil: "domcontentloaded" }).catch(() => {});
        }
      } catch {
        // ignore invalid url
      }
      return;
    }

    if (cmd.type === "mouseMove" || cmd.type === "mouseDown" || cmd.type === "mouseUp") {
      const cdpType =
        cmd.type === "mouseMove" ? "mouseMoved" : cmd.type === "mouseDown" ? "mousePressed" : "mouseReleased";
      await handle.cdp
        .send("Input.dispatchMouseEvent", {
          type: cdpType,
          x: Math.round(cmd.x),
          y: Math.round(cmd.y),
          button: cmd.button ?? "left",
          clickCount: cmd.clickCount ?? 1,
        })
        .catch(() => {});
      return;
    }

    if (cmd.type === "wheel") {
      await handle.cdp
        .send("Input.dispatchMouseEvent", {
          type: "mouseWheel",
          x: Math.round(cmd.x),
          y: Math.round(cmd.y),
          deltaX: cmd.deltaX,
          deltaY: cmd.deltaY,
        })
        .catch(() => {});
      return;
    }

    if (cmd.type === "insertText") {
      await handle.cdp.send("Input.insertText", { text: cmd.text }).catch(() => {});
      return;
    }

    if (cmd.type === "keyDown" || cmd.type === "keyUp") {
      await handle.cdp
        .send("Input.dispatchKeyEvent", {
          type: cmd.type === "keyDown" ? "keyDown" : "keyUp",
          key: cmd.key,
          code: cmd.code,
          text: cmd.text,
          modifiers: cmd.modifiers ?? 0,
        })
        .catch(() => {});
    }
  }

  public async confirmLoginNow(loginId: string): Promise<RemoteLoginSessionInfo> {
    const handle = this.active;
    if (!handle || handle.info.loginId !== loginId) {
      throw new Error("未找到对应的登录会话");
    }
    if (handle.info.mode === "desktop") {
      if (handle.stockHandle) {
        await handle.stockHandle.close();
      }
      await this.completeDesktopLogin(handle);
    } else {
      await this.completeRemoteLogin(handle, handle.info.detectedEmail);
    }
    return handle.info;
  }

  public async cancelLogin(loginId?: string): Promise<void> {
    const handle = this.active;
    if (!handle) return;
    if (loginId && handle.info.loginId !== loginId) return;
    handle.cancelled = true;
    if (handle.pollTimer) clearInterval(handle.pollTimer);
    if (handle.cdp) {
      await handle.cdp.send("Page.stopScreencast").catch(() => {});
    }
    if (handle.stockHandle) {
      await handle.stockHandle.close();
    }
    if (handle.cdpSession) {
      await handle.cdpSession.close();
    }
    handle.info.status = "cancelled";
    handle.info.message = "已取消登录";
    this.emit(handle);
    this.active = null;
  }

  private async checkRemoteLoginCompletion(handle: ActiveLoginHandle): Promise<void> {
    if (handle.cancelled || handle.info.status !== "waiting_for_login" || !handle.page) return;
    try {
      const url = handle.page.url();
      handle.info.currentUrl = url;
      const parsed = new URL(url);
      if (parsed.hostname === "myaccount.google.com") {
        const probe = await handle.page
          .evaluate(() => {
            const wiz = (window as unknown as { WIZ_global_data?: Record<string, unknown> }).WIZ_global_data ?? null;
            const text = document.body?.innerText || "";
            return { wiz, text };
          })
          .catch(() => null);
        if (!probe) return;
        const email = extractEmailFromWizGlobalData(probe.wiz) ?? extractFirstEmail(probe.text);
        if (email) {
          await this.completeRemoteLogin(handle, email);
        }
      }
    } catch {
      // ignore transient navigation errors
    }
  }

  private async completeDesktopLogin(handle: ActiveLoginHandle): Promise<void> {
    if (handle.cancelled || handle.info.status === "completing" || handle.info.status === "completed") return;
    handle.info.status = "completing";
    handle.info.message = "登录窗口已关闭，正在后台无感知校验身份并启动全量采集…";
    this.emit(handle);
    try {
      const res = await this.callbacks.onLoginCompleted({
        profileId: handle.profileId,
        targetAccountId: handle.targetAccountId,
        detectedEmail: null,
      });
      handle.info.accountId = res.accountId;
      handle.info.detectedEmail = res.email;
      handle.info.status = "completed";
      handle.info.message = `已完成 ${res.email} 登录，正在后台自动同步全部信息`;
      this.emit(handle);
    } catch (err) {
      handle.info.status = "failed";
      handle.info.message = err instanceof Error ? err.message : String(err);
      this.emit(handle);
    }
  }

  private async completeRemoteLogin(handle: ActiveLoginHandle, detectedEmail: string | null): Promise<void> {
    if (handle.cancelled || handle.info.status === "completing" || handle.info.status === "completed") return;
    if (handle.pollTimer) {
      clearInterval(handle.pollTimer);
      handle.pollTimer = undefined;
    }
    if (handle.cdp) {
      await handle.cdp.send("Page.stopScreencast").catch(() => {});
    }
    handle.info.status = "completing";
    handle.info.detectedEmail = detectedEmail;
    handle.info.message = detectedEmail
      ? `已识别账号 ${detectedEmail}，立即利用热会话在后台采集全部信息…`
      : "正在校验登录态并采集全部信息…";
    this.emit(handle);

    const warmSession = handle.cdpSession;
    handle.cdpSession = undefined;
    handle.page = undefined;
    handle.cdp = undefined;

    try {
      const res = await this.callbacks.onLoginCompleted({
        profileId: handle.profileId,
        targetAccountId: handle.targetAccountId,
        detectedEmail,
        warmChromeSession: warmSession,
      });
      handle.info.accountId = res.accountId;
      handle.info.detectedEmail = res.email;
      handle.info.status = "completed";
      handle.info.message = `已完成 ${res.email} 登录并启动全量无感知同步`;
      this.emit(handle);
    } catch (err) {
      await warmSession?.close();
      handle.info.status = "failed";
      handle.info.message = err instanceof Error ? err.message : String(err);
      this.emit(handle);
    }
  }

  private emit(handle: ActiveLoginHandle): void {
    this.callbacks.onSessionUpdate({ ...handle.info });
  }
}
