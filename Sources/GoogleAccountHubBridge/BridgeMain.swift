import Foundation
import GoogleAccountHubCore
import GRDB

private struct BridgeRequest: Decodable {
    let action: String
    let pageURL: String?
    let pageType: String?
    let detectedEmail: String?
    let rawText: String?
    let paymentsCountry: String?
    let playCountry: String?
}

private struct BridgeResponse: Encodable {
    let ok: Bool
    let version: String?
    let summary: String?
    let error: String?
    let matchedEmail: String?
    let knownEmails: [String]?
    let result: BrowserIngestionResult?
}

/// Chrome / Chromium Native Messaging host (`com.local.googleaccounthub.bridge`).
/// Communicates via 4-byte little-endian length-prefixed UTF-8 JSON frames on stdin/stdout.
@main
struct BridgeMain {
    static func main() {
        guard let messageData = readNativeMessage() else {
            exit(0)
        }

        let response = handleMessage(messageData)
        writeNativeMessage(response)
    }

    private static func handleMessage(_ data: Data) -> BridgeResponse {
        do {
            let req = try JSONDecoder().decode(BridgeRequest.self, from: data)
            let db = try DatabaseManager.openOnDisk()

            switch req.action {
            case "ping":
                let emails: [String] = try db.writer.read { db in
                    try AccountRecord
                        .filter(Column("is_demo") == false)
                        .fetchAll(db)
                        .map { $0.email.lowercased() }
                        .filter { !$0.isEmpty }
                }
                return BridgeResponse(
                    ok: true,
                    version: "0.2.0",
                    summary: "Google Account Hub Native Bridge 已连接",
                    error: nil,
                    matchedEmail: nil,
                    knownEmails: emails,
                    result: nil
                )

            case "ingest_page":
                let pageType = req.pageType.flatMap(IngestPageType.init(rawValue:)) ?? .auto
                var payload = GooglePageTextParser.parse(
                    rawText: req.rawText ?? "",
                    pageTypeHint: pageType,
                    pageURL: req.pageURL,
                    detectedEmail: req.detectedEmail,
                    source: "browser_ext"
                )
                if let pc = req.paymentsCountry, !pc.isEmpty {
                    payload.paymentsCountry = pc
                }
                if let plc = req.playCountry, !plc.isEmpty {
                    payload.playCountry = plc
                }

                let service = BrowserIngestionService(db: db)
                let result = try service.ingest(payload, explicitTargetAccountID: nil, postDistributedNotification: true)
                return BridgeResponse(
                    ok: true,
                    version: "0.2.0",
                    summary: result.summaryText,
                    error: nil,
                    matchedEmail: result.matchedEmail,
                    knownEmails: nil,
                    result: result
                )

            default:
                return BridgeResponse(
                    ok: false,
                    version: "0.2.0",
                    summary: nil,
                    error: "Unknown bridge action '\(req.action)'.",
                    matchedEmail: nil,
                    knownEmails: nil,
                    result: nil
                )
            }
        } catch {
            return BridgeResponse(
                ok: false,
                version: "0.2.0",
                summary: nil,
                error: error.localizedDescription,
                matchedEmail: nil,
                knownEmails: nil,
                result: nil
            )
        }
    }

    private static func readNativeMessage() -> Data? {
        let stdin = FileHandle.standardInput
        guard let lengthData = try? stdin.read(upToCount: 4), lengthData.count == 4 else {
            return nil
        }
        let length = lengthData.withUnsafeBytes { raw -> UInt32 in
            UInt32(littleEndian: raw.load(as: UInt32.self))
        }
        // Reject oversized frames (> 2 MB)
        guard length > 0 && length <= 2 * 1024 * 1024 else {
            return nil
        }

        var buffer = Data()
        buffer.reserveCapacity(Int(length))
        while buffer.count < Int(length) {
            let remaining = Int(length) - buffer.count
            guard let chunk = try? stdin.read(upToCount: remaining), !chunk.isEmpty else {
                break
            }
            buffer.append(chunk)
        }
        return buffer.count == Int(length) ? buffer : nil
    }

    private static func writeNativeMessage(_ response: BridgeResponse) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let jsonData = try? encoder.encode(response) else { return }
        var lengthLE = UInt32(jsonData.count).littleEndian
        let header = Data(bytes: &lengthLE, count: 4)
        let stdout = FileHandle.standardOutput
        try? stdout.write(contentsOf: header)
        try? stdout.write(contentsOf: jsonData)
    }
}
