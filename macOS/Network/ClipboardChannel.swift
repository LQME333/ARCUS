import CryptoKit
import Foundation
import Network

enum ClipboardWire {
    static let limit = 1024 * 1024

    struct Message: Codable, Sendable {
        var type: String
        var fingerprint: String?
        var alias: String?
        var content: String?
        var hash: String?
        var timestamp: Int64?
    }

    static func hash(_ content: String) -> String {
        SHA256.hash(data: Data(content.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func encode(_ message: Message) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return try encoder.encode(message)
    }

    static func clipboard(_ content: String) throws -> (frame: Data, truncated: Bool) {
        let timestamp = Int64(Date.now.timeIntervalSince1970 * 1000)
        func packet(_ text: String) throws -> Data {
            try encode(Message(type: "clipboard", content: text, hash: hash(text), timestamp: timestamp))
        }
        if content.utf8.count <= limit {
            let frame = try packet(content)
            if frame.count <= limit { return (frame, false) }
        }

        let bytes = Array(content.utf8.prefix(limit + 1))
        var left = 0
        var right = min(bytes.count, limit)
        var result = try packet("")
        while left <= right {
            let midpoint = (left + right) / 2
            var end = midpoint
            while end > 0, end < bytes.count, bytes[end] & 0xc0 == 0x80 { end -= 1 }
            let frame = try packet(String(decoding: bytes[..<end], as: UTF8.self))
            if frame.count <= limit {
                result = frame
                left = midpoint + 1
            } else {
                right = midpoint - 1
            }
        }
        return (result, true)
    }
}

private actor ClipboardLink {
    nonisolated let id = UUID()
    nonisolated let connection: NWConnection
    private var buffer = Data()

    init(_ connection: NWConnection) { self.connection = connection }

    func send(_ frame: Data) async throws {
        var size = UInt32(frame.count).bigEndian
        var packet = withUnsafeBytes(of: &size) { Data($0) }
        packet.append(frame)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: packet, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }

    func next() async throws -> ClipboardWire.Message {
        while true {
            if buffer.count >= 4 {
                let size = Int(buffer.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
                guard size > 0, size <= ClipboardWire.limit else { throw HTTPFailure(400) }
                if buffer.count >= size + 4 {
                    let packet = Data(buffer.dropFirst(4).prefix(size))
                    buffer = Data(buffer.dropFirst(size + 4))
                    return try JSONDecoder().decode(ClipboardWire.Message.self, from: packet)
                }
            }
            let batch: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, error in
                    if let data, !data.isEmpty { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: error ?? HTTPFailure(400)) }
                }
            }
            buffer.append(batch)
        }
    }
}

