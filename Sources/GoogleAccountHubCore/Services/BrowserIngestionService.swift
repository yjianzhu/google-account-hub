import Foundation
import GRDB

public extension Notification.Name {
    /// Cross-process distributed notification posted by `gahub-bridge` after writing browser-captured data into SQLite.
    static let googleAccountHubDataDidChange = Notification.Name("com.local.GoogleAccountHub.dataDidChange")
}

public enum BrowserIngestionError: Error, LocalizedError, Sendable {
    case missingAccountIdentity
    case unmatchedAccount(email: String)
    case ambiguousAccount(email: String)
    case emptyPayload

    public var errorDescription: String? {
        switch self {
        case .missingAccountIdentity:
            return "未在页面中识别到当前登录的 Google 账号邮箱，为防串号已拒绝写入。"
        case .unmatchedAccount(let email):
            return "本地账号库中未找到邮箱「\(email)」，请先在 Google Account Hub 中登录或建立该账号档案。"
        case .ambiguousAccount(let email):
            return "本地存在多个相同邮箱「\(email)」的档案，无法确定唯一归属，已拒绝写入。"
        case .emptyPayload:
            return "未在页面中提取到可写入的订阅、地区、家庭组或存储分项信息。"
        }
    }
}

public struct BrowserIngestionResult: Codable, Sendable, Equatable {
    public let accountID: String
    public let accountAlias: String
    public let matchedEmail: String
    public let subscriptionsUpserted: Int
    public let familyMembersUpserted: Int
    public let updatedPaymentsCountry: Bool
    public let updatedStorageBreakdown: Bool

    public var summaryText: String {
        var parts: [String] = []
        if subscriptionsUpserted > 0 { parts.append("\(subscriptionsUpserted) 项订阅") }
        if familyMembersUpserted > 0 { parts.append("\(familyMembersUpserted) 名家庭成员") }
        if updatedPaymentsCountry { parts.append("付款地区") }
        if updatedStorageBreakdown { parts.append("Google One 存储分项") }
        let detail = parts.isEmpty ? "无变更" : parts.joined(separator: "、")
        return "已同步 \(accountAlias)：\(detail)"
    }
}

/// Identity-safe ingestion engine shared by Chrome Native Messaging (`gahub-bridge`) and in-app clipboard parsing.
public final class BrowserIngestionService: Sendable {
    private let db: DatabaseManager

    public init(db: DatabaseManager) {
        self.db = db
    }

