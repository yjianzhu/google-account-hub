import { spawn, spawnSync, type ChildProcess } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { chromium, type Browser, type BrowserContext } from "playwright-core";
import { detectInstalledChrome } from "./chrome-locator.js";

export interface LaunchedChromeSession {
  child: ChildProcess;
  browser: Browser;
  context: BrowserContext;
  wsEndpoint: string;
  close: () => Promise<void>;
}

export interface StockDesktopChromeHandle {
  child: ChildProcess;
  exited: Promise<void>;
  close: () => Promise<void>;
}

export interface ChromeLaunchOptions {
  profileDir: string;
  headless: boolean;
  preferXvfb?: boolean;
  startUrl?: string;
  windowSize?: { width: number; height: number };
  timeoutMs?: number;
}

function removeStaleDevToolsFile(profileDir: string): void {
  const devToolsPortFile = path.join(profileDir, "DevToolsActivePort");
  try {
    if (fs.existsSync(devToolsPortFile)) {
      fs.unlinkSync(devToolsPortFile);
    }
  } catch {
    // ignore
  }
}

export function hasXvfbRun(): boolean {
  if (process.platform !== "linux") return false;
  const res = spawnSync("which", ["xvfb-run"], { stdio: "ignore" });
  return res.status === 0;
}

function buildChromeArgs(options: ChromeLaunchOptions, useXvfb: boolean): string[] {
  const width = options.windowSize?.width ?? 1280;
  const height = options.windowSize?.height ?? 860;
  const args: string[] = [
    `--user-data-dir=${options.profileDir}`,
    "--remote-debugging-port=0",
    "--remote-debugging-address=127.0.0.1",
    "--no-first-run",
    "--no-default-browser-check",
    `--window-size=${width},${height}`,
    "--disable-default-apps",
    "--disable-sync",
    "--metrics-recording-only",
  ];

  if (options.headless && !useXvfb) {
    args.push("--headless=new");
    args.push("--disable-gpu");
  }

  if (process.platform === "linux" && typeof process.getuid === "function" && process.getuid() === 0) {
    args.push("--no-sandbox");
  }

  args.push(options.startUrl || "about:blank");
  return args;
}

async function waitForWsEndpoint(
  child: ChildProcess,
  profileDir: string,
  timeoutMs: number
): Promise<string> {
  return new Promise<string>((resolve, reject) => {
    let settled = false;
    let stderrBuf = "";

    const finish = (err: Error | null, ws?: string) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      clearInterval(portFilePoller);
      child.stderr?.off("data", onStderr);
      child.off("exit", onExit);
      child.off("error", onError);
      if (err) reject(err);
      else resolve(ws!);
    };

    const onStderr = (chunk: Buffer) => {
      stderrBuf += chunk.toString("utf8");
      const match = stderrBuf.match(/DevTools listening on (ws:\/\/127\.0\.0\.1:\d+\/devtools\/browser\/[^\s]+)/);
      if (match) {
        finish(null, match[1]);
      }
    };

    const onExit = (code: number | null, signal: string | null) => {
      finish(
        new Error(
          `Chrome exited prematurely before DevTools became ready (code=${code}, signal=${signal}). ${stderrBuf.slice(-300)}`
        )
      );
    };

    const onError = (err: Error) => {
      finish(new Error(`Failed to spawn Chrome: ${err.message}`));
    };

    const portFilePoller = setInterval(() => {
      const portFile = path.join(profileDir, "DevToolsActivePort");
      if (!fs.existsSync(portFile)) return;
      try {
        const lines = fs.readFileSync(portFile, "utf8").trim().split(/\r?\n/);
        if (lines.length >= 2 && /^\d+$/.test(lines[0]) && lines[1].startsWith("/devtools/")) {
          finish(null, `ws://127.0.0.1:${lines[0]}${lines[1]}`);
        }
      } catch {
        // retry
      }
    }, 150);

    const timer = setTimeout(() => {
      finish(new Error(`Timed out waiting for Chrome DevTools endpoint after ${timeoutMs}ms`));
    }, timeoutMs);

    child.stderr?.on("data", onStderr);
    child.on("exit", onExit);
    child.on("error", onError);
  });
}

