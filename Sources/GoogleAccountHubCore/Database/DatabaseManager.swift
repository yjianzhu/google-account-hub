import Foundation
import GRDB

public enum AppPaths {
    public static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("GoogleAccountHub", isDirectory: true)
    }

    public static var databaseURL: URL {
        applicationSupportDirectory.appendingPathComponent("hub.sqlite")
    }

    public static func ensureApplicationSupportDirectory() throws -> URL {
        let dir = applicationSupportDirectory
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return dir
    }
}

public final class DatabaseManager: Sendable {
    public let writer: any DatabaseWriter
    public let databasePath: String?

    private init(writer: any DatabaseWriter, databasePath: String?) {
        self.writer = writer
        self.databasePath = databasePath
    }

    /// Opens an on-disk SQLite database using GRDB DatabasePool (WAL mode + foreign keys + busy timeout).
    public static func openOnDisk(at url: URL? = nil) throws -> DatabaseManager {
        let targetURL: URL
        if let url {
            let parent = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: parent,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            targetURL = url
        } else {
            _ = try AppPaths.ensureApplicationSupportDirectory()
            targetURL = AppPaths.databaseURL
        }

        var config = Configuration()
        config.foreignKeysEnabled = true
        config.busyMode = .timeout(5.0)
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
        }

