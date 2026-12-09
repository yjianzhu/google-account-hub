import CryptoKit
import Foundation
import Security

public enum PKCEError: Error, LocalizedError, Sendable {
    case randomGenerationFailed(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .randomGenerationFailed(let status):
            return "Failed to generate cryptographically secure random bytes (OSStatus=\(status))."
        }
    }
}

public struct PKCEBundle: Sendable, Equatable {
    public let codeVerifier: String
    public let codeChallenge: String
    public let codeChallengeMethod: String
    public let state: String

    public init(
        codeVerifier: String,
        codeChallenge: String,
        codeChallengeMethod: String = "S256",
        state: String
    ) {
        self.codeVerifier = codeVerifier
        self.codeChallenge = codeChallenge
        self.codeChallengeMethod = codeChallengeMethod
        self.state = state
    }
}

public enum PKCEGenerator {
    /// Generates an RFC 7636 S256 PKCE bundle and high-entropy OAuth state parameter.
    public static func generate() throws -> PKCEBundle {
        let verifier = try randomBase64URLString(byteCount: 64)
        let challenge = codeChallenge(for: verifier)
        let state = try randomBase64URLString(byteCount: 32)
        return PKCEBundle(
            codeVerifier: verifier,
            codeChallenge: challenge,
            codeChallengeMethod: "S256",
            state: state
        )
    }

    public static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncodedString()
    }

    public static func randomBase64URLString(byteCount: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw PKCEError.randomGenerationFailed(status)
        }
        return Data(bytes).base64URLEncodedString()
    }
}

public extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLEncoded string: String) {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64.append(String(repeating: "=", count: 4 - remainder))
        }
        self.init(base64Encoded: base64)
    }
}
