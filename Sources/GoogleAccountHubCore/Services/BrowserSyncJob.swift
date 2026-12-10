import Foundation

public enum BrowserSyncSource: String, Codable, CaseIterable, Sendable {
    case subscriptions, play, family, storage, country

    public var title: String {
        switch self {
        case .subscriptions: "Google Payments 订阅"
        case .play: "Play 订阅"
        case .family: "家庭组"
        case .storage: "存储分项"
        case .country: "付款地区"
        }
    }

    var pageType: IngestPageType {
        switch self {
        case .subscriptions, .country: .paymentsSubscriptions
        case .play: .playSubscriptions
        case .family: .families
        case .storage: .googleOneStorage
        }
    }

    private var portal: GooglePortal {
        switch self {
        case .subscriptions: .payments
        case .play: .playSubscriptions
        case .family: .families
        case .storage: .googleOneStorage
        case .country: .paymentSettings
        }
    }

    func url(email: String) -> URL? { OfficialLinkRouter.url(for: portal, accountEmail: email) }

    func accepts(_ url: URL) -> Bool {
        guard let target = URL(string: portal.baseURLString),
              url.scheme == "https", url.port == nil else { return false }
        // Google may insert an account index into localized product URLs.
        let path = url.path.replacingOccurrences(of: #"/u/[0-9]+(?=/|$)"#, with: "", options: .regularExpression)
        if self == .subscriptions && url.host == "myaccount.google.com" { return path == "/payments-and-subscriptions" }
        if self == .family && url.host == "myaccount.google.com" { return path == "/family/details" }
        guard url.host == target.host else { return false }
        if [.country, .subscriptions].contains(self), path == target.path.replacingOccurrences(of: "/gp/w/", with: "/payments/") {
            return true
        }
        return path == target.path || path.hasPrefix(target.path + "/")
    }
}

public enum BrowserSyncStatus: String, Sendable, Codable {
    case pending, imported, empty, retry, verification, identity, extensionRequired
    public var successful: Bool { self == .imported || self == .empty }
    public var label: String {
        switch self {
        case .pending: "等待同步"
        case .imported: "已同步"
        case .empty: "页面明确显示为空"
        case .retry: "稍后自动重试"
        case .verification: "等待 Google 验证"
        case .identity: "等待匹配的账号会话"
        case .extensionRequired: "等待浏览器扩展"
        }
    }
}

public struct BrowserSyncJob: Sendable {
    public let id: UUID
    public let accountID: String
    let email: String
    // Each Chrome profile gets its own one-use ticket and one result per source.
    var tickets: [UUID: UUID] = [:]
    var reported: [UUID: Set<BrowserSyncSource>] = [:]
    private(set) var expired = false
    public var finished: Bool { expired || statuses.values.allSatisfy(\.successful) }
    var deadline: Date
    public internal(set) var statuses: [BrowserSyncSource: BrowserSyncStatus]

    mutating func expireIfNeeded() {
        if Date() >= deadline {
            expired = true
            statuses = statuses.mapValues { $0 == .pending ? (tickets.isEmpty ? .extensionRequired : .retry) : $0 }
        }
    }
}
