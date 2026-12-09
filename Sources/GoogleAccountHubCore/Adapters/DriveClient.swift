import Foundation

public struct DriveStorageQuota: Codable, Sendable, Equatable {
    /// Total storage limit in bytes. `nil` means Google did not return a fixed numeric cap (not zero, not assumed unlimited).
    public let limitBytes: Int64?
    public let usageBytes: Int64?
    public let usageInDriveBytes: Int64?
    public let usageInDriveTrashBytes: Int64?

    public init(
        limitBytes: Int64?,
        usageBytes: Int64?,
        usageInDriveBytes: Int64?,
        usageInDriveTrashBytes: Int64?
    ) {
        self.limitBytes = limitBytes
        self.usageBytes = usageBytes
        self.usageInDriveBytes = usageInDriveBytes
        self.usageInDriveTrashBytes = usageInDriveTrashBytes
    }

    /// Returns usage percentage only when both `usageBytes` and a positive `limitBytes` exist.
    public var usagePercent: Double? {
        guard let usage = usageBytes, let limit = limitBytes, limit > 0 else {
            return nil
        }
        return (Double(usage) / Double(limit)) * 100.0
    }

    /// Derived non-Drive Google storage usage (Gmail + Google Photos + other services) from official Drive API totals.
    public var otherServicesBytes: Int64? {
        guard let total = usageBytes, let drive = usageInDriveBytes else {
            return nil
        }
        return max(0, total - drive)
    }
}

public struct DriveAboutResult: Codable, Sendable, Equatable {
    public let userEmail: String?
    public let displayName: String?
    public let permissionID: String?
    public let storageQuota: DriveStorageQuota

    public init(
        userEmail: String?,
        displayName: String?,
        permissionID: String?,
        storageQuota: DriveStorageQuota
    ) {
        self.userEmail = userEmail
        self.displayName = displayName
        self.permissionID = permissionID
        self.storageQuota = storageQuota
    }
}

public enum DriveClientError: Error, LocalizedError, Sendable {
    case httpError(statusCode: Int, sanitizedBody: String)
    case missingStorageQuota

    public var errorDescription: String? {
        switch self {
        case .httpError(let statusCode, let sanitizedBody):
            return "Google Drive API HTTP \(statusCode): \(sanitizedBody)"
        case .missingStorageQuota:
            return "Google Drive API about.get response did not contain storageQuota."
        }
    }
}

public enum ByteFormatter {
    /// Formats bytes using decimal (SI, base 1000) units matching Google One display (GB / TB).
    public static func formatDecimal(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .decimal
        formatter.allowedUnits = [.useMB, .useGB, .useTB]
        formatter.includesUnit = true
        return formatter.string(fromByteCount: bytes)
    }

    /// Formats bytes using Google One's display convention (1024-base binary units labeled MB/GB/TB,
    /// e.g. 21,990,232,555,520 bytes -> "20 TB", 32,985,348,833,280 bytes -> "30 TB").
    public static func formatGoogleOne(_ bytes: Int64) -> String {
        let value = Double(bytes)
        let tb: Double = 1_099_511_627_776
        let gb: Double = 1_073_741_824
        let mb: Double = 1_048_576
        if value >= tb {
            let num = value / tb
            return num.truncatingRemainder(dividingBy: 1) < 0.005
                ? String(format: "%.0f TB", num)
                : String(format: "%.2f TB", num)
        } else if value >= gb {
            let num = value / gb
            return num.truncatingRemainder(dividingBy: 1) < 0.005
                ? String(format: "%.0f GB", num)
                : String(format: "%.2f GB", num)
        } else {
            return String(format: "%.2f MB", value / mb)
        }
    }

    /// Formats bytes using binary (IEC, base 1024) units (MiB / GiB / TiB).
    public static func formatBinary(_ bytes: Int64) -> String {
        let value = Double(bytes)
        let tib: Double = 1_099_511_627_776
        let gib: Double = 1_073_741_824
        let mib: Double = 1_048_576
        if value >= tib {
            return String(format: "%.2f TiB", value / tib)
        } else if value >= gib {
            return String(format: "%.2f GiB", value / gib)
        } else {
            return String(format: "%.2f MiB", value / mib)
        }
    }
}

public final class DriveClient: Sendable {
    private let session: URLSession
    private let aboutEndpoint: URL

    public init(
        session: URLSession = .shared,
        aboutEndpoint: URL = URL(string: "https://www.googleapis.com/drive/v3/about?fields=user(emailAddress,displayName,permissionId),storageQuota")!
    ) {
        self.session = session
        self.aboutEndpoint = aboutEndpoint
    }

    private struct RawAboutResponse: Decodable {
        struct RawUser: Decodable {
            let emailAddress: String?
            let displayName: String?
            let permissionId: String?
        }

        struct RawStorageQuota: Decodable {
            let limit: String?
            let usage: String?
            let usageInDrive: String?
            let usageInDriveTrash: String?
        }

        let user: RawUser?
        let storageQuota: RawStorageQuota?
    }

    public func fetchAbout(accessToken: String) async throws -> DriveAboutResult {
        var request = URLRequest(url: aboutEndpoint)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw DriveClientError.httpError(statusCode: 0, sanitizedBody: "Non-HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw DriveClientError.httpError(
                statusCode: http.statusCode,
                sanitizedBody: Redaction.sanitizeHTTPBody(body)
            )
        }

        return try Self.decodeAboutResponse(data)
    }

    public static func decodeAboutResponse(_ data: Data) throws -> DriveAboutResult {
        let raw = try JSONDecoder().decode(RawAboutResponse.self, from: data)
        guard let rawQuota = raw.storageQuota else {
            throw DriveClientError.missingStorageQuota
        }
        let quota = DriveStorageQuota(
            limitBytes: rawQuota.limit.flatMap(Int64.init),
            usageBytes: rawQuota.usage.flatMap(Int64.init),
            usageInDriveBytes: rawQuota.usageInDrive.flatMap(Int64.init),
            usageInDriveTrashBytes: rawQuota.usageInDriveTrash.flatMap(Int64.init)
        )
        return DriveAboutResult(
            userEmail: raw.user?.emailAddress,
            displayName: raw.user?.displayName,
            permissionID: raw.user?.permissionId,
            storageQuota: quota
        )
    }
}
