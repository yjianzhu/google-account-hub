import Foundation
import GRDB
import Network
import os

public struct ActiveSyncWindow: Codable, Sendable, Equatable {
    public let accountID: String
    public let expectedEmail: String
    public let autoCloseTabs: Bool
    public let startedAt: Date
    public let expiresAt: Date
    public var completedPages: [String]

    public var isActive: Bool {
        Date() < expiresAt
    }
}

public struct LocalIngestEvent: Sendable, Equatable {
    public let pageType: IngestPageType
    public let result: BrowserIngestionResult
}

/// Zero-registration localhost-only ingest receiver (`127.0.0.1:47821`) for the Chrome MV3 companion extension.
/// Security guarantees:
/// - Bound strictly to IPv4 `127.0.0.1`
/// - Requires custom header `X-GAHub-Client: chrome-mv3-extension`
/// - Rejects all `OPTIONS` CORS preflights and any `Origin` that does not start with `chrome-extension://`
///   (blocks arbitrary websites from calling localhost via CSRF)
/// - Never exposes any OAuth tokens or secrets.
public final class LocalIngestServer: Sendable {
    public static let defaultPort: UInt16 = 47821
    public static let requiredClientHeader = "chrome-mv3-extension"

    private struct State: Sendable {
        var listener: NWListener?
        var activePort: UInt16 = 0
        var activeSync: ActiveSyncWindow?
        var lastExtensionHeartbeatAt: Date?
        var onIngested: (@Sendable (LocalIngestEvent) -> Void)?
        var onExtensionHeartbeat: (@Sendable () -> Void)?
        var onError: (@Sendable (String) -> Void)?
    }

