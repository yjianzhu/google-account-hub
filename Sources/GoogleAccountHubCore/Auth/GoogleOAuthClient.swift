import Foundation

public enum GoogleDriveScope: String, CaseIterable, Sendable {
    case appdata = "https://www.googleapis.com/auth/drive.appdata"
    case file = "https://www.googleapis.com/auth/drive.file"
    case metadataReadonly = "https://www.googleapis.com/auth/drive.metadata.readonly"

    public var cliName: String {
        switch self {
        case .appdata: return "appdata"
        case .file: return "file"
        case .metadataReadonly: return "metadata-readonly"
        }
    }

    public var sensitivityTier: String {
        switch self {
        case .appdata, .file:
            return "Non-Sensitive"
        case .metadataReadonly:
            return "Restricted (NOT recommended for In-Production unverified personal apps)"
        }
    }

    public init?(cliName: String) {
        switch cliName.lowercased() {
        case "appdata":
            self = .appdata
        case "file":
            self = .file
        case "metadata-readonly", "metadata_readonly":
            self = .metadataReadonly
        default:
            return nil
        }
    }
}

public struct GoogleOAuthConfig: Sendable, Equatable, CustomDebugStringConvertible {
    public let clientID: String
    public let clientSecret: String?
    public let authEndpoint: URL
    public let tokenEndpoint: URL
    public let userInfoEndpoint: URL
    public let revokeEndpoint: URL

    public init(
        clientID: String,
        clientSecret: String? = nil,
        authEndpoint: URL = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
        tokenEndpoint: URL = URL(string: "https://oauth2.googleapis.com/token")!,
        userInfoEndpoint: URL = URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!,
        revokeEndpoint: URL = URL(string: "https://oauth2.googleapis.com/revoke")!
    ) {
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.authEndpoint = authEndpoint
        self.tokenEndpoint = tokenEndpoint
        self.userInfoEndpoint = userInfoEndpoint
        self.revokeEndpoint = revokeEndpoint
    }

    public var debugDescription: String {
        "GoogleOAuthConfig(clientID: \(clientID), hasClientSecret: \(clientSecret != nil))"
    }

    private struct InstalledJSONWrapper: Decodable {
        struct ClientBlock: Decodable {
            let clientID: String
            let clientSecret: String?

            enum CodingKeys: String, CodingKey {
                case clientID = "client_id"
                case clientSecret = "client_secret"
            }
        }
        let installed: ClientBlock?
        let web: ClientBlock?
    }

    /// Loads a Desktop OAuth client JSON file downloaded from Google Cloud Console.
    public static func loadFromGoogleCredentialsJSON(at url: URL) throws -> GoogleOAuthConfig {
        let data = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode(InstalledJSONWrapper.self, from: data)
        if let installed = decoded.installed {
            guard !installed.clientID.isEmpty else {
                throw GoogleOAuthError.invalidCredentialsFile("Missing client_id inside 'installed' block.")
            }
            return GoogleOAuthConfig(
                clientID: installed.clientID,
                clientSecret: installed.clientSecret
            )
        }
        if decoded.web != nil {
            throw GoogleOAuthError.invalidCredentialsFile(
                "Downloaded JSON is a 'web' OAuth client. Please create and download a 'Desktop app' ('installed') OAuth client instead."
            )
        }
        throw GoogleOAuthError.invalidCredentialsFile("JSON does not contain an 'installed' Desktop OAuth client block.")
    }
}

public struct OAuthTokenResponse: Codable, Sendable, CustomDebugStringConvertible {
    public let accessToken: String
    public let expiresIn: Int
    public let refreshToken: String?
    public let scope: String?
    public let tokenType: String
    public let idToken: String?

    public init(
        accessToken: String,
        expiresIn: Int,
        refreshToken: String?,
        scope: String?,
        tokenType: String,
        idToken: String?
    ) {
        self.accessToken = accessToken
        self.expiresIn = expiresIn
        self.refreshToken = refreshToken
        self.scope = scope
        self.tokenType = tokenType
        self.idToken = idToken
    }

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
        case scope
        case tokenType = "token_type"
        case idToken = "id_token"
    }

    public var debugDescription: String {
        "<REDACTED OAuthTokenResponse(tokenType: \(tokenType), expiresIn: \(expiresIn), hasRefreshToken: \(refreshToken != nil), hasIDToken: \(idToken != nil))>"
    }

    public var grantedScopes: [String] {
        (scope ?? "")
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }
}

public struct GoogleIDTokenClaims: Codable, Sendable, Equatable {
    public let sub: String
    public let email: String?
    public let emailVerified: Bool?
    public let name: String?
    public let iss: String
    public let aud: String
    public let exp: TimeInterval

