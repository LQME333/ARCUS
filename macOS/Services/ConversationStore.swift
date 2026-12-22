import CryptoKit
import Foundation

enum ChatKind: String, CaseIterable, Codable, Sendable {
    case text, image, video, pdf, spreadsheet, document, audio, archive, other

    init(filename: String, mime: String) {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "pdf": self = .pdf
        case "xls", "xlsx", "xlsm", "csv", "tsv", "ods", "numbers": self = .spreadsheet
        case "doc", "docx", "odt", "rtf", "txt", "md", "pages", "ppt", "pptx", "key": self = .document
        case "zip", "rar", "7z", "gz", "tar", "bz2", "xz": self = .archive
        // By name first: Android and Windows senders often say "application/octet-stream" even for photos.
        case "jpg", "jpeg", "jpe", "jfif", "png", "gif", "webp", "heic", "heif", "avif", "bmp", "tif", "tiff": self = .image
        case "mp4", "mov", "m4v", "mkv", "webm", "3gp", "avi": self = .video
        case "mp3", "m4a", "aac", "wav", "flac", "ogg", "opus": self = .audio
        default:
            if mime.hasPrefix("image/") { self = .image }
            else if mime.hasPrefix("video/") { self = .video }
            else if mime.hasPrefix("audio/") { self = .audio }
            else { self = .other }
        }
    }
}

struct ChatRecord: Codable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let outgoing: Bool
    let kind: ChatKind
    let body: String
    let bytes: Int64

    /// Records saved by older versions may call a photo "other"; the file name tells what it is.
    var shownKind: ChatKind { kind == .other ? ChatKind(filename: body, mime: "") : kind }

    func attachment(in peer: String) -> URL? {
        guard kind != .text, FileStore.validName(body) else { return nil }
        return ConversationStore.directory(for: peer)
            .appendingPathComponent(id.uuidString, isDirectory: true).appendingPathComponent(body)
    }
}

/// One row of a conversation: a message, a file, or several files sent together shown as one card.
struct ChatItem: Identifiable {
    let records: [ChatRecord]
    var id: UUID { records[0].id }
    var isGroup: Bool { records.count > 1 }

    /// From this many files in a row on, they are folded into one card (the same rule on every platform).
    static let groupMinimum = 6
    /// Files in a row, all sent or all received, each within a minute of the one before, are one batch.
    static func make(_ records: [ChatRecord]) -> [ChatItem] {
        var items: [ChatItem] = [], run: [ChatRecord] = []
        func flush() {
            if run.count >= groupMinimum { items.append(ChatItem(records: run)) }
            else { items += run.map { ChatItem(records: [$0]) } }
            run = []
        }
        for record in records {
            if record.kind == .text { flush(); items.append(ChatItem(records: [record])); continue }
            if let last = run.last, last.outgoing != record.outgoing || record.date.timeIntervalSince(last.date) > 60 { flush() }
            run.append(record)
        }
        flush()
        return items
    }
}

actor ConversationStore {
    private static let root = URL.applicationSupportDirectory
        .appendingPathComponent("Arcus/Conversations", isDirectory: true)
    private let files = FileManager.default
    private var loaded: [String: [ChatRecord]] = [:]

    nonisolated static func directory(for peer: String) -> URL {
        let digest = SHA256.hash(data: Data(peer.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(digest, isDirectory: true)
    }

    func records(for peer: String) -> [ChatRecord] {
        if let records = loaded[peer] { return records }
        let root = Self.directory(for: peer)
        let entries = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let records = entries.filter { $0.pathExtension == "json" }.compactMap { url -> ChatRecord? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(ChatRecord.self, from: data)
        }.sorted { $0.date < $1.date }
        loaded[peer] = records
        return records
    }

    func append(_ message: ChatRecord, peer: String, attachment: URL? = nil,
                moveAttachment: Bool = false) throws -> (records: [ChatRecord], inserted: Bool) {
        var records = records(for: peer)
        if records.contains(where: { $0.id == message.id && $0.outgoing == message.outgoing }) {
            return (records, false)
        }
        let root = Self.directory(for: peer)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let key = message.id.uuidString + (message.outgoing ? "-sent" : "-received")
        let localCopy = message.attachment(in: peer)
        if let attachment, let localCopy {
            let scope = attachment.startAccessingSecurityScopedResource()
            defer { if scope { attachment.stopAccessingSecurityScopedResource() } }
            let directory = localCopy.deletingLastPathComponent()
            // Left over when Arcus was closed before the message was saved; it would block this message forever.
            if !records.contains(where: { $0.id == message.id }) { try? files.removeItem(at: directory) }
            try files.createDirectory(at: directory, withIntermediateDirectories: false)
            do {
                if moveAttachment { try files.moveItem(at: attachment, to: localCopy) }
                else { try files.copyItem(at: attachment, to: localCopy) }
            }
            catch {
                try? files.removeItem(at: directory)
                throw error
            }
        }
        do {
            try JSONEncoder().encode(message).write(to: root.appendingPathComponent(key + ".json"), options: .atomic)
        } catch {
            if attachment != nil, let localCopy { try? files.removeItem(at: localCopy.deletingLastPathComponent()) }
            throw error
        }
        records.append(message)
        loaded[peer] = records
        return (records, true)
    }

    func clear(_ peer: String) throws {
        let directory = Self.directory(for: peer)
        if files.fileExists(atPath: directory.path) { try files.removeItem(at: directory) }
        loaded[peer] = []
    }
}
