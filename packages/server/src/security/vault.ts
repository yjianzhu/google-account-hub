import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import type { HubDatabase } from "../db/database.js";

export interface StoredOAuthToken {
  accessToken: string;
  refreshToken: string | null;
  idToken: string | null;
  grantedScopes: string[];
  expiresAt: string;
}

export interface GoogleOAuthClientConfig {
  clientId: string;
  clientSecret: string | null;
}

const IV_BYTES = 12;
const TAG_BYTES = 16;

export class CredentialVault {
  private readonly key: Buffer;
  private readonly hubDb: HubDatabase;

  constructor(hubDb: HubDatabase, masterKeyPath?: string | null) {
    this.hubDb = hubDb;
    this.key = CredentialVault.loadOrCreateMasterKey(masterKeyPath ?? null);
  }

  private static loadOrCreateMasterKey(masterKeyPath: string | null): Buffer {
    const envHex = process.env.GAHUB_MASTER_KEY?.trim();
    if (envHex && /^[0-9a-fA-F]{64}$/.test(envHex)) {
      return Buffer.from(envHex, "hex");
    }
    if (!masterKeyPath) {
      return crypto.randomBytes(32);
    }
    if (fs.existsSync(masterKeyPath)) {
      const raw = fs.readFileSync(masterKeyPath, "utf8").trim();
      if (/^[0-9a-fA-F]{64}$/.test(raw)) {
        return Buffer.from(raw, "hex");
      }
    }
    const key = crypto.randomBytes(32);
    fs.mkdirSync(path.dirname(masterKeyPath), { recursive: true, mode: 0o700 });
    fs.writeFileSync(masterKeyPath, key.toString("hex") + "\n", { mode: 0o600 });
    try {
      fs.chmodSync(masterKeyPath, 0o600);
    } catch {
      // ignore on Windows
    }
    return key;
  }

  public encryptJSON(value: unknown): Buffer {
    const plaintext = Buffer.from(JSON.stringify(value), "utf8");
    const iv = crypto.randomBytes(IV_BYTES);
    const cipher = crypto.createCipheriv("aes-256-gcm", this.key, iv);
    const encrypted = Buffer.concat([cipher.update(plaintext), cipher.final()]);
    const tag = cipher.getAuthTag();
    return Buffer.concat([iv, tag, encrypted]);
  }

  public decryptJSON<T>(blob: Uint8Array | Buffer): T {
    const buf = Buffer.from(blob);
    if (buf.length < IV_BYTES + TAG_BYTES + 1) {
      throw new Error("Corrupted encrypted payload");
    }
    const iv = buf.subarray(0, IV_BYTES);
    const tag = buf.subarray(IV_BYTES, IV_BYTES + TAG_BYTES);
    const ciphertext = buf.subarray(IV_BYTES + TAG_BYTES);
    const decipher = crypto.createDecipheriv("aes-256-gcm", this.key, iv);
    decipher.setAuthTag(tag);
    const decrypted = Buffer.concat([decipher.update(ciphertext), decipher.final()]);
    return JSON.parse(decrypted.toString("utf8")) as T;
  }

  public saveToken(connectionId: string, token: StoredOAuthToken): void {
    const blob = this.encryptJSON(token);
    const now = new Date().toISOString();
    this.hubDb.db
      .prepare(
        `INSERT INTO encrypted_credentials (connection_id, combined_ciphertext, key_version, access_token_expires_at, updated_at)
         VALUES (?, ?, 1, ?, ?)
         ON CONFLICT(connection_id) DO UPDATE SET
           combined_ciphertext = excluded.combined_ciphertext,
           access_token_expires_at = excluded.access_token_expires_at,
           updated_at = excluded.updated_at`
      )
      .run(connectionId, blob, token.expiresAt, now);
  }

  public loadToken(connectionId: string): StoredOAuthToken | null {
    const row = this.hubDb.db
      .prepare("SELECT combined_ciphertext FROM encrypted_credentials WHERE connection_id = ?")
      .get(connectionId) as { combined_ciphertext: Uint8Array } | undefined;
    if (!row) return null;
    return this.decryptJSON<StoredOAuthToken>(row.combined_ciphertext);
  }

  public deleteToken(connectionId: string): void {
    this.hubDb.db.prepare("DELETE FROM encrypted_credentials WHERE connection_id = ?").run(connectionId);
  }

  public saveSecret<T>(secretKey: string, value: T): void {
    const blob = this.encryptJSON(value);
    const now = new Date().toISOString();
    this.hubDb.db
      .prepare(
        `INSERT INTO app_secrets (secret_key, combined_ciphertext, key_version, updated_at)
         VALUES (?, ?, 1, ?)
         ON CONFLICT(secret_key) DO UPDATE SET
           combined_ciphertext = excluded.combined_ciphertext,
           updated_at = excluded.updated_at`
      )
      .run(secretKey, blob, now);
  }

  public loadSecret<T>(secretKey: string): T | null {
    const row = this.hubDb.db
      .prepare("SELECT combined_ciphertext FROM app_secrets WHERE secret_key = ?")
      .get(secretKey) as { combined_ciphertext: Uint8Array } | undefined;
    if (!row) return null;
    return this.decryptJSON<T>(row.combined_ciphertext);
  }

  public deleteSecret(secretKey: string): void {
    this.hubDb.db.prepare("DELETE FROM app_secrets WHERE secret_key = ?").run(secretKey);
  }

  public saveOAuthClientConfig(config: GoogleOAuthClientConfig): void {
    this.saveSecret("google_oauth_client", config);
  }

  public loadOAuthClientConfig(): GoogleOAuthClientConfig | null {
    return this.loadSecret<GoogleOAuthClientConfig>("google_oauth_client");
  }

  public deleteOAuthClientConfig(): void {
    this.deleteSecret("google_oauth_client");
  }

  public hasOAuthClientConfig(): boolean {
    const row = this.hubDb.db
      .prepare("SELECT 1 FROM app_secrets WHERE secret_key = 'google_oauth_client'")
      .get();
    return Boolean(row);
  }
}
