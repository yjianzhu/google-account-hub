import Foundation
import GRDB

// MARK: - Core Status & Enums

public enum MetricStatus: String, Codable, Sendable, CaseIterable {
    case ok
    case stale
    case notConfigured = "not_configured"
    case authRequired = "auth_required"
    case permissionDenied = "permission_denied"
    case rateLimited = "rate_limited"
    case unavailable
    case parseError = "parse_error"
    case unknown

    public var displayTitle: String {
        switch self {
        case .ok: return "正常"
        case .stale: return "数据过期"
        case .notConfigured: return "未配置"
        case .authRequired: return "需重授权"
        case .permissionDenied: return "权限不足"
        case .rateLimited: return "限流中"
        case .unavailable: return "不可用"
        case .parseError: return "解析异常"
        case .unknown: return "未知"
        }
    }
}

public enum SharingScope: String, Codable, Sendable, CaseIterable {
    case individual
    case sharedPool = "shared_pool"
    case unknown

    public var displayTitle: String {
        switch self {
        case .individual: return "独立"
        case .sharedPool: return "共享资源池"
        case .unknown: return "共享未知"
        }
    }
}

public enum ConnectionProvider: String, Codable, Sendable, CaseIterable {
    case googleBase = "google_base"
    case googleGCP = "google_gcp"
    case agy = "agy"

    public var displayTitle: String {
        switch self {
        case .googleBase: return "Google 基础 + Drive"
        case .googleGCP: return "Google Cloud (GCP)"
        case .agy: return "Antigravity (AGY)"
        }
    }
}

public enum BillingCycle: String, Codable, Sendable, CaseIterable {
    case monthly
    case yearly
    case other

    public var displayTitle: String {
        switch self {
        case .monthly: return "月付"
        case .yearly: return "年付"
        case .other: return "其他"
        }
    }
}

public enum AlertSeverity: String, Codable, Sendable, CaseIterable {
    case info
    case warning
    case critical

    public var displayTitle: String {
        switch self {
        case .info: return "提示"
        case .warning: return "警告"
        case .critical: return "紧急"
        }
    }
}

// MARK: - Currency Formatting (Original Currency Only — No FX Conversion)

public enum CurrencyFormatter {
    private static let zeroDecimalCurrencies: Set<String> = [
        "JPY", "KRW", "VND", "CLP", "ISK", "HUF",
    ]

    public static func minorUnitScale(for currency: String) -> Int {
        zeroDecimalCurrencies.contains(currency.uppercased()) ? 1 : 100
    }

    /// Formats an integer minor-unit amount in its original ISO 4217 currency without any FX conversion.
    public static func format(minorAmount: Int64, currency: String) -> String {
        let code = currency.uppercased()
        let scale = minorUnitScale(for: code)
        if scale == 1 {
            let num = NumberFormatter()
            num.numberStyle = .decimal
            num.maximumFractionDigits = 0
            let formatted = num.string(from: NSNumber(value: minorAmount)) ?? "\(minorAmount)"
            return "\(code) \(formatted)"
        } else {
            let major = Double(minorAmount) / Double(scale)
            return String(format: "%@ %.2f", code, major)
        }
    }

    public static func parseMinorAmount(majorString: String, currency: String) -> Int64? {
        let cleaned = majorString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        guard let decimal = Decimal(string: cleaned) else { return nil }
        let scale = Decimal(minorUnitScale(for: currency))
        var scaled = decimal * scale
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    public static func majorInputString(minorAmount: Int64, currency: String) -> String {
        let scale = minorUnitScale(for: currency)
        if scale == 1 {
            return "\(minorAmount)"
        }
        return String(format: "%.2f", Double(minorAmount) / Double(scale))
    }
}

// MARK: - GRDB Records

public struct AccountRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "accounts"

    public var id: String
    public var googleSub: String?
    public var email: String
    public var alias: String
    public var tagsJSON: String
    public var notes: String
    public var paymentsCountry: String
    public var playCountry: String
    public var isVerified: Bool
    public var status: String
    public var isDemo: Bool
    public var createdAt: Date
    public var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case googleSub = "google_sub"
        case email
        case alias
        case tagsJSON = "tags_json"
        case notes
        case paymentsCountry = "payments_country"
        case playCountry = "play_country"
        case isVerified = "is_verified"
        case status
        case isDemo = "is_demo"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(
        id: String = UUID().uuidString,
        googleSub: String? = nil,
        email: String = "",
        alias: String = "",
        tags: [String] = [],
        notes: String = "",
        paymentsCountry: String = "",
        playCountry: String = "",
        isVerified: Bool = false,
        status: String = "active",
        isDemo: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.googleSub = googleSub
        self.email = email
        self.alias = alias
        self.tagsJSON = Self.encodeTags(tags)
        self.notes = notes
        self.paymentsCountry = paymentsCountry
        self.playCountry = playCountry
        self.isVerified = isVerified
        self.status = status
        self.isDemo = isDemo
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var tags: [String] {
        get {
            guard let data = tagsJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([String].self, from: data)
            else { return [] }
            return decoded
        }
        set {
            tagsJSON = Self.encodeTags(newValue)
        }
    }

    public var displayName: String {
        let trimmedAlias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedAlias.isEmpty { return trimmedAlias }
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedEmail.isEmpty { return trimmedEmail }
        return "未命名账号"
    }

    private static func encodeTags(_ tags: [String]) -> String {
        let cleaned = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let data = try? JSONEncoder().encode(cleaned),
              let str = String(data: data, encoding: .utf8)
        else { return "[]" }
        return str
    }
}

public struct ConnectionRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "connections"

