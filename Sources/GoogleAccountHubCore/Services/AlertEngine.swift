import Foundation
import GRDB
import UserNotifications

public final class AlertEngine: Sendable {
    private let db: DatabaseManager
    private let defaultCooldownSeconds: TimeInterval
    private let enableSystemNotifications: Bool

    public init(
        db: DatabaseManager,
        defaultCooldownSeconds: TimeInterval = 86_400,
        enableSystemNotifications: Bool = true
    ) {
        self.db = db
        self.defaultCooldownSeconds = defaultCooldownSeconds
        self.enableSystemNotifications = enableSystemNotifications
    }

    /// Evaluates all built-in V0.1 rules (OAuth expiration, storage thresholds, upcoming renewals/promos/credits)
    /// with cooldown deduplication and returns newly created events.
    @discardableResult
    public func evaluateAllRules(now: Date = Date()) async throws -> [AlertEventRecord] {
        let candidates: [(eventKey: String, title: String, body: String, severity: AlertSeverity)] = try await db.writer.read { db in
            let accounts = try AccountRecord.fetchAll(db)
            let accountMap = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
            let connections = try ConnectionRecord.fetchAll(db)
            let metrics = try MetricLatestRecord
                .filter(Column("metric_key") == MetricKey.driveStorageQuota)
                .fetchAll(db)
            let subscriptions = try SubscriptionRecord
                .filter(Column("status") == "active")
                .fetchAll(db)
            let credits = try GCPCreditRecord.fetchAll(db)

            var pending: [(String, String, String, AlertSeverity)] = []

            // 1. OAuth re-authorization alerts
            for conn in connections where conn.status == .authRequired {
                let name = accountMap[conn.accountID]?.displayName ?? conn.accountID
                let key = "auth_required:\(conn.accountID):\(conn.provider)"
                pending.append((
                    key,
                    "账号需要重新授权：\(name)",
                    "连接 \(conn.provider) 已失效（\(conn.lastErrorCode ?? "auth_required")），请重新执行 OAuth 授权。",
                    .critical
                ))
            }

            // 2. Drive storage thresholds (80% warning, 90% critical)
            for metric in metrics {
                guard let data = metric.lastOkValueJSON?.data(using: .utf8),
                      let quota = try? JSONDecoder().decode(DriveStorageQuota.self, from: data),
                      let pct = quota.usagePercent,
                      let usage = quota.usageBytes,
                      let limit = quota.limitBytes
                else { continue }

                let name = accountMap[metric.accountID]?.displayName ?? metric.accountID
                if pct >= 90.0 {
                    pending.append((
                        "storage_90:\(metric.accountID)",
                        "存储空间告急：\(name)（\(String(format: "%.1f%%", pct))）",
                        "已用 \(ByteFormatter.formatGoogleOne(usage)) / \(ByteFormatter.formatGoogleOne(limit))，请及时清理或调整套餐。",
                        .critical
                    ))
                } else if pct >= 80.0 {
                    pending.append((
                        "storage_80:\(metric.accountID)",
                        "存储空间预警：\(name)（\(String(format: "%.1f%%", pct))）",
                        "已用 \(ByteFormatter.formatGoogleOne(usage)) / \(ByteFormatter.formatGoogleOne(limit))。",
                        .warning
                    ))
                }
            }

            // 3. Subscription renewal & promo expiration (7-day & 1-day buckets)
            for sub in subscriptions {
                let payerName = accountMap[sub.payerAccountID]?.displayName ?? "未知账号"
                if let renewal = sub.renewalAt {
                    let days = Int(ceil(renewal.timeIntervalSince(now) / 86_400))
                    if days >= 0 && days <= 1 {
                        pending.append((
                            "sub_renewal_1d:\(sub.id):\(Self.dayBucket(renewal))",
                            "订阅即将续费（\(days == 0 ? "今天" : "明天")）：\(sub.product)",
                            "账号 \(payerName) 的 \(sub.planName) 将续费 \(CurrencyFormatter.format(minorAmount: sub.effectiveAmountMinor(asOf: renewal), currency: sub.currency))。",
                            .critical
                        ))
                    } else if days > 1 && days <= 7 {
                        pending.append((
                            "sub_renewal_7d:\(sub.id):\(Self.dayBucket(renewal))",
                            "订阅将于 \(days) 天后续费：\(sub.product)",
                            "账号 \(payerName) 的 \(sub.planName)（\(CurrencyFormatter.format(minorAmount: sub.effectiveAmountMinor(asOf: renewal), currency: sub.currency))）。",
                            .warning
                        ))
                    }
                }

                if let promoEnd = sub.promoEndsAt {
                    let days = Int(ceil(promoEnd.timeIntervalSince(now) / 86_400))
                    if days >= 0 && days <= 7 {
                        pending.append((
                            "sub_promo_end:\(sub.id):\(Self.dayBucket(promoEnd))",
                            "订阅优惠将于 \(days) 天后结束：\(sub.product)",
                            "账号 \(payerName) 优惠到期后将恢复常规价 \(CurrencyFormatter.format(minorAmount: sub.regularAmountMinor, currency: sub.currency))。",
                            days <= 1 ? .critical : .warning
                        ))
                    }
                }
            }

            // 4. GCP Credit expiration (7-day & 1-day)
            for credit in credits {
                guard let expires = credit.expiresAt else { continue }
                let days = Int(ceil(expires.timeIntervalSince(now) / 86_400))
                if days >= 0 && days <= 7 {
                    let remainText = credit.remainingAmountMinor.map {
                        CurrencyFormatter.format(minorAmount: $0, currency: credit.currency)
                    } ?? "余额未知"
                    pending.append((
                        "gcp_credit_exp:\(credit.id):\(Self.dayBucket(expires))",
                        "GCP 赠金将于 \(days) 天后到期：\(credit.label)",
                        "剩余额度：\(remainText)，请注意在到期前核查结算项目。",
                        days <= 1 ? .critical : .warning
                    ))
                }
            }

            return pending
        }

        let cooldownCutoff = now.addingTimeInterval(-defaultCooldownSeconds)

        let newlyCreated: [AlertEventRecord] = try await db.writer.write { db in
            var created: [AlertEventRecord] = []
            for item in candidates {
                let recentExists = try AlertEventRecord
                    .filter(Column("event_key") == item.eventKey && Column("created_at") >= cooldownCutoff)
                    .fetchCount(db) > 0

                guard !recentExists else { continue }
                let event = AlertEventRecord(
                    eventKey: item.eventKey,
                    title: item.title,
                    body: item.body,
                    severity: item.severity,
                    createdAt: now
                )
                try event.insert(db)
                created.append(event)
            }
            return created
        }

        if enableSystemNotifications && !newlyCreated.isEmpty {
            await dispatchSystemNotifications(for: newlyCreated)
        }

        return newlyCreated
    }

    public func acknowledge(eventID: String) throws {
        try db.writer.write { db in
            if var event = try AlertEventRecord.fetchOne(db, key: eventID) {
                event.acknowledgedAt = Date()
                try event.save(db)
            }
        }
    }

    public func acknowledgeAll() throws {
        let now = Date()
        try db.writer.write { db in
            let open = try AlertEventRecord.filter(Column("acknowledged_at") == nil).fetchAll(db)
            for var event in open {
                event.acknowledgedAt = now
                try event.save(db)
            }
        }
    }

    /// Safely posts macOS notifications only when running inside a proper `.app` bundle.
    private func dispatchSystemNotifications(for events: [AlertEventRecord]) async {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        let updatedSettings = await center.notificationSettings()
        guard updatedSettings.authorizationStatus == .authorized else { return }

        for event in events.prefix(5) {
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = event.body
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: event.id,
                content: content,
                trigger: nil
            )
            try? await center.add(request)
        }
    }

    private static func dayBucket(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
