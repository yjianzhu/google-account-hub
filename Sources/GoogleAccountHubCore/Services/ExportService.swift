import Foundation
import GRDB

public struct SanitizedExportAccount: Codable, Sendable {
    public let id: String
    public let googleSubMasked: String?
    public let googleSubFingerprint: String?
    public let email: String
    public let alias: String
    public let tags: [String]
    public let paymentsCountry: String
    public let playCountry: String
    public let isVerified: Bool
    public let status: String
}

public struct SanitizedExportConnection: Codable, Sendable {
    public let id: String
    public let accountID: String
    public let provider: String
    public let grantedScopes: [String]
    public let status: MetricStatus
    public let lastErrorCode: String?
    public let lastOkAt: Date?
}

public struct SanitizedExportPayload: Codable, Sendable {
    public let exportedAt: Date
    public let schemaVersion: String
    public let accounts: [SanitizedExportAccount]
    public let connections: [SanitizedExportConnection]
    public let subscriptions: [SubscriptionRecord]
    public let resourcePools: [ResourcePoolRecord]
    public let familyGroups: [FamilyGroupRecord]
    public let familyMembers: [FamilyMemberRecord]
    public let gcpCredits: [GCPCreditRecord]
    public let metricLatest: [MetricLatestRecord]
    public let metricSnapshots: [MetricSnapshotRecord]
    public let alertEvents: [AlertEventRecord]
}

/// Exports strictly sanitized JSON & CSV backups, explicitly excluding `encrypted_credentials` and `app_secrets`.
public final class ExportService: Sendable {
    private let db: DatabaseManager

    public init(db: DatabaseManager) {
        self.db = db
    }

    public func buildSanitizedPayload() throws -> SanitizedExportPayload {
        try db.writer.read { db in
            let accounts = try AccountRecord.order(Column("created_at").asc).fetchAll(db)
            let connections = try ConnectionRecord.fetchAll(db)
            let subscriptions = try SubscriptionRecord.fetchAll(db)
            let resourcePools = try ResourcePoolRecord.fetchAll(db)
            let familyGroups = try FamilyGroupRecord.fetchAll(db)
            let familyMembers = try FamilyMemberRecord.fetchAll(db)
            let gcpCredits = try GCPCreditRecord.fetchAll(db)
            let metricLatest = try MetricLatestRecord.fetchAll(db)
            let metricSnapshots = try MetricSnapshotRecord.order(Column("observed_at").desc).limit(500).fetchAll(db)
            let alertEvents = try AlertEventRecord.order(Column("created_at").desc).limit(200).fetchAll(db)

            let safeAccounts = accounts.map { acc in
                SanitizedExportAccount(
                    id: acc.id,
                    googleSubMasked: acc.googleSub.map(Redaction.maskSub),
                    googleSubFingerprint: acc.googleSub.map(Redaction.subFingerprint),
                    email: acc.email,
                    alias: acc.alias,
                    tags: acc.tags,
                    paymentsCountry: acc.paymentsCountry,
                    playCountry: acc.playCountry,
                    isVerified: acc.isVerified,
                    status: acc.status
                )
            }

            let safeConnections = connections.map { conn in
                SanitizedExportConnection(
                    id: conn.id,
                    accountID: conn.accountID,
                    provider: conn.provider,
                    grantedScopes: conn.grantedScopes,
                    status: conn.status,
                    lastErrorCode: conn.lastErrorCode,
                    lastOkAt: conn.lastOkAt
                )
            }

            return SanitizedExportPayload(
                exportedAt: Date(),
                schemaVersion: "v0.1-macos",
                accounts: safeAccounts,
                connections: safeConnections,
                subscriptions: subscriptions,
                resourcePools: resourcePools,
                familyGroups: familyGroups,
                familyMembers: familyMembers,
                gcpCredits: gcpCredits,
                metricLatest: metricLatest,
                metricSnapshots: metricSnapshots,
                alertEvents: alertEvents
            )
        }
    }

    public func exportSanitizedJSON() throws -> Data {
        let payload = try buildSanitizedPayload()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    public func exportAccountsCSV() throws -> String {
        let query = DashboardQueryService(db: db)
        let snapshot = try query.fetchDashboardSnapshot()

        var lines: [String] = [
            "alias,email,payments_country,play_country,verified,status,drive_used,drive_limit,drive_percent,storage_pool,subscriptions"
        ]
        for row in snapshot.accountRows {
            let used = row.driveQuota?.usageBytes.map(ByteFormatter.formatGoogleOne) ?? ""
            let limit = row.driveQuota?.limitBytes.map(ByteFormatter.formatGoogleOne) ?? ""
            let pct = row.driveQuota?.usagePercent.map { String(format: "%.2f%%", $0) } ?? ""
            let subs = row.activeSubscriptions
                .map { "\($0.product) (\($0.planName) \(CurrencyFormatter.format(minorAmount: $0.effectiveAmountMinor(), currency: $0.currency)))" }
                .joined(separator: "; ")

            let cols = [
                row.account.displayName,
                row.account.email,
                row.account.paymentsCountry,
                row.account.playCountry,
                row.account.isVerified ? "yes" : "no",
                row.overallStatus.rawValue,
                used,
                limit,
                pct,
                row.storagePoolLabel ?? "",
                subs,
            ].map(Self.csvEscape)
            lines.append(cols.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    private static func csvEscape(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") {
            let doubled = field.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(doubled)\""
        }
        return field
    }
}
