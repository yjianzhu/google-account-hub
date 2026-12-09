import AppKit
import Foundation
import GoogleAccountHubCore

struct CLIOptions {
    var credentialsPath: String?
    var clientID: String?
    var clientSecret: String?
    var scope: GoogleDriveScope = .file
    var accountCount: Int = 1
    var loginHint: String?
    var expectedSub: String?
    var port: UInt16 = 0
    var autoOpenBrowser: Bool = true
    var testRefresh: Bool = true
    var revokeAfter: Bool = false
    var showHelp: Bool = false
}

struct AccountVerificationSummary {
    let index: Int
    let subMasked: String
    let subFingerprint: String
    let email: String
    let displayName: String?
    let driveUserEmail: String?
    let grantedScopes: [String]
    let refreshTokenReceived: Bool
    let refreshFlowVerified: Bool
    let quota: DriveStorageQuota
}

@main
struct Phase0CLI {
    static func main() async {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            let options = try parseArguments(args)
            if options.showHelp {
                printUsage()
                return
            }

            let config = try loadConfig(from: options)
            try await runVerification(config: config, options: options)
        } catch {
            fputs("\n[ERROR] \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    private static func parseArguments(_ args: [String]) throws -> CLIOptions {
        var opts = CLIOptions()
        var i = 0
        if let first = args.first, first == "verify" {
            i = 1
        }

        while i < args.count {
            let arg = args[i]
            switch arg {
            case "-h", "--help":
                opts.showHelp = true
                return opts
            case "--credentials":
                i += 1
                guard i < args.count else { throw CLIError.missingValue("--credentials") }
                opts.credentialsPath = args[i]
            case "--client-id":
                i += 1
                guard i < args.count else { throw CLIError.missingValue("--client-id") }
                opts.clientID = args[i]
            case "--client-secret":
                i += 1
                guard i < args.count else { throw CLIError.missingValue("--client-secret") }
                opts.clientSecret = args[i]
            case "--scope":
                i += 1
                guard i < args.count else { throw CLIError.missingValue("--scope") }
                guard let parsed = GoogleDriveScope(cliName: args[i]) else {
                    throw CLIError.invalidArgument("Unsupported --scope '\(args[i])'. Use: appdata, file, or metadata-readonly.")
                }
                opts.scope = parsed
            case "--accounts":
                i += 1
                guard i < args.count, let count = Int(args[i]), (1...10).contains(count) else {
                    throw CLIError.invalidArgument("--accounts must be an integer between 1 and 10.")
                }
                opts.accountCount = count
            case "--login-hint":
                i += 1
                guard i < args.count else { throw CLIError.missingValue("--login-hint") }
                opts.loginHint = args[i]
            case "--expected-sub":
                i += 1
                guard i < args.count else { throw CLIError.missingValue("--expected-sub") }
                opts.expectedSub = args[i]
            case "--port":
                i += 1
                guard i < args.count, let port = UInt16(args[i]) else {
                    throw CLIError.invalidArgument("--port must be an integer between 0 and 65535.")
                }
                opts.port = port
            case "--no-open":
                opts.autoOpenBrowser = false
            case "--skip-refresh":
                opts.testRefresh = false
            case "--revoke-after":
                opts.revokeAfter = true
            default:
                throw CLIError.invalidArgument("Unknown argument '\(arg)'. Run with --help for usage.")
            }
            i += 1
        }
        return opts
    }

    private static func loadConfig(from options: CLIOptions) throws -> GoogleOAuthConfig {
        let env = ProcessInfo.processInfo.environment
        if let credPath = options.credentialsPath ?? env["GAHUB_OAUTH_CREDENTIALS_PATH"] {
            let expanded = NSString(string: credPath).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded)
            return try GoogleOAuthConfig.loadFromGoogleCredentialsJSON(at: url)
        }
        if let clientID = options.clientID ?? env["GAHUB_CLIENT_ID"], !clientID.isEmpty {
            let secret = options.clientSecret ?? env["GAHUB_CLIENT_SECRET"]
            return GoogleOAuthConfig(clientID: clientID, clientSecret: secret)
        }
        throw CLIError.invalidArgument(
            "Missing OAuth credentials. Pass --credentials /path/to/client_secret.json (or set GAHUB_OAUTH_CREDENTIALS_PATH). See docs/oauth-setup.md."
        )
    }

