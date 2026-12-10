import { DatabaseSync } from "node:sqlite";
import fs from "node:fs";
import path from "node:path";

export class HubDatabase {
  public readonly db: DatabaseSync;
  public readonly dbPath: string | null;

  private constructor(db: DatabaseSync, dbPath: string | null) {
    this.db = db;
    this.dbPath = dbPath;
  }

  public static openOnDisk(dbPath: string): HubDatabase {
    const parent = path.dirname(dbPath);
    fs.mkdirSync(parent, { recursive: true, mode: 0o700 });
    const db = new DatabaseSync(dbPath);
    db.exec(`
      PRAGMA journal_mode = WAL;
      PRAGMA busy_timeout = 5000;
      PRAGMA foreign_keys = ON;
      PRAGMA synchronous = NORMAL;
    `);
    const hub = new HubDatabase(db, dbPath);
    hub.migrate();
    return hub;
  }

  public static openInMemory(): HubDatabase {
    const db = new DatabaseSync(":memory:");
    db.exec(`
      PRAGMA busy_timeout = 5000;
      PRAGMA foreign_keys = ON;
    `);
    const hub = new HubDatabase(db, null);
    hub.migrate();
    return hub;
  }

  public close(): void {
    this.db.close();
  }

  public transaction<T>(fn: () => T): T {
    this.db.exec("BEGIN IMMEDIATE");
    try {
      const result = fn();
      this.db.exec("COMMIT");
      return result;
    } catch (err) {
      try {
        this.db.exec("ROLLBACK");
      } catch {
        // ignore rollback failure if already aborted
      }
      throw err;
    }
  }

