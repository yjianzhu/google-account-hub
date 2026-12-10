import Foundation
import Network
import os

public struct LoopbackCallbackResult: Sendable, Equatable {
    public let code: String?
    public let state: String?
    public let error: String?
    public let errorDescription: String?

    public init(
        code: String?,
        state: String?,
        error: String?,
        errorDescription: String?
    ) {
        self.code = code
        self.state = state
        self.error = error
        self.errorDescription = errorDescription
    }
}

public enum LoopbackServerError: Error, LocalizedError, Sendable {
    case invalidPort
    case listenerFailed(String)
    case timedOut
    case cancelled
    case malformedHTTPRequest

    public var errorDescription: String? {
        switch self {
        case .invalidPort:
            return "Invalid loopback port specified."
        case .listenerFailed(let message):
            return "Failed to bind 127.0.0.1 OAuth loopback listener: \(message)"
        case .timedOut:
            return "Timed out waiting for Google OAuth browser callback."
        case .cancelled:
            return "OAuth loopback listener was cancelled."
        case .malformedHTTPRequest:
            return "Received malformed HTTP request on loopback callback listener."
        }
    }
}

/// Ephemeral single-use OAuth 2.0 loopback listener bound strictly to 127.0.0.1.
public final class LoopbackOAuthServer: Sendable {
    private struct State: Sendable {
        var listener: NWListener?
        var callbackPath: String = "/oauth/callback"
        var readyContinuation: CheckedContinuation<URL, any Error>?
        var callbackContinuation: CheckedContinuation<LoopbackCallbackResult, any Error>?
        var bufferedResult: LoopbackCallbackResult?
        var isStopped: Bool = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "com.googleaccounthub.oauth.loopback")

    private let syncJobID: UUID?

    public init(syncJobID: UUID? = nil) { self.syncJobID = syncJobID }

