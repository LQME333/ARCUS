import AppKit
import Foundation
import Network
import Observation
import ServiceManagement

@MainActor @Observable
final class AppState {
    private static let saveDirectoryKey = "arcus.saveDirectory"
    private static let receptionDirectoryKey = "arcus.lastReceptionDirectory"
    private let defaults = UserDefaults.standard
    private let slot = TransferSlot()
    private let notifications = NotificationService()
    private let pasteboard = PasteboardWatcher()
    private var receiver: LocalSendReceiver?
    private var server: MiniHTTPServer?
    private var discovery: LocalSendDiscovery?
    private var clipboard: ClipboardChannel?
    private var expire: Task<Void, Never>?
    private var outgoing: (id: UUID, task: Task<Void, Never>)?
    private var filePicker: NSOpenPanel?
    private var peersByID: [String: LocalSend.Peer] = [:]
    private var terminalClear: Task<Void, Never>?
    private var flashClear: Task<Void, Never>?
    private var networkListenerFailed = false
    private var discoveryFailed = false

    let fingerprint: String
    private let stagingOwner: UUID
    private(set) var alias: String
    private(set) var saveDirectory: URL
    private(set) var language: String
    private(set) var loginEnabled = SMAppService.mainApp.status == .enabled
    private(set) var clipboardEnabled: Bool
    private(set) var clipboardFlash = false
    private(set) var devices: [LocalSend.Peer] = []
    private(set) var transfer: TransferUpdate?
    private(set) var offer: IncomingOffer?
    var notice: LocalizedStringResource?

    var networkIssue: Bool { networkListenerFailed || discoveryFailed }
    var menuSymbol: String { offer != nil ? "arrow.down.circle.fill" : clipboardFlash ? "clipboard.fill" : "arrow.left.arrow.right" }

    init() {
        let defaults = UserDefaults.standard
        let installation = defaults.string(forKey: "arcus.fingerprint").flatMap(UUID.init(uuidString:)) ?? UUID()
        stagingOwner = installation
        fingerprint = installation.uuidString.lowercased()
        defaults.set(fingerprint, forKey: "arcus.fingerprint")
        alias = defaults.string(forKey: "arcus.alias") ?? Host.current().localizedName ?? "Mac"
        language = defaults.string(forKey: "arcus.language") ?? "system"
        clipboardEnabled = defaults.bool(forKey: "arcus.clipboard")
        saveDirectory = Self.resolveDirectory(defaults)
    }

    private var info: LocalSend.Device {
        LocalSend.Device(alias: alias, deviceModel: "Mac", deviceType: "desktop", fingerprint: fingerprint)
    }