    public var id: String
    public var accountID: String
    public var provider: String
    public var grantedScopesJSON: String
    public var status: MetricStatus
    public var lastErrorCode: String?
    public var lastOkAt: Date?
    public var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case accountID = "account_id"
        case provider
        case grantedScopesJSON = "granted_scopes_json"
        case status
        case lastErrorCode = "last_error_code"
        case lastOkAt = "last_ok_at"
        case updatedAt = "updated_at"
    }

    public init(
        id: String = UUID().uuidString,
        accountID: String,
        provider: ConnectionProvider,
        grantedScopes: [String] = [],
        status: MetricStatus = .notConfigured,
        lastErrorCode: String? = nil,
        lastOkAt: Date? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.accountID = accountID
        self.provider = provider.rawValue
        self.grantedScopesJSON = Self.encodeScopes(grantedScopes)
        self.status = status
        self.lastErrorCode = lastErrorCode
        self.lastOkAt = lastOkAt
        self.updatedAt = updatedAt
    }

    public var grantedScopes: [String] {
        guard let data = grantedScopesJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return decoded
    }

    private static func encodeScopes(_ scopes: [String]) -> String {
        guard let data = try? JSONEncoder().encode(scopes),
              let str = String(data: data, encoding: .utf8)
        else { return "[]" }
        return str
    }
}

public struct EncryptedCredentialRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    public static let databaseTableName = "encrypted_credentials"

    public var connectionID: String
    public var combinedCiphertext: Data
    public var keyVersion: Int
    public var accessTokenExpiresAt: Date?
    public var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case connectionID = "connection_id"
        case combinedCiphertext = "combined_ciphertext"
        case keyVersion = "key_version"
        case accessTokenExpiresAt = "access_token_expires_at"
        case updatedAt = "updated_at"
    }
}

public struct AppSecretRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    public static let databaseTableName = "app_secrets"

    public var secretKey: String
    public var combinedCiphertext: Data
    public var keyVersion: Int
    public var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case secretKey = "secret_key"
        case combinedCiphertext = "combined_ciphertext"
        case keyVersion = "key_version"
        case updatedAt = "updated_at"
    }
}

public struct ResourcePoolRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "resource_pools"

    public var id: String
    public var provider: String
    public var resourceType: String
    public var externalID: String?
    public var ownerAccountID: String?
    public var sharingScope: SharingScope
    public var label: String
    public var capacityBytes: Int64?
    public var createdAt: Date
    public var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case provider
        case resourceType = "resource_type"
        case externalID = "external_id"
        case ownerAccountID = "owner_account_id"
        case sharingScope = "sharing_scope"
        case label
        case capacityBytes = "capacity_bytes"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(
        id: String = UUID().uuidString,
        provider: String = "google_one",
        resourceType: String = "storage",
        externalID: String? = nil,
        ownerAccountID: String? = nil,
        sharingScope: SharingScope = .sharedPool,
        label: String,
        capacityBytes: Int64? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.provider = provider
        self.resourceType = resourceType
        self.externalID = externalID
        self.ownerAccountID = ownerAccountID
        self.sharingScope = sharingScope
        self.label = label
        self.capacityBytes = capacityBytes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct SubscriptionRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "subscriptions"

    public var id: String
    public var payerAccountID: String
    public var product: String
    public var planName: String
    public var channel: String
    public var billingCycle: BillingCycle
    public var regularAmountMinor: Int64
    public var promoAmountMinor: Int64?
    public var promoEndsAt: Date?
    public var currency: String
    public var renewalAt: Date?
    public var status: String
    public var source: String
    public var notes: String
    public var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case payerAccountID = "payer_account_id"
        case product
        case planName = "plan_name"
        case channel
        case billingCycle = "billing_cycle"
        case regularAmountMinor = "regular_amount_minor"
        case promoAmountMinor = "promo_amount_minor"
        case promoEndsAt = "promo_ends_at"
        case currency
        case renewalAt = "renewal_at"
        case status
        case source
        case notes
        case updatedAt = "updated_at"
    }

    public init(
        id: String = UUID().uuidString,
        payerAccountID: String,
        product: String,
        planName: String,
        channel: String = "Google",
        billingCycle: BillingCycle = .monthly,
        regularAmountMinor: Int64,
        promoAmountMinor: Int64? = nil,
        promoEndsAt: Date? = nil,
        currency: String = "USD",
        renewalAt: Date? = nil,
        status: String = "active",
        source: String = "manual",
        notes: String = "",
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.payerAccountID = payerAccountID
        self.product = product
        self.planName = planName
        self.channel = channel
        self.billingCycle = billingCycle
        self.regularAmountMinor = regularAmountMinor
        self.promoAmountMinor = promoAmountMinor
        self.promoEndsAt = promoEndsAt
        self.currency = currency.uppercased()
        self.renewalAt = renewalAt
        self.status = status
        self.source = source
        self.notes = notes
        self.updatedAt = updatedAt
    }

    public func effectiveAmountMinor(asOf date: Date = Date()) -> Int64 {
        if let promo = promoAmountMinor, let ends = promoEndsAt, ends > date {
            return promo
        }
        return regularAmountMinor
    }

    /// Monthly equivalent in original currency minor units (yearly divided by 12, rounded).
    public func monthlyEquivalentMinor(asOf date: Date = Date()) -> Int64? {
        let effective = effectiveAmountMinor(asOf: date)
        switch billingCycle {
        case .monthly:
            return effective
        case .yearly:
            return Int64((Double(effective) / 12.0).rounded())
        case .other:
            return nil
        }
    }
}

