import Foundation
import GRDB

public struct AccountSyncOutcome: Sendable, Equatable {
    public let accountID: String
    public let providerKey: String
    public let status: MetricStatus
    public let observationCount: Int
    public let errorCode: String?
    public let errorMessage: String?
}

/// Bounded-concurrency sync orchestrator with per-(account, provider) mutual exclusion
/// and strict preservation of last-known-good values in `metric_latest` on failure.
public actor SyncOrchestrator {
    private let db: DatabaseManager
    private let adapters: [any ServiceAdapter]
    private let maxConcurrency: Int
    private var inFlightKeys: Set<String> = []
    private var onPostSyncHook: (@Sendable () async -> Void)?

    public init(
        db: DatabaseManager,
        adapters: [any ServiceAdapter],
        maxConcurrency: Int = 3
    ) {
        self.db = db
        self.adapters = adapters
        self.maxConcurrency = max(1, maxConcurrency)
    }

    public func setPostSyncHook(_ hook: (@Sendable () async -> Void)?) {
        self.onPostSyncHook = hook
    }

    public func syncAccount(
        _ accountID: String,
        providerFilter: String? = nil,
        trigger: String = "manual"
    ) async -> [AccountSyncOutcome] {
        let selectedAdapters = adapters.filter { adapter in
            if let providerFilter {
                return adapter.providerKey == providerFilter
            }
            return true
        }

        var outcomes: [AccountSyncOutcome] = []
        for adapter in selectedAdapters {
            let caps = await adapter.capabilities(for: accountID)
            guard caps.supportsAutoSync else { continue }
            let outcome = await runSingle(accountID: accountID, adapter: adapter, trigger: trigger)
            outcomes.append(outcome)
        }

        if let hook = onPostSyncHook {
            await hook()
        }
        return outcomes
    }

    public func syncAll(trigger: String = "manual") async -> [AccountSyncOutcome] {
        let accountIDs: [String] = (try? await db.writer.read { db in
            try AccountRecord
                .filter(Column("is_verified") == true && Column("is_demo") == false)
                .fetchAll(db)
                .map(\.id)
        }) ?? []

        var workItems: [(String, any ServiceAdapter)] = []
        for accountID in accountIDs {
            for adapter in adapters {
                let caps = await adapter.capabilities(for: accountID)
                if caps.supportsAutoSync {
                    workItems.append((accountID, adapter))
                }
            }
        }

        var outcomes: [AccountSyncOutcome] = []
        await withTaskGroup(of: AccountSyncOutcome.self) { group in
            var iterator = workItems.makeIterator()
            var running = 0

            while running < maxConcurrency, let next = iterator.next() {
                running += 1
                group.addTask {
                    await self.runSingle(accountID: next.0, adapter: next.1, trigger: trigger)
                }
            }

            while let outcome = await group.next() {
                outcomes.append(outcome)
                if let next = iterator.next() {
                    group.addTask {
                        await self.runSingle(accountID: next.0, adapter: next.1, trigger: trigger)
                    }
                }
            }
        }

        if let hook = onPostSyncHook {
            await hook()
        }
        return outcomes
    }

    private func runSingle(
        accountID: String,
        adapter: any ServiceAdapter,
        trigger: String
    ) async -> AccountSyncOutcome {
        let lockKey = "\(accountID):\(adapter.providerKey)"
        guard !inFlightKeys.contains(lockKey) else {
            return AccountSyncOutcome(
                accountID: accountID,
                providerKey: adapter.providerKey,
                status: .unknown,
                observationCount: 0,
                errorCode: "already_running",
                errorMessage: "同步任务正在执行中，已跳过重复触发。"
            )
        }

        inFlightKeys.insert(lockKey)
        defer { inFlightKeys.remove(lockKey) }

        let startedAt = Date()
        let result = await adapter.fetch(for: accountID)
        let finishedAt = Date()

        do {
            try await persistResult(
                accountID: accountID,
                adapter: adapter,
                trigger: trigger,
                startedAt: startedAt,
                finishedAt: finishedAt,
                result: result
            )
        } catch {
            return AccountSyncOutcome(
                accountID: accountID,
                providerKey: adapter.providerKey,
                status: .unavailable,
                observationCount: 0,
                errorCode: "db_persist_error",
                errorMessage: error.localizedDescription
            )
        }

        return AccountSyncOutcome(
            accountID: accountID,
            providerKey: adapter.providerKey,
            status: result.status,
            observationCount: result.observations.count,
            errorCode: result.errorCode,
            errorMessage: result.errorMessage
        )
    }

    private func persistResult(
        accountID: String,
        adapter: any ServiceAdapter,
        trigger: String,
        startedAt: Date,
        finishedAt: Date,
        result: AdapterFetchResult
    ) async throws {
        try await db.writer.write { db in
            let run = SyncRunRecord(
                accountID: accountID,
                provider: adapter.providerKey,
                trigger: trigger,
                startedAt: startedAt,
                finishedAt: finishedAt,
                status: result.status,
                errorCode: result.errorCode
            )
            try run.insert(db)

            if var conn = try ConnectionRecord
                .filter(Column("account_id") == accountID && Column("provider") == adapter.providerKey)
                .fetchOne(db)
            {
                conn.status = result.status
                conn.lastErrorCode = result.errorCode
                if result.status == .ok {
                    conn.lastOkAt = finishedAt
                }
                conn.updatedAt = finishedAt
                try conn.save(db)
            }

            if result.status == .ok {
                for obs in result.observations {
                    let existing = try MetricLatestRecord
                        .filter(
                            Column("account_id") == obs.accountID
                                && Column("resource_type") == obs.resourceType
                                && Column("resource_id") == obs.resourceID
                                && Column("metric_key") == obs.metricKey
                        )
                        .fetchOne(db)

                    let latest = MetricLatestRecord(
                        accountID: obs.accountID,
                        resourceType: obs.resourceType,
                        resourceID: obs.resourceID,
                        metricKey: obs.metricKey,
                        lastOkValueJSON: obs.valueJSON ?? existing?.lastOkValueJSON,
                        unit: obs.unit ?? existing?.unit,
                        currency: obs.currency ?? existing?.currency,
                        lastOkSource: obs.source,
                        lastOkAt: obs.observedAt,
                        lastSyncStatus: .ok,
                        lastSyncAt: finishedAt,
                        lastErrorCode: nil,
                        sharingScope: obs.sharingScope,
                        resetAt: obs.resetAt,
                        expiresAt: obs.expiresAt
                    )
                    try latest.save(db)

                    let snapshot = MetricSnapshotRecord(
                        accountID: obs.accountID,
                        resourceType: obs.resourceType,
                        resourceID: obs.resourceID,
                        metricKey: obs.metricKey,
                        valueJSON: obs.valueJSON,
                        unit: obs.unit,
                        currency: obs.currency,
                        source: obs.source,
                        status: .ok,
                        observedAt: obs.observedAt
                    )
                    try snapshot.insert(db)
                }
            } else {
                // Failure MUST NOT overwrite last_ok_value_json or last_ok_at; mark existing metrics stale/error.
                let existingMetrics = try MetricLatestRecord
                    .filter(
                        Column("account_id") == accountID
                            && Column("metric_key").like("\(adapter.metricKeyPrefix)%")
                    )
                    .fetchAll(db)

                if existingMetrics.isEmpty {
                    let placeholder = MetricLatestRecord(
                        accountID: accountID,
                        resourceType: "account",
                        resourceID: accountID,
                        metricKey: "\(adapter.metricKeyPrefix)status",
                        lastOkValueJSON: nil,
                        unit: nil,
                        currency: nil,
                        lastOkSource: nil,
                        lastOkAt: nil,
                        lastSyncStatus: result.status,
                        lastSyncAt: finishedAt,
                        lastErrorCode: result.errorCode,
                        sharingScope: .unknown,
                        resetAt: nil,
                        expiresAt: nil
                    )
                    try placeholder.save(db)
                } else {
                    for var metric in existingMetrics {
                        // Preserve last_ok_value_json & last_ok_at intact!
                        metric.lastSyncStatus = (result.status == .authRequired)
                            ? .authRequired
                            : (metric.lastOkValueJSON != nil ? .stale : result.status)
                        metric.lastSyncAt = finishedAt
                        metric.lastErrorCode = result.errorCode
                        try metric.save(db)
                    }
                }
            }
        }
    }
}
