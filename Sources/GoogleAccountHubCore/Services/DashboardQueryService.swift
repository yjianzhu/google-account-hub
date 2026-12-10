import Foundation
import GRDB

public struct CurrencyMonthlyTotal: Sendable, Equatable, Identifiable {
    public var id: String { currency }
    public let currency: String
    public let monthlyEquivalentMinor: Int64
    public let activeSubscriptionCount: Int

    public var formattedMonthly: String {
        CurrencyFormatter.format(minorAmount: monthlyEquivalentMinor, currency: currency)
    }
}

public struct StoragePoolOverview: Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let isShared: Bool
    public let memberAccountIDs: [String]
    public let memberLabels: [String]
    public let capacityBytes: Int64?
    public let usedBytes: Int64?

    public var usagePercent: Double? {
        guard let used = usedBytes, let cap = capacityBytes, cap > 0 else { return nil }
        return (Double(used) / Double(cap)) * 100.0
    }
}

public struct AccountDashboardRow: Sendable, Equatable, Identifiable {
    public var id: String { account.id }
    public let account: AccountRecord
    public let baseConnection: ConnectionRecord?
    public let driveQuota: DriveStorageQuota?
    public let googleOneBreakdown: GoogleOneStorageBreakdown?
    public let driveSyncStatus: MetricStatus
    public let driveSource: String?
    public let driveLastOkAt: Date?
    public let driveErrorCode: String?
    public let storagePoolID: String?
    public let storagePoolLabel: String?
    public let activeSubscriptions: [SubscriptionRecord]
    public let familyLabel: String?
    public let familyRole: String?
    public let agyStatus: MetricStatus

    public var primarySubscriptionLabel: String {
        if let first = activeSubscriptions.first {
            return first.planName.isEmpty ? first.product : "\(first.product) · \(first.planName)"
        }
        if storagePoolLabel != nil {
            return "共享存储权益"
        }
        return "无记录"
    }

    public var overallStatus: MetricStatus {
        if baseConnection?.status == .authRequired || driveSyncStatus == .authRequired {
            return .authRequired
        }
        if driveSyncStatus == .stale {
            return .stale
        }
        if driveSyncStatus == .ok {
            return .ok
        }
        if let conn = baseConnection {
            return conn.status
        }
        return .notConfigured
    }
}

public struct OverviewSummary: Sendable, Equatable {
    public let totalAccounts: Int
    public let authorizedAccounts: Int
    public let needsReauthAccounts: Int
    public let activeSubscriptionCount: Int
    public let currencyMonthlyTotals: [CurrencyMonthlyTotal]
    public let distinctStoragePoolCount: Int
    public let deduplicatedCapacityBytes: Int64
    public let deduplicatedUsedBytes: Int64
    public let accountsWithoutFixedLimitCount: Int
    public let gcpCreditsCount: Int
    public let familyGroupCount: Int
    public let unacknowledgedAlertCount: Int
    public let upcomingRenewalCount: Int
}

public struct StorageHistoryPoint: Sendable, Equatable, Identifiable {
    public let id: String
    public let observedAt: Date
    public let usageBytes: Int64
    public let driveBytes: Int64?
    public let otherServicesBytes: Int64?
    public let limitBytes: Int64?
}

public struct DashboardSnapshot: Sendable, Equatable {
    public let summary: OverviewSummary
    public let accountRows: [AccountDashboardRow]
    public let storagePools: [StoragePoolOverview]
    public let resourcePools: [ResourcePoolRecord]
    public let subscriptions: [SubscriptionRecord]
    public let familyGroups: [FamilyGroupRecord]
    public let familyMembers: [FamilyMemberRecord]
    public let familyDirectoryMembers: [FamilyDirectoryMemberRecord]
    public let gcpCredits: [GCPCreditRecord]
    public let alerts: [AlertEventRecord]
    public let recentSyncRuns: [SyncRunRecord]
    public let recentIngestLogs: [IngestLogRecord]

