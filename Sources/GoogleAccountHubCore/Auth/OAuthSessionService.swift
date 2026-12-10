import AppKit
import Foundation
import GRDB

public enum OAuthSessionError: Error, LocalizedError, Sendable {
    case clientNotConfigured
    case connectionNotFound
    case authRequired(String)
    case accountAlreadyExists(email: String)
    case authorizationAlreadyInProgress

    public var errorDescription: String? {
        switch self {
        case .clientNotConfigured:
            return "尚未配置 Google Desktop OAuth 客户端。请先在「设置」中导入 client_secret_*.json 文件。"
        case .connectionNotFound:
            return "该账号尚未建立 Google 授权连接，请先完成 OAuth 授权。"
        case .authRequired(let reason):
            return "授权已失效或被撤销（\(reason)），请重新授权该账号。"
        case .accountAlreadyExists(let email):
            return "浏览器中选择的 Google 账号（\(email)）已绑定到其他档案，已拒绝覆盖以防止串号。"
        case .authorizationAlreadyInProgress:
            return "当前已有正在进行的 OAuth 授权流程，请先完成或取消。"
        }
    }
}

public protocol AccessTokenProvider: Sendable {
    func validAccessToken(forAccountID accountID: String, provider: ConnectionProvider) async throws -> String
}

