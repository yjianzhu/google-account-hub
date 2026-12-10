import Foundation
import GRDB

// MARK: - V0.2 Ingestion & Google One Breakdown Models

public enum IngestPageType: String, Codable, Sendable, CaseIterable {
    case googleOneStorage = "google_one_storage"
    case paymentsSubscriptions = "payments_subscriptions"
    case families = "families"
    case playSubscriptions = "play_subscriptions"
    case auto = "auto"

    public var displayTitle: String {
        switch self {
        case .googleOneStorage: return "Google One 存储与套餐"
        case .paymentsSubscriptions: return "Google Payments 订阅与地区"
        case .families: return "Google Families 家庭组"
        case .playSubscriptions: return "Google Play 订阅"
        case .auto: return "自动识别页面"
        }
    }
}

public struct FamilyMemberStorageEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String { memberName + (memberEmail ?? "") }
    public let memberName: String
    public let memberEmail: String?
    public let usedBytes: Int64

    public init(memberName: String, memberEmail: String? = nil, usedBytes: Int64) {
        self.memberName = memberName
        self.memberEmail = memberEmail
        self.usedBytes = usedBytes
    }
}

public struct GoogleOneStorageBreakdown: Codable, Sendable, Equatable {
    public let totalLimitBytes: Int64?
    public let totalUsedBytes: Int64?
    public let driveBytes: Int64?
    public let gmailBytes: Int64?
    public let photosBytes: Int64?
    public let otherBytes: Int64?
    public let familyMembersUsage: [FamilyMemberStorageEntry]

    public init(
        totalLimitBytes: Int64? = nil,
        totalUsedBytes: Int64? = nil,
        driveBytes: Int64? = nil,
        gmailBytes: Int64? = nil,
        photosBytes: Int64? = nil,
        otherBytes: Int64? = nil,
        familyMembersUsage: [FamilyMemberStorageEntry] = []
    ) {
        self.totalLimitBytes = totalLimitBytes
        self.totalUsedBytes = totalUsedBytes
        self.driveBytes = driveBytes
        self.gmailBytes = gmailBytes
        self.photosBytes = photosBytes
        self.otherBytes = otherBytes
        self.familyMembersUsage = familyMembersUsage
    }
}

public struct ParsedSubscriptionCandidate: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(product)|\(planName)|\(currency)|\(regularAmountMinor)" }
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

    public init(
        product: String,
        planName: String,
        channel: String = "Google",
        billingCycle: BillingCycle = .monthly,
        regularAmountMinor: Int64,
        promoAmountMinor: Int64? = nil,
        promoEndsAt: Date? = nil,
        currency: String,
        renewalAt: Date? = nil,
        status: String = "active"
    ) {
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
    }
}

public struct ParsedFamilyMemberCandidate: Codable, Sendable, Equatable, Identifiable {
    public var id: String { email.lowercased() }
    public var name: String
    public var email: String
    public var role: String        // "manager" | "member" | "invited"
    public var status: String      // "active" | "invited"

    public init(name: String, email: String, role: String = "member", status: String = "active") {
        self.name = name
        self.email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.role = role
        self.status = status
    }
}

/// Unified structured ingestion payload accepted from Chrome Native Messaging or Clipboard Smart Parser.
public struct BrowserPageSnapshotPayload: Codable, Sendable, Equatable {
    public var pageType: IngestPageType
    public var source: String                  // "browser_ext" | "clipboard_parse"
    public var pageURL: String?
    public var detectedEmail: String?
    public var paymentsCountry: String?
    public var playCountry: String?
    public var subscriptions: [ParsedSubscriptionCandidate]
    public var familyGroupLabel: String?
    public var familyMembers: [ParsedFamilyMemberCandidate]
    public var storageBreakdown: GoogleOneStorageBreakdown?
    public var capturedAt: Date

    public init(
        pageType: IngestPageType = .auto,
        source: String = "browser_ext",
        pageURL: String? = nil,
        detectedEmail: String? = nil,
        paymentsCountry: String? = nil,
        playCountry: String? = nil,
        subscriptions: [ParsedSubscriptionCandidate] = [],
        familyGroupLabel: String? = nil,
        familyMembers: [ParsedFamilyMemberCandidate] = [],
        storageBreakdown: GoogleOneStorageBreakdown? = nil,
        capturedAt: Date = Date()
    ) {
        self.pageType = pageType
        self.source = source
        self.pageURL = pageURL
        self.detectedEmail = detectedEmail
        self.paymentsCountry = paymentsCountry
        self.playCountry = playCountry
        self.subscriptions = subscriptions
        self.familyGroupLabel = familyGroupLabel
        self.familyMembers = familyMembers
        self.storageBreakdown = storageBreakdown
        self.capturedAt = capturedAt
    }

    public var hasExtractableData: Bool {
        paymentsCountry != nil
            || playCountry != nil
            || !subscriptions.isEmpty
            || !familyMembers.isEmpty
            || storageBreakdown != nil
    }
}

// MARK: - GRDB Records for V2 Tables

public struct FamilyDirectoryMemberRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "family_directory_members"

    public var id: String
    public var familyID: String
    public var linkedAccountID: String?
    public var memberEmail: String
    public var memberName: String
    public var role: String
    public var status: String
    public var storageUsedBytes: Int64?
    public var source: String
    public var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case familyID = "family_id"
        case linkedAccountID = "linked_account_id"
        case memberEmail = "member_email"
        case memberName = "member_name"
        case role
        case status
        case storageUsedBytes = "storage_used_bytes"
        case source
        case updatedAt = "updated_at"
    }

    public init(
        id: String = UUID().uuidString,
        familyID: String,
        linkedAccountID: String? = nil,
        memberEmail: String,
        memberName: String = "",
        role: String = "member",
        status: String = "active",
        storageUsedBytes: Int64? = nil,
        source: String = "manual",
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.familyID = familyID
        self.linkedAccountID = linkedAccountID
        self.memberEmail = memberEmail.lowercased()
        self.memberName = memberName
        self.role = role
        self.status = status
        self.storageUsedBytes = storageUsedBytes
        self.source = source
        self.updatedAt = updatedAt
    }
}

public struct IngestLogRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    public static let databaseTableName = "ingest_logs"

    public var id: String
    public var accountID: String?
    public var pageType: String
    public var source: String
    public var matchedEmail: String
    public var itemsImported: Int
    public var status: String
    public var errorCode: String?
    public var createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case accountID = "account_id"
        case pageType = "page_type"
        case source
        case matchedEmail = "matched_email"
        case itemsImported = "items_imported"
        case status
        case errorCode = "error_code"
        case createdAt = "created_at"
    }

    public init(
        id: String = UUID().uuidString,
        accountID: String?,
        pageType: String,
        source: String,
        matchedEmail: String,
        itemsImported: Int,
        status: String,
        errorCode: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.accountID = accountID
        self.pageType = pageType
        self.source = source
        self.matchedEmail = matchedEmail
        self.itemsImported = itemsImported
        self.status = status
        self.errorCode = errorCode
        self.createdAt = createdAt
    }
}