actor ClipboardChannel {
    private let identity: @Sendable () async -> LocalSend.Device
    private let received: @Sendable (String, String) async -> Void
    private let queue = DispatchQueue(label: "arcus.clipboard")
    private var listener: NWListener?
    private var peers: [String: LocalSend.Peer] = [:]
    private var pending: [String: ClipboardLink] = [:]
    private var connected: [String: ClipboardLink] = [:]
    private var links: [UUID: ClipboardLink] = [:]
    private var handshakeTimers: [UUID: Task<Void, Never>] = [:]
    private var retries: [String: Task<Void, Never>] = [:]
    private var failures: [String: Int] = [:]
    private var enabled = false
    private let port: UInt16

    init(port: UInt16 = LocalSend.clipboardPort, identity: @escaping @Sendable () async -> LocalSend.Device,
         received: @escaping @Sendable (String, String) async -> Void) {
        self.port = port
        self.identity = identity
        self.received = received
    }

    func start() throws {
        guard listener == nil else { return }
        let listener = try NWListener(using: Self.parameters(), on: NWEndpoint.Port(integerLiteral: port))
        self.listener = listener
        // The port may be held for a moment (a previous copy of Arcus still closing): keep trying, or devices that
        // connect to this Mac would never sync again until Arcus is restarted.
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard case .failed = state, let listener else { return }
            Task { await self?.restart(after: listener) }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { await self?.startLink(connection, expecting: nil) }
        }
        listener.start(queue: queue)
    }

    private func restart(after failed: NWListener) async {
        guard listener === failed else { return }
        failed.cancel()
        do { try await Task.sleep(for: .seconds(5)) }
        catch { return }
        guard listener === failed else { return }
        listener = nil
        try? start()
    }

    func setEnabled(_ enabled: Bool) { self.enabled = enabled }

    func updatePeers(_ current: [LocalSend.Peer]) async {
        let previous = peers
        peers = Dictionary(uniqueKeysWithValues: current.filter(\.online).map { ($0.id, $0) })
        for (id, oldPeer) in previous where peers[id]?.host != oldPeer.host {
            if let link = connected[id] ?? pending[id] { close(link, retry: false) }
            retries.removeValue(forKey: id)?.cancel()
            failures.removeValue(forKey: id)
        }
        for id in peers.keys { await connectIfNeeded(id) }
    }

    private static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        tcp.keepaliveInterval = 10
        tcp.keepaliveCount = 3
        return NWParameters(tls: nil, tcp: tcp)
    }

    private func connectIfNeeded(_ id: String) async {
        let selfID = await identity().fingerprint
        guard let peer = peers[id], selfID < id, pending[id] == nil, connected[id] == nil,
              retries[id] == nil else { return }
        let connection = NWConnection(host: NWEndpoint.Host(peer.host),
                                      port: NWEndpoint.Port(integerLiteral: port), using: Self.parameters())
        startLink(connection, expecting: id)
    }

    private func startLink(_ connection: NWConnection, expecting id: String?) {
        let link = ClipboardLink(connection)
        links[link.id] = link
        if let id { pending[id] = link }
        connection.stateUpdateHandler = { [weak self, weak link] state in
            guard let link else { return }
            switch state {
            case .ready: Task { await self?.run(link, expecting: id) }
            case .failed, .cancelled: Task { await self?.close(link) }
            default: break
            }
        }
        handshakeTimers[link.id] = Task { [weak self, weak link] in
            do { try await Task.sleep(for: .seconds(5)) }
            catch { return }
            if let link { await self?.close(link) }
        }
        connection.start(queue: queue)
    }

    private func run(_ link: ClipboardLink, expecting expected: String?) async {
        do {
            let me = await identity()
            try await link.send(ClipboardWire.encode(.init(type: "hello", fingerprint: me.fingerprint, alias: me.alias)))
            let hello = try await link.next()
            guard links[link.id] != nil, hello.type == "hello", let id = hello.fingerprint,
                  let peer = peers[id], peer.online, connected[id] == nil,
                  let endpoint = connectionHost(link.connection), endpoint == peer.host,
                  expected.map({ $0 == id && me.fingerprint < id }) ?? (id < me.fingerprint) else {
                close(link)
                return
            }
            handshakeTimers.removeValue(forKey: link.id)?.cancel()
            pending.removeValue(forKey: id)
            connected[id] = link
            failures.removeValue(forKey: id)
            while links[link.id] != nil {
                let message = try await link.next()
                guard enabled, connected[id]?.id == link.id, message.type == "clipboard",
                      let content = message.content, let hash = message.hash, hash == ClipboardWire.hash(content)
                else { continue }
                await received(content, hash)
            }
        } catch { close(link) }
    }

    private func connectionHost(_ connection: NWConnection) -> String? {
        guard case let .hostPort(host, _) = connection.endpoint else { return nil }
        return host.debugDescription
    }

    private func close(_ link: ClipboardLink, retry: Bool = true) {
        guard links.removeValue(forKey: link.id) != nil else { return }
        handshakeTimers.removeValue(forKey: link.id)?.cancel()
        link.connection.cancel()
        let id = pending.first(where: { $0.value.id == link.id })?.key
            ?? connected.first(where: { $0.value.id == link.id })?.key
        guard let id else { return }
        pending.removeValue(forKey: id)
        connected.removeValue(forKey: id)
        guard retry, peers[id] != nil, retries[id] == nil else { return }
        let delay: [Int] = [1, 2, 5, 10]
        let index = failures[id, default: 0]
        failures[id] = min(index + 1, delay.count - 1)
        retries[id] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay[index])) }
            catch { return }
            await self?.retry(id)
        }
    }

    private func retry(_ id: String) async {
        retries.removeValue(forKey: id)
        await connectIfNeeded(id)
    }

    func send(_ text: String) async throws -> Bool {
        guard enabled, !connected.isEmpty else { return false }
        let payload = try ClipboardWire.clipboard(text)
        for link in Array(connected.values) where enabled {
            do { try await link.send(payload.frame) }
            catch { close(link) }
        }
        return payload.truncated
    }
}
