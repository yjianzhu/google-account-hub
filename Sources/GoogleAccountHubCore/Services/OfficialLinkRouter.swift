import Foundation

public enum GooglePortal: String, CaseIterable, Sendable {
    case account
    case googleOne
    case googleOneStorage
    case drive
    case payments
    case paymentSettings
    case playSubscriptions
    case families
    case gcpConsole

    public var displayName: String {
        switch self {
        case .account: return "Google Account"
        case .googleOne: return "Google One"
        case .googleOneStorage: return "Google One 存储"
        case .drive: return "Google Drive"
        case .paymentSettings: return "Google Payments 付款资料"
        case .payments: return "Google Payments 订阅"
        case .playSubscriptions: return "Google Play 订阅"
        case .families: return "Google Families"
        case .gcpConsole: return "GCP Console"
        }
    }

    public var baseURLString: String {
        switch self {
        case .account: return "https://myaccount.google.com/payments-and-subscriptions"
        case .googleOne: return "https://one.google.com/"
        case .googleOneStorage: return "https://one.google.com/storage"
        case .drive: return "https://drive.google.com/drive/my-drive"
        case .paymentSettings: return "https://payments.google.com/gp/w/home/settings"
        case .payments: return "https://payments.google.com/gp/w/home/subscriptionsandservices"
        case .playSubscriptions: return "https://play.google.com/store/account/subscriptions"
        case .families: return "https://families.google.com/families"
        case .gcpConsole: return "https://console.cloud.google.com/"
        }
    }
}

public enum OfficialLinkRouter {
    private static let allowedHosts: Set<String> = [
        "myaccount.google.com",
        "one.google.com",
        "drive.google.com",
        "payments.google.com",
        "play.google.com",
        "families.google.com",
        "console.cloud.google.com",
    ]

    /// Builds an official Google portal URL targeting a specific account inside a multi-login browser via `?authuser=<email>`.
    public static func url(for portal: GooglePortal, accountEmail: String?) -> URL? {
        guard var components = URLComponents(string: portal.baseURLString) else {
            return nil
        }
        guard let host = components.host?.lowercased(), allowedHosts.contains(host) else {
            return nil
        }
        if let email = accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
            var items = components.queryItems ?? []
            items.append(URLQueryItem(name: "authuser", value: email))
            components.queryItems = items
        }
        return components.url
    }
}