    private static func runVerification(config: GoogleOAuthConfig, options: CLIOptions) async throws {
        let oauthClient = GoogleOAuthClient()
        let driveClient = DriveClient()
        let requestedScopes = GoogleOAuthClient.baseIdentityScopes + [options.scope.rawValue]

        print("============================================================")
        print("Google Account Hub — Phase 0 OAuth & Drive API Verification")
        print("============================================================")
        print("Drive Scope   : \(options.scope.rawValue)")
        print("Scope Tier    : \(options.scope.sensitivityTier)")
        print("Account Runs  : \(options.accountCount)")
        print("Test Refresh  : \(options.testRefresh ? "Enabled" : "Skipped")")
        print("Revoke After  : \(options.revokeAfter ? "Yes" : "No")")
        if options.scope == .metadataReadonly {
            print("[WARNING] drive.metadata.readonly is a RESTRICTED scope and will be blocked in unverified In-Production mode.")
        }
        print("")

        var summaries: [AccountVerificationSummary] = []

        for idx in 1...options.accountCount {
            if options.accountCount > 1 {
                print("------------------------------------------------------------")
                print("Account \(idx) of \(options.accountCount): Please choose Google Account #\(idx) in the browser.")
                print("------------------------------------------------------------")
            }

            let server = LoopbackOAuthServer()
            let redirectURI = try await server.start(port: options.port)
            let pkce = try PKCEGenerator.generate()
            let authURL = try oauthClient.buildAuthorizationURL(
                config: config,
                redirectURI: redirectURI,
                pkce: pkce,
                scopes: requestedScopes,
                loginHint: options.accountCount == 1 ? options.loginHint : nil
            )

            print("Loopback URI  : \(redirectURI.absoluteString)")
            print("Auth URL      : \(authURL.absoluteString)")

            if options.autoOpenBrowser {
                let opened = NSWorkspace.shared.open(authURL)
                if opened {
                    print("Opened system default browser. Waiting for callback (timeout 180s)...")
                } else {
                    print("Could not auto-open browser. Please open the Auth URL above manually.")
                }
            } else {
                print("Copy and open the Auth URL above in your browser. Waiting for callback (timeout 180s)...")
            }

            let callback = try await server.waitForCallback(timeout: .seconds(180))
            let code = try oauthClient.validateCallback(callback, expectedState: pkce.state)

            print("Callback received & state verified. Exchanging authorization code...")
            let tokenResponse = try await oauthClient.exchangeAuthorizationCode(
                config: config,
                code: code,
                redirectURI: redirectURI,
                codeVerifier: pkce.codeVerifier
            )

            let userInfo = try await oauthClient.verifyIdentity(
                config: config,
                tokenResponse: tokenResponse,
                expectedSub: options.expectedSub
            )

            var activeAccessToken = tokenResponse.accessToken
            var driveAbout = try await driveClient.fetchAbout(accessToken: activeAccessToken)

            var refreshVerified = false
            if options.testRefresh, let refreshToken = tokenResponse.refreshToken {
                print("Refresh token received! Verifying refresh_token -> new access_token -> Drive about.get...")
                let refreshed = try await oauthClient.refreshAccessToken(
                    config: config,
                    refreshToken: refreshToken
                )
                activeAccessToken = refreshed.accessToken
                driveAbout = try await driveClient.fetchAbout(accessToken: activeAccessToken)
                refreshVerified = true
            }

            if options.revokeAfter {
                let tokenToRevoke = tokenResponse.refreshToken ?? tokenResponse.accessToken
                try await oauthClient.revokeToken(config: config, token: tokenToRevoke)
                print("Test token revoked via Google OAuth revoke endpoint.")
            }

            let summary = AccountVerificationSummary(
                index: idx,
                subMasked: Redaction.maskSub(userInfo.sub),
                subFingerprint: Redaction.subFingerprint(userInfo.sub),
                email: userInfo.email ?? "<no-email>",
                displayName: userInfo.name ?? driveAbout.displayName,
                driveUserEmail: driveAbout.userEmail,
                grantedScopes: tokenResponse.grantedScopes,
                refreshTokenReceived: tokenResponse.refreshToken != nil,
                refreshFlowVerified: refreshVerified,
                quota: driveAbout.storageQuota
            )
            summaries.append(summary)
            printSummary(summary)
        }

        if summaries.count >= 2 {
            print("============================================================")
            print("Multi-Account Anti-Mix-Up Audit")
            print("============================================================")
            let uniqueSubs = Set(summaries.map(\.subFingerprint))
            let uniqueEmails = Set(summaries.map { $0.email.lowercased() })
            if uniqueSubs.count == summaries.count {
                print("PASS: All \(summaries.count) accounts returned distinct Google 'sub' identities.")
            } else {
                print("WARN: Duplicate Google 'sub' detected! Did you select the same account twice in the browser?")
            }
            if uniqueEmails.count == summaries.count {
                print("PASS: All \(summaries.count) accounts returned distinct email addresses.")
            }
        }
    }

