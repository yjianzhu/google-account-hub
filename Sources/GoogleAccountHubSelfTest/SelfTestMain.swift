import Foundation
import GoogleAccountHubCore

private struct TestFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() {
        throw TestFailure(message: message)
    }
}

private func expectThrows<E: Error>(_ errorType: E.Type, _ message: String, _ block: () throws -> Void) throws {
    do {
        try block()
        throw TestFailure(message: "Expected \(errorType) to be thrown: \(message)")
    } catch is E {
        return
    }
}

@main
struct SelfTestMain {
    static func main() async {
        let tests: [(String, @Sendable () async throws -> Void)] = [
            ("PKCE RFC 7636 S256 & randomness", testPKCE),
            ("Authorization URL query parameters", testAuthURL),
            ("Google Desktop vs Web credentials JSON loader", testCredentialsLoader),
            ("OAuth callback state & error validation", testCallbackValidation),
            ("ID Token decoding & iss/aud/exp validation", testIDTokenValidation),
            ("Drive about.get decoding (full & missing limit)", testDriveDecoding),
            ("LoopbackOAuthServer ignores /favicon.ico & captures callback", testLoopbackServer),
            ("OfficialLinkRouter ?authuser=<email> & allowlist", testOfficialLinkRouter),
            ("Redaction masks sub & strips tokens from error text", testRedaction),
        ]

        var passed = 0
        var failed = 0

        print("Running \(tests.count) GoogleAccountHubCore Phase 0 tests...\n")
        for (name, fn) in tests {
            do {
                try await fn()
                print("  [PASS] \(name)")
                passed += 1
            } catch {
                print("  [FAIL] \(name): \(error)")
                failed += 1
            }
        }

        print("\nSummary: \(passed) passed, \(failed) failed.")
        if failed > 0 {
            exit(1)
        }
    }

    private static func testPKCE() throws {
        let bundle = try PKCEGenerator.generate()
        try expect(bundle.codeChallengeMethod == "S256", "codeChallengeMethod must be S256")
        try expect(bundle.codeVerifier.count >= 43 && bundle.codeVerifier.count <= 128, "verifier length within RFC 7636 bounds")
        try expect(!bundle.codeVerifier.contains("="), "verifier must omit base64 padding")
        try expect(!bundle.codeChallenge.contains("="), "challenge must omit base64 padding")
        try expect(bundle.codeChallenge == PKCEGenerator.codeChallenge(for: bundle.codeVerifier), "challenge matches verifier")

        // RFC 7636 Appendix B official test vector
        let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let expectedChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        try expect(PKCEGenerator.codeChallenge(for: rfcVerifier) == expectedChallenge, "RFC 7636 vector mismatch")

        let second = try PKCEGenerator.generate()
        try expect(bundle.state != second.state, "state must be unique per request")
        try expect(bundle.codeVerifier != second.codeVerifier, "verifier must be unique per request")
    }

    private static func testAuthURL() throws {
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
        try expect(items["client_id"] == "test-client.apps.googleusercontent.com", "client_id")
        try expect(items["redirect_uri"] == "http://127.0.0.1:54321/oauth/callback", "redirect_uri")
        try expect(items["response_type"] == "code", "response_type")
        try expect(items["access_type"] == "offline", "access_type=offline")
        try expect(items["prompt"] == "select_account consent", "prompt=select_account consent")
        try expect(items["code_challenge_method"] == "S256", "code_challenge_method=S256")
        try expect(items["code_challenge"] == pkce.codeChallenge, "code_challenge")
        try expect(items["state"] == pkce.state, "state")
        try expect(items["login_hint"] == "alice@gmail.com", "login_hint")
        try expect(items["scope"] == "openid email profile https://www.googleapis.com/auth/drive.appdata", "drive.appdata scope")
    }

    private static func testCredentialsLoader() throws {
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
        try expect(config.clientID == "12345.apps.googleusercontent.com", "installed client_id parsed")
        try expect(config.clientSecret == "GOCSPX-fake-secret", "installed client_secret parsed")

        let webJSON = """
        {
          "web": {
            "client_id": "99999.apps.googleusercontent.com",
            "client_secret": "GOCSPX-web-secret"
          }
        }
        """
        try Data(webJSON.utf8).write(to: webURL)
        try expectThrows(GoogleOAuthError.self, "web client JSON must be rejected") {
            _ = try GoogleOAuthConfig.loadFromGoogleCredentialsJSON(at: webURL)
        }
    }

    private static func testCallbackValidation() throws {
        let client = GoogleOAuthClient()
        let ok = LoopbackCallbackResult(code: "abc", state: "st1", error: nil, errorDescription: nil)
        let code = try client.validateCallback(ok, expectedState: "st1")
        try expect(code == "abc", "valid callback returns code")

        try expectThrows(GoogleOAuthError.self, "state mismatch must fail") {
            _ = try client.validateCallback(ok, expectedState: "other")
        }

        let denied = LoopbackCallbackResult(code: nil, state: "st1", error: "access_denied", errorDescription: "User cancelled")
        try expectThrows(GoogleOAuthError.self, "provider error must fail") {
            _ = try client.validateCallback(denied, expectedState: "st1")
        }
    }