    private let db: DatabaseManager
    private let ingestionService: BrowserIngestionService
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "com.googleaccounthub.local.ingest")

    public init(db: DatabaseManager) {
        self.db = db
        self.ingestionService = BrowserIngestionService(db: db)
    }

    public var boundPort: UInt16 {
        state.withLock { $0.activePort }
    }

    public var lastExtensionHeartbeatAt: Date? {
        state.withLock { $0.lastExtensionHeartbeatAt }
    }

    public var currentSyncWindow: ActiveSyncWindow? {
        state.withLock { s in
            guard let win = s.activeSync, win.isActive else { return nil }
            return win
        }
    }

    public func setCallbacks(
        onIngested: (@Sendable (LocalIngestEvent) -> Void)?,
        onExtensionHeartbeat: (@Sendable () -> Void)? = nil,
        onError: (@Sendable (String) -> Void)? = nil
    ) {
        state.withLock { s in
            s.onIngested = onIngested
            s.onExtensionHeartbeat = onExtensionHeartbeat
            s.onError = onError
        }
    }

    /// Starts a timed auto-sync window so the Chrome extension knows to auto-extract and auto-close
    /// the temporary Google One / Subscriptions / Families tabs just opened by the App.
    public func beginSyncWindow(accountID: String, email: String, autoCloseTabs: Bool = true, durationSeconds: TimeInterval = 75) {
        let now = Date()
        let window = ActiveSyncWindow(
            accountID: accountID,
            expectedEmail: email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            autoCloseTabs: autoCloseTabs,
            startedAt: now,
            expiresAt: now.addingTimeInterval(durationSeconds),
            completedPages: []
        )
        state.withLock { $0.activeSync = window }
    }

    public func endSyncWindow() {
        state.withLock { $0.activeSync = nil }
    }

    public func start(port: UInt16 = defaultPort) async throws -> UInt16 {
        stop()

        let nwPort: NWEndpoint.Port
        if port == 0 {
            nwPort = .any
        } else if let explicit = NWEndpoint.Port(rawValue: port) {
            nwPort = explicit
        } else {
            throw LoopbackServerError.invalidPort
        }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)

        let listener: NWListener
        do {
            listener = try NWListener(using: params)
        } catch {
            throw LoopbackServerError.listenerFailed(error.localizedDescription)
        }

        return try await withCheckedThrowingContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)

            state.withLock { $0.listener = listener }

            listener.stateUpdateHandler = { [weak self] newState in
                guard let self else { return }
                switch newState {
                case .ready:
                    let actualPort = listener.port?.rawValue ?? 0
                    self.state.withLock { $0.activePort = actualPort }
                    let shouldResume = resumed.withLock { flag -> Bool in
                        if flag { return false }
                        flag = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(returning: actualPort)
                    }
                case .failed(let err):
                    let shouldResume = resumed.withLock { flag -> Bool in
                        if flag { return false }
                        flag = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(throwing: LoopbackServerError.listenerFailed(err.localizedDescription))
                    }
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }

            listener.start(queue: queue)
        }
    }

    public func stop() {
        let listener = state.withLock { s -> NWListener? in
            let l = s.listener
            s.listener = nil
            s.activePort = 0
            return l
        }
        listener?.cancel()
    }

    // MARK: - HTTP Connection Handling

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTP(on: connection, buffer: Data())
    }

    private func receiveHTTP(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }

            var acc = buffer
            if let data { acc.append(data) }

            let delim = Data("\r\n\r\n".utf8)
            if let headerEndRange = acc.range(of: delim) {
                let headerData = acc[..<headerEndRange.lowerBound]
                let bodyStart = headerEndRange.upperBound
                let contentLength = Self.parseContentLength(from: headerData)
                let currentBodyCount = acc.count - bodyStart

                if currentBodyCount >= contentLength || isComplete || acc.count > 2_000_000 {
                    let bodyData = acc[bodyStart..<min(acc.count, bodyStart + contentLength)]
                    self.routeRequest(headerData: Data(headerData), bodyData: Data(bodyData), on: connection)
                    return
                }
            } else if isComplete || acc.count > 32_768 {
                self.sendJSON(status: "400 Bad Request", payload: ["ok": false, "error": "Malformed HTTP request"], on: connection)
                return
            }

            self.receiveHTTP(on: connection, buffer: acc)
        }
    }

    private func routeRequest(headerData: Data, bodyData: Data, on connection: NWConnection) {
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            sendJSON(status: "400 Bad Request", payload: ["ok": false, "error": "Invalid UTF-8 header"], on: connection)
            return
        }

        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendJSON(status: "400 Bad Request", payload: ["ok": false, "error": "Missing request line"], on: connection)
            return
        }

        let reqParts = requestLine.split(separator: " ")
        guard reqParts.count >= 2 else {
            sendJSON(status: "400 Bad Request", payload: ["ok": false, "error": "Bad request line"], on: connection)
            return
        }

        let method = String(reqParts[0]).uppercased()
        let rawPath = String(reqParts[1])
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath

        // Parse lowercase headers
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }

        // Strict CSRF & Origin firewall:
        // 1) Reject all browser CORS preflights so web pages cannot probe or bypass custom header requirement
        if method == "OPTIONS" {
            sendJSON(status: "403 Forbidden", payload: ["ok": false, "error": "CORS preflight rejected"], on: connection)
            return
        }

        // 2) Require custom extension header
        guard headers["x-gahub-client"] == Self.requiredClientHeader else {
            sendJSON(status: "403 Forbidden", payload: ["ok": false, "error": "Missing or invalid client header"], on: connection)
            return
        }

        // 3) If an Origin header is present, ONLY allow chrome-extension:// origins (block all http/https web origins)
        if let origin = headers["origin"], !origin.isEmpty {
            guard origin.lowercased().hasPrefix("chrome-extension://") else {
                sendJSON(status: "403 Forbidden", payload: ["ok": false, "error": "Web origins are not permitted"], on: connection)
                return
            }
        }

        // Record extension heartbeat
        let heartbeatCallback = state.withLock { s -> (@Sendable () -> Void)? in
            s.lastExtensionHeartbeatAt = Date()
            return s.onExtensionHeartbeat
        }
        heartbeatCallback?()

        switch (method, path) {
        case ("GET", "/ping"):
            handlePing(on: connection)
        case ("GET", "/sync-state"):
            handleSyncState(on: connection)
        case ("POST", "/ingest"):
            handleIngest(bodyData: bodyData, on: connection)
        default:
            sendJSON(status: "404 Not Found", payload: ["ok": false, "error": "Endpoint not found"], on: connection)
        }
    }

    private func handlePing(on connection: NWConnection) {
        let emails: [String] = (try? db.writer.read { db in
            try AccountRecord
                .filter(Column("is_demo") == false)
                .fetchAll(db)
                .map { $0.email.lowercased() }
                .filter { !$0.isEmpty }
        }) ?? []

        let syncWin = currentSyncWindow
        var payload: [String: Any] = [
            "ok": true,
            "version": "0.2.1",
            "knownEmails": emails,
            "syncActive": syncWin != nil,
        ]
        if let syncWin {
            payload["expectedEmail"] = syncWin.expectedEmail
            payload["autoCloseTabs"] = syncWin.autoCloseTabs
        }
        sendJSON(status: "200 OK", payload: payload, on: connection)
    }

    private func handleSyncState(on connection: NWConnection) {
        if let win = currentSyncWindow {
            sendJSON(status: "200 OK", payload: [
                "ok": true,
                "active": true,
                "expectedEmail": win.expectedEmail,
                "autoCloseTabs": win.autoCloseTabs,
                "completedPages": win.completedPages,
            ], on: connection)
        } else {
            sendJSON(status: "200 OK", payload: [
                "ok": true,
                "active": false,
            ], on: connection)
        }
    }

    private struct IngestBody: Decodable {
        let pageURL: String?
        let pageType: String?
        let detectedEmail: String?
        let rawText: String?
        let paymentsCountry: String?
        let playCountry: String?
    }

    private func handleIngest(bodyData: Data, on connection: NWConnection) {
        do {
            let body = try JSONDecoder().decode(IngestBody.self, from: bodyData)
            let pageType = body.pageType.flatMap(IngestPageType.init(rawValue:)) ?? .auto
            var parsed = GooglePageTextParser.parse(
                rawText: body.rawText ?? "",
                pageTypeHint: pageType,
                pageURL: body.pageURL,
                detectedEmail: body.detectedEmail,
                source: "browser_ext"
            )
            if let pc = body.paymentsCountry, !pc.isEmpty { parsed.paymentsCountry = pc }
            if let plc = body.playCountry, !plc.isEmpty { parsed.playCountry = plc }

            let result = try ingestionService.ingest(
                parsed,
                explicitTargetAccountID: nil,
                postDistributedNotification: false
            )

            let resolvedPageType = parsed.pageType
            let shouldAutoClose = state.withLock { s -> Bool in
                guard var win = s.activeSync, win.isActive else { return false }
                if win.expectedEmail == result.matchedEmail.lowercased() {
                    let key = resolvedPageType.rawValue
                    if !win.completedPages.contains(key) {
                        win.completedPages.append(key)
                    }
                    s.activeSync = win
                    return win.autoCloseTabs
                }
                return false
            }

            let onIngested = state.withLock { $0.onIngested }
            onIngested?(LocalIngestEvent(pageType: resolvedPageType, result: result))

            sendJSON(status: "200 OK", payload: [
                "ok": true,
                "summary": result.summaryText,
                "matchedEmail": result.matchedEmail,
                "autoCloseTab": shouldAutoClose,
                "subscriptionsUpserted": result.subscriptionsUpserted,
                "familyMembersUpserted": result.familyMembersUpserted,
                "updatedStorageBreakdown": result.updatedStorageBreakdown,
            ], on: connection)
        } catch {
            let onError = state.withLock { $0.onError }
            onError?(error.localizedDescription)
            sendJSON(status: "400 Bad Request", payload: [
                "ok": false,
                "error": error.localizedDescription,
                "autoCloseTab": false,
            ], on: connection)
        }
    }

    private func sendJSON(status: String, payload: [String: Any], on connection: NWConnection) {
        let bodyData = (try? JSONSerialization.data(withJSONObject: payload, options: [])) ?? Data("{}".utf8)
        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: application/json; charset=utf-8\r
        Content-Length: \(bodyData.count)\r
        Cache-Control: no-store\r
        Connection: close\r
        \r

        """
        var response = Data(header.utf8)
        response.append(bodyData)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func parseContentLength(from headerData: Data) -> Int {
        guard let text = String(data: headerData, encoding: .utf8) else { return 0 }
        for line in text.components(separatedBy: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let val = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                return Int(val) ?? 0
            }
        }
        return 0
    }
}
