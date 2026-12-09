import CryptoKit
import Foundation

public enum Redaction {
    /// Masks a Google `sub` identifier so logs remain human-comparable without dumping full raw IDs.
    public static func maskSub(_ sub: String) -> String {
        guard sub.count > 8 else {
            return String(repeating: "*", count: max(sub.count, 4))
        }
        let prefix = sub.prefix(4)
        let suffix = sub.suffix(4)
        return "\(prefix)…\(suffix)"
    }

    /// Short deterministic fingerprint (first 12 hex chars of SHA-256) for unambiguous identity comparison.
    public static func subFingerprint(_ sub: String) -> String {
        let digest = SHA256.hash(data: Data(sub.utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// Masks sensitive fields that might appear in raw OAuth / HTTP error payloads.
    public static func sanitizeHTTPBody(_ body: String, maxLength: Int = 400) -> String {
        let sensitiveKeys = [
            "access_token",
            "refresh_token",
            "id_token",
            "client_secret",
            "code",
            "authorization",
        ]
        var result = body
        for key in sensitiveKeys {
            let pattern = #"("\#(key)"\s*:\s*)"[^"]*""#
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(
                    in: result,
                    options: [],
                    range: range,
                    withTemplate: "$1\"<REDACTED>\""
                )
            }
        }
        if result.count > maxLength {
            return String(result.prefix(maxLength)) + "…(truncated)"
        }
        return result
    }
}
