import fs from "node:fs";
import os from "node:os";
import path from "node:path";

export interface AppPathsConfig {
  dataDir: string;
  dbPath: string;
  profilesDir: string;
  masterKeyPath: string;
}

export function resolveDefaultDataDir(): string {
  if (process.env.GAHUB_DATA_DIR?.trim()) {
    return path.resolve(process.env.GAHUB_DATA_DIR.trim());
  }
  const home = os.homedir();
  if (process.platform === "darwin") {
    return path.join(home, "Library", "Application Support", "GoogleAccountHub");
  }
  if (process.platform === "win32") {
    const appData = process.env.LOCALAPPDATA || path.join(home, "AppData", "Local");
    return path.join(appData, "GoogleAccountHub");
  }
  const xdg = process.env.XDG_DATA_HOME || path.join(home, ".local", "share");
  return path.join(xdg, "google-account-hub");
}

export function ensureAppPaths(customDataDir?: string): AppPathsConfig {
  const dataDir = customDataDir ? path.resolve(customDataDir) : resolveDefaultDataDir();
  const profilesDir = path.join(dataDir, "profiles");
  fs.mkdirSync(dataDir, { recursive: true, mode: 0o700 });
  fs.mkdirSync(profilesDir, { recursive: true, mode: 0o700 });
  try {
    fs.chmodSync(dataDir, 0o700);
    fs.chmodSync(profilesDir, 0o700);
  } catch {
    // Windows ignores POSIX chmod
  }
  return {
    dataDir,
    dbPath: path.join(dataDir, "hub.sqlite"),
    profilesDir,
    masterKeyPath: path.join(dataDir, "master.key"),
  };
}