/// Manages interactive system-browser OAuth (PKCE + ephemeral loopback) and serialized token refresh.
public actor OAuthSessionService: AccessTokenProvider {
    /// Phase 0 verified default non-sensitive scope for Drive `about.get` storage quota.
    public static let defaultBaseScopes: [String] =
        GoogleOAuthClient.baseIdentityScopes + [GoogleDriveScope.file.rawValue]

    private let db: DatabaseManager
    private let vault: CredentialVault
    private let oauthClient: GoogleOAuthClient
    private var activeLoopbackServer: LoopbackOAuthServer?

    public init(
        db: DatabaseManager,
        vault: CredentialVault,
        oauthClient: GoogleOAuthClient = GoogleOAuthClient()
    ) {
        self.db = db
        self.vault = vault
        self.oauthClient = oauthClient
    }

    public func cancelOngoingAuthorization() {
        activeLoopbackServer?.stop()
        activeLoopbackServer = nil
    }

    /// Runs interactive OAuth via the system default browser (`prompt=select_account consent`, `access_type=offline`)
    /// using the Phase 0 verified `drive.file` Non-Sensitive scope.
    public func authorizeBaseAccount(
        targetAccountID: String? = nil,
        openInBrowser: Bool = true,
        syncJobID: UUID? = nil,
        onAuthURLReady: (@Sendable (URL) -> Void)? = nil
    ) async throws -> AccountRecord {
        guard activeLoopbackServer == nil else {
            throw OAuthSessionError.authorizationAlreadyInProgress
        }
        guard let config = try vault.loadOAuthClientConfig() else {
            throw OAuthSessionError.clientNotConfigured
        }

        let targetAccount: AccountRecord? = try await db.writer.read { db in
            guard let targetAccountID else { return nil }
            return try AccountRecord.fetchOne(db, key: targetAccountID)
        }

        let server = LoopbackOAuthServer(syncJobID: syncJobID)
        activeLoopbackServer = server
        defer {
            server.stop()
            activeLoopbackServer = nil
        }

        let redirectURI = try await server.start(port: 0, callbackPath: "/oauth/callback")
        let pkce = try PKCEGenerator.generate()
        let authURL = try oauthClient.buildAuthorizationURL(
            config: config,
            redirectURI: redirectURI,
            pkce: pkce,
            scopes: Self.defaultBaseScopes,
            loginHint: targetAccount?.email.isEmpty == false ? targetAccount?.email : nil
        )

        onAuthURLReady?(authURL)

        if openInBrowser {
            await MainActor.run {
                _ = NSWorkspace.shared.open(authURL)
            }
        }

        let callback = try await server.waitForCallback(timeout: .seconds(180))
        let code = try oauthClient.validateCallback(callback, expectedState: pkce.state)
        let tokenResponse = try await oauthClient.exchangeAuthorizationCode(
            config: config,
            code: code,
            redirectURI: redirectURI,
            codeVerifier: pkce.codeVerifier
        )

        let userInfo = try await oauthClient.verifyIdentity(
            config: config,
            tokenResponse: tokenResponse,
            expectedSub: targetAccount?.googleSub
        )

        return try persistAuthorizedAccount(
            targetAccount: targetAccount,
            userInfo: userInfo,
            tokenResponse: tokenResponse
        )
    }

    /// Persists verified OAuth identity & encrypted credentials with strict anti-mix-up `sub` protection.
    public func persistAuthorizedAccount(
        targetAccount: AccountRecord?,
        userInfo: GoogleUserInfo,
        tokenResponse: OAuthTokenResponse
    ) throws -> AccountRecord {
        let now = Date()
        let existingBySub: AccountRecord? = try db.writer.read { db in
            try AccountRecord.filter(Column("google_sub") == userInfo.sub).fetchOne(db)
        }

        if let target = targetAccount, let owner = existingBySub, owner.id != target.id {
            throw OAuthSessionError.accountAlreadyExists(email: userInfo.email ?? owner.email)
        }

        var account: AccountRecord
        if var target = targetAccount {
            target.googleSub = userInfo.sub
            if let email = userInfo.email, !email.isEmpty {
                target.email = email
            }
            if target.alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                target.alias = userInfo.name ?? userInfo.email ?? target.alias
            }
            target.isVerified = true
            target.status = "active"
            target.updatedAt = now
            account = target
        } else if var existing = existingBySub {
            if let email = userInfo.email, !email.isEmpty {
                existing.email = email
            }
            existing.isVerified = true
            existing.status = "active"
            existing.updatedAt = now
            account = existing
        } else {
            let email = userInfo.email ?? ""
            let defaultAlias = (userInfo.name?.isEmpty == false ? userInfo.name! : email.split(separator: "@").first.map(String.init)) ?? "Google 账号"
            account = AccountRecord(
                googleSub: userInfo.sub,
                email: email,
                alias: defaultAlias,
                isVerified: true,
                status: "active",
                createdAt: now,
                updatedAt: now
            )
        }

        let connectionID: String = try db.writer.write { db in
            try account.save(db)
            if var existingConn = try ConnectionRecord
                .filter(Column("account_id") == account.id && Column("provider") == ConnectionProvider.googleBase.rawValue)
                .fetchOne(db)
            {
                existingConn.status = .ok
                existingConn.lastErrorCode = nil
                existingConn.lastOkAt = now
                existingConn.updatedAt = now
                if !tokenResponse.grantedScopes.isEmpty {
                    let data = try JSONEncoder().encode(tokenResponse.grantedScopes)
                    existingConn.grantedScopesJSON = String(data: data, encoding: .utf8) ?? "[]"
                }
                try existingConn.save(db)
                return existingConn.id
            } else {
                let conn = ConnectionRecord(
                    accountID: account.id,
                    provider: .googleBase,
                    grantedScopes: tokenResponse.grantedScopes.isEmpty ? Self.defaultBaseScopes : tokenResponse.grantedScopes,
                    status: .ok,
                    lastErrorCode: nil,
                    lastOkAt: now,
                    updatedAt: now
                )
                try conn.save(db)
                return conn.id
            }
        }

        // Preserve previously stored refresh token if Google omits refresh_token on re-auth.
        let previousToken = try? vault.loadToken(forConnectionID: connectionID)
        let mergedRefresh = tokenResponse.refreshToken ?? previousToken?.refreshToken
        let storedToken = StoredOAuthToken(
            accessToken: tokenResponse.accessToken,
            refreshToken: mergedRefresh,
            idToken: tokenResponse.idToken,
            grantedScopes: tokenResponse.grantedScopes.isEmpty ? Self.defaultBaseScopes : tokenResponse.grantedScopes,
            expiresAt: now.addingTimeInterval(TimeInterval(tokenResponse.expiresIn))
        )
        try vault.saveToken(storedToken, forConnectionID: connectionID)
        return account
    }

    public func validAccessToken(forAccountID accountID: String, provider: ConnectionProvider) async throws -> String {
        guard let connection = try await db.writer.read({ db in
            try ConnectionRecord
                .filter(Column("account_id") == accountID && Column("provider") == provider.rawValue)
                .fetchOne(db)
        }) else {
            throw OAuthSessionError.connectionNotFound
        }

        guard let stored = try vault.loadToken(forConnectionID: connection.id) else {
            try markAuthRequired(connectionID: connection.id, errorCode: "missing_credential")
            throw OAuthSessionError.authRequired("本地凭证缺失")
        }

        if stored.expiresAt > Date().addingTimeInterval(120) {
            return stored.accessToken
        }

        guard let refreshToken = stored.refreshToken, !refreshToken.isEmpty else {
            try markAuthRequired(connectionID: connection.id, errorCode: "missing_refresh_token")
            throw OAuthSessionError.authRequired("缺少 Refresh Token")
        }
        guard let config = try vault.loadOAuthClientConfig() else {
            throw OAuthSessionError.clientNotConfigured
        }

        do {
            let refreshed = try await oauthClient.refreshAccessToken(config: config, refreshToken: refreshToken)
            let updated = StoredOAuthToken(
                accessToken: refreshed.accessToken,
                refreshToken: refreshed.refreshToken ?? refreshToken,
                idToken: refreshed.idToken ?? stored.idToken,
                grantedScopes: refreshed.grantedScopes.isEmpty ? stored.grantedScopes : refreshed.grantedScopes,
                expiresAt: Date().addingTimeInterval(TimeInterval(refreshed.expiresIn))
            )
            try vault.saveToken(updated, forConnectionID: connection.id)
            try await db.writer.write { db in
                if var conn = try ConnectionRecord.fetchOne(db, key: connection.id) {
                    conn.status = .ok
                    conn.lastErrorCode = nil
                    conn.updatedAt = Date()
                    try conn.save(db)
                }
            }
            return updated.accessToken
        } catch let error as GoogleOAuthError {
            if case .httpError(let statusCode, let body) = error, statusCode == 400 || statusCode == 401 {
                let code = body.contains("invalid_grant") ? "invalid_grant" : "oauth_refresh_\(statusCode)"
                try markAuthRequired(connectionID: connection.id, errorCode: code)
                throw OAuthSessionError.authRequired(code)
            }
            throw error
        }
    }

    public func disconnect(accountID: String, provider: ConnectionProvider, revokeRemote: Bool) async throws {
        guard let connection = try await db.writer.read({ db in
            try ConnectionRecord
                .filter(Column("account_id") == accountID && Column("provider") == provider.rawValue)
                .fetchOne(db)
        }) else {
            return
        }

        if revokeRemote,
           let config = try? vault.loadOAuthClientConfig(),
           let stored = try? vault.loadToken(forConnectionID: connection.id)
        {
            let tokenToRevoke = stored.refreshToken ?? stored.accessToken
            try? await oauthClient.revokeToken(config: config, token: tokenToRevoke)
        }

        try vault.deleteToken(forConnectionID: connection.id)
        try await db.writer.write { db in
            if var conn = try ConnectionRecord.fetchOne(db, key: connection.id) {
                conn.status = .notConfigured
                conn.lastErrorCode = "disconnected"
                conn.updatedAt = Date()
                try conn.save(db)
            }
        }
    }

    private func markAuthRequired(connectionID: String, errorCode: String) throws {
        try db.writer.write { db in
            if var conn = try ConnectionRecord.fetchOne(db, key: connectionID) {
                conn.status = .authRequired
                conn.lastErrorCode = errorCode
                conn.updatedAt = Date()
                try conn.save(db)
            }
        }
    }
}
