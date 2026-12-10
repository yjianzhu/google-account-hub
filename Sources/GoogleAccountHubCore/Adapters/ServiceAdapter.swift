import Foundation

public enum MetricKey {
    public static let driveStorageQuota = "drive.storage.quota"
    public static let driveStorageLimitBytes = "drive.storage.limit_bytes"
    public static let driveStorageUsageBytes = "drive.storage.usage_bytes"
    public static let driveStorageDriveBytes = "drive.storage.drive_bytes"
    public static let driveStorageOtherBytes = "drive.storage.other_services_bytes"
    public static let driveStorageTrashBytes = "drive.storage.trash_bytes"
    public static let driveStorageUsagePercent = "drive.storage.usage_percent"
    public static let googleOneStorageBreakdown = "google_one.storage.breakdown"
    public static let agyQuotaStatus = "agy.quota.status"
}

public struct MetricObservation: Codable, Sendable, Equatable {
    public let accountID: String
    public let resourceType: String
    public let resourceID: String
    public let metricKey: String
    public let valueJSON: String?
    public let unit: String?
    public let currency: String?
    public let source: String
    public let observedAt: Date
    public let status: MetricStatus
    public let sharingScope: SharingScope
    public let resetAt: Date?
    public let expiresAt: Date?
    public let errorCode: String?

    public init(
        accountID: String,
        resourceType: String,
        resourceID: String,
        metricKey: String,
        valueJSON: String?,
        unit: String? = nil,
        currency: String? = nil,
        source: String,
        observedAt: Date = Date(),
        status: MetricStatus,
        sharingScope: SharingScope = .unknown,
        resetAt: Date? = nil,
        expiresAt: Date? = nil,
        errorCode: String? = nil
    ) {
        self.accountID = accountID
        self.resourceType = resourceType
        self.resourceID = resourceID
        self.metricKey = metricKey
        self.valueJSON = valueJSON
        self.unit = unit
        self.currency = currency
        self.source = source
        self.observedAt = observedAt
        self.status = status
        self.sharingScope = sharingScope
        self.resetAt = resetAt
        self.expiresAt = expiresAt
        self.errorCode = errorCode
    }
}

public struct AdapterCapabilities: Sendable, Equatable {
    public let isConfigured: Bool
    public let supportsAutoSync: Bool
    public let note: String?

    public init(isConfigured: Bool, supportsAutoSync: Bool, note: String? = nil) {
        self.isConfigured = isConfigured
        self.supportsAutoSync = supportsAutoSync
        self.note = note
    }
}

public struct AdapterFetchResult: Sendable {
    public let providerKey: String
    public let status: MetricStatus
    public let observations: [MetricObservation]
    public let errorCode: String?
    public let errorMessage: String?

    public init(
        providerKey: String,
        status: MetricStatus,
        observations: [MetricObservation] = [],
        errorCode: String? = nil,
        errorMessage: String? = nil
    ) {
        self.providerKey = providerKey
        self.status = status
        self.observations = observations
        self.errorCode = errorCode
        self.errorMessage = errorMessage
    }
}

public protocol ServiceAdapter: Sendable {
    var providerKey: String { get }
    var metricKeyPrefix: String { get }
    func capabilities(for accountID: String) async -> AdapterCapabilities
    func fetch(for accountID: String) async -> AdapterFetchResult
}