    enum CodingKeys: String, CodingKey {
        case sub
        case email
        case emailVerified = "email_verified"
        case name
        case iss
        case aud
        case exp
    }

    public static func decodeAndValidate(
        idToken: String,
        expectedClientID: String,
        now: Date = Date()
    ) throws -> GoogleIDTokenClaims {
        let segments = idToken.split(separator: ".")
        guard segments.count == 3 else {
            throw GoogleOAuthError.invalidIDToken("JWT does not have 3 segments.")
        }
        guard let payloadData = Data(base64URLEncoded: String(segments[1])) else {
            throw GoogleOAuthError.invalidIDToken("JWT payload is not valid base64url.")
        }
        let claims: GoogleIDTokenClaims
        do {
            claims = try JSONDecoder().decode(GoogleIDTokenClaims.self, from: payloadData)
        } catch {
            throw GoogleOAuthError.invalidIDToken("Failed to decode JWT payload claims.")
        }

        let validIssuers: Set<String> = ["accounts.google.com", "https://accounts.google.com"]
        guard validIssuers.contains(claims.iss) else {
            throw GoogleOAuthError.invalidIDToken("Unexpected issuer '\(claims.iss)'.")
        }
        guard claims.aud == expectedClientID else {
            throw GoogleOAuthError.invalidIDToken("Audience claim does not match configured OAuth client_id.")
        }
        guard !claims.sub.isEmpty else {
            throw GoogleOAuthError.invalidIDToken("Empty 'sub' claim.")
        }
        guard Date(timeIntervalSince1970: claims.exp) > now.addingTimeInterval(-60) else {
            throw GoogleOAuthError.invalidIDToken("ID token has already expired.")
        }
        return claims
    }
}

public struct GoogleUserInfo: Codable, Sendable, Equatable {
    public let sub: String
    public let email: String?
    public let emailVerified: Bool?
    public let name: String?

    public init(
        sub: String,
        email: String?,
        emailVerified: Bool?,
        name: String?
    ) {
        self.sub = sub
        self.email = email
        self.emailVerified = emailVerified
        self.name = name
    }

    enum CodingKeys: String, CodingKey {
        case sub
        case email
        case emailVerified = "email_verified"
        case name
    }
}

public enum GoogleOAuthError: Error, LocalizedError, Sendable {
    case invalidCredentialsFile(String)
    case invalidAuthorizationURL
    case stateMismatch
    case missingAuthorizationCode
    case providerError(code: String, description: String?)
    case httpError(statusCode: Int, sanitizedBody: String)
    case invalidIDToken(String)
    case identityMismatch(expectedSub: String, actualSub: String)
    case userInfoMismatch

    public var errorDescription: String? {
        switch self {
        case .invalidCredentialsFile(let message):
            return "Invalid Google OAuth credentials file: \(message)"
        case .invalidAuthorizationURL:
            return "Failed to construct Google OAuth authorization URL."
        case .stateMismatch:
            return "OAuth state mismatch. Possible CSRF or stale callback; rejected."
        case .missingAuthorizationCode:
            return "Google OAuth callback did not contain an authorization code."
        case .providerError(let code, let description):
            if let description, !description.isEmpty {
                return "Google OAuth returned error '\(code)': \(description)"
            }
            return "Google OAuth returned error '\(code)'."
        case .httpError(let statusCode, let sanitizedBody):
            return "Google OAuth HTTP \(statusCode): \(sanitizedBody)"
        case .invalidIDToken(let reason):
            return "Invalid Google ID Token: \(reason)"
        case .identityMismatch(let expectedSub, let actualSub):
            return "Account mismatch detected! Expected sub \(Redaction.maskSub(expectedSub)), got \(Redaction.maskSub(actualSub)). Rejected to prevent cross-account contamination."
        case .userInfoMismatch:
            return "Google userinfo 'sub' did not match id_token 'sub'."
        }
    }
}