    private static func testIDTokenValidation() throws {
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
        try expect(claims.sub == "109876543210987654321", "sub extracted")
        try expect(claims.email == "user@gmail.com", "email extracted")

        try expectThrows(GoogleOAuthError.self, "aud mismatch must fail") {
            _ = try GoogleIDTokenClaims.decodeAndValidate(idToken: jwt, expectedClientID: "wrong-client-id")
        }

        let expiredJWT = makeFakeJWT(payload: [
            "sub": "109876543210987654321",
            "iss": "https://accounts.google.com",
            "aud": "my-client-id",
            "exp": Date().addingTimeInterval(-3600).timeIntervalSince1970,
        ])
        try expectThrows(GoogleOAuthError.self, "expired ID token must fail") {
            _ = try GoogleIDTokenClaims.decodeAndValidate(idToken: expiredJWT, expectedClientID: "my-client-id")
        }
    }

    private static func testDriveDecoding() throws {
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
        try expect(normal.userEmail == "alice@gmail.com", "drive user email")
        try expect(normal.storageQuota.limitBytes == 2_199_023_255_552, "limit bytes")
        try expect(normal.storageQuota.usageBytes == 450_000_000_000, "usage bytes")
        try expect(normal.storageQuota.usageInDriveBytes == 350_000_000_000, "usageInDrive bytes")
        try expect(normal.storageQuota.usageInDriveTrashBytes == 10_000_000_000, "usageInDriveTrash bytes")
        try expect(normal.storageQuota.otherServicesBytes == 100_000_000_000, "otherServicesBytes derived")
        try expect(normal.storageQuota.usagePercent != nil, "usage percent computed")
        try expect(ByteFormatter.formatGoogleOne(21_990_232_555_520) == "20 TB", "20 TB Google One format")
        try expect(ByteFormatter.formatGoogleOne(32_985_348_833_280) == "30 TB", "30 TB Google One format")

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
        try expect(noLimit.storageQuota.limitBytes == nil, "missing limit must stay nil")
        try expect(noLimit.storageQuota.usageBytes == 104_857_600, "usage parsed")
        try expect(noLimit.storageQuota.usagePercent == nil, "missing limit must not produce fake percentage")
    }

    private static func testLoopbackServer() async throws {
        let server = LoopbackOAuthServer()
        let callbackURL = try await server.start(port: 0, callbackPath: "/oauth/callback")
        try expect(callbackURL.host == "127.0.0.1", "must bind strictly to 127.0.0.1")
        let port = callbackURL.port ?? 0
        try expect(port > 0, "OS must assign ephemeral port")

        let waitTask = Task {
            try await server.waitForCallback(timeout: .seconds(5))
        }

        // 1) Incidental /favicon.ico request must return 404 without terminating listener
        let faviconURL = URL(string: "http://127.0.0.1:\(port)/favicon.ico")!
        let (_, faviconResp) = try await URLSession.shared.data(from: faviconURL)
        try expect((faviconResp as? HTTPURLResponse)?.statusCode == 404, "/favicon.ico must return 404")

        // 2) Real callback hits /oauth/callback with code & state
        let realCallback = URL(string: "\(callbackURL.absoluteString)?state=state-xyz&code=auth-code-999")!
        let (_, okResp) = try await URLSession.shared.data(from: realCallback)
        try expect((okResp as? HTTPURLResponse)?.statusCode == 200, "valid callback must return 200")

        let result = try await waitTask.value
        try expect(result.code == "auth-code-999", "captured code")
        try expect(result.state == "state-xyz", "captured state")
        try expect(result.error == nil, "no error")
    }

    private static func testOfficialLinkRouter() throws {
        let url = OfficialLinkRouter.url(for: .payments, accountEmail: "alice+jp@gmail.com")
        try expect(url != nil, "payments URL generated")
        let components = URLComponents(url: url!, resolvingAgainstBaseURL: false)
        try expect(components?.host == "payments.google.com", "host is payments.google.com")
        try expect(
            components?.queryItems?.first(where: { $0.name == "authuser" })?.value == "alice+jp@gmail.com",
            "authuser query param preserved"
        )
    }

    private static func testRedaction() throws {
        try expect(Redaction.maskSub("109876543210987654321") == "1098…4321", "sub masked")
        try expect(Redaction.subFingerprint("sub-a") != Redaction.subFingerprint("sub-b"), "distinct fingerprints")

        let raw = #"{"access_token": "ya29.secret-abc", "refresh_token": "1//0g-secret", "error": "invalid_grant"}"#
        let sanitized = Redaction.sanitizeHTTPBody(raw)
        try expect(!sanitized.contains("ya29.secret-abc"), "access_token redacted")
        try expect(!sanitized.contains("1//0g-secret"), "refresh_token redacted")
        try expect(sanitized.contains("invalid_grant"), "safe error code preserved")
    }

    private static func makeFakeJWT(payload: [String: Any]) -> String {
        let headerData = try! JSONSerialization.data(withJSONObject: ["alg": "RS256", "typ": "JWT"])
        let payloadData = try! JSONSerialization.data(withJSONObject: payload)
        return "\(headerData.base64URLEncodedString()).\(payloadData.base64URLEncodedString()).fake-sig"
    }
}
