import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";

const SAFE_PROFILE_ID = /^[a-zA-Z0-9_-]{6,80}$/;

export class IsolatedProfileManager {
  private readonly profilesDir: string;
  private readonly activeLocks = new Set<string>();

  constructor(profilesDir: string) {
    this.profilesDir = path.resolve(profilesDir);
    fs.mkdirSync(this.profilesDir, { recursive: true, mode: 0o700 });
  }

  public createProfileId(): string {
    return `acc_${crypto.randomUUID().replace(/-/g, "")}`;
  }

  public getProfilePath(profileId: string): string {
    if (!SAFE_PROFILE_ID.test(profileId)) {
      throw new Error(`Invalid profile id: ${profileId}`);
    }
    const target = path.resolve(this.profilesDir, profileId);
    if (!target.startsWith(this.profilesDir + path.sep)) {
      throw new Error("Profile path escapes profiles root");
    }
    return target;
  }

  public ensureProfileDir(profileId: string): string {
    const dir = this.getProfilePath(profileId);
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
    try {
      fs.chmodSync(dir, 0o700);
    } catch {
      // ignore on Windows
    }
    return dir;
  }

  public profileExists(profileId: string | null | undefined): boolean {
    if (!profileId || !SAFE_PROFILE_ID.test(profileId)) return false;
    return fs.existsSync(this.getProfilePath(profileId));
  }

  public isLocked(profileId: string): boolean {
    return this.activeLocks.has(profileId);
  }

  public async withProfileLock<T>(profileId: string, fn: (profileDir: string) => Promise<T>): Promise<T> {
    if (this.activeLocks.has(profileId)) {
      throw new Error("该账号的浏览器会话正在使用中，请稍候重试。");
    }
    this.activeLocks.add(profileId);
    try {
      const dir = this.ensureProfileDir(profileId);
      return await fn(dir);
    } finally {
      this.activeLocks.delete(profileId);
    }
  }

  public deleteProfile(profileId: string | null | undefined): void {
    if (!profileId || !SAFE_PROFILE_ID.test(profileId)) return;
    if (this.activeLocks.has(profileId)) {
      throw new Error("无法删除正在同步或登录中的浏览器会话目录。");
    }
    const dir = this.getProfilePath(profileId);
    if (fs.existsSync(dir)) {
      fs.rmSync(dir, { recursive: true, force: true });
    }
  }
}
