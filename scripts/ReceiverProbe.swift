import Foundation

private actor Approval {
    private weak var receiver: LocalSendReceiver?

    func connect(_ receiver: LocalSendReceiver) { self.receiver = receiver }

    func review(_ offer: IncomingOffer) async {
        switch offer.files.first?.fileName {
        case "approval-timeout.bin": break
        case "rejected.bin": await receiver?.decide(offer.id, accept: false)
        case "accepted-disconnect.bin":
            await receiver?.decide(offer.id, accept: true)
            try? await Task.sleep(for: .seconds(1))
        default: await receiver?.decide(offer.id, accept: true)
        }
    }
}

private actor Result {
    private var success = false

    func report(_ update: TransferUpdate) {
        if case .complete = update.phase { success = true }
    }

    func completed() -> Bool { success }
}

@main
enum Probe {
    static func main() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count >= 4, let port = UInt16(arguments[2]) else { exit(2) }
        let mode = arguments[1]
        let file = URL(filePath: arguments[3])
        let identity = LocalSend.Device(alias: "Arcus probe", deviceType: "desktop", fingerprint: "arcus-probe", arcusChat: true)

        switch mode {
        case "receive":
            let owner = UUID(uuidString: "91fbc4f4-b484-4ec1-8a83-b091348dfef0")!
            FileStore.recover(in: file, owner: owner)
            let approval = Approval()
            let receiver = LocalSendReceiver(
                slot: TransferSlot(), owner: owner, directory: { file }, device: { identity }, discovered: { _, _ in },
                confirmation: { await approval.review($0) }, updates: { _ in }
            )
            await approval.connect(receiver)
            let server = try MiniHTTPServer(port: port, loopbackOnly: true) { request, stream in
                try await receiver.handle(request, stream: stream)
            }
            server.start()
            try await Task.sleep(for: .seconds(3600))
            server.stop()
        case "send":
            let peer = LocalSend.Peer(
                info: LocalSend.Device(alias: "Receiver", deviceType: "mobile", fingerprint: "remote", port: Int(port), arcusChat: true),
                host: "127.0.0.1"
            )
            let result = Result()
            await LocalSendClient.send(id: UUID(), files: arguments.dropFirst(3).map { URL(filePath: $0) }, to: peer, as: identity) { await result.report($0) }
            if !(await result.completed()) { exit(1) }
        case "clipboard":
            try await clipboard(port: port)
        default:
            exit(2)
        }
    }

    private static func clipboard(port: UInt16) async throws {
        let remote = LocalSend.Device(alias: "Peer", deviceType: "mobile", fingerprint: "a-probe", arcusChat: true)
        let identity = LocalSend.Device(alias: "Arcus probe", deviceType: "desktop", fingerprint: "z-probe", arcusChat: true)
        let result = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let channel = ClipboardChannel(port: port, identity: { identity }) { value, _ in
            _ = result.continuation.yield(value)
        }
        try await channel.start()
        await channel.setEnabled(true)
        await channel.updatePeers([LocalSend.Peer(info: remote, host: "127.0.0.1")])

        var iterator = result.stream.makeAsyncIterator()
        guard await iterator.next() == "中文 English 😀" else { exit(1) }
        let large = String(repeating: "中文\n😀", count: 135_000)
        guard try await channel.send(large) else { exit(1) }
        var movedPeer = LocalSend.Peer(info: remote, host: "127.0.0.2")
        movedPeer.lastSeen = .now
        await channel.updatePeers([movedPeer])
        try await Task.sleep(for: .seconds(2))
    }
}