    /// Starts listening on `127.0.0.1:<port>` (pass `0` for an OS-assigned ephemeral port)
    /// and returns the exact `redirect_uri` to pass to Google OAuth.
    public func start(port: UInt16 = 0, callbackPath: String = "/oauth/callback") async throws -> URL {
        let normalizedPath = callbackPath.hasPrefix("/") ? callbackPath : "/\(callbackPath)"
        let nwPort: NWEndpoint.Port
        if port == 0 {
            nwPort = .any
        } else if let explicit = NWEndpoint.Port(rawValue: port) {
            nwPort = explicit
        } else {
            throw LoopbackServerError.invalidPort
        }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: nwPort
        )

        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw LoopbackServerError.listenerFailed(error.localizedDescription)
        }

        return try await withCheckedThrowingContinuation { continuation in
            state.withLock { s in
                s.listener = listener
                s.callbackPath = normalizedPath
                s.readyContinuation = continuation
                s.isStopped = false
            }

            listener.stateUpdateHandler = { [weak self] newState in
                guard let self else { return }
                switch newState {
                case .ready:
                    let actualPort = listener.port?.rawValue ?? 0
                    var components = URLComponents()
                    components.scheme = "http"
                    components.host = "127.0.0.1"
                    components.port = Int(actualPort)
                    components.path = normalizedPath
                    if actualPort > 0, let url = components.url {
                        let readyCont = self.state.withLock { s -> CheckedContinuation<URL, any Error>? in
                            let cont = s.readyContinuation
                            s.readyContinuation = nil
                            return cont
                        }
                        readyCont?.resume(returning: url)
                    } else {
                        self.failAll(with: LoopbackServerError.listenerFailed("OS did not assign a valid port."))
                    }
                case .failed(let error):
                    self.failAll(with: LoopbackServerError.listenerFailed(error.localizedDescription))
                case .cancelled:
                    self.failAll(with: LoopbackServerError.cancelled)
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            listener.start(queue: queue)
        }
    }

    /// Waits for a single OAuth callback request on the configured path, then shuts down the listener.
    public func waitForCallback(timeout: Duration = .seconds(180)) async throws -> LoopbackCallbackResult {
        try await withThrowingTaskGroup(of: LoopbackCallbackResult.self) { group in
            group.addTask { [self] in
                try await withCheckedThrowingContinuation { continuation in
                    enum Action {
                        case resume(LoopbackCallbackResult)
                        case fail(any Error)
                        case wait
                    }
                    let action: Action = self.state.withLock { s in
                        if let buffered = s.bufferedResult {
                            s.bufferedResult = nil
                            return .resume(buffered)
                        }
                        if s.isStopped {
                            return .fail(LoopbackServerError.cancelled)
                        }
                        s.callbackContinuation = continuation
                        return .wait
                    }
                    switch action {
                    case .resume(let result):
                        continuation.resume(returning: result)
                    case .fail(let error):
                        continuation.resume(throwing: error)
                    case .wait:
                        break
                    }
                }
            }

            group.addTask { [self] in
                try await Task.sleep(for: timeout)
                self.failAll(with: LoopbackServerError.timedOut)
                throw LoopbackServerError.timedOut
            }

            defer {
                group.cancelAll()
                self.stop()
            }

            guard let result = try await group.next() else {
                throw LoopbackServerError.cancelled
            }
            return result
        }
    }

    public func stop() {
        let (listener, readyCont, callbackCont) = state.withLock {
            s -> (NWListener?, CheckedContinuation<URL, any Error>?, CheckedContinuation<LoopbackCallbackResult, any Error>?) in
            s.isStopped = true
            let l = s.listener
            s.listener = nil
            let r = s.readyContinuation
            s.readyContinuation = nil
            let c = s.callbackContinuation
            s.callbackContinuation = nil
            return (l, r, c)
        }
        listener?.cancel()
        readyCont?.resume(throwing: LoopbackServerError.cancelled)
        callbackCont?.resume(throwing: LoopbackServerError.cancelled)
    }

    private func failAll(with error: any Error) {
        let (listener, readyCont, callbackCont) = state.withLock {
            s -> (NWListener?, CheckedContinuation<URL, any Error>?, CheckedContinuation<LoopbackCallbackResult, any Error>?) in
            s.isStopped = true
            let l = s.listener
            s.listener = nil
            let r = s.readyContinuation
            s.readyContinuation = nil
            let c = s.callbackContinuation
            s.callbackContinuation = nil
            return (l, r, c)
        }
        listener?.cancel()
        readyCont?.resume(throwing: error)
        callbackCont?.resume(throwing: error)
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(on: connection, accumulated: Data())
    }

    private func receiveRequest(on connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }

            var buffer = accumulated
            if let data {
                buffer.append(data)
            }

            let headerDelimiter = Data("\r\n\r\n".utf8)
            let hasHeaderEnd = buffer.range(of: headerDelimiter) != nil
            if !hasHeaderEnd && !isComplete && buffer.count < 16_384 {
                self.receiveRequest(on: connection, accumulated: buffer)
                return
            }

            self.processRawHTTP(buffer, on: connection)
        }
    }

    private func processRawHTTP(_ data: Data, on connection: NWConnection) {
        guard
            let rawText = String(data: data, encoding: .utf8),
            let firstLine = rawText.split(separator: "\r\n", maxSplits: 1).first
        else {
            sendHTTPResponse(
                status: "400 Bad Request",
                body: "Bad Request",
                contentType: "text/plain; charset=utf-8",
                on: connection,
                thenCompleteWith: nil
            )
            return
        }

        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else {
            sendHTTPResponse(
                status: "405 Method Not Allowed",
                body: "Method Not Allowed",
                contentType: "text/plain; charset=utf-8",
                on: connection,
                thenCompleteWith: nil
            )
            return
        }

        let targetPathAndQuery = String(parts[1])
        let expectedPath = state.withLock { $0.callbackPath }

        guard let components = URLComponents(string: "http://127.0.0.1\(targetPathAndQuery)") else {
            sendHTTPResponse(
                status: "400 Bad Request",
                body: "Invalid callback URL",
                contentType: "text/plain; charset=utf-8",
                on: connection,
                thenCompleteWith: nil
            )
            return
        }

        // Ignore incidental browser requests such as /favicon.ico without terminating the listener.
        guard components.path == expectedPath else {
            sendHTTPResponse(
                status: "404 Not Found",
                body: "Not Found",
                contentType: "text/plain; charset=utf-8",
                on: connection,
                thenCompleteWith: nil
            )
            return
        }

        let queryItems = components.queryItems ?? []
        func queryValue(_ name: String) -> String? {
            queryItems.first(where: { $0.name == name })?.value
        }

        let result = LoopbackCallbackResult(
            code: queryValue("code"),
            state: queryValue("state"),
            error: queryValue("error"),
            errorDescription: queryValue("error_description")
        )

        let isSuccess = (result.error == nil && result.code != nil)
        let html = Self.renderCompletionHTML(isSuccess: isSuccess, error: result.error, syncJobID: syncJobID)
        sendHTTPResponse(
            status: isSuccess ? "200 OK" : "400 Bad Request",
            body: html,
            contentType: "text/html; charset=utf-8",
            on: connection,
            thenCompleteWith: result
        )
    }

    private func sendHTTPResponse(
        status: String,
        body: String,
        contentType: String,
        on connection: NWConnection,
        thenCompleteWith result: LoopbackCallbackResult?
    ) {
        let bodyData = Data(body.utf8)
        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: \(contentType)\r
        Content-Length: \(bodyData.count)\r
        Cache-Control: no-store\r
        Connection: close\r
        \r

        """
        var responseData = Data(header.utf8)
        responseData.append(bodyData)

        connection.send(content: responseData, completion: .contentProcessed { [weak self] _ in
            connection.cancel()
            guard let self, let result else { return }
            let callbackCont = self.state.withLock { s -> CheckedContinuation<LoopbackCallbackResult, any Error>? in
                if let cont = s.callbackContinuation {
                    s.callbackContinuation = nil
                    return cont
                }
                s.bufferedResult = result
                return nil
            }
            callbackCont?.resume(returning: result)
        })
    }

    private static func renderCompletionHTML(isSuccess: Bool, error: String?, syncJobID: UUID?) -> String {
        if isSuccess, let syncJobID {
            let url = "http://127.0.0.1:\(LocalIngestServer.defaultPort)/sync#\(syncJobID.uuidString)"
            return """
            <!doctype html><meta charset="utf-8"><meta name="referrer" content="no-referrer">
            <meta http-equiv="refresh" content="0;url=\(url)"><title>Google Account Hub</title>
            <a href="\(url)">继续同步账号</a>
            """
        }
        let title = isSuccess ? "授权已完成" : "授权未完成"
        let heading = isSuccess ? "Google 账号授权成功" : "Google 账号授权被取消或失败"
        let message: String
        if isSuccess {
            message = "请关闭此标签页，并返回终端或 Google Account Hub 查看验证结果。"
        } else {
            let safeErr = (error ?? "unknown_error")
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            message = "返回错误代码：<code>\(safeErr)</code>。请返回应用查看详情。"
        }
        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1" />
          <title>\(title) - Google Account Hub</title>
          <style>
            :root { color-scheme: light dark; }
            body {
              font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
              display: flex; align-items: center; justify-content: center;
              min-height: 100vh; margin: 0; padding: 24px;
              background: canvas; color: canvastext;
            }
            .card {
              max-width: 460px; padding: 28px 32px; border-radius: 14px;
              border: 1px solid color-mix(in srgb, canvastext 16%, transparent);
              text-align: center;
            }
            h1 { font-size: 20px; margin: 0 0 12px; }
            p { font-size: 14px; line-height: 1.6; opacity: 0.85; margin: 0; }
          </style>
        </head>
        <body>
          <div class="card">
            <h1>\(heading)</h1>
            <p>\(message)</p>
          </div>
        </body>
        </html>
        """
    }
}
