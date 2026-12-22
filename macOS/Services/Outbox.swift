import Foundation

struct PendingSend: Codable, Identifiable, Sendable {
    let id: UUID
    let peer: String
    let alias: String
    let date: Date
    let text: String?
    let files: [String]
    let conversation: Bool
    var nextFile = 0
    var paused = false

    var title: String { text ?? files.dropFirst(nextFile).joined(separator: ", ") }
}

actor Outbox {
    private let root: URL
    private let manager = FileManager.default

    init(root: URL = URL.applicationSupportDirectory.appending(path: "Arcus/Outbox", directoryHint: .isDirectory)) {
        self.root = root
    }

    func all() -> [PendingSend] {
        let directories = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return directories.compactMap { directory -> PendingSend? in
            guard let id = UUID(uuidString: directory.lastPathComponent) else { return nil }
            return try? read(id)
        }.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date < $1.date }
    }

    func enqueue(peer: LocalSend.Peer, text: String? = nil, files: [URL] = [], conversation: Bool) throws {
        for url in files {
            guard url.isFileURL, FileStore.validName(FileStore.wireName(url.lastPathComponent)) else { throw HTTPFailure(400) }
        }
        let record = PendingSend(id: UUID(), peer: peer.id, alias: peer.info.alias, date: .now,
                                 text: text, files: files.map { FileStore.wireName($0.lastPathComponent) }, conversation: conversation)
        let staged = root.appending(path: ".stage-" + record.id.uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: staged, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staged) }
        for (index, source) in files.enumerated() {
            let accessing = source.startAccessingSecurityScopedResource()
            defer { if accessing { source.stopAccessingSecurityScopedResource() } }
            let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw HTTPFailure(400) }
            let directory = staged.appending(path: String(index), directoryHint: .isDirectory)
            try manager.createDirectory(at: directory, withIntermediateDirectories: false)
            try manager.copyItem(at: source, to: directory.appending(path: record.files[index]))
        }
        try JSONEncoder().encode(record).write(to: staged.appending(path: "item.json"), options: .atomic)
        try manager.moveItem(at: staged, to: directory(record.id))
    }

    func sources(_ record: PendingSend) -> [URL] {
        record.files.indices.dropFirst(record.nextFile).map { index in
            directory(record.id).appending(path: String(index), directoryHint: .isDirectory)
                .appending(path: record.files[index])
        }
    }

    func pause(_ id: UUID, _ paused: Bool) throws {
        var record = try read(id)
        record.paused = paused
        try write(record)
    }

    func acknowledgeFile(_ id: UUID) throws {
        var record = try read(id)
        record.nextFile += 1
        if record.nextFile == record.files.count { try discard(id) }
        else {
            try write(record)
            try? manager.removeItem(at: directory(id).appending(path: String(record.nextFile - 1)))
        }
    }

    func discard(_ id: UUID) throws {
        let discarded = root.appending(path: ".discarded-" + id.uuidString, directoryHint: .isDirectory)
        try manager.moveItem(at: directory(id), to: discarded)
        try? manager.removeItem(at: discarded)
    }

    func recover() {
        let contents = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for entry in contents {
            let name = entry.lastPathComponent
            guard let prefix = [".stage-", ".discarded-"].first(where: { name.hasPrefix($0) }),
                  UUID(uuidString: String(name.dropFirst(prefix.count))) != nil else { continue }
            try? manager.removeItem(at: entry)
        }
    }

    private func directory(_ id: UUID) -> URL {
        root.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    private func read(_ id: UUID) throws -> PendingSend {
        let record = try JSONDecoder().decode(PendingSend.self,
                                              from: Data(contentsOf: directory(id).appending(path: "item.json")))
        guard record.id == id, (0...record.files.count).contains(record.nextFile),
              record.files.allSatisfy(FileStore.validName) else { throw HTTPFailure(400) }
        return record
    }

    private func write(_ record: PendingSend) throws {
        try JSONEncoder().encode(record).write(to: directory(record.id).appending(path: "item.json"), options: .atomic)
    }
}

enum PushReminder {
    private struct Configuration: Decodable {
        let secret: String
    }

    private struct Reminder: Encodable {
        let peer: String
    }

    static func send(for peer: String) async -> Bool {
        let path = URL.applicationSupportDirectory.appending(path: "Arcus/push-relay.json")
        guard UUID(uuidString: peer) != nil,
              let data = try? Data(contentsOf: path),
              let config = try? JSONDecoder().decode(Configuration.self, from: data),
              config.secret.utf8.count == 64, config.secret.allSatisfy(\.isHexDigit),
              let endpoint = URL(string: "http://127.0.0.1:53586/notify") else { return false }
        var request = URLRequest(url: endpoint, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("Bearer " + config.secret, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(Reminder(peer: peer))
        let client = LocalSendClient.session()
        defer { client.finishTasksAndInvalidate() }
        guard let (_, response) = try? await client.data(for: request),
              let response = response as? HTTPURLResponse else { return false }
        return response.statusCode == 204
    }
}