        let pool = try DatabasePool(path: targetURL.path, configuration: config)
        let manager = DatabaseManager(writer: pool, databasePath: targetURL.path)
        try manager.migrate()
        return manager
    }

    /// Opens an isolated in-memory SQLite database for automated tests.
    public static func openInMemory() throws -> DatabaseManager {
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.busyMode = .timeout(5.0)
        let queue = try DatabaseQueue(configuration: config)
        let manager = DatabaseManager(writer: queue, databasePath: nil)
        try manager.migrate()
        return manager
    }

    private func migrate() throws {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1_initial_schema") { db in
            try db.create(table: "accounts") { t in
                t.primaryKey("id", .text)
                t.column("google_sub", .text).unique()
                t.column("email", .text).notNull().defaults(to: "")
                t.column("alias", .text).notNull().defaults(to: "")
                t.column("tags_json", .text).notNull().defaults(to: "[]")
                t.column("notes", .text).notNull().defaults(to: "")
                t.column("payments_country", .text).notNull().defaults(to: "")
                t.column("play_country", .text).notNull().defaults(to: "")
                t.column("is_verified", .boolean).notNull().defaults(to: false)
                t.column("status", .text).notNull().defaults(to: "active")
                t.column("is_demo", .boolean).notNull().defaults(to: false)
                t.column("created_at", .datetime).notNull()
                t.column("updated_at", .datetime).notNull()
            }

            try db.create(table: "connections") { t in
                t.primaryKey("id", .text)
                t.column("account_id", .text).notNull().references("accounts", onDelete: .cascade)
                t.column("provider", .text).notNull()
                t.column("granted_scopes_json", .text).notNull().defaults(to: "[]")
                t.column("status", .text).notNull()
                t.column("last_error_code", .text)
                t.column("last_ok_at", .datetime)
                t.column("updated_at", .datetime).notNull()
                t.uniqueKey(["account_id", "provider"])
            }

            try db.create(table: "encrypted_credentials") { t in
                t.primaryKey("connection_id", .text).references("connections", onDelete: .cascade)
                t.column("combined_ciphertext", .blob).notNull()
                t.column("key_version", .integer).notNull().defaults(to: 1)
                t.column("access_token_expires_at", .datetime)
                t.column("updated_at", .datetime).notNull()
            }

            try db.create(table: "app_secrets") { t in
                t.primaryKey("secret_key", .text)
                t.column("combined_ciphertext", .blob).notNull()
                t.column("key_version", .integer).notNull().defaults(to: 1)
                t.column("updated_at", .datetime).notNull()
            }

            try db.create(table: "resource_pools") { t in
                t.primaryKey("id", .text)
                t.column("provider", .text).notNull()
                t.column("resource_type", .text).notNull()
                t.column("external_id", .text)
                t.column("owner_account_id", .text).references("accounts", onDelete: .setNull)
                t.column("sharing_scope", .text).notNull()
                t.column("label", .text).notNull()
                t.column("capacity_bytes", .integer)
                t.column("created_at", .datetime).notNull()
                t.column("updated_at", .datetime).notNull()
            }

            try db.create(table: "subscriptions") { t in
                t.primaryKey("id", .text)
                t.column("payer_account_id", .text).notNull().references("accounts", onDelete: .cascade)
                t.column("product", .text).notNull()
                t.column("plan_name", .text).notNull()
                t.column("channel", .text).notNull().defaults(to: "Google")
                t.column("billing_cycle", .text).notNull()
                t.column("regular_amount_minor", .integer).notNull()
                t.column("promo_amount_minor", .integer)
                t.column("promo_ends_at", .datetime)
                t.column("currency", .text).notNull()
                t.column("renewal_at", .datetime)
                t.column("status", .text).notNull().defaults(to: "active")
                t.column("source", .text).notNull().defaults(to: "manual")
                t.column("notes", .text).notNull().defaults(to: "")
                t.column("updated_at", .datetime).notNull()
            }

            try db.create(table: "family_groups") { t in
                t.primaryKey("id", .text)
                t.column("external_id", .text)
                t.column("manager_account_id", .text).references("accounts", onDelete: .setNull)
                t.column("label", .text).notNull()
                t.column("notes", .text).notNull().defaults(to: "")
                t.column("updated_at", .datetime).notNull()
            }

            try db.create(table: "family_members") { t in
                t.column("family_id", .text).notNull().references("family_groups", onDelete: .cascade)
                t.column("account_id", .text).notNull().references("accounts", onDelete: .cascade)
                t.column("role", .text).notNull()
                t.column("status", .text).notNull()
                t.column("joined_at", .datetime)
                t.primaryKey(["family_id", "account_id"])
            }

            try db.create(table: "entitlements") { t in
                t.primaryKey("id", .text)
                t.column("account_id", .text).notNull().references("accounts", onDelete: .cascade)
                t.column("subscription_id", .text).references("subscriptions", onDelete: .setNull)
                t.column("pool_id", .text).references("resource_pools", onDelete: .setNull)
                t.column("product", .text).notNull()
                t.column("sharing_scope", .text).notNull()
                t.column("confirmed_by_user", .boolean).notNull().defaults(to: false)
                t.column("updated_at", .datetime).notNull()
            }

            try db.create(table: "gcp_billing_accounts") { t in
                t.primaryKey("billing_account_id", .text)
                t.column("display_name", .text).notNull().defaults(to: "")
                t.column("currency", .text).notNull().defaults(to: "USD")
                t.column("open", .boolean).notNull().defaults(to: true)
                t.column("bigquery_export_table", .text)
                t.column("updated_at", .datetime).notNull()
            }

            try db.create(table: "gcp_projects") { t in
                t.primaryKey("project_number", .text)
                t.column("project_id", .text).notNull().unique()
                t.column("display_name", .text).notNull().defaults(to: "")
                t.column("billing_account_id", .text).references("gcp_billing_accounts", onDelete: .setNull)
                t.column("lifecycle_state", .text).notNull().defaults(to: "ACTIVE")
                t.column("updated_at", .datetime).notNull()
            }

            try db.create(table: "gcp_resources") { t in
                t.primaryKey("id", .text)
                t.column("project_number", .text).notNull().references("gcp_projects", onDelete: .cascade)
                t.column("resource_type", .text).notNull()
                t.column("external_name", .text).notNull()
                t.column("zone_or_region", .text).notNull()
                t.column("status", .text).notNull()
                t.column("attached_to", .text)
                t.column("is_idle_candidate", .boolean).notNull().defaults(to: false)
                t.column("observed_at", .datetime).notNull()
            }

            try db.create(table: "gcp_credits") { t in
                t.primaryKey("id", .text)
                t.column("account_id", .text).references("accounts", onDelete: .setNull)
                t.column("billing_account_id", .text).references("gcp_billing_accounts", onDelete: .setNull)
                t.column("label", .text).notNull()
                t.column("original_amount_minor", .integer).notNull()
                t.column("remaining_amount_minor", .integer)
                t.column("currency", .text).notNull().defaults(to: "USD")
                t.column("expires_at", .datetime)
                t.column("scope_note", .text).notNull().defaults(to: "")
                t.column("source", .text).notNull().defaults(to: "manual")
                t.column("updated_at", .datetime).notNull()
            }

            try db.create(table: "account_resources") { t in
                t.column("account_id", .text).notNull().references("accounts", onDelete: .cascade)
                t.column("resource_type", .text).notNull()
                t.column("resource_id", .text).notNull()
                t.column("access_role", .text).notNull().defaults(to: "viewer")
                t.column("last_seen_at", .datetime).notNull()
                t.primaryKey(["account_id", "resource_type", "resource_id"])
            }

            try db.create(table: "metric_latest") { t in
                t.column("account_id", .text).notNull().references("accounts", onDelete: .cascade)
                t.column("resource_type", .text).notNull()
                t.column("resource_id", .text).notNull()
                t.column("metric_key", .text).notNull()
                t.column("last_ok_value_json", .text)
                t.column("unit", .text)
                t.column("currency", .text)
                t.column("last_ok_source", .text)
                t.column("last_ok_at", .datetime)
                t.column("last_sync_status", .text).notNull()
                t.column("last_sync_at", .datetime).notNull()
                t.column("last_error_code", .text)
                t.column("sharing_scope", .text).notNull().defaults(to: SharingScope.unknown.rawValue)
                t.column("reset_at", .datetime)
                t.column("expires_at", .datetime)
                t.primaryKey(["account_id", "resource_type", "resource_id", "metric_key"])
            }

            try db.create(table: "metric_snapshots") { t in
                t.primaryKey("id", .text)
                t.column("account_id", .text).notNull().references("accounts", onDelete: .cascade)
                t.column("resource_type", .text).notNull()
                t.column("resource_id", .text).notNull()
                t.column("metric_key", .text).notNull()
                t.column("value_json", .text)
                t.column("unit", .text)
                t.column("currency", .text)
                t.column("source", .text).notNull()
                t.column("status", .text).notNull()
                t.column("observed_at", .datetime).notNull()
            }
            try db.create(
                index: "idx_metric_snapshots_lookup",
                on: "metric_snapshots",
                columns: ["account_id", "metric_key", "observed_at"]
            )

            try db.create(table: "sync_runs") { t in
                t.primaryKey("id", .text)
                t.column("account_id", .text).references("accounts", onDelete: .cascade)
                t.column("provider", .text).notNull()
                t.column("trigger", .text).notNull()
                t.column("started_at", .datetime).notNull()
                t.column("finished_at", .datetime)
                t.column("status", .text).notNull()
                t.column("error_code", .text)
            }

            try db.create(table: "alert_rules") { t in
                t.primaryKey("id", .text)
                t.column("scope_type", .text).notNull()
                t.column("resource_id", .text)
                t.column("metric_key", .text).notNull()
                t.column("condition_json", .text).notNull()
                t.column("cooldown_seconds", .integer).notNull().defaults(to: 86_400)
                t.column("enabled", .boolean).notNull().defaults(to: true)
            }

            try db.create(table: "alert_events") { t in
                t.primaryKey("id", .text)
                t.column("rule_id", .text)
                t.column("event_key", .text).notNull()
                t.column("title", .text).notNull()
                t.column("body", .text).notNull()
                t.column("severity", .text).notNull()
                t.column("created_at", .datetime).notNull()
                t.column("acknowledged_at", .datetime)
            }
            try db.create(
                index: "idx_alert_events_dedup",
                on: "alert_events",
                columns: ["event_key", "created_at"]
            )
        }

        migrator.registerMigration("v2_v02_browser_ingestion") { db in
            try db.create(table: "family_directory_members") { t in
                t.primaryKey("id", .text)
                t.column("family_id", .text).notNull().references("family_groups", onDelete: .cascade)
                t.column("linked_account_id", .text).references("accounts", onDelete: .setNull)
                t.column("member_email", .text).notNull()
                t.column("member_name", .text).notNull().defaults(to: "")
                t.column("role", .text).notNull().defaults(to: "member")
                t.column("status", .text).notNull().defaults(to: "active")
                t.column("storage_used_bytes", .integer)
                t.column("source", .text).notNull().defaults(to: "manual")
                t.column("updated_at", .datetime).notNull()
                t.uniqueKey(["family_id", "member_email"])
            }

            try db.create(table: "ingest_logs") { t in
                t.primaryKey("id", .text)
                t.column("account_id", .text).references("accounts", onDelete: .setNull)
                t.column("page_type", .text).notNull()
                t.column("source", .text).notNull()
                t.column("matched_email", .text).notNull()
                t.column("items_imported", .integer).notNull().defaults(to: 0)
                t.column("status", .text).notNull()
                t.column("error_code", .text)
                t.column("created_at", .datetime).notNull()
            }
        }

        try migrator.migrate(writer)
    }
}
