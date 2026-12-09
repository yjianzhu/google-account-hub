import Foundation
import GRDB

/// Official Google Drive v3 storage quota adapter using the Phase 0 verified `drive.file` Non-Sensitive scope.
public final class DriveAdapter: ServiceAdapter, Sendable {
    public let providerKey = ConnectionProvider.googleBase.rawValue
    public let metricKeyPrefix = "drive."

    private let tokenProvider: any AccessTokenProvider
    private let driveClient: DriveClient
    private let db: DatabaseManager

    public init(
        db: DatabaseManager,
        tokenProvider: any AccessTokenProvider,
        driveClient: DriveClient = DriveClient()
    ) {
        self.db = db
        self.tokenProvider = tokenProvider
        self.driveClient = driveClient
    }

    public func capabilities(for accountID: String) async -> AdapterCapabilities {
        let hasConn: Bool = (try? await db.writer.read { db in
            let conn = try ConnectionRecord
                .filter(Column("account_id") == accountID && Column("provider") == providerKey)
                .fetchOne(db)
            return conn != nil && conn?.status != .notConfigured
        }) ?? false

        return AdapterCapabilities(
            isConfigured: hasConn,
            supportsAutoSync: hasConn,
            note: hasConn ? "官方 Drive API v3 about.get (drive.file)" : "请先完成 Google OAuth 授权"
        )
    }

    public func fetch(for accountID: String) async -> AdapterFetchResult {
        do {
            let accessToken = try await tokenProvider.validAccessToken(
                forAccountID: accountID,
                provider: .googleBase
            )
            let about = try await driveClient.fetchAbout(accessToken: accessToken)
            let now = Date()
            let quota = about.storageQuota
            let quotaJSON = (try? String(data: JSONEncoder().encode(quota), encoding: .utf8)) ?? "{}"

            var observations: [MetricObservation] = [
                MetricObservation(
                    accountID: accountID,
                    resourceType: "account",
                    resourceID: accountID,
                    metricKey: MetricKey.driveStorageQuota,
                    valueJSON: quotaJSON,
                    unit: "bytes",
                    source: "drive_api",
                    observedAt: now,
                    status: .ok,
                    sharingScope: .unknown
                ),
            ]

            if let limit = quota.limitBytes {
                observations.append(MetricObservation(
                    accountID: accountID,
                    resourceType: "account",
                    resourceID: accountID,
                    metricKey: MetricKey.driveStorageLimitBytes,
                    valueJSON: "\(limit)",
                    unit: "bytes",
                    source: "drive_api",
                    observedAt: now,
                    status: .ok,
                    sharingScope: .unknown
                ))
            }
            if let usage = quota.usageBytes {
                observations.append(MetricObservation(
                    accountID: accountID,
                    resourceType: "account",
                    resourceID: accountID,
                    metricKey: MetricKey.driveStorageUsageBytes,
                    valueJSON: "\(usage)",
                    unit: "bytes",
                    source: "drive_api",
                    observedAt: now,
                    status: .ok,
                    sharingScope: .unknown
                ))
            }
            if let inDrive = quota.usageInDriveBytes {
                observations.append(MetricObservation(
                    accountID: accountID,
                    resourceType: "account",
                    resourceID: accountID,
                    metricKey: MetricKey.driveStorageDriveBytes,
                    valueJSON: "\(inDrive)",
                    unit: "bytes",
                    source: "drive_api",
                    observedAt: now,
                    status: .ok,
                    sharingScope: .unknown
                ))
            }
            if let other = quota.otherServicesBytes {
                observations.append(MetricObservation(
                    accountID: accountID,
                    resourceType: "account",
                    resourceID: accountID,
                    metricKey: MetricKey.driveStorageOtherBytes,
                    valueJSON: "\(other)",
                    unit: "bytes",
                    source: "drive_api",
                    observedAt: now,
                    status: .ok,
                    sharingScope: .unknown
                ))
            }
            if let trash = quota.usageInDriveTrashBytes {
                observations.append(MetricObservation(
                    accountID: accountID,
                    resourceType: "account",
                    resourceID: accountID,
                    metricKey: MetricKey.driveStorageTrashBytes,
                    valueJSON: "\(trash)",
                    unit: "bytes",
                    source: "drive_api",
                    observedAt: now,
                    status: .ok,
                    sharingScope: .unknown
                ))
            }
            if let pct = quota.usagePercent {
                observations.append(MetricObservation(
                    accountID: accountID,
                    resourceType: "account",
                    resourceID: accountID,
                    metricKey: MetricKey.driveStorageUsagePercent,
                    valueJSON: String(format: "%.4f", pct),
                    unit: "percent",
                    source: "drive_api",
                    observedAt: now,
                    status: .ok,
                    sharingScope: .unknown
                ))
            }

            return AdapterFetchResult(
                providerKey: providerKey,
                status: .ok,
                observations: observations
            )
        } catch let err as OAuthSessionError {
            switch err {
            case .connectionNotFound, .clientNotConfigured:
                return AdapterFetchResult(
                    providerKey: providerKey,
                    status: .notConfigured,
                    errorCode: "not_configured",
                    errorMessage: err.localizedDescription
                )
            case .authRequired(let reason):
                return AdapterFetchResult(
                    providerKey: providerKey,
                    status: .authRequired,
                    errorCode: reason,
                    errorMessage: err.localizedDescription
                )
            default:
                return AdapterFetchResult(
                    providerKey: providerKey,
                    status: .unavailable,
                    errorCode: "oauth_error",
                    errorMessage: err.localizedDescription
                )
            }
        } catch let err as DriveClientError {
            switch err {
            case .httpError(let code, _):
                let status: MetricStatus
                switch code {
                case 401: status = .authRequired
                case 403: status = .permissionDenied
                case 429: status = .rateLimited
                default: status = .unavailable
                }
                return AdapterFetchResult(
                    providerKey: providerKey,
                    status: status,
                    errorCode: "drive_http_\(code)",
                    errorMessage: err.localizedDescription
                )
            case .missingStorageQuota:
                return AdapterFetchResult(
                    providerKey: providerKey,
                    status: .parseError,
                    errorCode: "missing_storage_quota",
                    errorMessage: err.localizedDescription
                )
            }
        } catch {
            return AdapterFetchResult(
                providerKey: providerKey,
                status: .unavailable,
                errorCode: "network_error",
                errorMessage: error.localizedDescription
            )
        }
    }
}

/// Pluggable placeholder for Antigravity / AI Quota until the user supplies the concrete specification.
public final class AntigravityAdapterStub: ServiceAdapter, Sendable {
    public let providerKey = ConnectionProvider.agy.rawValue
    public let metricKeyPrefix = "agy."

    public init() {}

    public func capabilities(for accountID: String) async -> AdapterCapabilities {
        AdapterCapabilities(
            isConfigured: false,
            supportsAutoSync: false,
            note: "AGY 采集方案暂缓，已预留可插拔 Adapter 槽位。"
        )
    }

    public func fetch(for accountID: String) async -> AdapterFetchResult {
        AdapterFetchResult(
            providerKey: providerKey,
            status: .notConfigured,
            observations: [],
            errorCode: "agy_pending_spec",
            errorMessage: "AGY 模块尚未配置采集方案。"
        )
    }
}
