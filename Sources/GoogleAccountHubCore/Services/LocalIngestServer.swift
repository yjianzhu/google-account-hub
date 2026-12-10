import Foundation
import GRDB
import Network
import os

public struct LocalIngestEvent: Sendable, Equatable {
    public let pageType: IngestPageType
    public let result: BrowserIngestionResult
}

/// Zero-registration localhost-only ingest receiver (`127.0.0.1:47821`) for the Chrome MV3 companion extension.
/// Security guarantees:
/// - Bound strictly to IPv4 `127.0.0.1`
/// - Requires custom header `X-GAHub-Client: chrome-mv3-jobs-v1`
/// - Rejects all `OPTIONS` CORS preflights and any `Origin` that does not start with `chrome-extension://`
///   (blocks arbitrary websites from calling localhost via CSRF)
/// - Never exposes any OAuth tokens or secrets.
public final class LocalIngestServer: Sendable {
    public static let defaultPort: UInt16 = 47821
    public static let requiredClientHeader = "chrome-mv3-jobs-v1"

    private struct State: Sendable {
        var listener: NWListener?
        var activePort: UInt16 = 0

        var lastExtensionHeartbeatAt: Date?
        var onIngested: (@Sendable (LocalIngestEvent) -> Void)?
        var onExtensionHeartbeat: (@Sendable () -> Void)?
        var onError: (@Sendable (String) -> Void)?
    }

    // Accessed only on the receiver queue, including validation and database writes.
    private let jobs = OSAllocatedUnfairLock(initialState: [UUID: BrowserSyncJob]())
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

    public func beginJob(id: UUID, accountID: String, email: String, sources: [BrowserSyncSource]) {
        queue.sync {
            jobs.withLock { jobs in
                jobs = jobs.filter { $0.value.accountID != accountID }
                jobs[id] = BrowserSyncJob(id: id, accountID: accountID, email: email.lowercased(),
                    deadline: Date().addingTimeInterval(20),
                    statuses: Dictionary(uniqueKeysWithValues: sources.map { ($0, .pending) }))
            }
        }
    }

    public func job(_ id: UUID) -> BrowserSyncJob? {
        jobs.withLock { jobs in
            jobs[id]?.expireIfNeeded()
            return jobs[id]
        }
    }