    /// Resolves target account strictly (rejecting missing or ambiguous emails for automated browser extension ingests)
    /// and idempotently upserts subscriptions, family directory members, payment region & Google One storage breakdown.
    public func ingest(
        _ payload: BrowserPageSnapshotPayload,
        explicitTargetAccountID: String? = nil,
        postDistributedNotification: Bool = true
    ) throws -> BrowserIngestionResult {
        guard payload.hasExtractableData else {
            throw BrowserIngestionError.emptyPayload
        }

        let now = payload.capturedAt
        var subsUpserted = 0
        var familyMembersUpserted = 0
        var updatedCountry = false
        var updatedBreakdown = false

        let targetAccount = try db.writer.write { db in
            let targetAccount = try resolveTargetAccount(in: db, explicitAccountID: explicitTargetAccountID,
                                                        detectedEmail: payload.detectedEmail, source: payload.source)
            // 1. Update payments_country / play_country on account if extracted
            var acc = targetAccount
            if let country = payload.paymentsCountry, !country.isEmpty {
                acc.paymentsCountry = country
                updatedCountry = true
            }
            if let playCountry = payload.playCountry, !playCountry.isEmpty {
                acc.playCountry = playCountry
                updatedCountry = true
            }
            if updatedCountry {
                acc.updatedAt = now
                try acc.save(db)
            }

            // 2. Idempotently upsert subscriptions (dedup by payer_account_id + lowercased product)
            var existingSubs = try SubscriptionRecord
                .filter(Column("payer_account_id") == acc.id)
                .fetchAll(db)
            for candidate in payload.subscriptions {
                let matchedExisting = existingSubs.first {
                    $0.product.caseInsensitiveCompare(candidate.product) == .orderedSame
                }
                let record = SubscriptionRecord(
                    id: matchedExisting?.id ?? UUID().uuidString,
                    payerAccountID: acc.id,
                    product: candidate.product,
                    planName: candidate.planName.isEmpty ? (matchedExisting?.planName ?? "") : candidate.planName,
                    channel: candidate.channel == "Google" ? matchedExisting?.channel ?? "Google" : candidate.channel,
                    billingCycle: candidate.billingCycle == .other ? matchedExisting?.billingCycle ?? .other : candidate.billingCycle,
                    regularAmountMinor: candidate.regularAmountMinor,
                    promoAmountMinor: candidate.promoAmountMinor ?? matchedExisting?.promoAmountMinor,
                    promoEndsAt: candidate.promoEndsAt ?? matchedExisting?.promoEndsAt,
                    currency: candidate.currency,
                    renewalAt: candidate.renewalAt ?? matchedExisting?.renewalAt,
                    status: candidate.status == "unknown" ? matchedExisting?.status ?? "unknown" : candidate.status,
                    source: payload.source,
                    notes: matchedExisting?.notes ?? "",
                    updatedAt: now
                )
                try record.save(db)
                existingSubs.removeAll { $0.id == record.id }
                existingSubs.append(record)
                subsUpserted += 1
            }

            // 3. Upsert Family Group + Directory Members (auto-linking existing Hub accounts by normalized email!)
            if !payload.familyMembers.isEmpty {
                let allAccounts = try AccountRecord.fetchAll(db)
                let accountsByEmail = Dictionary(
                    grouping: allAccounts.filter { !$0.email.isEmpty },
                    by: { $0.email.lowercased() }
                )

                let managerCandidate = payload.familyMembers.first(where: { $0.role == "manager" })
                let managerAccountID: String?
                if let mgrEmail = managerCandidate?.email.lowercased(),
                   let matches = accountsByEmail[mgrEmail], matches.count == 1
                {
                    managerAccountID = matches[0].id
                } else {
                    managerAccountID = nil
                }

                // Find existing family group managed by this manager or already containing this account
                var familyGroup: FamilyGroupRecord?
                if let mgrID = managerAccountID {
                    familyGroup = try FamilyGroupRecord
                        .filter(Column("manager_account_id") == mgrID)
                        .fetchOne(db)
                }
                if familyGroup == nil {
                    if let membership = try FamilyMemberRecord
                        .filter(Column("account_id") == acc.id)
                        .fetchOne(db)
                    {
                        familyGroup = try FamilyGroupRecord.fetchOne(db, key: membership.familyID)
                    }
                }
                if familyGroup == nil, !acc.email.isEmpty {
                    if let dirMembership = try FamilyDirectoryMemberRecord
                        .filter(Column("member_email") == acc.email.lowercased())
                        .fetchOne(db)
                    {
                        familyGroup = try FamilyGroupRecord.fetchOne(db, key: dirMembership.familyID)
                    }
                }

                var group: FamilyGroupRecord
                if var existingGroup = familyGroup {
                    if existingGroup.managerAccountID == nil {
                        existingGroup.managerAccountID = managerAccountID
                    }
                    existingGroup.updatedAt = now
                    try existingGroup.save(db)
                    group = existingGroup
                } else {
                    group = FamilyGroupRecord(
                        managerAccountID: managerAccountID,
                        label: payload.familyGroupLabel ?? "\(acc.displayName) 的家庭组",
                        notes: "来源：\(payload.source)",
                        updatedAt: now
                    )
                    try group.insert(db)
                }

                for member in payload.familyMembers {
                    let normEmail = member.email.lowercased()
                    let linkedID = (accountsByEmail[normEmail]?.count == 1) ? accountsByEmail[normEmail]?.first?.id : nil

                    let existingDir = try FamilyDirectoryMemberRecord
                        .filter(Column("family_id") == group.id && Column("member_email") == normEmail)
                        .fetchOne(db)

                    let dirRecord = FamilyDirectoryMemberRecord(
                        id: existingDir?.id ?? UUID().uuidString,
                        familyID: group.id,
                        linkedAccountID: linkedID,
                        memberEmail: normEmail,
                        memberName: member.name.isEmpty ? (existingDir?.memberName ?? "") : member.name,
                        role: member.role,
                        status: member.status,
                        storageUsedBytes: existingDir?.storageUsedBytes,
                        source: payload.source,
                        updatedAt: now
                    )
                    try dirRecord.save(db)
                    familyMembersUpserted += 1

                    // Also sync into `family_members` for linked Hub accounts so Overview & Family views reflect it immediately
                    if let linkedID {
                        let fm = FamilyMemberRecord(
                            familyID: group.id,
                            accountID: linkedID,
                            role: member.role == "manager" ? "manager" : "member",
                            status: member.status,
                            joinedAt: now
                        )
                        try fm.save(db)
                    }
                }
            }

            // 4. Upsert exact Google One storage breakdown (Drive / Gmail / Photos)
            if let observed = payload.storageBreakdown {
                let previousJSON = try MetricLatestRecord
                    .filter(Column("account_id") == acc.id && Column("metric_key") == MetricKey.googleOneStorageBreakdown)
                    .fetchOne(db)?.lastOkValueJSON
                let previous = try previousJSON.map { try JSONDecoder().decode(GoogleOneStorageBreakdown.self, from: Data($0.utf8)) }
                let breakdown = GoogleOneStorageBreakdown(totalLimitBytes: observed.totalLimitBytes ?? previous?.totalLimitBytes,
                    totalUsedBytes: observed.totalUsedBytes ?? previous?.totalUsedBytes, driveBytes: observed.driveBytes ?? previous?.driveBytes,
                    gmailBytes: observed.gmailBytes ?? previous?.gmailBytes, photosBytes: observed.photosBytes ?? previous?.photosBytes,
                    otherBytes: observed.otherBytes ?? previous?.otherBytes,
                    familyMembersUsage: observed.familyMembersUsage.isEmpty ? previous?.familyMembersUsage ?? [] : observed.familyMembersUsage)
                let json = String(data: try JSONEncoder().encode(breakdown), encoding: .utf8) ?? "{}"
                let latest = MetricLatestRecord(
                    accountID: acc.id,
                    resourceType: "account",
                    resourceID: acc.id,
                    metricKey: MetricKey.googleOneStorageBreakdown,
                    lastOkValueJSON: json,
                    unit: "bytes",
                    currency: nil,
                    lastOkSource: payload.source,
                    lastOkAt: now,
                    lastSyncStatus: .ok,
                    lastSyncAt: now,
                    lastErrorCode: nil,
                    sharingScope: .unknown,
                    resetAt: nil,
                    expiresAt: nil
                )
                try latest.save(db)

                let snapshot = MetricSnapshotRecord(
                    accountID: acc.id,
                    resourceType: "account",
                    resourceID: acc.id,
                    metricKey: MetricKey.googleOneStorageBreakdown,
                    valueJSON: json,
                    unit: "bytes",
                    currency: nil,
                    source: payload.source,
                    status: .ok,
                    observedAt: now
                )
                try snapshot.insert(db)
                updatedBreakdown = true
            }

            // 5. Audit log
            let totalItems = subsUpserted + familyMembersUpserted + (updatedCountry ? 1 : 0) + (updatedBreakdown ? 1 : 0)
            let log = IngestLogRecord(
                accountID: acc.id,
                pageType: payload.pageType.rawValue,
                source: payload.source,
                matchedEmail: acc.email,
                itemsImported: totalItems,
                status: "ok",
                createdAt: now
            )
            try log.insert(db)
            return targetAccount
        }

        let result = BrowserIngestionResult(
            accountID: targetAccount.id,
            accountAlias: targetAccount.displayName,
            matchedEmail: targetAccount.email,
            subscriptionsUpserted: subsUpserted,
            familyMembersUpserted: familyMembersUpserted,
            updatedPaymentsCountry: updatedCountry,
            updatedStorageBreakdown: updatedBreakdown
        )

        if postDistributedNotification {
            DistributedNotificationCenter.default().postNotificationName(
                .googleAccountHubDataDidChange,
                object: nil,
                userInfo: ["summary": result.summaryText],
                deliverImmediately: true
            )
        }

        return result
    }

    private func resolveTargetAccount(
        in db: Database, explicitAccountID: String?,
        detectedEmail: String?,
        source: String
    ) throws -> AccountRecord {
        if let explicitAccountID {
            guard let acc = try AccountRecord.fetchOne(db, key: explicitAccountID) else {
                throw BrowserIngestionError.unmatchedAccount(email: detectedEmail ?? "")
            }
            if source == "browser_ext" && (acc.isDemo || acc.email.lowercased() != detectedEmail?.lowercased()) {
                throw BrowserIngestionError.unmatchedAccount(email: detectedEmail ?? "")
            }
            return acc
        }

        guard let rawEmail = detectedEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawEmail.isEmpty
        else {
            throw BrowserIngestionError.missingAccountIdentity
        }

        let matches = try AccountRecord
            .filter(sql: "LOWER(email) = ? AND is_demo = 0", arguments: [rawEmail])
            .fetchAll(db)

        if matches.isEmpty {
            throw BrowserIngestionError.unmatchedAccount(email: rawEmail)
        }
        if matches.count > 1 {
            throw BrowserIngestionError.ambiguousAccount(email: rawEmail)
        }
        return matches[0]
    }
}
