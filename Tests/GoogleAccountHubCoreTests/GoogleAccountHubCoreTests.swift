#if canImport(Testing)
import Foundation
import Testing
@testable import GoogleAccountHubCore

@Suite("GoogleAccountHub Phase 0 Core Tests")
struct GoogleAccountHubCoreTests {
    @Test("PKCE generates RFC 7636 S256 verifier, challenge and state")
    func testPKCEGeneration() throws {
        let bundle = try PKCEGenerator.generate()
        #expect(bundle.codeChallengeMethod == "S256")
        #expect(bundle.codeVerifier.count >= 43 && bundle.codeVerifier.count <= 128)
        #expect(!bundle.codeVerifier.contains("="))
        #expect(!bundle.codeVerifier.contains("+"))
        #expect(!bundle.codeVerifier.contains("/"))
        #expect(!bundle.codeChallenge.contains("="))
        #expect(bundle.codeChallenge == PKCEGenerator.codeChallenge(for: bundle.codeVerifier))

        // RFC 7636 Appendix B test vector
        let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let expectedChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        #expect(PKCEGenerator.codeChallenge(for: rfcVerifier) == expectedChallenge)

        let second = try PKCEGenerator.generate()
        #expect(bundle.state != second.state)
        #expect(bundle.codeVerifier != second.codeVerifier)
    }

    @Test("Authorization URL includes select_account consent, offline access, PKCE and drive.appdata")
    func testAuthorizationURLConstruction() throws {
        let client = GoogleOAuthClient()
        let config = GoogleOAuthConfig(clientID: "test-client.apps.googleusercontent.com", clientSecret: "secret-123")
        let pkce = try PKCEGenerator.generate()
        let redirect = URL(string: "http://127.0.0.1:54321/oauth/callback")!

        let url = try client.buildAuthorizationURL(
            config: config,
            redirectURI: redirect,
            pkce: pkce,
            scopes: GoogleOAuthClient.baseIdentityScopes + [GoogleDriveScope.appdata.rawValue],
            loginHint: "alice@gmail.com"
        )

        let items = Dictionary(
            uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
                .map { ($0.name, $0.value ?? "") }
        )
        #expect(items["client_id"] == "test-client.apps.googleusercontent.com")
        #expect(items["redirect_uri"] == "http://127.0.0.1:54321/oauth/callback")
        #expect(items["response_type"] == "code")
        #expect(items["access_type"] == "offline")
        #expect(items["prompt"] == "select_account consent")
        #expect(items["code_challenge_method"] == "S256")
        #expect(items["code_challenge"] == pkce.codeChallenge)
        #expect(items["state"] == pkce.state)
        #expect(items["login_hint"] == "alice@gmail.com")
        #expect(items["scope"] == "openid email profile https://www.googleapis.com/auth/drive.appdata")
    }