public struct FamilyGroupRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "family_groups"

    public var id: String
    public var externalID: String?
    public var managerAccountID: String?
    public var label: String
    public var notes: String
    public var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case externalID = "external_id"
        case managerAccountID = "manager_account_id"
        case label
        case notes
        case updatedAt = "updated_at"
    }

    public init(
        id: String = UUID().uuidString,
        externalID: String? = nil,
        managerAccountID: String? = nil,
        label: String,
        notes: String = "",
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.externalID = externalID
        self.managerAccountID = managerAccountID
        self.label = label
        self.notes = notes
        self.updatedAt = updatedAt
    }
}

public struct FamilyMemberRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    public static let databaseTableName = "family_members"

    public var familyID: String
    public var accountID: String
    public var role: String
    public var status: String
    public var joinedAt: Date?

    enum CodingKeys: String, CodingKey {
        case familyID = "family_id"
        case accountID = "account_id"
        case role
        case status
        case joinedAt = "joined_at"
    }

    public init(
        familyID: String,
        accountID: String,
        role: String = "member",
        status: String = "active",
        joinedAt: Date? = nil
    ) {
        self.familyID = familyID
        self.accountID = accountID
        self.role = role
        self.status = status
        self.joinedAt = joinedAt
    }
}

public struct EntitlementRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "entitlements"

    public var id: String
    public var accountID: String
    public var subscriptionID: String?
    public var poolID: String?
    public var product: String
    public var sharingScope: SharingScope
    public var confirmedByUser: Bool
    public var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case accountID = "account_id"
        case subscriptionID = "subscription_id"
        case poolID = "pool_id"
        case product
        case sharingScope = "sharing_scope"
        case confirmedByUser = "confirmed_by_user"
        case updatedAt = "updated_at"
    }

    public init(
        id: String = UUID().uuidString,
        accountID: String,
        subscriptionID: String? = nil,
        poolID: String? = nil,
        product: String,
        sharingScope: SharingScope = .unknown,
        confirmedByUser: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.accountID = accountID
        self.subscriptionID = subscriptionID
        self.poolID = poolID
        self.product = product
        self.sharingScope = sharingScope
        self.confirmedByUser = confirmedByUser
        self.updatedAt = updatedAt
    }
}

public struct GCPCreditRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "gcp_credits"

    public var id: String
    public var accountID: String?
    public var billingAccountID: String?
    public var label: String
    public var originalAmountMinor: Int64
    public var remainingAmountMinor: Int64?
    public var currency: String
    public var expiresAt: Date?
    public var scopeNote: String
    public var source: String
    public var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case accountID = "account_id"
        case billingAccountID = "billing_account_id"
        case label
        case originalAmountMinor = "original_amount_minor"
        case remainingAmountMinor = "remaining_amount_minor"
        case currency
        case expiresAt = "expires_at"
        case scopeNote = "scope_note"
        case source
        case updatedAt = "updated_at"
    }

    public init(
        id: String = UUID().uuidString,
        accountID: String? = nil,
        billingAccountID: String? = nil,
        label: String,
        originalAmountMinor: Int64,
        remainingAmountMinor: Int64? = nil,
        currency: String = "USD",
        expiresAt: Date? = nil,
        scopeNote: String = "",
        source: String = "manual",
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.accountID = accountID
        self.billingAccountID = billingAccountID
        self.label = label
        self.originalAmountMinor = originalAmountMinor
        self.remainingAmountMinor = remainingAmountMinor
        self.currency = currency.uppercased()
        self.expiresAt = expiresAt
        self.scopeNote = scopeNote
        self.source = source
        self.updatedAt = updatedAt
    }
}

