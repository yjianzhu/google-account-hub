import CryptoKit
import Foundation
import GoogleAccountHubCore
import GRDB
import os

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

/// Configurable mock adapter for verifying SyncOrchestrator error isolation & last-good preservation.
private final class MockDriveAdapter: ServiceAdapter, Sendable {
    let providerKey = ConnectionProvider.googleBase.rawValue
    let metricKeyPrefix = "drive."
    private let nextResult = OSAllocatedUnfairLock<AdapterFetchResult?>(initialState: nil)

    func setNextResult(_ result: AdapterFetchResult) {
        nextResult.withLock { $0 = result }
    }

    func capabilities(for accountID: String) async -> AdapterCapabilities {
        AdapterCapabilities(isConfigured: true, supportsAutoSync: true)
    }

    func fetch(for accountID: String) async -> AdapterFetchResult {
        nextResult.withLock { $0 } ?? AdapterFetchResult(providerKey: providerKey, status: .unavailable)
    }
}

@main
struct SelfTestMain {
    static func main() async {
        let tests: [(String, @Sendable () async throws -> Void)] = [
            ("PKCE RFC 7636 S256 & randomness", testPKCE),
            ("Authorization URL query parameters (verified drive.file default)", testAuthURL),
            ("Google Desktop vs Web credentials JSON loader", testCredentialsLoader),
            ("OAuth callback state & error validation", testCallbackValidation),
            ("ID Token decoding & iss/aud/exp validation", testIDTokenValidation),
            ("Drive about.get decoding, otherServices & Google One 1024-base formatting", testDriveDecoding),
            ("LoopbackOAuthServer ignores /favicon.ico & captures callback", testLoopbackServer),
            ("OfficialLinkRouter ?authuser=<email> & allowlist", testOfficialLinkRouter),
            ("Redaction masks sub & strips tokens from error text", testRedaction),
            ("GRDB on-disk WAL mode, foreign keys & schema migration", testDatabaseWAL),
            ("CredentialVault AES-GCM envelope encryption (zero plaintext on disk)", testCredentialVaultEncryption),
            ("OAuthSessionService anti-mix-up rejects cross-account sub collision", testOAuthAntiMixUp),
            ("SyncOrchestrator preserves metric_latest last-good value on sync failure", testSyncPreservesLastGood),
            ("Dashboard deduplicates shared storage pools & keeps currencies separate", testDashboardDeduplicationAndCurrency),
            ("AlertEngine triggers rules & enforces 24h cooldown deduplication", testAlertEngineCooldown),
            ("ExportService sanitized JSON & CSV exclude all OAuth secrets", testSanitizedExportZeroSecrets),
            ("DemoFixtures load & clear leaves real accounts untouched", testDemoFixturesIsolation),
            ("GooglePageTextParser extracts bilingual subscriptions, region & renewal dates", testPageParserSubscriptionsAndRegion),
            ("GooglePageTextParser extracts Google Families manager, members & invited", testPageParserFamilies),
            ("GooglePageTextParser extracts exact Google One Drive/Gmail/Photos bytes", testPageParserGoogleOneBreakdown),
            ("BrowserIngestionService rejects missing/unknown email & upserts idempotently", testBrowserIngestionAntiMixUpAndUpsert),
            ("LocalIngestServer scopes page imports to a single account and job", testLocalIngestServerSecurityAndIngest),
        ]

        var passed = 0
        var failed = 0

        print("Running \(tests.count) GoogleAccountHubCore V0.1 tests...\n")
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

    // MARK: - Phase 0 Core Tests

    private static func testPKCE() throws {
        let bundle = try PKCEGenerator.generate()
        try expect(bundle.codeChallengeMethod == "S256", "codeChallengeMethod must be S256")
        try expect(bundle.codeVerifier.count >= 43 && bundle.codeVerifier.count <= 128, "verifier length within RFC 7636 bounds")
        try expect(!bundle.codeVerifier.contains("="), "verifier must omit base64 padding")
        try expect(!bundle.codeChallenge.contains("="), "challenge must omit base64 padding")
        try expect(bundle.codeChallenge == PKCEGenerator.codeChallenge(for: bundle.codeVerifier), "challenge matches verifier")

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
            scopes: OAuthSessionService.defaultBaseScopes,
            loginHint: "alice@gmail.com"
        )

        let items = Dictionary(
            uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
                .map { ($0.name, $0.value ?? "") }
        )
        try expect(items["client_id"] == "test-client.apps.googleusercontent.com", "client_id")
        try expect(items["access_type"] == "offline", "access_type=offline")
        try expect(items["prompt"] == "select_account consent", "prompt=select_account consent")
        try expect(items["code_challenge_method"] == "S256", "code_challenge_method=S256")
        try expect(items["login_hint"] == "alice@gmail.com", "login_hint")
        try expect(items["scope"] == "openid email profile https://www.googleapis.com/auth/drive.file", "verified drive.file scope")
    }

