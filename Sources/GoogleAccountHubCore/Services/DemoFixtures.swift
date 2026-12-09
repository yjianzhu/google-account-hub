import Foundation
import GRDB

/// Optional fictional demo fixtures (`is_demo = true`) for instant UI previewing;
/// cleanly removable without affecting any real authorized Google accounts.
public enum DemoFixtures {
    private static let demoPoolID = "demo-pool-family-a"
    private static let demoFamilyID = "demo-family-a"

    public static func load(into db: DatabaseManager) throws {
        let now = Date()
        let tb: Int64 = 1_099_511_627_776
        let gb: Int64 = 1_073_741_824

        let acc1 = AccountRecord(
            id: "demo-acc-01",
            googleSub: "demo-sub-00000001",
            email: "demo.us.ultra@example.com",
            alias: "Google-01 (演示)",
            tags: ["主力", "美区"],
            notes: "虚构演示数据，可在设置中一键清除",
            paymentsCountry: "美国",
            playCountry: "美国",
            isVerified: true,
            status: "active",
            isDemo: true,
            createdAt: now.addingTimeInterval(-86_400 * 30),
            updatedAt: now
        )
        let acc2 = AccountRecord(
            id: "demo-acc-02",
            googleSub: "demo-sub-00000002",
            email: "demo.jp.pro@example.com",
            alias: "Google-02 (演示)",
            tags: ["日区", "AI"],
            notes: "虚构演示数据",
            paymentsCountry: "日本",
            playCountry: "日本",
            isVerified: true,
            status: "active",
            isDemo: true,
            createdAt: now.addingTimeInterval(-86_400 * 20),
            updatedAt: now
        )
        let acc3 = AccountRecord(
            id: "demo-acc-03",
            googleSub: "demo-sub-00000003",
            email: "demo.hk.member@example.com",
            alias: "Google-03 (演示)",
            tags: ["家庭成员", "港区"],
            notes: "共享家庭组 A 存储池",
            paymentsCountry: "香港",
            playCountry: "香港",
            isVerified: true,
            status: "active",
            isDemo: true,
            createdAt: now.addingTimeInterval(-86_400 * 10),
            updatedAt: now
        )
        let acc4 = AccountRecord(
            id: "demo-acc-04",
            googleSub: "demo-sub-00000004",
            email: "demo.free.alert@example.com",
            alias: "Google-04 (演示)",
            tags: ["备用"],
            notes: "演示授权过期与高存储占用状态",
            paymentsCountry: "美国",
            playCountry: "美国",
            isVerified: true,
            status: "active",
            isDemo: true,
            createdAt: now.addingTimeInterval(-86_400 * 5),
            updatedAt: now
        )

        let poolA = ResourcePoolRecord(
            id: demoPoolID,
            provider: "google_one",
            resourceType: "storage",
            ownerAccountID: acc1.id,
            sharingScope: .sharedPool,
            label: "家庭组 A · 30 TB 共享池（演示）",
            capacityBytes: 30 * tb,
            createdAt: now,
            updatedAt: now
        )

        let familyA = FamilyGroupRecord(
            id: demoFamilyID,
            managerAccountID: acc1.id,
            label: "家庭组 A（演示）",
            notes: "演示家庭组管理员与共享存储成员去重",
            updatedAt: now
        )

        try db.writer.write { db in
            for acc in [acc1, acc2, acc3, acc4] {
                try acc.save(db)
            }

            let conns: [ConnectionRecord] = [
                ConnectionRecord(id: "demo-conn-1", accountID: acc1.id, provider: .googleBase, grantedScopes: OAuthSessionService.defaultBaseScopes, status: .ok, lastOkAt: now.addingTimeInterval(-900), updatedAt: now),
                ConnectionRecord(id: "demo-conn-2", accountID: acc2.id, provider: .googleBase, grantedScopes: OAuthSessionService.defaultBaseScopes, status: .ok, lastOkAt: now.addingTimeInterval(-1800), updatedAt: now),
                ConnectionRecord(id: "demo-conn-3", accountID: acc3.id, provider: .googleBase, grantedScopes: OAuthSessionService.defaultBaseScopes, status: .ok, lastOkAt: now.addingTimeInterval(-2400), updatedAt: now),
                ConnectionRecord(id: "demo-conn-4", accountID: acc4.id, provider: .googleBase, grantedScopes: OAuthSessionService.defaultBaseScopes, status: .authRequired, lastErrorCode: "invalid_grant", lastOkAt: now.addingTimeInterval(-86_400 * 2), updatedAt: now),
            ]
            for c in conns { try c.save(db) }

            try poolA.save(db)
            try familyA.save(db)
            try FamilyMemberRecord(familyID: demoFamilyID, accountID: acc1.id, role: "manager", status: "active", joinedAt: now).save(db)
            try FamilyMemberRecord(familyID: demoFamilyID, accountID: acc3.id, role: "member", status: "active", joinedAt: now).save(db)

            try EntitlementRecord(id: "demo-ent-1", accountID: acc1.id, poolID: demoPoolID, product: "google_one_storage", sharingScope: .sharedPool, confirmedByUser: true, updatedAt: now).save(db)
            try EntitlementRecord(id: "demo-ent-3", accountID: acc3.id, poolID: demoPoolID, product: "google_one_storage", sharingScope: .sharedPool, confirmedByUser: true, updatedAt: now).save(db)

            let subs: [SubscriptionRecord] = [
                SubscriptionRecord(
                    id: "demo-sub-1",
                    payerAccountID: acc1.id,
                    product: "Google AI Ultra",
                    planName: "30 TB 家庭共享",
                    channel: "Google",
                    billingCycle: .monthly,
                    regularAmountMinor: 24_999,
                    promoAmountMinor: 12_499,
                    promoEndsAt: now.addingTimeInterval(86_400 * 5),
                    currency: "USD",
                    renewalAt: now.addingTimeInterval(86_400 * 5),
                    status: "active",
                    source: "manual",
                    notes: "演示优惠即将到期提醒"
                ),
                SubscriptionRecord(
                    id: "demo-sub-2",
                    payerAccountID: acc2.id,
                    product: "Google AI Pro",
                    planName: "2 TB 个人版",
                    channel: "Google",
                    billingCycle: .monthly,
                    regularAmountMinor: 2_900,
                    currency: "JPY",
                    renewalAt: now.addingTimeInterval(86_400 * 12),
                    status: "active",
                    source: "manual",
                    notes: "原币种 JPY，不与 USD 混合相加"
                ),
            ]
            for s in subs { try s.save(db) }

            let credit = GCPCreditRecord(
                id: "demo-credit-1",
                accountID: acc2.id,
                label: "GCP 免费试用赠金（演示）",
                originalAmountMinor: 30_000,
                remainingAmountMinor: 14_250,
                currency: "USD",
                expiresAt: now.addingTimeInterval(86_400 * 6),
                scopeNote: "全部计算与存储服务",
                source: "manual"
            )
            try credit.save(db)

            // Seed storage quotas + trend snapshots
            let quotas: [(String, DriveStorageQuota, MetricStatus, String?)] = [
                (acc1.id, DriveStorageQuota(limitBytes: 30 * tb, usageBytes: 840 * gb, usageInDriveBytes: 620 * gb, usageInDriveTrashBytes: 12 * gb), .ok, nil),
                (acc2.id, DriveStorageQuota(limitBytes: 2 * tb, usageBytes: 128 * gb, usageInDriveBytes: 42 * gb, usageInDriveTrashBytes: 2 * gb), .ok, nil),
                (acc3.id, DriveStorageQuota(limitBytes: 30 * tb, usageBytes: 840 * gb, usageInDriveBytes: 32 * gb, usageInDriveTrashBytes: 1 * gb), .ok, nil),
                (acc4.id, DriveStorageQuota(limitBytes: 15 * gb, usageBytes: 13 * gb, usageInDriveBytes: 9 * gb, usageInDriveTrashBytes: 1 * gb), .authRequired, "invalid_grant"),
            ]

            for (accountID, quota, status, err) in quotas {
                let json = String(data: try JSONEncoder().encode(quota), encoding: .utf8) ?? "{}"
                let latest = MetricLatestRecord(
                    accountID: accountID,
                    resourceType: "account",
                    resourceID: accountID,
                    metricKey: MetricKey.driveStorageQuota,
                    lastOkValueJSON: json,
                    unit: "bytes",
                    currency: nil,
                    lastOkSource: "demo_fixture",
                    lastOkAt: now.addingTimeInterval(status == .ok ? -900 : -86_400 * 2),
                    lastSyncStatus: status,
                    lastSyncAt: now.addingTimeInterval(-300),
                    lastErrorCode: err,
                    sharingScope: (accountID == acc1.id || accountID == acc3.id) ? .sharedPool : .individual,
                    resetAt: nil,
                    expiresAt: nil
                )
                try latest.save(db)

                // 5 historical trend points
                for dayOffset in stride(from: 4, through: 0, by: -1) {
                    let factor = 1.0 - Double(dayOffset) * 0.03
                    let histQuota = DriveStorageQuota(
                        limitBytes: quota.limitBytes,
                        usageBytes: quota.usageBytes.map { Int64(Double($0) * factor) },
                        usageInDriveBytes: quota.usageInDriveBytes.map { Int64(Double($0) * factor) },
                        usageInDriveTrashBytes: quota.usageInDriveTrashBytes
                    )
                    let histJSON = String(data: try JSONEncoder().encode(histQuota), encoding: .utf8) ?? "{}"
                    let snap = MetricSnapshotRecord(
                        id: "demo-snap-\(accountID)-\(dayOffset)",
                        accountID: accountID,
                        resourceType: "account",
                        resourceID: accountID,
                        metricKey: MetricKey.driveStorageQuota,
                        valueJSON: histJSON,
                        unit: "bytes",
                        currency: nil,
                        source: "demo_fixture",
                        status: .ok,
                        observedAt: now.addingTimeInterval(-86_400 * Double(dayOffset))
                    )
                    try snap.save(db)
                }
            }
        }
    }

    public static func clear(from db: DatabaseManager) throws {
        try db.writer.write { db in
            try AccountRecord.filter(Column("is_demo") == true).deleteAll(db)
            try ResourcePoolRecord.deleteOne(db, key: demoPoolID)
            try FamilyGroupRecord.deleteOne(db, key: demoFamilyID)
            try GCPCreditRecord.deleteOne(db, key: "demo-credit-1")
            try AlertEventRecord
                .filter(Column("event_key").like("%demo-%"))
                .deleteAll(db)
        }
    }
}