public final class GoogleOAuthClient: Sendable {
    public static let baseIdentityScopes = ["openid", "email", "profile"]

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func buildAuthorizationURL(
        config: GoogleOAuthConfig,
        redirectURI: URL,
        pkce: PKCEBundle,
        scopes: [String],
        loginHint: String? = nil,
        includeGrantedScopes: Bool = true
    ) throws -> URL {
        guard var components = URLComponents(url: config.authEndpoint, resolvingAgainstBaseURL: false) else {
            throw GoogleOAuthError.invalidAuthorizationURL
        }
        var items: [URLQueryItem] = [
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI.absoluteString),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: pkce.state),
            URLQueryItem(name: "code_challenge", value: pkce.codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: pkce.codeChallengeMethod),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "select_account consent"),
            URLQueryItem(name: "include_granted_scopes", value: includeGrantedScopes ? "true" : "false"),
        ]
        if let loginHint, !loginHint.isEmpty {
            items.append(URLQueryItem(name: "login_hint", value: loginHint))
        }
        components.queryItems = items
        guard let url = components.url else {
            throw GoogleOAuthError.invalidAuthorizationURL
        }
        return url
    }

    public func validateCallback(_ callback: LoopbackCallbackResult, expectedState: String) throws -> String {
        if let err = callback.error {
            throw GoogleOAuthError.providerError(code: err, description: callback.errorDescription)
        }
        guard callback.state == expectedState else {
            throw GoogleOAuthError.stateMismatch
        }
        guard let code = callback.code, !code.isEmpty else {
            throw GoogleOAuthError.missingAuthorizationCode
        }
        return code
    }

    public func exchangeAuthorizationCode(
        config: GoogleOAuthConfig,
        code: String,
        redirectURI: URL,
        codeVerifier: String
    ) async throws -> OAuthTokenResponse {
        var params: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("client_id", config.clientID),
            ("code", code),
            ("redirect_uri", redirectURI.absoluteString),
            ("code_verifier", codeVerifier),
        ]
        if let secret = config.clientSecret, !secret.isEmpty {
            params.append(("client_secret", secret))
        }
        return try await postTokenRequest(to: config.tokenEndpoint, formParameters: params)
    }

    public func refreshAccessToken(
        config: GoogleOAuthConfig,
        refreshToken: String
    ) async throws -> OAuthTokenResponse {
        var params: [(String, String)] = [
            ("grant_type", "refresh_token"),
            ("client_id", config.clientID),
            ("refresh_token", refreshToken),
        ]
        if let secret = config.clientSecret, !secret.isEmpty {
            params.append(("client_secret", secret))
        }
        return try await postTokenRequest(to: config.tokenEndpoint, formParameters: params)
    }

    /// Calls Google's TLS-authenticated OIDC userinfo endpoint to server-verify `sub` and `email`.
    public func fetchUserInfo(
        config: GoogleOAuthConfig,
        accessToken: String
    ) async throws -> GoogleUserInfo {
        var request = URLRequest(url: config.userInfoEndpoint)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GoogleOAuthError.httpError(statusCode: 0, sanitizedBody: "Non-HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw GoogleOAuthError.httpError(
                statusCode: http.statusCode,
                sanitizedBody: Redaction.sanitizeHTTPBody(body)
            )
        }
        return try JSONDecoder().decode(GoogleUserInfo.self, from: data)
    }

    /// Validates both `id_token` (if present) and TLS `userinfo`, enforcing optional `expectedSub`.
    public func verifyIdentity(
        config: GoogleOAuthConfig,
        tokenResponse: OAuthTokenResponse,
        expectedSub: String? = nil
    ) async throws -> GoogleUserInfo {
        let userInfo = try await fetchUserInfo(config: config, accessToken: tokenResponse.accessToken)
        if let idToken = tokenResponse.idToken {
            let claims = try GoogleIDTokenClaims.decodeAndValidate(
                idToken: idToken,
                expectedClientID: config.clientID
            )
            guard claims.sub == userInfo.sub else {
                throw GoogleOAuthError.userInfoMismatch
            }
        }
        if let expectedSub, expectedSub != userInfo.sub {
            throw GoogleOAuthError.identityMismatch(expectedSub: expectedSub, actualSub: userInfo.sub)
        }
        return userInfo
    }

    public func revokeToken(config: GoogleOAuthConfig, token: String) async throws {
        var request = URLRequest(url: config.revokeEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.encodeFormURLEncoded([("token", token)])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GoogleOAuthError.httpError(statusCode: 0, sanitizedBody: "Non-HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw GoogleOAuthError.httpError(
                statusCode: http.statusCode,
                sanitizedBody: Redaction.sanitizeHTTPBody(body)
            )
        }
    }

    private func postTokenRequest(
        to endpoint: URL,
        formParameters: [(String, String)]
    ) async throws -> OAuthTokenResponse {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Self.encodeFormURLEncoded(formParameters)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GoogleOAuthError.httpError(statusCode: 0, sanitizedBody: "Non-HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw GoogleOAuthError.httpError(
                statusCode: http.statusCode,
                sanitizedBody: Redaction.sanitizeHTTPBody(body)
            )
        }
        return try JSONDecoder().decode(OAuthTokenResponse.self, from: data)
    }

    private static func encodeFormURLEncoded(_ pairs: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let parts: [String] = pairs.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }
        let encoded: String = parts.joined(separator: "&")
        return Data(encoded.utf8)
    }
}