    @Test("Google credentials JSON loader accepts installed Desktop app and rejects web app")
    func testCredentialsJSONLoading() throws {
        let tmpDir = FileManager.default.temporaryDirectory
        let installedURL = tmpDir.appendingPathComponent("test_installed_\(UUID().uuidString).json")
        let webURL = tmpDir.appendingPathComponent("test_web_\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: installedURL)
            try? FileManager.default.removeItem(at: webURL)
        }

        let installedJSON = """
        {
          "installed": {
            "client_id": "12345.apps.googleusercontent.com",
            "client_secret": "GOCSPX-fake-secret"
          }
        }
        """
        try Data(installedJSON.utf8).write(to: installedURL)
        let config = try GoogleOAuthConfig.loadFromGoogleCredentialsJSON(at: installedURL)
        #expect(config.clientID == "12345.apps.googleusercontent.com")
        #expect(config.clientSecret == "GOCSPX-fake-secret")

        let webJSON = """
        {
          "web": {
            "client_id": "99999.apps.googleusercontent.com",
            "client_secret": "GOCSPX-web-secret"
          }
        }
        """
        try Data(webJSON.utf8).write(to: webURL)
        #expect(throws: GoogleOAuthError.self) {
            _ = try GoogleOAuthConfig.loadFromGoogleCredentialsJSON(at: webURL)
        }
    }

    @Test("ID Token decoding validates iss, aud, exp and extracts sub")
    func testIDTokenDecodingAndValidation() throws {
        let futureExp = Date().addingTimeInterval(3600).timeIntervalSince1970
        let jwt = makeFakeJWT(payload: [
            "sub": "109876543210987654321",
            "email": "user@gmail.com",
            "email_verified": true,
            "iss": "https://accounts.google.com",
            "aud": "my-client-id",
            "exp": futureExp,
        ])

        let claims = try GoogleIDTokenClaims.decodeAndValidate(idToken: jwt, expectedClientID: "my-client-id")
        #expect(claims.sub == "109876543210987654321")
        #expect(claims.email == "user@gmail.com")

        #expect(throws: GoogleOAuthError.self) {
            _ = try GoogleIDTokenClaims.decodeAndValidate(idToken: jwt, expectedClientID: "wrong-client-id")
        }
    }

    @Test("Drive about.get decoding handles normal quota and missing limit without faking 0%")
    func testDriveAboutDecoding() throws {
        let normalJSON = """
        {
          "user": {
            "emailAddress": "alice@gmail.com",
            "displayName": "Alice",
            "permissionId": "perm-123"
          },
          "storageQuota": {
            "limit": "2199023255552",
            "usage": "450000000000",
            "usageInDrive": "350000000000",
            "usageInDriveTrash": "10000000000"
          }
        }
        """
        let normal = try DriveClient.decodeAboutResponse(Data(normalJSON.utf8))
        #expect(normal.userEmail == "alice@gmail.com")
        #expect(normal.storageQuota.limitBytes == 2_199_023_255_552)
        #expect(normal.storageQuota.usageBytes == 450_000_000_000)
        #expect(normal.storageQuota.usageInDriveBytes == 350_000_000_000)
        #expect(normal.storageQuota.usageInDriveTrashBytes == 10_000_000_000)
        #expect(normal.storageQuota.usagePercent != nil)

        let noLimitJSON = """
        {
          "user": {
            "emailAddress": "org-user@example.com"
          },
          "storageQuota": {
            "usage": "104857600",
            "usageInDrive": "104857600",
            "usageInDriveTrash": "0"
          }
        }
        """
        let noLimit = try DriveClient.decodeAboutResponse(Data(noLimitJSON.utf8))
        #expect(noLimit.storageQuota.limitBytes == nil)
        #expect(noLimit.storageQuota.usageBytes == 104_857_600)
        #expect(noLimit.storageQuota.usagePercent == nil)
    }

    @Test("LoopbackOAuthServer ignores /favicon.ico and captures /oauth/callback code + state")
    func testLoopbackServerIgnoresFaviconAndCapturesCallback() async throws {
        let server = LoopbackOAuthServer()
        let callbackURL = try await server.start(port: 0, callbackPath: "/oauth/callback")
        #expect(callbackURL.host == "127.0.0.1")
        #expect((callbackURL.port ?? 0) > 0)

        let waitTask = Task {
            try await server.waitForCallback(timeout: .seconds(5))
        }

        // 1) Simulate browser requesting /favicon.ico first
        let faviconURL = URL(string: "http://127.0.0.1:\(callbackURL.port!)/favicon.ico")!
        let (_, faviconResp) = try await URLSession.shared.data(from: faviconURL)
        #expect((faviconResp as? HTTPURLResponse)?.statusCode == 404)

        // 2) Simulate Google redirect to /oauth/callback
        let realCallback = URL(string: "\(callbackURL.absoluteString)?state=state-xyz&code=auth-code-999")!
        let (_, okResp) = try await URLSession.shared.data(from: realCallback)
        #expect((okResp as? HTTPURLResponse)?.statusCode == 200)

        let result = try await waitTask.value
        #expect(result.code == "auth-code-999")
        #expect(result.state == "state-xyz")
        #expect(result.error == nil)
    }

    @Test("OfficialLinkRouter appends ?authuser=<email> to allowlisted portals")
    func testOfficialLinkRouter() {
        let url = OfficialLinkRouter.url(for: .payments, accountEmail: "alice+jp@gmail.com")
        #expect(url != nil)
        let components = URLComponents(url: url!, resolvingAgainstBaseURL: false)
        #expect(components?.host == "payments.google.com")
        #expect(components?.queryItems?.first(where: { $0.name == "authuser" })?.value == "alice+jp@gmail.com")
    }

    @Test("Redaction masks sub and strips sensitive token keys from HTTP error text")
    func testRedaction() {
        #expect(Redaction.maskSub("109876543210987654321") == "1098…4321")
        let raw = #"{"access_token": "ya29.secret-abc", "refresh_token": "1//0g-secret", "error": "invalid_grant"}"#
        let sanitized = Redaction.sanitizeHTTPBody(raw)
        #expect(!sanitized.contains("ya29.secret-abc"))
        #expect(!sanitized.contains("1//0g-secret"))
        #expect(sanitized.contains("invalid_grant"))
    }

    private func makeFakeJWT(payload: [String: Any]) -> String {
        let headerData = try! JSONSerialization.data(withJSONObject: ["alg": "RS256", "typ": "JWT"])
        let payloadData = try! JSONSerialization.data(withJSONObject: payload)
        return "\(headerData.base64URLEncodedString()).\(payloadData.base64URLEncodedString()).fake-sig"
    }
}
#endif