    private static func testCredentialsLoader() throws {
        let tmpDir = FileManager.default.temporaryDirectory
        let installedURL = tmpDir.appendingPathComponent("test_installed_\(UUID().uuidString).json")
        let webURL = tmpDir.appendingPathComponent("test_web_\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: installedURL)
            try? FileManager.default.removeItem(at: webURL)
        }

        let installedJSON = #"{"installed":{"client_id":"12345.apps.googleusercontent.com","client_secret":"GOCSPX-fake-secret"}}"#
        try Data(installedJSON.utf8).write(to: installedURL)
        let config = try GoogleOAuthConfig.loadFromGoogleCredentialsJSON(at: installedURL)
        try expect(config.clientID == "12345.apps.googleusercontent.com", "installed client_id parsed")
        try expect(config.clientSecret == "GOCSPX-fake-secret", "installed client_secret parsed")

        let webJSON = #"{"web":{"client_id":"99999.apps.googleusercontent.com","client_secret":"GOCSPX-web-secret"}}"#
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
            "limit": "21990232555520",
            "usage": "450000000000",
            "usageInDrive": "350000000000",
            "usageInDriveTrash": "10000000000"
          }
        }
        """
        let normal = try DriveClient.decodeAboutResponse(Data(normalJSON.utf8))
        try expect(normal.storageQuota.limitBytes == 21_990_232_555_520, "20 TB limit bytes")
        try expect(normal.storageQuota.otherServicesBytes == 100_000_000_000, "otherServices = usage - usageInDrive")
        try expect(ByteFormatter.formatGoogleOne(21_990_232_555_520) == "20 TB", "20 TB formatting matches Google One")
        try expect(ByteFormatter.formatGoogleOne(32_985_348_833_280) == "30 TB", "30 TB formatting matches Google One")

        let noLimitJSON = #"{"user":{"emailAddress":"org@example.com"},"storageQuota":{"usage":"104857600","usageInDrive":"104857600","usageInDriveTrash":"0"}}"#
        let noLimit = try DriveClient.decodeAboutResponse(Data(noLimitJSON.utf8))
        try expect(noLimit.storageQuota.limitBytes == nil, "missing limit must stay nil")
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

        let faviconURL = URL(string: "http://127.0.0.1:\(port)/favicon.ico")!
        let (_, faviconResp) = try await URLSession.shared.data(from: faviconURL)
        try expect((faviconResp as? HTTPURLResponse)?.statusCode == 404, "/favicon.ico must return 404")

        let realCallback = URL(string: "\(callbackURL.absoluteString)?state=state-xyz&code=auth-code-999")!
        let (completion, okResp) = try await URLSession.shared.data(from: realCallback)
        let page = String(decoding: completion, as: UTF8.self)
        try expect(!page.contains("http-equiv=\"refresh\"") && !page.contains("auth-code-999"), "authorization completes without a browser sync handoff")
        try expect((okResp as? HTTPURLResponse)?.statusCode == 200, "valid callback must return 200")

        let result = try await waitTask.value
        try expect(result.code == "auth-code-999", "captured code")
        try expect(result.state == "state-xyz", "captured state")
    }

    private static func testOfficialLinkRouter() throws {
        let url = OfficialLinkRouter.url(for: .payments, accountEmail: "alice+jp@gmail.com")
        try expect(url != nil, "payments URL generated")
        let components = URLComponents(url: url!, resolvingAgainstBaseURL: false)
        try expect(components?.host == "payments.google.com", "host is payments.google.com")
        try expect(components?.queryItems?.first(where: { $0.name == "authuser" })?.value == "alice+jp@gmail.com", "authuser param")
    }

    private static func testRedaction() throws {
        try expect(Redaction.maskSub("109876543210987654321") == "1098…4321", "sub masked")
        let raw = #"{"access_token": "ya29.secret-abc", "refresh_token": "1//0g-secret", "error": "invalid_grant"}"#
        let sanitized = Redaction.sanitizeHTTPBody(raw)
        try expect(!sanitized.contains("ya29.secret-abc"), "access_token redacted")
        try expect(!sanitized.contains("1//0g-secret"), "refresh_token redacted")
        try expect(sanitized.contains("invalid_grant"), "safe error code preserved")
    }

    // MARK: - V0.1 Persistence, Security, Sync & Domain Tests

    private static func testDatabaseWAL() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("gahub_test_\(UUID().uuidString)")
        let dbURL = tmpDir.appendingPathComponent("test.sqlite")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let db = try DatabaseManager.openOnDisk(at: dbURL)
        let (journalMode, fkEnabled) = try db.writer.read { db -> (String, Int) in
            let jm = try String.fetchOne(db, sql: "PRAGMA journal_mode") ?? ""
            let fk = try Int.fetchOne(db, sql: "PRAGMA foreign_keys") ?? 0
            return (jm.lowercased(), fk)
        }
        try expect(journalMode == "wal", "SQLite must run in WAL mode, got '\(journalMode)'")
        try expect(fkEnabled == 1, "SQLite foreign_keys must be enabled")
    }

    private static func testCredentialVaultEncryption() throws {
        let db = try DatabaseManager.openInMemory()
        let keyProvider = InMemoryMasterKeyProvider()
        let vault = CredentialVault(db: db, keyProvider: keyProvider)
        let manual = ManualEntryService(db: db)

        let acc = try manual.createManualAccount(alias: "Test", email: "test@gmail.com")
        let conn = ConnectionRecord(accountID: acc.id, provider: .googleBase, status: .ok)
        try db.writer.write { db in try conn.save(db) }

        let token = StoredOAuthToken(
            accessToken: "ya29.super-secret-token-value",
            refreshToken: "1//0g-super-secret-refresh",
            idToken: "fake.jwt.payload",
            grantedScopes: OAuthSessionService.defaultBaseScopes,
            expiresAt: Date().addingTimeInterval(3600)
        )
        try vault.saveToken(token, forConnectionID: conn.id)

        // Verify raw ciphertext in SQLite contains NO plaintext secret strings!
        let rawBlob: Data? = try db.writer.read { db in
            try Data.fetchOne(db, sql: "SELECT combined_ciphertext FROM encrypted_credentials WHERE connection_id = ?", arguments: [conn.id])
        }
        try expect(rawBlob != nil, "ciphertext row stored")
        let blobAsLossyString = String(decoding: rawBlob!, as: UTF8.self)
        try expect(!blobAsLossyString.contains("ya29.super-secret-token-value"), "accessToken must NOT appear in plaintext")
        try expect(!blobAsLossyString.contains("1//0g-super-secret-refresh"), "refreshToken must NOT appear in plaintext")

        // Round-trip decrypt with same key succeeds
        let loaded = try vault.loadToken(forConnectionID: conn.id)
        try expect(loaded == token, "decrypted token matches original")

        // Decrypt with a different master key MUST fail
        let wrongVault = CredentialVault(db: db, keyProvider: InMemoryMasterKeyProvider())
        try expectThrows(VaultError.self, "wrong master key must fail decryption") {
            _ = try wrongVault.loadToken(forConnectionID: conn.id)
        }
    }

    private static func testOAuthAntiMixUp() async throws {
        let db = try DatabaseManager.openInMemory()
        let vault = CredentialVault(db: db, keyProvider: InMemoryMasterKeyProvider())
        let oauth = OAuthSessionService(db: db, vault: vault)
        let manual = ManualEntryService(db: db)

        let tokenResp = OAuthTokenResponse(
            accessToken: "ya29.tok",
            expiresIn: 3600,
            refreshToken: "1//0g-ref",
            scope: OAuthSessionService.defaultBaseScopes.joined(separator: " "),
            tokenType: "Bearer",
            idToken: nil
        )

        // Bind Account A with sub-A
        let userA = GoogleUserInfo(sub: "sub-A-111111", email: "a@gmail.com", emailVerified: true, name: "User A")
        let accA = try await oauth.persistAuthorizedAccount(targetAccount: nil, userInfo: userA, tokenResponse: tokenResp)
        try expect(accA.googleSub == "sub-A-111111", "Account A bound to sub-A")

        // Create separate manual Account B, then try to bind sub-A onto Account B -> MUST REJECT!
        let accB = try manual.createManualAccount(alias: "Account B", email: "b@gmail.com")
        do {
            _ = try await oauth.persistAuthorizedAccount(targetAccount: accB, userInfo: userA, tokenResponse: tokenResp)
            throw TestFailure(message: "Expected accountAlreadyExists when binding sub-A onto Account B")
        } catch is OAuthSessionError {
            // Expected!
        }

        // Verify Account B was NOT contaminated
        let reloadedB = try await db.writer.read { db in try AccountRecord.fetchOne(db, key: accB.id) }
        try expect(reloadedB?.googleSub == nil, "Account B must remain untouched")
    }

    private static func testSyncPreservesLastGood() async throws {
        let db = try DatabaseManager.openInMemory()
        let manual = ManualEntryService(db: db)
        let acc = try manual.createManualAccount(alias: "Sync Test", email: "sync@gmail.com")
        try await db.writer.write { db in
            var verified = acc
            verified.googleSub = "sub-sync-001"
            verified.isVerified = true
            try verified.save(db)
            try ConnectionRecord(accountID: acc.id, provider: .googleBase, status: .ok).save(db)
        }

        let mockAdapter = MockDriveAdapter()
        let orchestrator = SyncOrchestrator(db: db, adapters: [mockAdapter])

        // 1) Successful sync writes quota
        let quota = DriveStorageQuota(limitBytes: 21_990_232_555_520, usageBytes: 500_000_000_000, usageInDriveBytes: 300_000_000_000, usageInDriveTrashBytes: 0)
        let quotaJSON = String(data: try JSONEncoder().encode(quota), encoding: .utf8)!
        mockAdapter.setNextResult(AdapterFetchResult(
            providerKey: ConnectionProvider.googleBase.rawValue,
            status: .ok,
            observations: [
                MetricObservation(
                    accountID: acc.id,
                    resourceType: "account",
                    resourceID: acc.id,
                    metricKey: MetricKey.driveStorageQuota,
                    valueJSON: quotaJSON,
                    unit: "bytes",
                    source: "drive_api",
                    status: .ok
                )
            ]
        ))

        let firstOutcomes = await orchestrator.syncAccount(acc.id)
        try expect(firstOutcomes.first?.status == .ok, "first sync succeeded")

        // 2) Second sync fails with rateLimited -> MUST keep lastOkValueJSON and mark stale!
        mockAdapter.setNextResult(AdapterFetchResult(
            providerKey: ConnectionProvider.googleBase.rawValue,
            status: .rateLimited,
            errorCode: "drive_http_429",
            errorMessage: "Rate limited"
        ))
        let secondOutcomes = await orchestrator.syncAccount(acc.id)
        try expect(secondOutcomes.first?.status == .rateLimited, "second sync reported rateLimited")

        let query = DashboardQueryService(db: db)
        let snapAfterFail = try query.fetchDashboardSnapshot()
        let row = try expectUnwrap(snapAfterFail.accountRows.first(where: { $0.id == acc.id }), "row exists")
        try expect(row.driveQuota == quota, "last-known-good quota MUST be preserved after failure")
        try expect(row.driveSyncStatus == .stale, "status must transition to stale when prior ok data exists")
        try expect(row.driveErrorCode == "drive_http_429", "error code preserved")
    }

    private static func testDashboardDeduplicationAndCurrency() throws {
        let db = try DatabaseManager.openInMemory()
        let manual = ManualEntryService(db: db)
        let tb: Int64 = 1_099_511_627_776
        let gb: Int64 = 1_073_741_824

        let acc1 = try manual.createManualAccount(alias: "Manager", email: "m@gmail.com")
        let acc2 = try manual.createManualAccount(alias: "Member", email: "f@gmail.com")
        let acc3 = try manual.createManualAccount(alias: "Solo", email: "s@gmail.com")

        // Acc1 & Acc2 share a 30 TB pool; Acc3 has independent 2 TB
        let pool = ResourcePoolRecord(ownerAccountID: acc1.id, sharingScope: .sharedPool, label: "Family 30TB", capacityBytes: 30 * tb)
        try manual.upsertResourcePool(pool)
        try manual.assignAccount(acc1.id, toStoragePoolID: pool.id)
        try manual.assignAccount(acc2.id, toStoragePoolID: pool.id)

        try manual.recordManualDriveStorage(accountID: acc1.id, quota: DriveStorageQuota(limitBytes: 30 * tb, usageBytes: 800 * gb, usageInDriveBytes: 600 * gb, usageInDriveTrashBytes: 0))
        try manual.recordManualDriveStorage(accountID: acc2.id, quota: DriveStorageQuota(limitBytes: 30 * tb, usageBytes: 800 * gb, usageInDriveBytes: 100 * gb, usageInDriveTrashBytes: 0))
        try manual.recordManualDriveStorage(accountID: acc3.id, quota: DriveStorageQuota(limitBytes: 2 * tb, usageBytes: 100 * gb, usageInDriveBytes: 50 * gb, usageInDriveTrashBytes: 0))

        // Add USD promo subscription + JPY monthly subscription
        let now = Date()
        try manual.upsertSubscription(SubscriptionRecord(
            payerAccountID: acc1.id,
            product: "Google AI Ultra",
            planName: "30 TB",
            billingCycle: .monthly,
            regularAmountMinor: 24_999,
            promoAmountMinor: 12_499,
            promoEndsAt: now.addingTimeInterval(86_400 * 10),
            currency: "USD"
        ))
        try manual.upsertSubscription(SubscriptionRecord(
            payerAccountID: acc3.id,
            product: "Google AI Pro",
            planName: "2 TB",
            billingCycle: .monthly,
            regularAmountMinor: 2_900,
            currency: "JPY"
        ))

        let snap = try DashboardQueryService(db: db).fetchDashboardSnapshot(asOf: now)
        try expect(snap.summary.distinctStoragePoolCount == 2, "2 distinct pools (shared + solo)")
        try expect(snap.summary.deduplicatedCapacityBytes == 32 * tb, "30 TB shared counted ONCE + 2 TB solo = 32 TB")
        try expect(snap.summary.deduplicatedUsedBytes == 900 * gb, "800 GB shared counted ONCE + 100 GB solo = 900 GB")

        try expect(snap.summary.currencyMonthlyTotals.count == 2, "USD and JPY kept strictly separate")
        let jpy = snap.summary.currencyMonthlyTotals.first(where: { $0.currency == "JPY" })
        let usd = snap.summary.currencyMonthlyTotals.first(where: { $0.currency == "USD" })
        try expect(jpy?.monthlyEquivalentMinor == 2_900, "JPY monthly sum")
        try expect(usd?.monthlyEquivalentMinor == 12_499, "USD uses active promo amount")
    }

    private static func testAlertEngineCooldown() async throws {
        let db = try DatabaseManager.openInMemory()
        let manual = ManualEntryService(db: db)
        let gb: Int64 = 1_073_741_824

        let acc = try manual.createManualAccount(alias: "Near Full", email: "full@gmail.com")
        try manual.recordManualDriveStorage(
            accountID: acc.id,
            quota: DriveStorageQuota(limitBytes: 100 * gb, usageBytes: 92 * gb, usageInDriveBytes: 80 * gb, usageInDriveTrashBytes: 0)
        )
        try manual.upsertSubscription(SubscriptionRecord(
            payerAccountID: acc.id,
            product: "Google One",
            planName: "100 GB",
            billingCycle: .monthly,
            regularAmountMinor: 199,
            currency: "USD",
            renewalAt: Date().addingTimeInterval(86_400 * 3)
        ))

        let engine = AlertEngine(db: db, defaultCooldownSeconds: 86_400, enableSystemNotifications: false)
        let firstRun = try await engine.evaluateAllRules()
        try expect(firstRun.count == 2, "first run creates storage >=90% and 3-day renewal alerts")

        let secondRun = try await engine.evaluateAllRules()
        try expect(secondRun.isEmpty, "second run within cooldown must NOT duplicate alerts")
    }

    private static func testSanitizedExportZeroSecrets() throws {
        let db = try DatabaseManager.openInMemory()
        let vault = CredentialVault(db: db, keyProvider: InMemoryMasterKeyProvider())
        let manual = ManualEntryService(db: db)

        try vault.saveOAuthClientConfig(GoogleOAuthConfig(clientID: "cid.apps.googleusercontent.com", clientSecret: "GOCSPX-TOP-SECRET"))
        let acc = try manual.createManualAccount(alias: "Export Acc", email: "export@gmail.com")
        let conn = ConnectionRecord(accountID: acc.id, provider: .googleBase, status: .ok)
        try db.writer.write { db in try conn.save(db) }
        try vault.saveToken(
            StoredOAuthToken(
                accessToken: "ya29.TOP-SECRET-ACCESS",
                refreshToken: "1//0g-TOP-SECRET-REFRESH",
                idToken: "jwt.TOP-SECRET-ID",
                grantedScopes: OAuthSessionService.defaultBaseScopes,
                expiresAt: Date().addingTimeInterval(3600)
            ),
            forConnectionID: conn.id
        )

        let exporter = ExportService(db: db)
        let jsonStr = String(decoding: try exporter.exportSanitizedJSON(), as: UTF8.self)
        let csvStr = try exporter.exportAccountsCSV()

        for forbidden in ["GOCSPX-TOP-SECRET", "ya29.TOP-SECRET-ACCESS", "1//0g-TOP-SECRET-REFRESH", "jwt.TOP-SECRET-ID"] {
            try expect(!jsonStr.contains(forbidden), "JSON export must NOT contain \(forbidden)")
            try expect(!csvStr.contains(forbidden), "CSV export must NOT contain \(forbidden)")
        }
        try expect(jsonStr.contains("export@gmail.com"), "JSON export preserves safe account data")
        try expect(csvStr.contains("Export Acc"), "CSV export preserves safe account alias")
    }

    private static func testDemoFixturesIsolation() throws {
        let db = try DatabaseManager.openInMemory()
        let manual = ManualEntryService(db: db)
        let realAcc = try manual.createManualAccount(alias: "Real Account", email: "real@gmail.com")

        try DemoFixtures.load(into: db)
        let withDemo = try DashboardQueryService(db: db).fetchDashboardSnapshot()
        try expect(withDemo.accountRows.count == 5, "1 real + 4 demo accounts")

        try DemoFixtures.clear(from: db)
        let afterClear = try DashboardQueryService(db: db).fetchDashboardSnapshot()
        try expect(afterClear.accountRows.count == 1, "only real account remains after clearing demo")
        try expect(afterClear.accountRows.first?.id == realAcc.id, "real account intact")
    }

    // MARK: - V0.2 Page Parser & Browser Ingestion Tests

    private static func testPageParserSubscriptionsAndRegion() throws {
        let sample = """
        Google 账号：Alice (alice@gmail.com)
        付款资料
        国家/地区
        美国
        订阅和服务
        Google AI Ultra
        30 TB 家庭方案
        US$249.99 / 每月
        下次扣款日期：2026年12月28日
        YouTube Premium
        个人方案
        ¥1,280 每月
        Dec 18, 2026
        """
        let parsed = GooglePageTextParser.parse(rawText: sample, pageTypeHint: .paymentsSubscriptions, source: "clipboard_parse")
        try expect(parsed.detectedEmail == "alice@gmail.com", "extracted header email")
        try expect(parsed.paymentsCountry == "美国", "extracted payments country")
        try expect(parsed.subscriptions.count == 2, "parsed 2 subscriptions, got \(parsed.subscriptions.count)")

        let ultra = try expectUnwrap(parsed.subscriptions.first(where: { $0.product == "Google AI Ultra" }), "ultra parsed")
        try expect(ultra.currency == "USD", "USD currency")
        try expect(ultra.regularAmountMinor == 24_999, "249.99 USD in minor units")
        try expect(ultra.billingCycle == .monthly, "monthly cycle")
        try expect(ultra.renewalAt != nil, "renewal date parsed")

        let yt = try expectUnwrap(parsed.subscriptions.first(where: { $0.product == "YouTube Premium" }), "yt parsed")
        try expect(yt.currency == "JPY", "JPY currency")
        try expect(yt.regularAmountMinor == 1_280, "1280 JPY minor units")
    }

    private static func testPageParserFamilies() throws {
        let sample = """
        你的家庭组
        Alice Zhang
        家庭组管理员
        alice@gmail.com
        Bob Li
        家庭成员
        bob@gmail.com
        Mom
        已发送邀请
        mom@gmail.com
        """
        let parsed = GooglePageTextParser.parse(rawText: sample, pageTypeHint: .families, source: "browser_ext")
        try expect(parsed.familyMembers.count == 3, "parsed 3 family members")
        let mgr = parsed.familyMembers.first(where: { $0.email == "alice@gmail.com" })
        let mem = parsed.familyMembers.first(where: { $0.email == "bob@gmail.com" })
        let inv = parsed.familyMembers.first(where: { $0.email == "mom@gmail.com" })
        try expect(mgr?.role == "manager", "manager role")
        try expect(mem?.role == "member", "member role")
        try expect(inv?.role == "invited" && inv?.status == "invited", "invited status")
    }

    private static func testPageParserGoogleOneBreakdown() throws {
        let sample = """
        存储空间详情
        已用 28.09 GB（共 20 TB）
        Google 云端硬盘
        473 MB
        Gmail
        12.50 GB
        Google 相册
        15.12 GB
        """
        let parsed = GooglePageTextParser.parse(rawText: sample, pageTypeHint: .googleOneStorage, source: "browser_ext")
        let bd = try expectUnwrap(parsed.storageBreakdown, "storage breakdown parsed")
        try expect(bd.totalLimitBytes == 20 * 1_099_511_627_776, "20 TB limit parsed")
        try expect(bd.driveBytes != nil && bd.driveBytes! > 400_000_000, "drive bytes parsed")
        try expect(bd.gmailBytes != nil && bd.gmailBytes! > 12_000_000_000, "gmail bytes parsed")
        try expect(bd.photosBytes != nil && bd.photosBytes! > 15_000_000_000, "photos bytes parsed")
    }

    private static func testBrowserIngestionAntiMixUpAndUpsert() throws {
        let db = try DatabaseManager.openInMemory()
        let manual = ManualEntryService(db: db)
        let ingest = BrowserIngestionService(db: db)

        let alice = try manual.createManualAccount(alias: "Alice", email: "alice@gmail.com")
        let bob = try manual.createManualAccount(alias: "Bob", email: "bob@gmail.com")

        // 1) Missing email MUST be rejected for automated browser extension ingest
        let missingIdentityPayload = BrowserPageSnapshotPayload(
            pageType: .paymentsSubscriptions,
            source: "browser_ext",
            detectedEmail: nil,
            paymentsCountry: "美国"
        )
        try expectThrows(BrowserIngestionError.self, "missing email must fail") {
            _ = try ingest.ingest(missingIdentityPayload, explicitTargetAccountID: nil, postDistributedNotification: false)
        }

        // 2) Unknown email MUST be rejected (anti-mix-up)
        let unknownPayload = BrowserPageSnapshotPayload(
            pageType: .paymentsSubscriptions,
            source: "browser_ext",
            detectedEmail: "stranger@gmail.com",
            paymentsCountry: "日本"
        )
        try expectThrows(BrowserIngestionError.self, "unknown email must fail") {
            _ = try ingest.ingest(unknownPayload, explicitTargetAccountID: nil, postDistributedNotification: false)
        }

        // 3) Valid email upserts subscription, country, family directory (linking Bob & keeping external Mom!) & breakdown
        let validPayload = BrowserPageSnapshotPayload(
            pageType: .auto,
            source: "browser_ext",
            detectedEmail: "ALICE@GMAIL.COM",
            paymentsCountry: "美国",
            subscriptions: [
                ParsedSubscriptionCandidate(product: "Google AI Ultra", planName: "30 TB", billingCycle: .monthly, regularAmountMinor: 24_999, currency: "USD"),
            ],
            familyGroupLabel: "Alice 家庭组",
            familyMembers: [
                ParsedFamilyMemberCandidate(name: "Alice", email: "alice@gmail.com", role: "manager"),
                ParsedFamilyMemberCandidate(name: "Bob", email: "bob@gmail.com", role: "member"),
                ParsedFamilyMemberCandidate(name: "Mom", email: "mom@gmail.com", role: "member"),
            ],
            storageBreakdown: GoogleOneStorageBreakdown(driveBytes: 500_000_000, gmailBytes: 12_000_000_000, photosBytes: 15_000_000_000)
        )

        let res1 = try ingest.ingest(validPayload, explicitTargetAccountID: nil, postDistributedNotification: false)
        try expect(res1.accountID == alice.id, "matched alice case-insensitively")
        try expect(res1.subscriptionsUpserted == 1, "1 sub upserted")
        try expect(res1.familyMembersUpserted == 3, "3 family members upserted")
        try expect(res1.updatedStorageBreakdown == true, "breakdown stored")

        // 4) Re-ingesting the same page is idempotent (still 1 subscription, still 3 directory members)
        _ = try ingest.ingest(validPayload, explicitTargetAccountID: nil, postDistributedNotification: false)

        let snap = try DashboardQueryService(db: db).fetchDashboardSnapshot()
        try expect(snap.subscriptions.count == 1, "idempotent subscription upsert (no duplicates)")
        try expect(snap.familyDirectoryMembers.count == 3, "3 family directory members incl. external Mom")
        let bobDir = snap.familyDirectoryMembers.first(where: { $0.memberEmail == "bob@gmail.com" })
        let momDir = snap.familyDirectoryMembers.first(where: { $0.memberEmail == "mom@gmail.com" })
        try expect(bobDir?.linkedAccountID == bob.id, "Bob auto-linked to Hub account")
        try expect(momDir?.linkedAccountID == nil, "External Mom preserved without polluting accounts table")
        try expect(snap.accountRows.count == 2, "accounts table still has only Alice & Bob")
        let aliceRow = snap.accountRows.first(where: { $0.id == alice.id })
        try expect(aliceRow?.account.paymentsCountry == "美国", "paymentsCountry updated")
        try expect(aliceRow?.googleOneBreakdown?.gmailBytes == 12_000_000_000, "exact gmail breakdown exposed")
    }

    private static func testLocalIngestServerSecurityAndIngest() async throws {
        let db = try DatabaseManager.openInMemory()
        let manual = ManualEntryService(db: db)
        let alice = try manual.createManualAccount(alias: "Alice", email: "alice@gmail.com")

        let server = LocalIngestServer(db: db)
        let port = try await server.start(port: 0)
        defer { server.stop() }
        try expect(port > 0, "ephemeral localhost port assigned")

        let base = "http://127.0.0.1:\(port)"

        // 1) Missing X-GAHub-Client header MUST return 403
        let noHeaderReq = URLRequest(url: URL(string: "\(base)/ping")!)
        let (_, noHeaderResp) = try await URLSession.shared.data(for: noHeaderReq)
        try expect((noHeaderResp as? HTTPURLResponse)?.statusCode == 403, "missing client header must be rejected")

        // 2) Malicious website Origin (https://evil.com) MUST return 403 even with header
        var evilOriginReq = URLRequest(url: URL(string: "\(base)/ping")!)
        evilOriginReq.setValue(LocalIngestServer.requiredClientHeader, forHTTPHeaderField: "X-GAHub-Client")
        evilOriginReq.setValue("https://evil.com", forHTTPHeaderField: "Origin")
        let (_, evilResp) = try await URLSession.shared.data(for: evilOriginReq)
        try expect((evilResp as? HTTPURLResponse)?.statusCode == 403, "web origin must be rejected")

        // 3) OPTIONS CORS preflight MUST return 403
        var optReq = URLRequest(url: URL(string: "\(base)/ingest")!)
        optReq.httpMethod = "OPTIONS"
        let (_, optResp) = try await URLSession.shared.data(for: optReq)
        try expect((optResp as? HTTPURLResponse)?.statusCode == 403, "OPTIONS preflight must be rejected")

        var foreign = URLRequest(url: URL(string: "\(base)/work")!)
        foreign.httpMethod = "POST"
        foreign.setValue(LocalIngestServer.requiredClientHeader, forHTTPHeaderField: "X-GAHub-Client")
        foreign.setValue("chrome-extension://unrelated", forHTTPHeaderField: "Origin")
        let (_, denied) = try await URLSession.shared.data(for: foreign)
        try expect((denied as? HTTPURLResponse)?.statusCode == 403, "only the bundled companion origin may poll")
        let id = UUID()
        server.beginJob(id: id, accountID: alice.id, email: alice.email, sources: [.family, .country, .play, .subscriptions, .storage])

        let profile = UUID()
        func post(_ path: String, job: UUID, _ body: [String: Any], profileID: UUID? = nil) async throws -> (Int, [String: Any]) {
            var request = URLRequest(url: URL(string: "\(base)/\(path)")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(LocalIngestServer.requiredClientHeader, forHTTPHeaderField: "X-GAHub-Client")
            request.setValue(LocalIngestServer.extensionOrigin, forHTTPHeaderField: "Origin")
            request.setValue((profileID ?? profile).uuidString, forHTTPHeaderField: "X-GAHub-Profile")
            request.setValue(job.uuidString, forHTTPHeaderField: "X-GAHub-Job")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await URLSession.shared.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:])
        }

        let first = try await post("work", job: id, [:])
        let work = try expectUnwrap((first.1["work"] as? [[String: Any]])?.first, "extension polls queued work")
        let ticket = try expectUnwrap((work["ticket"] as? String).flatMap(UUID.init(uuidString:)), "scoped ticket")
        try expect((work["pages"] as? [[String: String]])?.count == 5, "all sources scheduled")
        let repeated = try await post("work", job: id, [:])
        try expect((repeated.1["work"] as? [[String: Any]])?.isEmpty == true, "profile cannot duplicate a task")
        let second = try await post("work", job: id, [:], profileID: UUID())
        let secondWork = try expectUnwrap((second.1["work"] as? [[String: Any]])?.first, "second profile can contribute")
        let secondTicket = try expectUnwrap((secondWork["ticket"] as? String).flatMap(UUID.init(uuidString:)), "separate profile ticket")
        let family: [String: Any] = ["source": "family", "status": "imported", "pageURL": "https://families.google.com/families",
            "detectedEmail": alice.email, "blocks": ["Alice\n家庭组管理员\nalice@gmail.com", "Bob\n家庭成员\nbob@gmail.com"]]
        let result = try await post("result", job: ticket, family)
        try expect(result.1["imported"] as? Bool == true, "background family capture imported")
        let replay = try await post("result", job: ticket, family)
        try expect(replay.0 == 409, "duplicate ingest rejected")
        let wrongAccount = try await post("result", job: ticket, ["source": "country", "status": "imported",
            "detectedEmail": "bob@gmail.com", "pageURL": "https://payments.google.com/gp/w/home/settings", "blocks": ["国家/地区\n美国"]])
        try expect(wrongAccount.0 == 409 && server.job(id)?.statuses[.country] == .identity, "identity mismatch must not write")
        _ = try await post("result", job: ticket, ["source": "play", "status": "empty", "detectedEmail": alice.email,
            "pageURL": "https://play.google.com/store/account/subscriptions"])
        _ = try await post("result", job: ticket, ["source": "storage", "status": "retry"])
        _ = try await post("result", job: ticket, ["source": "subscriptions", "status": "imported", "detectedEmail": alice.email,
            "pageURL": "https://payments.google.com/gp/w/home/subscriptionsandservices",
            "blocks": ["Google AI Pro", "YouTube Premium\nUSD 12.99 monthly"]])
        try expect(server.job(id)?.statuses[.subscriptions] == .retry, "incomplete card cannot borrow next price")
        try expect(server.job(id)?.statuses[.play] == .empty && server.job(id)?.statuses[.storage] == .retry,
                   "confirmed empty is distinct from failed")
        _ = try await post("result", job: secondTicket, ["source": "country", "status": "imported",
            "detectedEmail": alice.email, "pageURL": "https://payments.google.com/gp/w/home/settings", "blocks": ["国家/地区\n美国"]])
        try expect(server.job(id)?.statuses[.country] == .imported, "a matching profile recovers an identity mismatch")
        let retry = UUID()
        server.beginJob(id: retry, accountID: alice.id, email: alice.email, sources: [.country])
        let next = try await post("work", job: retry, [:])
        let nextWork = (next.1["work"] as? [[String: Any]])?.first
        try expect((nextWork?["pages"] as? [[String: String]])?.map { $0["source"] } == ["country"], "retry only requested source")
        let stale = try await post("result", job: ticket, family)
        try expect(stale.0 == 404, "replaced job cannot write")
        let snap = try DashboardQueryService(db: db).fetchDashboardSnapshot()
        try expect(snap.familyDirectoryMembers.count == 2, "family directory persisted via LocalIngestServer")
    }

    private static func expectUnwrap<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw TestFailure(message: message) }
        return value
    }

    private static func makeFakeJWT(payload: [String: Any]) -> String {
        let headerData = try! JSONSerialization.data(withJSONObject: ["alg": "RS256", "typ": "JWT"])
        let payloadData = try! JSONSerialization.data(withJSONObject: payload)
        return "\(headerData.base64URLEncodedString()).\(payloadData.base64URLEncodedString()).fake-sig"
    }
}
