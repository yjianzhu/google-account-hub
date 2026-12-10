import fs from "node:fs";
import path from "node:path";

export interface DetectedBrowser {
  name: string;
  executablePath: string;
}

export function hasDesktopDisplay(): boolean {
  if (process.platform === "darwin" || process.platform === "win32") {
    return true;
  }
  return Boolean(process.env.DISPLAY?.trim() || process.env.WAYLAND_DISPLAY?.trim());
}

export function detectInstalledChrome(): DetectedBrowser | null {
  const custom = process.env.GAHUB_CHROME_PATH?.trim();
  if (custom && fs.existsSync(custom)) {
    return { name: "Custom Chrome", executablePath: custom };
  }

  const candidates: DetectedBrowser[] = [];
  if (process.platform === "darwin") {
    candidates.push(
      { name: "Google Chrome", executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" },
      { name: "Google Chrome Canary", executablePath: "/Applications/Google Chrome Canary.app/Contents/MacOS/Google Chrome Canary" },
      { name: "Brave Browser", executablePath: "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser" },
      { name: "Microsoft Edge", executablePath: "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge" },
      { name: "Chromium", executablePath: "/Applications/Chromium.app/Contents/MacOS/Chromium" }
    );
  } else if (process.platform === "win32") {
    const pf = process.env.ProgramFiles || "C:\\Program Files";
    const pf86 = process.env["ProgramFiles(x86)"] || "C:\\Program Files (x86)";
    const localAppData = process.env.LOCALAPPDATA || "";
    candidates.push(
      { name: "Google Chrome", executablePath: path.join(pf, "Google\\Chrome\\Application\\chrome.exe") },
      { name: "Google Chrome", executablePath: path.join(pf86, "Google\\Chrome\\Application\\chrome.exe") },
      { name: "Google Chrome", executablePath: path.join(localAppData, "Google\\Chrome\\Application\\chrome.exe") },
      { name: "Microsoft Edge", executablePath: path.join(pf86, "Microsoft\\Edge\\Application\\msedge.exe") },
      { name: "Brave Browser", executablePath: path.join(pf, "BraveSoftware\\Brave-Browser\\Application\\brave.exe") }
    );
  } else {
    candidates.push(
      { name: "Google Chrome", executablePath: "/usr/bin/google-chrome" },
      { name: "Google Chrome", executablePath: "/usr/bin/google-chrome-stable" },
      { name: "Chromium", executablePath: "/usr/bin/chromium" },
      { name: "Chromium", executablePath: "/usr/bin/chromium-browser" },
      { name: "Chromium", executablePath: "/snap/bin/chromium" },
      { name: "Brave Browser", executablePath: "/usr/bin/brave-browser" },
      { name: "Microsoft Edge", executablePath: "/usr/bin/microsoft-edge" }
    );
  }

  for (const candidate of candidates) {
    if (candidate.executablePath && fs.existsSync(candidate.executablePath)) {
      return candidate;
    }
  }
  return null;
}