  private migrate(): void {
    this.db.exec(`
      CREATE TABLE IF NOT EXISTS schema_migrations (
        version TEXT PRIMARY KEY,
        applied_at TEXT NOT NULL
      );
    `);

    const applied = new Set<string>(
      (this.db.prepare("SELECT version FROM schema_migrations").all() as Array<{ version: string }>).map(
        (r) => r.version
      )
    );

    const apply = (version: string, sql: string) => {
      if (applied.has(version)) return;
      this.transaction(() => {
        this.db.exec(sql);
        this.db
          .prepare("INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?)")
          .run(version, new Date().toISOString());
      });
    };

    apply(
      "v1_cross_platform_schema",
      `
      CREATE TABLE accounts (
        id TEXT PRIMARY KEY,
        google_sub TEXT UNIQUE,
        email TEXT NOT NULL DEFAULT '',
        alias TEXT NOT NULL DEFAULT '',
        avatar_url TEXT,
        tags_json TEXT NOT NULL DEFAULT '[]',
        notes TEXT NOT NULL DEFAULT '',
        payments_country TEXT NOT NULL DEFAULT '',
        play_country TEXT NOT NULL DEFAULT '',
        ai_plan_tier TEXT NOT NULL DEFAULT '',
        ai_plan_role TEXT NOT NULL DEFAULT 'unknown',
        ai_credits_info TEXT NOT NULL DEFAULT '',
        session_profile_id TEXT,
        session_status TEXT NOT NULL DEFAULT 'unlinked',
        session_last_verified_at TEXT,
        is_verified INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'active',
        is_demo INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE connections (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        provider TEXT NOT NULL,
        granted_scopes_json TEXT NOT NULL DEFAULT '[]',
        status TEXT NOT NULL,
        last_error_code TEXT,
        last_ok_at TEXT,
        updated_at TEXT NOT NULL,
        UNIQUE(account_id, provider)
      );

      CREATE TABLE encrypted_credentials (
        connection_id TEXT PRIMARY KEY REFERENCES connections(id) ON DELETE CASCADE,
        combined_ciphertext BLOB NOT NULL,
        key_version INTEGER NOT NULL DEFAULT 1,
        access_token_expires_at TEXT,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE app_secrets (
        secret_key TEXT PRIMARY KEY,
        combined_ciphertext BLOB NOT NULL,
        key_version INTEGER NOT NULL DEFAULT 1,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE resource_pools (
        id TEXT PRIMARY KEY,
        provider TEXT NOT NULL,
        resource_type TEXT NOT NULL,
        external_id TEXT,
        owner_account_id TEXT REFERENCES accounts(id) ON DELETE SET NULL,
        sharing_scope TEXT NOT NULL,
        label TEXT NOT NULL,
        capacity_bytes INTEGER,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE subscriptions (
        id TEXT PRIMARY KEY,
        payer_account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        product TEXT NOT NULL,
        plan_name TEXT NOT NULL DEFAULT '',
        channel TEXT NOT NULL DEFAULT 'Google',
        billing_cycle TEXT NOT NULL DEFAULT 'monthly',
        regular_amount_minor INTEGER NOT NULL,
        promo_amount_minor INTEGER,
        promo_ends_at TEXT,
        currency TEXT NOT NULL,
        renewal_at TEXT,
        status TEXT NOT NULL DEFAULT 'active',
        beneficiary_scope TEXT NOT NULL DEFAULT 'unknown',
        external_key TEXT,
        source TEXT NOT NULL DEFAULT 'manual',
        notes TEXT NOT NULL DEFAULT '',
        updated_at TEXT NOT NULL
      );
      CREATE INDEX idx_subscriptions_payer ON subscriptions(payer_account_id);

      CREATE TABLE family_groups (
        id TEXT PRIMARY KEY,
        external_id TEXT,
        manager_account_id TEXT REFERENCES accounts(id) ON DELETE SET NULL,
        label TEXT NOT NULL,
        notes TEXT NOT NULL DEFAULT '',
        updated_at TEXT NOT NULL
      );

      CREATE TABLE family_members (
        family_id TEXT NOT NULL REFERENCES family_groups(id) ON DELETE CASCADE,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        role TEXT NOT NULL,
        status TEXT NOT NULL,
        joined_at TEXT,
        PRIMARY KEY (family_id, account_id)
      );

      CREATE TABLE family_directory_members (
        id TEXT PRIMARY KEY,
        family_id TEXT NOT NULL REFERENCES family_groups(id) ON DELETE CASCADE,
        linked_account_id TEXT REFERENCES accounts(id) ON DELETE SET NULL,
        member_email TEXT NOT NULL,
        member_name TEXT NOT NULL DEFAULT '',
        role TEXT NOT NULL DEFAULT 'member',
        status TEXT NOT NULL DEFAULT 'active',
        storage_used_bytes INTEGER,
        source TEXT NOT NULL DEFAULT 'manual',
        updated_at TEXT NOT NULL,
        UNIQUE(family_id, member_email)
      );

      CREATE TABLE entitlements (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        subscription_id TEXT REFERENCES subscriptions(id) ON DELETE SET NULL,
        pool_id TEXT REFERENCES resource_pools(id) ON DELETE SET NULL,
        product TEXT NOT NULL,
        sharing_scope TEXT NOT NULL,
        confirmed_by_user INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL
      );

      CREATE TABLE gcp_billing_accounts (
        billing_account_id TEXT PRIMARY KEY,
        display_name TEXT NOT NULL DEFAULT '',
        currency TEXT NOT NULL DEFAULT 'USD',
        open INTEGER NOT NULL DEFAULT 1,
        estimated_month_spend_minor INTEGER,
        bigquery_export_table TEXT,
        source TEXT NOT NULL DEFAULT 'chrome_session',
        updated_at TEXT NOT NULL
      );

      CREATE TABLE gcp_projects (
        project_number TEXT PRIMARY KEY,
        project_id TEXT NOT NULL UNIQUE,
        display_name TEXT NOT NULL DEFAULT '',
        billing_account_id TEXT REFERENCES gcp_billing_accounts(billing_account_id) ON DELETE SET NULL,
        lifecycle_state TEXT NOT NULL DEFAULT 'ACTIVE',
        source TEXT NOT NULL DEFAULT 'chrome_session',
        updated_at TEXT NOT NULL
      );

      CREATE TABLE gcp_resources (
        id TEXT PRIMARY KEY,
        project_number TEXT NOT NULL REFERENCES gcp_projects(project_number) ON DELETE CASCADE,
        resource_type TEXT NOT NULL,
        external_name TEXT NOT NULL,
        zone_or_region TEXT NOT NULL,
        status TEXT NOT NULL,
        attached_to TEXT,
        is_idle_candidate INTEGER NOT NULL DEFAULT 0,
        observed_at TEXT NOT NULL
      );

      CREATE TABLE gcp_credits (
        id TEXT PRIMARY KEY,
        account_id TEXT REFERENCES accounts(id) ON DELETE SET NULL,
        billing_account_id TEXT REFERENCES gcp_billing_accounts(billing_account_id) ON DELETE SET NULL,
        label TEXT NOT NULL,
        original_amount_minor INTEGER NOT NULL,
        remaining_amount_minor INTEGER,
        currency TEXT NOT NULL DEFAULT 'USD',
        expires_at TEXT,
        scope_note TEXT NOT NULL DEFAULT '',
        source TEXT NOT NULL DEFAULT 'manual',
        updated_at TEXT NOT NULL
      );

      CREATE TABLE account_resources (
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        resource_type TEXT NOT NULL,
        resource_id TEXT NOT NULL,
        access_role TEXT NOT NULL DEFAULT 'viewer',
        last_seen_at TEXT NOT NULL,
        PRIMARY KEY (account_id, resource_type, resource_id)
      );

      CREATE TABLE metric_latest (
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        resource_type TEXT NOT NULL,
        resource_id TEXT NOT NULL,
        metric_key TEXT NOT NULL,
        last_ok_value_json TEXT,
        unit TEXT,
        currency TEXT,
        last_ok_source TEXT,
        last_ok_at TEXT,
        last_sync_status TEXT NOT NULL,
        last_sync_at TEXT NOT NULL,
        last_error_code TEXT,
        sharing_scope TEXT NOT NULL DEFAULT 'unknown',
        reset_at TEXT,
        expires_at TEXT,
        PRIMARY KEY (account_id, resource_type, resource_id, metric_key)
      );

      CREATE TABLE metric_snapshots (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        resource_type TEXT NOT NULL,
        resource_id TEXT NOT NULL,
        metric_key TEXT NOT NULL,
        value_json TEXT,
        unit TEXT,
        currency TEXT,
        source TEXT NOT NULL,
        status TEXT NOT NULL,
        observed_at TEXT NOT NULL
      );
      CREATE INDEX idx_metric_snapshots_lookup ON metric_snapshots(account_id, metric_key, observed_at);

      CREATE TABLE sync_runs (
        id TEXT PRIMARY KEY,
        account_id TEXT REFERENCES accounts(id) ON DELETE CASCADE,
        provider TEXT NOT NULL,
        trigger TEXT NOT NULL,
        started_at TEXT NOT NULL,
        finished_at TEXT,
        status TEXT NOT NULL,
        error_code TEXT
      );

      CREATE TABLE alert_rules (
        id TEXT PRIMARY KEY,
        scope_type TEXT NOT NULL,
        resource_id TEXT,
        metric_key TEXT NOT NULL,
        condition_json TEXT NOT NULL,
        cooldown_seconds INTEGER NOT NULL DEFAULT 86400,
        enabled INTEGER NOT NULL DEFAULT 1
      );

      CREATE TABLE alert_events (
        id TEXT PRIMARY KEY,
        rule_id TEXT,
        event_key TEXT NOT NULL,
        title TEXT NOT NULL,
        body TEXT NOT NULL,
        severity TEXT NOT NULL,
        created_at TEXT NOT NULL,
        acknowledged_at TEXT
      );
      CREATE INDEX idx_alert_events_dedup ON alert_events(event_key, created_at);

      CREATE TABLE ingest_logs (
        id TEXT PRIMARY KEY,
        account_id TEXT REFERENCES accounts(id) ON DELETE SET NULL,
        page_type TEXT NOT NULL,
        source TEXT NOT NULL,
        matched_email TEXT NOT NULL,
        items_imported INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL,
        error_code TEXT,
        created_at TEXT NOT NULL
      );
      `
    );
  }
}
