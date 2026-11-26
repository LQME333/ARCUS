import Foundation
import Network

actor LocalSendDiscovery {
    private let device: @Sendable () async -> LocalSend.Device
    private let onPeer: @Sendable (LocalSend.Device, String) async -> Void
    private let onNetworkIssue: @Sendable (Bool) async -> Void
    private let queue = DispatchQueue(label: "arcus.discovery")
    private var group: NWConnectionGroup?
    private var generation = UUID()
    private var restart: Task<Void, Never>?
    private var announceLoop: Task<Void, Never>?
    private var registering = Set<String>()

    init(device: @escaping @Sendable () async -> LocalSend.Device,
         onPeer: @escaping @Sendable (LocalSend.Device, String) async -> Void,
         onNetworkIssue: @escaping @Sendable (Bool) async -> Void) {
        self.device = device
        self.onPeer = onPeer
        self.onNetworkIssue = onNetworkIssue
    }

    func start() throws {
        guard group == nil else { return }
        let multicast = try NWMulticastGroup(for: [.hostPort(host: NWEndpoint.Host(LocalSend.multicastAddress),
                                                            port: NWEndpoint.Port(integerLiteral: LocalSend.port))])
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true
        let group = NWConnectionGroup(with: multicast, using: parameters)
        self.group = group
        let generation = UUID()
        self.generation = generation

        group.setReceiveHandler(maximumMessageSize: 4096, rejectOversizedMessages: true) {
            [weak self] message, data, complete in
            guard complete, let data, case let .hostPort(host, _)? = message.remoteEndpoint else { return }
            let address = host.debugDescription
            Task { await self?.receive(data, from: address, generation: generation) }
        }
        group.stateUpdateHandler = { [weak self] state in
            Task { await self?.stateChanged(state, generation: generation) }
        }
        group.start(queue: queue)
        announceLoop = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) }
                catch { return }
                await self?.announce()
            }
        }
    }

    private func stateChanged(_ state: NWConnectionGroup.State, generation: UUID) async {
        guard self.generation == generation else { return }
        switch state {
        case .ready:
            await onNetworkIssue(false)
            await announce()
        case .waiting:
            await onNetworkIssue(true)
        case .failed:
            await recoverGroup(generation: generation)
        default:
            break
        }
    }

    private func recoverGroup(generation: UUID) async {
        guard self.generation == generation else { return }
        group?.cancel()
        group = nil
        self.generation = UUID()
        announceLoop?.cancel()
        arrangeRestart()
        await onNetworkIssue(true)
    }

    private func arrangeRestart() {
        guard restart == nil else { return }
        restart = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) }
            catch { return }
            await self?.restartGroup()
        }
    }

    private func restartGroup() {
        restart = nil
        do { try start() }
        catch { arrangeRestart() }
    }

    func announce(isRequest: Bool = true) async {
        let generation = self.generation
        var info = await device()
        info.announce = isRequest
        guard self.generation == generation, let group, let message = try? JSONEncoder().encode(info) else { return }
        group.send(content: message) { [weak self] error in
            guard error != nil else { return }
            Task { await self?.recoverGroup(generation: generation) }
        }
    }

    private func receive(_ data: Data, from host: String, generation: UUID) async {
        let identity = await device()
        guard self.generation == generation, let info = try? JSONDecoder().decode(LocalSend.Device.self, from: data), info.isSupported,
              info.fingerprint != identity.fingerprint else { return }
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