    func start() {
        guard receiver == nil else { return }
        let lastReception = Self.resolveDirectory(defaults, key: Self.receptionDirectoryKey)
        let owner = stagingOwner
        for directory in [lastReception, saveDirectory, FileStore.downloads] {
            FileStore.recover(in: directory, owner: owner)
        }
        let originalIdentity = info
        let identity: @Sendable () async -> LocalSend.Device = { [weak self] in
            await self?.info ?? originalIdentity
        }
        let discovered: @Sendable (LocalSend.Device, String) async -> Void = { [weak self] info, host in
            await self?.discovered(info, host: host)
        }
        let receiver = LocalSendReceiver(
            slot: slot, owner: owner,
            directory: { [weak self] in await self?.receptionDirectory() ?? FileStore.downloads },
            device: identity, discovered: discovered,
            confirmation: { [weak self] in await self?.showOffer($0) },
            updates: { [weak self] in await self?.update($0) }
        )
        self.receiver = receiver
        notifications.decision = { [weak self] id, accept in self?.decide(id, accept: accept) }
        notifications.configure()
        do {
            let server = try MiniHTTPServer { request, stream in try await receiver.handle(request, stream: stream) }
            server.start { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready: self?.networkListenerFailed = false
                    case .waiting, .failed: self?.networkListenerFailed = true
                    default: break
                    }
                }
            }
            self.server = server
        } catch { networkListenerFailed = true }

        let discovery = LocalSendDiscovery(device: identity, onPeer: discovered) { [weak self] failed in
            await self?.setDiscoveryIssue(failed)
        }
        self.discovery = discovery
        let clipboard = ClipboardChannel(identity: identity) { [weak self] text, hash in
            await self?.receivedClipboard(text, hash: hash)
        }
        self.clipboard = clipboard
        Task {
            do { try await discovery.start() }
            catch { discoveryFailed = true }
            do { try await clipboard.start() }
            catch { notice = "clipboard_unavailable" }
            await clipboard.setEnabled(clipboardEnabled)
            observePasteboard()
        }
        expire = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
                await self?.refreshPeers()
            }
        }
    }

    private func setDiscoveryIssue(_ failed: Bool) { discoveryFailed = failed }

    private func discovered(_ device: LocalSend.Device, host: String) async {
        guard device.fingerprint != fingerprint else { return }
        peersByID[device.fingerprint] = LocalSend.Peer(info: device, host: host)
        await refreshPeers()
    }

    private func refreshPeers() async {
        let now = Date.now
        peersByID = peersByID.filter { now.timeIntervalSince($0.value.lastSeen) < 60 }
        devices = peersByID.values.sorted { $0.info.alias.localizedStandardCompare($1.info.alias) == .orderedAscending }
        await clipboard?.updatePeers(devices)
    }

    private func showOffer(_ incoming: IncomingOffer) async {
        offer = incoming
        await notifications.offer(incoming)
        if offer?.id != incoming.id { notifications.remove(incoming.id) }
    }

    func decide(_ id: UUID, accept: Bool) {
        if offer?.id == id { offer = nil }
        notifications.remove(id)
        Task { await receiver?.decide(id, accept: accept) }
    }

    func pickFile(for peerID: String) {
        NSApp.activate()
        if let filePicker {
            filePicker.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "transfer_send")
        panel.message = String(format: String(localized: "transfer_picker_hint"), LocalSend.maxFiles.formatted())
        filePicker = panel
        panel.begin { [weak self] response in
            guard let self else { return }
            self.filePicker = nil
            if response == .OK { self.send(panel.urls, to: peerID) }
        }
    }

    func send(_ files: [URL], to peerID: String) {
        guard outgoing == nil, !files.isEmpty else { return }
        guard let peer = peersByID[peerID], peer.online else { notice = "device_offline"; return }
        guard files.count <= LocalSend.maxFiles else { notice = "transfer_file_limit"; return }
        let id = UUID()
        let task = Task { [self] in
            guard await slot.acquire(id) else {
                outgoing = nil
                notice = "transfer_busy"
                return
            }
            await LocalSendClient.send(id: id, files: files, to: peer, as: info) { [weak self] update in
                await self?.updateOutgoing(update)
            }
            await slot.release(id)
            if outgoing?.id == id { outgoing = nil }
        }
        outgoing = (id, task)
    }

    func cancel(_ id: UUID) {
        if outgoing?.id == id { outgoing?.task.cancel() }
        else { Task { await receiver?.cancel(id) } }
    }

    private func updateOutgoing(_ update: TransferUpdate) async {
        guard outgoing?.id == update.id else { return }
        await self.update(update)
    }

    private func update(_ update: TransferUpdate) async {
        switch update.phase {
        case .awaitingApproval, .running:
            if transfer?.id == update.id {
                switch transfer?.phase {
                case .complete, .rejected, .busy, .cancelled, .failed: return
                default: break
                }
                if let transfer, transfer.received > update.received { return }
            } else if case .running = update.phase, transfer != nil, outgoing?.id == update.id {
                return
            }
            terminalClear?.cancel()
            transfer = update
            return
        default:
            break
        }
        if offer?.id == update.id {
            offer = nil
            notifications.remove(update.id)
        }

        terminalClear?.cancel()
        transfer = update
        terminalClear = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) }
            catch { return }
            if self?.transfer?.id == update.id { self?.transfer = nil }
        }
        if case .complete(let saved?) = update.phase { await notifications.completed(saved, count: update.fileCount) }
    }

    func setClipboard(_ enabled: Bool) {
        clipboardEnabled = enabled
        defaults.set(enabled, forKey: "arcus.clipboard")
        if enabled { defaults.set(true, forKey: "arcus.clipboardExplained") }
        Task {
            await clipboard?.setEnabled(enabled)
            observePasteboard()
        }
    }

    var needsClipboardExplanation: Bool { !defaults.bool(forKey: "arcus.clipboardExplained") }

    private func observePasteboard() {
        pasteboard.setEnabled(clipboardEnabled) { [weak self] in await self?.sendClipboard($0) }
    }

    private func sendClipboard(_ text: String) async {
        guard clipboardEnabled else { return }
        do {
            if try await clipboard?.send(text) == true { notice = "clipboard_truncated" }
        } catch { notice = "clipboard_unavailable" }
    }

    private func receivedClipboard(_ text: String, hash: String) {
        guard clipboardEnabled else { return }
        pasteboard.receive(text, hash: hash)
        clipboardFlash = true
        flashClear?.cancel()
        flashClear = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(700)) }
            catch { return }
            self?.clipboardFlash = false
        }
    }

    func setAlias(_ text: String) {
        let value = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        guard !value.isEmpty, value.utf8.count <= 256, value != alias else { return }
        alias = value
        defaults.set(value, forKey: "arcus.alias")
        Task { await discovery?.announce() }
    }

    func changeSaveDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = saveDirectory
        panel.prompt = String(localized: "settings_select")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let bookmark = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil,
                                                relativeTo: nil)
            defaults.set(bookmark, forKey: Self.saveDirectoryKey)
            saveDirectory = Self.resolveDirectory(defaults)
            FileStore.recover(in: saveDirectory, owner: stagingOwner)
        } catch { notice = "settings_directory_error" }
    }

    private func receptionDirectory() -> URL {
        if let bookmark = defaults.data(forKey: Self.saveDirectoryKey) {
            defaults.set(bookmark, forKey: Self.receptionDirectoryKey)
        } else {
            defaults.removeObject(forKey: Self.receptionDirectoryKey)
        }
        return saveDirectory
    }

    private static func resolveDirectory(_ defaults: UserDefaults, key: String = saveDirectoryKey) -> URL {
        guard let bookmark = defaults.data(forKey: key) else { return FileStore.downloads }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return FileStore.downloads }
        if stale, url.startAccessingSecurityScopedResource() {
            defer { url.stopAccessingSecurityScopedResource() }
            if let updated = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil,
                                                    relativeTo: nil) {
                defaults.set(updated, forKey: key)
            }
        }
        return url
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { notice = "settings_login_error" }
        loginEnabled = SMAppService.mainApp.status == .enabled
        if enabled && !loginEnabled { notice = "settings_login_error" }
    }

    func setLanguage(_ value: String) {
        guard value != language else { return }
        language = value
        defaults.set(value, forKey: "arcus.language")
        if value == "system" { defaults.removeObject(forKey: "AppleLanguages") }
        else { defaults.set([value], forKey: "AppleLanguages") }
        notice = "settings_language_restart"
    }
}
