import Foundation

struct ChatEnvelope: Codable, Sendable {
    let id: UUID
    let sender: String
    let text: String

    var validText: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf8.count <= 4096
    }
}

enum LocalSend {
    static let port: UInt16 = 53317
    static let multicastAddress = "224.0.0.167"
    static let clipboardPort: UInt16 = 53318
    static let maxFiles = 30
    static let maxUploadChunk = 4 * 1024 * 1024
    static let chunkSize = 256 * 1024
    static let root = "/api/localsend/v2/"

    struct Device: Codable, Sendable {
        var alias: String
        var version = "2.0"
        var arcusFormFactor: String?
        var deviceModel: String?
        var deviceType: String
        var fingerprint: String
        var port = Int(LocalSend.port)
        var protocolName = "http"
        var download = false
        var announce: Bool?
        var arcusChat: Bool? = nil

        enum CodingKeys: String, CodingKey {
            case alias, version, arcusFormFactor, deviceModel, deviceType, fingerprint, port, download, announce, arcusChat
            case protocolName = "protocol"
        }

        var isSupported: Bool {
            version == "2.0" && protocolName == "http" && (1...65535).contains(port)
                && !alias.isEmpty && alias.utf8.count <= 256
                && !fingerprint.isEmpty && fingerprint.utf8.count <= 128
        }
    }

    struct File: Codable, Sendable {
        var id: String
        var fileName: String
        var size: Int64
        var fileType: String
    }

    struct Prepare: Codable, Sendable {
        var info: Device
        var files: [String: File]
        var arcusChunked: Bool? = nil
        var arcusChat: Bool? = nil
    }

    struct Prepared: Codable, Sendable {
        var sessionId: String
        var files: [String: String]
        var arcusChunkSize: Int? = nil
        var arcusReceipts: Bool? = nil
    }

    struct UploadReceipt: Codable, Sendable {
        let offset: Int64
        let complete: Bool
    }

    struct Peer: Identifiable, Sendable {
        var info: Device
        var host: String
        var lastSeen = Date.now
        var id: String { info.fingerprint }
        var online: Bool { Date.now.timeIntervalSince(lastSeen) < 15 }

        func endpoint(_ route: String, _ query: [URLQueryItem] = []) -> URL? {
            var components = URLComponents()
            components.scheme = "http"
            components.host = host.contains(":") ? "[\(host)]" : host
            components.port = info.port
            components.path = LocalSend.root + route
            components.queryItems = query.isEmpty ? nil : query
            return components.url
        }
    }
}