export async function terminateChildProcess(child: ChildProcess): Promise<void> {
  if (child.exitCode !== null || child.killed) return;
  await new Promise<void>((resolve) => {
    let done = false;
    const finish = () => {
      if (done) return;
      done = true;
      clearTimeout(killTimer);
      resolve();
    };
    child.once("exit", finish);
    try {
      child.kill("SIGTERM");
    } catch {
      finish();
      return;
    }
    const killTimer = setTimeout(() => {
      try {
        child.kill("SIGKILL");
      } catch {
        // ignore
      }
      finish();
    }, 3500);
  });
}

/**
 * Launches 100% pure, unmodified stock Google Chrome with an isolated `--user-data-dir`
 * (ZERO remote debugging flags, ZERO automation flags) for Desktop Sign-In.
 * Native Passkey / TouchID / Windows Hello / Google Prompt / 2FA work with zero restrictions.
 */
export function launchStockDesktopChrome(profileDir: string, startUrl: string): StockDesktopChromeHandle {
  const detected = detectInstalledChrome();
  if (!detected) {
    throw new Error("未检测到本机安装的 Google Chrome（或 Chromium/Edge/Brave）。");
  }
  fs.mkdirSync(profileDir, { recursive: true, mode: 0o700 });
  const args = [
    `--user-data-dir=${profileDir}`,
    "--no-first-run",
    "--no-default-browser-check",
    "--window-size=1120,780",
    startUrl,
  ];
  const child = spawn(detected.executablePath, args, {
    stdio: "ignore",
    detached: false,
  });

  const exited = new Promise<void>((resolve) => {
    child.once("exit", () => resolve());
    child.once("error", () => resolve());
  });

  return {
    child,
    exited,
    close: async () => {
      await terminateChildProcess(child);
    },
  };
}

/**
 * Spawns genuine installed Chrome with an isolated `--user-data-dir` and connects Playwright via CDP.
 */
export async function launchIsolatedChrome(options: ChromeLaunchOptions): Promise<LaunchedChromeSession> {
  const detected = detectInstalledChrome();
  if (!detected) {
    throw new Error("未检测到本机安装的 Google Chrome（或 Chromium/Edge/Brave）。请先安装 Google Chrome 或设置环境变量 GAHUB_CHROME_PATH。");
  }

  fs.mkdirSync(options.profileDir, { recursive: true, mode: 0o700 });
  removeStaleDevToolsFile(options.profileDir);

  const useXvfb = Boolean(options.preferXvfb && hasXvfbRun());
  const chromeArgs = buildChromeArgs(options, useXvfb);
  const child = useXvfb
    ? spawn("xvfb-run", ["-a", "--server-args=-screen 0 1280x900x24", detected.executablePath, ...chromeArgs], {
        stdio: ["ignore", "pipe", "pipe"],
      })
    : spawn(detected.executablePath, chromeArgs, {
        stdio: ["ignore", "pipe", "pipe"],
        windowsHide: options.headless,
      });

  try {
    const wsEndpoint = await waitForWsEndpoint(child, options.profileDir, options.timeoutMs ?? 20_000);
    const browser = await chromium.connectOverCDP(wsEndpoint);
    const contexts = browser.contexts();
    const context = contexts[0] ?? (await browser.newContext());

    let closed = false;
    const close = async () => {
      if (closed) return;
      closed = true;
      try {
        await browser.close();
      } catch {
        // fallback
      }
      await terminateChildProcess(child);
    };

    return { child, browser, context, wsEndpoint, close };
  } catch (err) {
    await terminateChildProcess(child);
    throw err;
  }
}