public struct MetricLatestRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    public static let databaseTableName = "metric_latest"

    public var accountID: String
    public var resourceType: String
    public var resourceID: String
    public var metricKey: String
    public var lastOkValueJSON: String?
    public var unit: String?
    public var currency: String?
    public var lastOkSource: String?
    public var lastOkAt: Date?
    public var lastSyncStatus: MetricStatus
    public var lastSyncAt: Date
    public var lastErrorCode: String?
    public var sharingScope: SharingScope
    public var resetAt: Date?
    public var expiresAt: Date?

    enum CodingKeys: String, CodingKey {
        case accountID = "account_id"
        case resourceType = "resource_type"
        case resourceID = "resource_id"
        case metricKey = "metric_key"
        case lastOkValueJSON = "last_ok_value_json"
        case unit
        case currency
        case lastOkSource = "last_ok_source"
        case lastOkAt = "last_ok_at"
        case lastSyncStatus = "last_sync_status"
        case lastSyncAt = "last_sync_at"
        case lastErrorCode = "last_error_code"
        case sharingScope = "sharing_scope"
        case resetAt = "reset_at"
        case expiresAt = "expires_at"
    }
}

public struct MetricSnapshotRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "metric_snapshots"

    public var id: String
    public var accountID: String
    public var resourceType: String
    public var resourceID: String
    public var metricKey: String
    public var valueJSON: String?
    public var unit: String?
    public var currency: String?
    public var source: String
    public var status: MetricStatus
    public var observedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case accountID = "account_id"
        case resourceType = "resource_type"
        case resourceID = "resource_id"
        case metricKey = "metric_key"
        case valueJSON = "value_json"
        case unit
        case currency
        case source
        case status
        case observedAt = "observed_at"
    }

    public init(
        id: String = UUID().uuidString,
        accountID: String,
        resourceType: String,
        resourceID: String,
        metricKey: String,
        valueJSON: String?,
        unit: String? = nil,
        currency: String? = nil,
        source: String,
        status: MetricStatus,
        observedAt: Date = Date()
    ) {
        self.id = id
        self.accountID = accountID
        self.resourceType = resourceType
        self.resourceID = resourceID
        self.metricKey = metricKey
        self.valueJSON = valueJSON
        self.unit = unit
        self.currency = currency
        self.source = source
        self.status = status
        self.observedAt = observedAt
    }
}

public struct SyncRunRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "sync_runs"

    public var id: String
    public var accountID: String?
    public var provider: String
    public var trigger: String
    public var startedAt: Date
    public var finishedAt: Date?
    public var status: MetricStatus
    public var errorCode: String?

    enum CodingKeys: String, CodingKey {
        case id
        case accountID = "account_id"
        case provider
        case trigger
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case status
        case errorCode = "error_code"
    }

    public init(
        id: String = UUID().uuidString,
        accountID: String?,
        provider: String,
        trigger: String,
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        status: MetricStatus,
        errorCode: String? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.provider = provider
        self.trigger = trigger
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.status = status
        self.errorCode = errorCode
    }
}

public struct AlertRuleRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "alert_rules"

    public var id: String
    public var scopeType: String
    public var resourceID: String?
    public var metricKey: String
    public var conditionJSON: String
    public var cooldownSeconds: Int
    public var enabled: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case scopeType = "scope_type"
        case resourceID = "resource_id"
        case metricKey = "metric_key"
        case conditionJSON = "condition_json"
        case cooldownSeconds = "cooldown_seconds"
        case enabled
    }
}

public struct AlertEventRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "alert_events"

    public var id: String
    public var ruleID: String?
    public var eventKey: String
    public var title: String
    public var body: String
    public var severity: AlertSeverity
    public var createdAt: Date
    public var acknowledgedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case ruleID = "rule_id"
        case eventKey = "event_key"
        case title
        case body
        case severity
        case createdAt = "created_at"
        case acknowledgedAt = "acknowledged_at"
    }

    public init(
        id: String = UUID().uuidString,
        ruleID: String? = nil,
        eventKey: String,
        title: String,
        body: String,
        severity: AlertSeverity,
        createdAt: Date = Date(),
        acknowledgedAt: Date? = nil
    ) {
        self.id = id
        self.ruleID = ruleID
        self.eventKey = eventKey
        self.title = title
        self.body = body
        self.severity = severity
        self.createdAt = createdAt
        self.acknowledgedAt = acknowledgedAt
    }
}
