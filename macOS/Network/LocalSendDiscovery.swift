import Foundation
import Darwin

/// LocalSend multicast discovery.
///
/// Built on plain sockets rather than `NWConnectionGroup`: LocalSend itself often runs on the same Mac and
/// holds UDP 53317, and the group then fails with "address already in use". A socket with SO_REUSEADDR and
/// SO_REUSEPORT shares the port, and every such socket gets its own copy of each multicast message.
actor LocalSendDiscovery {
    private let device: @Sendable () async -> LocalSend.Device
    private let onPeer: @Sendable (LocalSend.Device, String) async -> Void
    private let onNetworkIssue: @Sendable (Bool) async -> Void
    private let queue = DispatchQueue(label: "arcus.discovery")
    private var socket: MulticastSocket?
    private var generation = UUID()
    private var restart: Task<Void, Never>?
    private var announceLoop: Task<Void, Never>?
    private var registering = Set<String>()
    private var reportedIssue: Bool?

    init(device: @escaping @Sendable () async -> LocalSend.Device,
         onPeer: @escaping @Sendable (LocalSend.Device, String) async -> Void,
         onNetworkIssue: @escaping @Sendable (Bool) async -> Void) {
        self.device = device
        self.onPeer = onPeer
        self.onNetworkIssue = onNetworkIssue
    }

    func start() async throws {
        guard socket == nil else { return }
        let generation = UUID()
        self.generation = generation
        do {
            socket = try MulticastSocket(queue: queue) { [weak self] data, address in
                Task { await self?.receive(data, from: address, generation: generation) }
            }
        } catch {
            await report(issue: true)
            arrangeRestart()
            return
        }
        announceLoop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.announce()
                do { try await Task.sleep(for: .seconds(5)) }
                catch { return }
            }
        }
    }

    private func arrangeRestart() {
        guard restart == nil else { return }
        restart = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) }
            catch { return }
            await self?.restartSocket()
        }
    }

    private func restartSocket() async {
        restart = nil
        try? await start()
    }

    func announce(isRequest: Bool = true) async {
        var info = await device()
        info.announce = isRequest
        guard let socket, let message = try? JSONEncoder().encode(info) else { return }
        socket.joinGroups()
        await report(issue: !socket.send(message))
    }

    private func report(issue: Bool) async {
        guard reportedIssue != issue else { return }
        reportedIssue = issue
        await onNetworkIssue(issue)
    }

    private func receive(_ data: Data, from host: String, generation: UUID) async {
        let identity = await device()
        guard self.generation == generation, let info = try? JSONDecoder().decode(LocalSend.Device.self, from: data), info.isSupported,
              info.fingerprint != identity.fingerprint, !LanIdentity.isOwn(info.fingerprint) else { return }
        await onPeer(info, host)
        guard info.announce == true, registering.insert(info.fingerprint).inserted else { return }
        defer { registering.remove(info.fingerprint) }
        do {
            _ = try await LocalSendClient.register(with: LocalSend.Peer(info: info, host: host), as: identity)
        } catch {
            if self.generation == generation { await announce(isRequest: false) }
        }
    }
}

/// One shared receiving socket on 53317, joined to the group on every network card, and one sending socket
/// per card. Macs with a VPN or virtual adapters otherwise send through whichever card the system picks.
final class MulticastSocket: @unchecked Sendable {
    private let fd: Int32
    private let lock = NSLock()
    private var senders: [String: Int32] = [:]
    private var joined = Set<String>()
    private var source: DispatchSourceRead?
    private let group = inet_addr(LocalSend.multicastAddress)

    init(queue: DispatchQueue, onMessage: @escaping @Sendable (Data, String) -> Void) throws {
        fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = Self.socketAddress(INADDR_ANY, port: LocalSend.port)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else {
            let error = errno
            Darwin.close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        joinGroups()

        let fd = self.fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            var buffer = [UInt8](repeating: 0, count: 4097)
            while true {
                var from = sockaddr_in()
                var length = socklen_t(MemoryLayout<sockaddr_in>.size)
                let count = withUnsafeMutablePointer(to: &from) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buffer, buffer.count, 0, $0, &length) }
                }
                if count <= 0 { break }
                if count > 4096 { continue } // oversized, not a LocalSend announcement
                onMessage(Data(buffer[0..<count]), Self.text(from.sin_addr))
            }
        }
        source.setCancelHandler { Darwin.close(fd) }
        self.source = source
        source.resume()
    }

    deinit { close() }

    /// Joins the group on cards that appeared since the last call; forgets cards that went away.
    func joinGroups() {
        lock.lock(); defer { lock.unlock() }
        let current = Set(Self.ipv4Addresses())
        joined.formIntersection(current)
        for address in current where !joined.contains(address) {
            var request = ip_mreq(imr_multiaddr: in_addr(s_addr: group), imr_interface: in_addr(s_addr: inet_addr(address)))
            if setsockopt(fd, IPPROTO_IP, IP_ADD_MEMBERSHIP, &request, socklen_t(MemoryLayout<ip_mreq>.size)) == 0 || errno == EADDRINUSE {
                joined.insert(address)
            }
        }
    }

    /// Sends through every card; true when at least one of them took the message.
    func send(_ data: Data) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let current = Self.ipv4Addresses()
        for (address, socket) in senders where !current.contains(address) {
            Darwin.close(socket)
            senders[address] = nil
        }
        var destination = Self.socketAddress(group, port: LocalSend.port, byteOrdered: true)
        var sent = false
        for address in current {
            guard let socket = sender(address) else { continue }
            let count = data.withUnsafeBytes { bytes in
                withUnsafePointer(to: &destination) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(socket, bytes.baseAddress, data.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            if count == data.count { sent = true }
            else { Darwin.close(socket); senders[address] = nil }
        }
        return sent
    }

    func close() {
        lock.lock(); defer { lock.unlock() }
        source?.cancel()
        source = nil
        for socket in senders.values { Darwin.close(socket) }
        senders = [:]
    }

    private func sender(_ address: String) -> Int32? {
        if let socket = senders[address] { return socket }
        let socket = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socket >= 0 else { return nil }
        var local = Self.socketAddress(inet_addr(address), port: 0, byteOrdered: true)
        var interface = in_addr(s_addr: inet_addr(address))
        var ttl: UInt8 = 1
        let bound = withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0,
              setsockopt(socket, IPPROTO_IP, IP_MULTICAST_IF, &interface, socklen_t(MemoryLayout<in_addr>.size)) == 0 else {
            Darwin.close(socket)
            return nil
        }
        setsockopt(socket, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<UInt8>.size))
        senders[address] = socket
        return socket
    }

    /// `host` is in host byte order unless `byteOrdered` says it already is in network order (as `inet_addr` returns).
    private static func socketAddress(_ host: in_addr_t, port: UInt16, byteOrdered: Bool = false) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: byteOrdered ? host : host.bigEndian)
        return address
    }

    private static func text(_ address: in_addr) -> String {
        var address = address
        var text = [UInt8](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &address, &text, socklen_t(INET_ADDRSTRLEN))
        return String(decoding: text.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// IPv4 addresses of every card that is up and can multicast, loopback excluded.
    static func ipv4Addresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var out: [String] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(entry.pointee.ifa_flags)
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, flags & IFF_MULTICAST != 0 else { continue }
            let text = text(address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr })
            if !out.contains(text) { out.append(text) }
        }
        return out
    }
}