    public func cancelJob(_ id: UUID) {
        queue.sync { jobs.withLock { $0[id] = nil } }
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
                    let bodyData = acc[bodyStart..<min(acc.count, bodyStart + min(currentBodyCount, contentLength))]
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

        if method == "GET", path == "/sync" {
            let html = """
            <!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="referrer" content="no-referrer">
            <title>Google Account Hub</title><main><h1>Google Account Hub</h1>
            <p id="status">请在装有 Google Account Hub 扩展的 Chrome 中继续。Drive 容量会在 App 中独立同步。</p></main></html>
            """
            send(status: "200 OK", body: Data(html.utf8), type: "text/html; charset=utf-8", on: connection)
            return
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
        case ("POST", "/claim"), ("POST", "/result"):
            guard let key = headers["x-gahub-job"].flatMap(UUID.init(uuidString:)),
                  var job = job(key) else {
                sendJSON(status: "404 Not Found", payload: ["ok": false], on: connection)
                return
            }
            if path == "/claim" {
                let pending = BrowserSyncSource.allCases.filter { job.statuses[$0] == .pending }
                guard !job.claimed, !pending.isEmpty else {
                    sendJSON(status: "409 Conflict", payload: ["ok": false], on: connection)
                    return
                }
                job.claimed = true
                job.deadline = Date().addingTimeInterval(120)
                jobs.withLock { [job] in $0[key] = job }
                let pages = pending.compactMap { source -> [String: String]? in
                    guard let url = source.url(email: job.email) else { return nil }
                    return ["source": source.rawValue, "url": url.absoluteString]
                }
                sendJSON(status: "200 OK", payload: ["ok": true, "email": job.email, "pages": pages], on: connection)
            } else {
                handleResult(bodyData, job: job, on: connection)
            }
        case ("POST", "/manual"):
            handleManual(bodyData, on: connection)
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

        sendJSON(status: "200 OK", payload: ["ok": true, "knownEmails": emails], on: connection)
    }

    private struct Capture: Decodable {
        let source: BrowserSyncSource?
        let pageURL: URL?
        let detectedEmail: String?
        let blocks: [String]?
        let status: BrowserSyncStatus?
    }

    /// Each block is one visible product card, member row, or labeled field from this source.
    private func parse(_ capture: Capture, source: BrowserSyncSource, email: String) throws -> BrowserPageSnapshotPayload {
        guard let url = capture.pageURL, source.accepts(url),
              let blocks = capture.blocks, !blocks.isEmpty else { throw BrowserIngestionError.emptyPayload }
        var payload = BrowserPageSnapshotPayload(pageType: source.pageType, source: "browser_ext",
                                                 pageURL: url.absoluteString, detectedEmail: email)
        for block in blocks {
            let part = GooglePageTextParser.parse(rawText: block, pageTypeHint: source.pageType, detectedEmail: email)
            switch source {
            case .subscriptions, .play:
                guard let item = GooglePageTextParser.subscriptionCard(block, pageType: source.pageType) else {
                    throw BrowserIngestionError.emptyPayload
                }
                payload.subscriptions.append(item)
            case .family:
                guard part.familyMembers.count == 1 else { throw BrowserIngestionError.emptyPayload }
                payload.familyMembers += part.familyMembers
            case .storage:
                guard let data = part.storageBreakdown,
                      data.driveBytes != nil || data.gmailBytes != nil || data.photosBytes != nil
                else { throw BrowserIngestionError.emptyPayload }
                payload.storageBreakdown = data
            case .country:
                guard let country = part.paymentsCountry else { throw BrowserIngestionError.emptyPayload }
                payload.paymentsCountry = country
            }
        }
        return payload
    }

    private func handleResult(_ data: Data, job: BrowserSyncJob, on connection: NWConnection) {
        guard job.claimed, let capture = try? JSONDecoder().decode(Capture.self, from: data),
              let source = capture.source, let status = capture.status,
              job.statuses[source] == .pending else {
            sendJSON(status: "409 Conflict", payload: ["ok": false], on: connection)
            return
        }
        var outcome = status
        switch status {
        case .imported, .empty:
            guard let email = capture.detectedEmail?.lowercased(), email == job.email,
                  let url = capture.pageURL, source.accepts(url) else {
                jobs.withLock { $0[job.id]?.statuses[source] = .identity }
                sendJSON(status: "409 Conflict", payload: ["ok": false], on: connection)
                return
            }
            if status == .imported {
                do {
                    let payload = try parse(capture, source: source, email: email)
                    let result = try ingestionService.ingest(payload, explicitTargetAccountID: job.accountID,
                                                              postDistributedNotification: false)
                    notifyImported(result, type: source.pageType)
                } catch { outcome = .retry }
            } else if ![.subscriptions, .play, .family].contains(source) {
                outcome = .retry
            }
        case .retry, .verification, .identity: break
        default: outcome = .retry
        }
        jobs.withLock { [outcome] in $0[job.id]?.statuses[source] = outcome }
        sendJSON(status: "200 OK", payload: ["ok": true, "close": outcome.successful], on: connection)
    }

    private func notifyImported(_ result: BrowserIngestionResult, type: IngestPageType) {
        let callback = state.withLock { $0.onIngested }
        callback?(LocalIngestEvent(pageType: type, result: result))
    }

    private func handleManual(_ data: Data, on connection: NWConnection) {
        do {
            let capture = try JSONDecoder().decode(Capture.self, from: data)
            guard let source = capture.source, let email = capture.detectedEmail, !email.isEmpty
            else { throw BrowserIngestionError.missingAccountIdentity }
            let payload = try parse(capture, source: source, email: email)
            let result = try ingestionService.ingest(payload, postDistributedNotification: false)
            notifyImported(result, type: source.pageType)
            sendJSON(status: "200 OK", payload: ["ok": true, "summary": result.summaryText], on: connection)
        } catch {
            sendJSON(status: "400 Bad Request", payload: ["ok": false, "error": error.localizedDescription], on: connection)
        }
    }

    private func sendJSON(status: String, payload: [String: Any], on connection: NWConnection) {
        let bodyData = (try? JSONSerialization.data(withJSONObject: payload, options: [])) ?? Data("{}".utf8)
        send(status: status, body: bodyData, type: "application/json; charset=utf-8", on: connection)
    }

    private func send(status: String, body bodyData: Data, type: String, on connection: NWConnection) {
        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: \(type)\r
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
                return max(0, Int(val) ?? 0)
            }
        }
        return 0
    }
}