    public static let empty = DashboardSnapshot(
        summary: OverviewSummary(
            totalAccounts: 0,
            authorizedAccounts: 0,
            needsReauthAccounts: 0,
            activeSubscriptionCount: 0,
            currencyMonthlyTotals: [],
            distinctStoragePoolCount: 0,
            deduplicatedCapacityBytes: 0,
            deduplicatedUsedBytes: 0,
            accountsWithoutFixedLimitCount: 0,
            gcpCreditsCount: 0,
            familyGroupCount: 0,
            unacknowledgedAlertCount: 0,
            upcomingRenewalCount: 0
        ),
        accountRows: [],
        storagePools: [],
        resourcePools: [],
        subscriptions: [],
        familyGroups: [],
        familyMembers: [],
        familyDirectoryMembers: [],
        gcpCredits: [],
        alerts: [],
        recentSyncRuns: [],
        recentIngestLogs: []
    )
}

public final class DashboardQueryService: Sendable {
    private let db: DatabaseManager

    public init(db: DatabaseManager) {
        self.db = db
    }

    public func fetchDashboardSnapshot(asOf now: Date = Date()) throws -> DashboardSnapshot {
        try db.writer.read { db in
            let accounts = try AccountRecord.order(Column("created_at").asc).fetchAll(db)
            let connections = try ConnectionRecord.fetchAll(db)
            let metrics = try MetricLatestRecord.fetchAll(db)
            let subscriptions = try SubscriptionRecord.order(Column("renewal_at").asc).fetchAll(db)
            let resourcePools = try ResourcePoolRecord.order(Column("label").asc).fetchAll(db)
            let entitlements = try EntitlementRecord.fetchAll(db)
            let familyGroups = try FamilyGroupRecord.order(Column("label").asc).fetchAll(db)
            let familyMembers = try FamilyMemberRecord.fetchAll(db)
            let familyDirectoryMembers = try FamilyDirectoryMemberRecord.order(Column("role").asc, Column("member_email").asc).fetchAll(db)
            let gcpCredits = try GCPCreditRecord.order(Column("expires_at").asc).fetchAll(db)
            let alerts = try AlertEventRecord.order(Column("created_at").desc).limit(100).fetchAll(db)
            let syncRuns = try SyncRunRecord.order(Column("started_at").desc).limit(50).fetchAll(db)
            let ingestLogs = try IngestLogRecord.order(Column("created_at").desc).limit(30).fetchAll(db)

            let accountMap = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
            let poolMap = Dictionary(uniqueKeysWithValues: resourcePools.map { ($0.id, $0) })
            let familyMap = Dictionary(uniqueKeysWithValues: familyGroups.map { ($0.id, $0) })

            let baseConnByAccount: [String: ConnectionRecord] = Dictionary(
                uniqueKeysWithValues: connections
                    .filter { $0.provider == ConnectionProvider.googleBase.rawValue }
                    .map { ($0.accountID, $0) }
            )

            let driveQuotaMetricByAccount: [String: MetricLatestRecord] = Dictionary(
                uniqueKeysWithValues: metrics
                    .filter { $0.metricKey == MetricKey.driveStorageQuota }
                    .map { ($0.accountID, $0) }
            )

            let googleOneBreakdownByAccount: [String: MetricLatestRecord] = Dictionary(
                uniqueKeysWithValues: metrics
                    .filter { $0.metricKey == MetricKey.googleOneStorageBreakdown }
                    .map { ($0.accountID, $0) }
            )

            let storageEntitlementByAccount: [String: EntitlementRecord] = Dictionary(
                uniqueKeysWithValues: entitlements
                    .filter { $0.product == "google_one_storage" && $0.poolID != nil }
                    .map { ($0.accountID, $0) }
            )

            let familyMemberByAccount: [String: FamilyMemberRecord] = Dictionary(
                uniqueKeysWithValues: familyMembers.map { ($0.accountID, $0) }
            )

            let subsByPayer = Dictionary(grouping: subscriptions.filter { $0.status == "active" }, by: \.payerAccountID)

            // Build per-account rows
            let rows: [AccountDashboardRow] = accounts.map { account in
                let conn = baseConnByAccount[account.id]
                let quotaMetric = driveQuotaMetricByAccount[account.id]
                let parsedQuota: DriveStorageQuota? = quotaMetric?.lastOkValueJSON
                    .flatMap { $0.data(using: .utf8) }
                    .flatMap { try? JSONDecoder().decode(DriveStorageQuota.self, from: $0) }

                let parsedBreakdown: GoogleOneStorageBreakdown? = googleOneBreakdownByAccount[account.id]?.lastOkValueJSON
                    .flatMap { $0.data(using: .utf8) }
                    .flatMap { try? JSONDecoder().decode(GoogleOneStorageBreakdown.self, from: $0) }

                let storageEnt = storageEntitlementByAccount[account.id]
                let pool = storageEnt?.poolID.flatMap { poolMap[$0] }
                let famMember = familyMemberByAccount[account.id]
                let fam = famMember.flatMap { familyMap[$0.familyID] }

                return AccountDashboardRow(
                    account: account,
                    baseConnection: conn,
                    driveQuota: parsedQuota,
                    googleOneBreakdown: parsedBreakdown,
                    driveSyncStatus: quotaMetric?.lastSyncStatus ?? (conn?.status ?? .notConfigured),
                    driveSource: quotaMetric?.lastOkSource,
                    driveLastOkAt: quotaMetric?.lastOkAt ?? conn?.lastOkAt,
                    driveErrorCode: quotaMetric?.lastErrorCode ?? conn?.lastErrorCode,
                    storagePoolID: pool?.id,
                    storagePoolLabel: pool?.label,
                    activeSubscriptions: subsByPayer[account.id] ?? [],
                    familyLabel: fam?.label,
                    familyRole: famMember?.role,
                    agyStatus: .notConfigured
                )
            }

            // Original-currency grouped monthly subscription totals (NEVER sum across currencies)
            let activeSubs = subscriptions.filter { $0.status == "active" }
            let subsByCurrency = Dictionary(grouping: activeSubs, by: { $0.currency.uppercased() })
            let currencyTotals: [CurrencyMonthlyTotal] = subsByCurrency.keys.sorted().map { currency in
                let list = subsByCurrency[currency] ?? []
                let monthlySum = list.compactMap { $0.monthlyEquivalentMinor(asOf: now) }.reduce(0, +)
                return CurrencyMonthlyTotal(
                    currency: currency,
                    monthlyEquivalentMinor: monthlySum,
                    activeSubscriptionCount: list.count
                )
            }

            // Storage pool deduplication
            var poolOverviews: [StoragePoolOverview] = []
            var groupedPoolRowIDs: Set<String> = []
            let rowsByPool = Dictionary(grouping: rows.filter { $0.storagePoolID != nil }, by: { $0.storagePoolID! })

            for (poolID, members) in rowsByPool.sorted(by: { $0.key < $1.key }) {
                let pool = poolMap[poolID]
                let cap = pool?.capacityBytes ?? members.compactMap { $0.driveQuota?.limitBytes }.max()
                let used = members.compactMap { $0.driveQuota?.usageBytes }.max()
                poolOverviews.append(StoragePoolOverview(
                    id: poolID,
                    label: pool?.label ?? "共享存储池",
                    isShared: true,
                    memberAccountIDs: members.map(\.id),
                    memberLabels: members.map(\.account.displayName),
                    capacityBytes: cap,
                    usedBytes: used
                ))
                for m in members { groupedPoolRowIDs.insert(m.id) }
            }

            // Add empty manually-defined storage pools so user can see and assign accounts to them
            for pool in resourcePools where pool.resourceType == "storage" && rowsByPool[pool.id] == nil {
                poolOverviews.append(StoragePoolOverview(
                    id: pool.id,
                    label: pool.label,
                    isShared: pool.sharingScope == .sharedPool,
                    memberAccountIDs: [],
                    memberLabels: [],
                    capacityBytes: pool.capacityBytes,
                    usedBytes: nil
                ))
            }

            // Independent (unpooled) accounts
            for row in rows where !groupedPoolRowIDs.contains(row.id) {
                if let quota = row.driveQuota {
                    poolOverviews.append(StoragePoolOverview(
                        id: "individual-\(row.id)",
                        label: "\(row.account.displayName)（独立）",
                        isShared: false,
                        memberAccountIDs: [row.id],
                        memberLabels: [row.account.displayName],
                        capacityBytes: quota.limitBytes,
                        usedBytes: quota.usageBytes
                    ))
                }
            }

            let poolsWithData = poolOverviews.filter { $0.capacityBytes != nil || $0.usedBytes != nil }
            let totalCap = poolsWithData.compactMap(\.capacityBytes).reduce(0, +)
            let totalUsed = poolsWithData.compactMap(\.usedBytes).reduce(0, +)
            let missingLimitCount = rows.filter { $0.driveQuota != nil && $0.driveQuota?.limitBytes == nil }.count

            let authorizedCount = rows.filter {
                $0.account.isVerified && $0.baseConnection != nil && $0.baseConnection?.status != .notConfigured
            }.count
            let needsReauthCount = rows.filter { $0.overallStatus == .authRequired }.count
            let unackAlerts = alerts.filter { $0.acknowledgedAt == nil }.count

            let fourteenDaysOut = now.addingTimeInterval(14 * 86_400)
            let upcomingRenewals = activeSubs.filter { sub in
                if let renewal = sub.renewalAt, renewal >= now && renewal <= fourteenDaysOut {
                    return true
                }
                if let promoEnd = sub.promoEndsAt, promoEnd >= now && promoEnd <= fourteenDaysOut {
                    return true
                }
                return false
            }.count

            _ = accountMap // retained for future lookups if extended

            let summary = OverviewSummary(
                totalAccounts: accounts.count,
                authorizedAccounts: authorizedCount,
                needsReauthAccounts: needsReauthCount,
                activeSubscriptionCount: activeSubs.count,
                currencyMonthlyTotals: currencyTotals,
                distinctStoragePoolCount: poolsWithData.count,
                deduplicatedCapacityBytes: totalCap,
                deduplicatedUsedBytes: totalUsed,
                accountsWithoutFixedLimitCount: missingLimitCount,
                gcpCreditsCount: gcpCredits.count,
                familyGroupCount: familyGroups.count,
                unacknowledgedAlertCount: unackAlerts,
                upcomingRenewalCount: upcomingRenewals
            )

            return DashboardSnapshot(
                summary: summary,
                accountRows: rows,
                storagePools: poolOverviews,
                resourcePools: resourcePools,
                subscriptions: subscriptions,
                familyGroups: familyGroups,
                familyMembers: familyMembers,
                familyDirectoryMembers: familyDirectoryMembers,
                gcpCredits: gcpCredits,
                alerts: alerts,
                recentSyncRuns: syncRuns,
                recentIngestLogs: ingestLogs
            )
        }
    }

    public func fetchStorageHistory(forAccountID accountID: String, limit: Int = 60) throws -> [StorageHistoryPoint] {
        try db.writer.read { db in
            let snapshots = try MetricSnapshotRecord
                .filter(Column("account_id") == accountID && Column("metric_key") == MetricKey.driveStorageQuota)
                .order(Column("observed_at").asc)
                .limit(limit)
                .fetchAll(db)

            return snapshots.compactMap { snap in
                guard let json = snap.valueJSON?.data(using: .utf8),
                      let quota = try? JSONDecoder().decode(DriveStorageQuota.self, from: json),
                      let usage = quota.usageBytes
                else { return nil }
                return StorageHistoryPoint(
                    id: snap.id,
                    observedAt: snap.observedAt,
                    usageBytes: usage,
                    driveBytes: quota.usageInDriveBytes,
                    otherServicesBytes: quota.otherServicesBytes,
                    limitBytes: quota.limitBytes
                )
            }
        }
    }
}
