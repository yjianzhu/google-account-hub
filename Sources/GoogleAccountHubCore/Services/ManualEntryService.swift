import Foundation
import GRDB

/// Handles all local CRUD operations for accounts, subscriptions, storage pools, family groups,
/// GCP credits, and manual metric fallbacks.
public final class ManualEntryService: Sendable {
    private let db: DatabaseManager

    public init(db: DatabaseManager) {
        self.db = db
    }

    // MARK: - Accounts

    @discardableResult
    public func createManualAccount(
        alias: String,
        email: String,
        paymentsCountry: String = "",
        playCountry: String = "",
        tags: [String] = [],
        notes: String = ""
    ) throws -> AccountRecord {
        let now = Date()
        let record = AccountRecord(
            googleSub: nil,
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            alias: alias.trimmingCharacters(in: .whitespacesAndNewlines),
            tags: tags,
            notes: notes,
            paymentsCountry: paymentsCountry.trimmingCharacters(in: .whitespacesAndNewlines),
            playCountry: playCountry.trimmingCharacters(in: .whitespacesAndNewlines),
            isVerified: false,
            status: "active",
            isDemo: false,
            createdAt: now,
            updatedAt: now
        )
        try db.writer.write { db in
            try record.insert(db)
        }
        return record
    }

    public func updateAccount(_ account: AccountRecord) throws {
        var updated = account
        updated.updatedAt = Date()
        try db.writer.write { db in
            try updated.save(db)
        }
    }

    public func deleteAccount(id: String) throws {
        _ = try db.writer.write { db in
            try AccountRecord.deleteOne(db, key: id)
        }
    }

    // MARK: - Subscriptions (Original Currency Only)

    public func upsertSubscription(_ subscription: SubscriptionRecord) throws {
        var record = subscription
        record.currency = record.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        record.updatedAt = Date()
        try db.writer.write { db in
            try record.save(db)
        }
    }

    public func deleteSubscription(id: String) throws {
        _ = try db.writer.write { db in
            try SubscriptionRecord.deleteOne(db, key: id)
        }
    }

    // MARK: - Resource Pools & Storage Sharing

    public func upsertResourcePool(_ pool: ResourcePoolRecord) throws {
        var record = pool
        record.updatedAt = Date()
        try db.writer.write { db in
            try record.save(db)
        }
    }

    public func deleteResourcePool(id: String) throws {
        _ = try db.writer.write { db in
            try ResourcePoolRecord.deleteOne(db, key: id)
        }
    }

    /// Links or unlinks an account to a confirmed shared storage pool to prevent duplicate capacity counting.
    public func assignAccount(_ accountID: String, toStoragePoolID poolID: String?) throws {
        let now = Date()
        try db.writer.write { db in
            // Remove existing storage entitlement for this account first.
            try EntitlementRecord
                .filter(Column("account_id") == accountID && Column("product") == "google_one_storage")
                .deleteAll(db)

            if let poolID {
                let entitlement = EntitlementRecord(
                    accountID: accountID,
                    subscriptionID: nil,
                    poolID: poolID,
                    product: "google_one_storage",
                    sharingScope: .sharedPool,
                    confirmedByUser: true,
                    updatedAt: now
                )
                try entitlement.insert(db)
            }
        }
    }

    // MARK: - Family Groups

    public func upsertFamilyGroup(_ group: FamilyGroupRecord) throws {
        var record = group
        record.updatedAt = Date()
        try db.writer.write { db in
            try record.save(db)
        }
    }

    public func deleteFamilyGroup(id: String) throws {
        _ = try db.writer.write { db in
            try FamilyGroupRecord.deleteOne(db, key: id)
        }
    }

    public func upsertFamilyMember(_ member: FamilyMemberRecord) throws {
        try db.writer.write { db in
            try member.save(db)
        }
    }

    public func removeFamilyMember(familyID: String, accountID: String) throws {
        _ = try db.writer.write { db in
            try FamilyMemberRecord
                .filter(Column("family_id") == familyID && Column("account_id") == accountID)
                .deleteAll(db)
        }
    }

    // MARK: - GCP Credits (Manual Ledger)

    public func upsertGCPCredit(_ credit: GCPCreditRecord) throws {
        var record = credit
        record.currency = record.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        record.updatedAt = Date()
        try db.writer.write { db in
            try record.save(db)
        }
    }

    public func deleteGCPCredit(id: String) throws {
        _ = try db.writer.write { db in
            try GCPCreditRecord.deleteOne(db, key: id)
        }
    }

    // MARK: - Manual Storage Metric Entry

    public func recordManualDriveStorage(accountID: String, quota: DriveStorageQuota) throws {
        let now = Date()
        let quotaJSON = String(data: try JSONEncoder().encode(quota), encoding: .utf8) ?? "{}"
        try db.writer.write { db in
            let latest = MetricLatestRecord(
                accountID: accountID,
                resourceType: "account",
                resourceID: accountID,
                metricKey: MetricKey.driveStorageQuota,
                lastOkValueJSON: quotaJSON,
                unit: "bytes",
                currency: nil,
                lastOkSource: "manual",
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
                accountID: accountID,
                resourceType: "account",
                resourceID: accountID,
                metricKey: MetricKey.driveStorageQuota,
                valueJSON: quotaJSON,
                unit: "bytes",
                currency: nil,
                source: "manual",
                status: .ok,
                observedAt: now
            )
            try snapshot.insert(db)
        }
    }
}