    private static func printSummary(_ s: AccountVerificationSummary) {
        print("\n[Account #\(s.index) Sanitized Result]")
        print("  Email            : \(s.email)")
        print("  Drive User Email : \(s.driveUserEmail ?? "<none>")")
        if let driveEmail = s.driveUserEmail, driveEmail.lowercased() != s.email.lowercased() {
            print("  [WARNING] OIDC email and Drive user email differ!")
        }
        print("  Google sub       : \(s.subMasked) (sha256:\(s.subFingerprint))")
        print("  Display Name     : \(s.displayName ?? "<none>")")
        print("  Granted Scopes   : \(s.grantedScopes.joined(separator: ", "))")
        print("  Refresh Token    : \(s.refreshTokenReceived ? "YES (redacted)" : "NO — check prompt=consent & access_type=offline")")
        print("  Refresh Verified : \(s.refreshFlowVerified ? "YES" : "NO")")

        print("  Storage Quota    :")
        if let limit = s.quota.limitBytes {
            print("    limit          : \(limit) bytes (\(ByteFormatter.formatDecimal(limit)) / \(ByteFormatter.formatBinary(limit)))")
        } else {
            print("    limit          : <missing / no fixed numeric cap>")
        }
        if let usage = s.quota.usageBytes {
            print("    usage (total)  : \(usage) bytes (\(ByteFormatter.formatDecimal(usage)) / \(ByteFormatter.formatBinary(usage)))")
        } else {
            print("    usage (total)  : <missing>")
        }
        if let inDrive = s.quota.usageInDriveBytes {
            print("    usageInDrive   : \(inDrive) bytes (\(ByteFormatter.formatDecimal(inDrive)))")
        }
        if let trash = s.quota.usageInDriveTrashBytes {
            print("    usageInTrash   : \(trash) bytes (\(ByteFormatter.formatDecimal(trash)))")
        }
        if let pct = s.quota.usagePercent {
            print(String(format: "    usagePercent   : %.2f%%", pct))
        } else {
            print("    usagePercent   : <unavailable>")
        }

        if let oneURL = OfficialLinkRouter.url(for: .googleOne, accountEmail: s.email) {
            print("  Quick Jump Check : \(oneURL.absoluteString)")
        }
        print("")
    }

    private static func printUsage() {
        print("""
        gahub-phase0 — Phase 0 Google OAuth & Drive API Verification Tool

        USAGE:
          swift run gahub-phase0 verify --credentials <path/to/client_secret.json> [options]

        OPTIONS:
          --credentials <path>        Path to Desktop OAuth client JSON downloaded from GCP Console
                                      (or set env GAHUB_OAUTH_CREDENTIALS_PATH)
          --client-id <id>            OAuth Client ID (alternative to --credentials; env GAHUB_CLIENT_ID)
          --client-secret <secret>    OAuth Client Secret (optional; env GAHUB_CLIENT_SECRET)
          --scope <name>              Drive scope to test: file (default, Non-Sensitive, verified),
                                      appdata (Non-Sensitive; returns 403 on about.get),
                                      metadata-readonly (Restricted)
          --accounts <1..10>          Number of accounts to verify sequentially (default: 1; use 2 for Phase 0)
          --login-hint <email>        Optional email hint (applied when --accounts 1)
          --expected-sub <sub_id>     Optional expected Google sub to test anti-mix-up rejection
          --port <0..65535>           Loopback port on 127.0.0.1 (default: 0 = ephemeral OS port)
          --no-open                   Print Auth URL without auto-opening browser
          --skip-refresh              Skip testing refresh_token -> access_token flow
          --revoke-after              Revoke issued token after verification completes
          -h, --help                  Show this help text
        """)
    }
}

enum CLIError: Error, LocalizedError {
    case missingValue(String)
    case invalidArgument(String)

    var errorDescription: String? {
        switch self {
        case .missingValue(let flag):
            return "Missing value for option '\(flag)'."
        case .invalidArgument(let message):
            return message
        }
    }
}
