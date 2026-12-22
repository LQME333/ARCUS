import AppKit
import IOKit.ps
import Foundation
import Network
import UniformTypeIdentifiers
import Observation
import ServiceManagement

@MainActor @Observable
final class AppState {
    private static let autoSaveKey = "arcus.autoSaveIncoming"
    private static let saveDirectoryKey = "arcus.saveDirectory"
    private static let receptionDirectoryKey = "arcus.lastReceptionDirectory"
    private static let unreadChatsKey = "arcus.unreadChats"
    private let defaults = UserDefaults.standard
    private let slot = TransferSlot()
    private let notifications = NotificationService()
    private let pasteboard = PasteboardWatcher()
    private let conversations = ConversationStore()
    private let outbox = Outbox()
    private var outboxTask: Task<Void, Never>?
    private var nextOutboxCheck = Date.distantPast
    private var outboxRetryAfter: [String: Date] = [:]
    private var editingPending: Set<UUID> = []
    private var reminderRetryAfter: [String: Date] = [:]
    private var reminderTasks: Set<String> = []
    private static let remindedItemsKey = "arcus.remindedOutboxItems"
    private var remindedItems: Set<UUID> = [] {
        didSet {
            if remindedItems != oldValue {
                defaults.set(remindedItems.map(\.uuidString), forKey: Self.remindedItemsKey)
            }
        }
    }
    private var receiver: LocalSendReceiver?
    private var server: MiniHTTPServer?
    private var discovery: LocalSendDiscovery?
    private var clipboard: ClipboardChannel?
    private var expire: Task<Void, Never>?
    private var outgoing: (id: UUID, task: Task<Void, Never>)?
    private var filePicker: NSOpenPanel?
    private var pickTarget = (peer: "", conversation: false)
    /// Files waiting in the queue for a device that is busy with another transfer: when to try each again.
    private var fileRetryAfter: [UUID: Date] = [:]
    /// Held while something is being sent or received, so an idle Mac does not fall asleep halfway.
    @ObservationIgnored private var awake: (any NSObjectProtocol)?
    private var peersByID: [String: LocalSend.Peer] = [:]
    private var terminalClear: Task<Void, Never>?
    private var flashClear: Task<Void, Never>?
    private var networkListenerFailed = false
    private var discoveryFailed = false

    let web = WebConnection()
    /// Copies of files sent to web devices, by message id, until the next sync archives them in the conversation.
    private var webSentFiles: [UUID: (url: URL, bytes: Int64)] = [:]
    /// Offers newer releases from GitHub (see Updater).
    let updater = Updater()
    /// Files on their way to web devices, by device: the panel shows that Arcus is sending.
    private(set) var webUploads: [String: Int] = [:] { didSet { keepAwake() } }
    /// The last text each web device may not have got: sending it again keeps its id, so it cannot arrive twice.
    private var unconfirmedTexts: [String: (text: String, id: String, date: Date)] = [:]
    /// The latest messages of this Mac that a sync returned: they arrived, whatever became of their answer.
    private var deliveredIDs: [String] = []
    /// Text being written, by device. Kept here so that a sync can clear one that turns out to have been delivered.
    var drafts: [String: String] = [:]
    /// Messages and files being copied to the queue or handed to the web service: quitting now would lose them.
    private var handingOver = 0
    private let launched = Date.now
    private var webSyncing = false
    /// When the web service was last asked; the next time depends on `web.syncDelay`, which drops to 3 s on activity.
    private var lastWebSync = Date.distantPast
    /// A paired web device whose browser is closed: still reachable, but shown grey.
    func webAway(_ id: String) -> Bool { web.peers.first { $0.id == id }?.online == false }
    var webDevices: [LocalSend.Peer] {
        web.peers.map { LocalSend.Peer(info: .init(alias: $0.name, deviceType: "web", fingerprint: $0.id, arcusChat: true), host: "") }
    }
    /// Web activity (pairing, sending, receiving): ask the service again soon and keep asking often for a while.
    func webActive() {
        web.active()
    }
    func syncWeb() async {
        guard web.enrolled, !webSyncing else { return }
        webSyncing = true
        defer { webSyncing = false }
        do {
            let data = try await web.request("state", ["after":web.cursor, "type":Self.webDeviceType])
            let snapshot = try JSONDecoder().decode(WebSnapshot.self, from:data)
            if web.failures > 0 { web.failures = 0; web.notice = "" }
            let shape = { (peers: [WebPeer]) in peers.map { [$0.id, $0.name, $0.online == true ? "1" : "0"] } }
            if shape(web.peers) != shape(snapshot.peers) { web.peers = snapshot.peers }
            if snapshot.messages.contains(where: { $0.sender != fingerprint }) { webActive() }
            for m in snapshot.messages {
                let sent = m.sender == fingerprint
                let peer = sent ? m.recipient : m.sender
                if let originalName = m.file {
                    let filename = FileStore.validName(originalName) ? originalName : "Arcus-\(m.seq).bin"
                    let temp: URL, size: Int64
                    // A file this Mac just sent is archived from the copy kept at sending, not downloaded again.
                    if sent, let kept = webSentFiles.removeValue(forKey: m.id) {
                        (temp, size) = kept
                    } else {
                        let data: Data
                        do { data = try await web.request("file",["seq":m.seq]) }
                        catch let error as WebFailure where error.gone {
                            // Expired on the service: say so in the conversation and go on with the next message.
                            try await storeChat(ChatEnvelope(id: m.id, sender: m.sender, text: localization.string("web_file_expired", filename)),
                                                peer: peer, outgoing: sent, date: Date(timeIntervalSince1970: m.date/1000))
                            web.cursor = m.seq
                            continue
                        }
                        temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                        try await Task.detached { try data.write(to: temp, options: .atomic) }.value
                        size = Int64(data.count)
                    }
                    defer { try? FileManager.default.removeItem(at:temp) }
                    let record = ChatRecord(id:m.id,date:Date(timeIntervalSince1970:m.date/1000),outgoing:sent,
                                            kind:ChatKind(filename:filename,mime:UTType(filenameExtension:(filename as NSString).pathExtension)?.preferredMIMEType ?? ""),body:filename,bytes:size)
                    try await appendChat(record,peer:peer,attachment:temp)
                } else {
                    try await storeChat(ChatEnvelope(id:m.id,sender:m.sender,text:m.body),peer:peer,outgoing:sent,date:Date(timeIntervalSince1970:m.date/1000))
                }
                // It did arrive and is in the conversation: the same text again is a new message, and the draft
                // kept for sending it again is no longer needed.
                if sent {
                    deliveredIDs = deliveredIDs.suffix(63) + [m.id.uuidString]
                    if let text = unconfirmedTexts[peer], text.id == m.id.uuidString {
                        unconfirmedTexts[peer] = nil
                        if drafts[peer]?.trimmingCharacters(in: .whitespacesAndNewlines) == text.text { drafts[peer] = nil }
                    }
                }
                web.cursor = m.seq
            }
        } catch { web.failures += 1; web.notice = webMessage(error) }
    }

    /// The explanation of a failed request to the Arcus service, in the app's language.
    func webMessage(_ error: Error) -> String {
        localization.string((error as? WebFailure)?.key ?? "web_err_offline")
    }

    let fingerprint: String
    private let stagingOwner: UUID
    private(set) var alias: String
    private(set) var saveDirectory: URL
    private(set) var language: String
    private(set) var localization: ArcusLocalization
    private(set) var loginEnabled = SMAppService.mainApp.status == .enabled
    private(set) var autoSaveIncoming: Bool
    private(set) var clipboardEnabled: Bool
    private(set) var clipboardFlash = false
    private(set) var devices: [LocalSend.Peer] = []
    /// Whether each of `devices` was online when the list was last replaced (see `refreshPeers`).
    @ObservationIgnored private var shownOnline: [Bool] = []
    private(set) var chatHistory: [String: [ChatRecord]] = [:]
    private(set) var chatContacts: [String: String] = [:]
    private(set) var unreadChats: Set<String> = []
    private(set) var pendingSends: [PendingSend] = []
    private(set) var sendingPending: UUID?
    private var visibleChat: String?
    private(set) var transfer: TransferUpdate? { didSet { keepAwake() } }
    var directTransfer: TransferUpdate? { transfer?.incomingChat == true ? nil : transfer }
    private(set) var offer: IncomingOffer?
    private(set) var lastReceipt: TransferUpdate?
    private(set) var hasUnseenAutoSave = false
    var notice: String?

    var networkIssue: Bool { networkListenerFailed || discoveryFailed }
    var menuSymbol: String { offer != nil ? "arrow.down.circle.fill" : clipboardFlash ? "clipboard.fill" : "arrow.left.arrow.right" }
    var panelDevices: [LocalSend.Peer] {
        let visible = Set(devices.map(\.id))
        var known = chatContacts
        for item in pendingSends where known[item.peer] == nil { known[item.peer] = item.alias }
        let offline = known.filter { !visible.contains($0.key) && !$0.key.hasPrefix("web-") }.map { id, name in
            LocalSend.Peer(info: .init(alias: name, deviceType: "", fingerprint: id, arcusChat: true),
                           host: "", lastSeen: .distantPast)
        }.sorted { $0.info.alias.localizedStandardCompare($1.info.alias) == .orderedAscending }
        return devices + webDevices + offline
    }

    init() {
        let defaults = UserDefaults.standard
        let installation = defaults.string(forKey: "arcus.fingerprint").flatMap(UUID.init(uuidString:)) ?? UUID()
        stagingOwner = installation
        fingerprint = installation.uuidString.lowercased()
        defaults.set(fingerprint, forKey: "arcus.fingerprint")
        alias = defaults.string(forKey: "arcus.alias") ?? Host.current().localizedName ?? "Mac"
        let preferredLanguage = defaults.string(forKey: "arcus.language") ?? "system"
        language = preferredLanguage
        // Older builds set a process-wide language preference that required restarting.
        defaults.removeObject(forKey: "AppleLanguages")
        localization = ArcusLocalization(language: preferredLanguage)
        clipboardEnabled = defaults.bool(forKey: "arcus.clipboard")
        // A temporary auto-save session should return to manual approval after the timer is removed.
        if defaults.object(forKey: "arcus.receiveDeadline") != nil || defaults.integer(forKey: "arcus.receiveMinutes") > 0 {
            defaults.set(false, forKey: Self.autoSaveKey)
        }
        defaults.removeObject(forKey: "arcus.receiveDeadline")
        defaults.removeObject(forKey: "arcus.receiveMinutes")
        autoSaveIncoming = defaults.bool(forKey: Self.autoSaveKey)
        chatContacts = defaults.dictionary(forKey: "arcus.chatContacts") as? [String: String] ?? [:]
        unreadChats = Set(defaults.stringArray(forKey: Self.unreadChatsKey) ?? [])
        remindedItems = Set((defaults.stringArray(forKey: Self.remindedItemsKey) ?? []).compactMap(UUID.init(uuidString:)))
        saveDirectory = Self.resolveDirectory(defaults)
    }

    /// Laptop or desktop, for this Mac's icon on the web devices.
    static var webDeviceType: String { modelFamily == "MacBook" ? "laptop" : "desktop" }
    private static let modelFamily: String = {
        let power = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(power).takeRetainedValue() as NSArray
        for source in sources {
            let details = IOPSGetPowerSourceDescription(power, source as CFTypeRef).takeUnretainedValue() as NSDictionary
            if details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType { return "MacBook" }
        }
        return "Mac desktop"
    }()

    /// HTTP port this Mac listens on; it moves off 53317 when another app (often LocalSend) holds it.
    private var httpPort: UInt16 = LocalSend.port

    private var info: LocalSend.Device {
        LocalSend.Device(alias: alias, deviceModel: Self.modelFamily, deviceType: "desktop",
                         fingerprint: fingerprint, port: Int(httpPort), arcusChat: true)
    }

    /// Listens on 53317, or on 53319… when that port is taken. Peers use the port we announce.
    private func listen(_ receiver: LocalSendReceiver, port: UInt16 = LocalSend.port) {
        do {
            let server = try MiniHTTPServer(port: port) { request, stream in try await receiver.handle(request, stream: stream) }
            server.start { [weak self, weak server] state in
                Task { @MainActor in
                    guard let self, let server, self.server === server else { return }
                    switch state {
                    case .ready:
                        self.networkListenerFailed = false
                        self.httpPort = port
                        if port != LocalSend.port { self.notice = "port_moved" }
                        await self.discovery?.announce()
                    case .failed(let error):
                        if case .posix(.EADDRINUSE) = error, port < 53339 {
                            server.stop()
                            self.listen(receiver, port: port == LocalSend.port ? 53319 : port + 1)
                        } else { self.networkListenerFailed = true }
                    case .waiting: self.networkListenerFailed = true
                    default: break
                    }
                }
            }
            self.server = server
        } catch { networkListenerFailed = true }
    }

    func start() {
        guard receiver == nil else { return }
        let lastReception = Self.resolveDirectory(defaults, key: Self.receptionDirectoryKey)
        let owner = stagingOwner
        for directory in [lastReception, saveDirectory, FileStore.downloads, LocalSendReceiver.chatStaging] {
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
            updates: { [weak self] in await self?.update($0) },
            message: { [weak self] envelope, host in
                guard let self else { throw HTTPFailure(503) }
                try await self.receiveChat(envelope, host: host)
            },
            attachment: { [weak self] url, file, peer in
                guard let self else { throw HTTPFailure(503) }
                try await self.archiveChatFile(url, file: file, peer: peer, outgoing: false)
            }
        )
        self.receiver = receiver
        Task { await outbox.recover(); await reloadOutbox() }
        notifications.decision = { [weak self] id, accept in self?.decide(id, accept: accept) }
        notifications.configure(using: localization)
        updater.mayQuit = { [weak self] in
            guard let self else { return true }
            return self.outgoing == nil && self.sendingPending == nil && self.offer == nil && self.transfer == nil
                && self.webUploads.isEmpty && self.handingOver == 0
        }
        updater.found = { [weak self] release in
            guard let self else { return }
            Task { await self.notifications.update(release.version, using: self.localization) }
        }
        listen(receiver)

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
                self?.checkOutbox()
                if let self, Date.now.timeIntervalSince(self.launched) > 15 { self.updater.maybeCheck() }
                if let self, self.web.enrolled, Date.now >= self.lastWebSync.addingTimeInterval(self.web.syncDelay) {
                    self.lastWebSync = .now
                    Task { await self.syncWeb() }
                }
            }
        }
    }

    private func setDiscoveryIssue(_ failed: Bool) { discoveryFailed = failed }

    private func discovered(_ device: LocalSend.Device, host: String) async {
        guard device.fingerprint != fingerprint else { return }
        // While a device is known to use https, an http announcement with its name is not believed.
        if peersByID[device.fingerprint]?.info.protocolName == "https", device.protocolName != "https" { return }
        peersByID[device.fingerprint] = LocalSend.Peer(info: device, host: host)
        await refreshPeers()
    }

    /// Runs every second. The device list is replaced only when something shown changes (a device, its name or
    /// address, or whether it is online), so the open panel is not redrawn every second for nothing.
    private func refreshPeers() async {
        let now = Date.now
        peersByID = peersByID.filter { now.timeIntervalSince($0.value.lastSeen) < 60 }
        let current = peersByID.values.sorted { $0.info.alias.localizedStandardCompare($1.info.alias) == .orderedAscending }
        if PeerListing.changed(shown: devices, shownOnline: shownOnline, current: current, now: now) {
            devices = current
            shownOnline = current.map { $0.online(at: now) }
        }
        await clipboard?.updatePeers(current)
    }

    private func showOffer(_ incoming: IncomingOffer) async {
        if autoSaveIncoming {
            await receiver?.decide(incoming.id, accept: true, automatically: true)
            return
        }
        offer = incoming
        await notifications.offer(incoming, using: localization)
        if offer?.id != incoming.id { notifications.remove(incoming.id) }
    }

    func decide(_ id: UUID, accept: Bool) {
        if offer?.id == id { offer = nil }
        notifications.remove(id)
        Task { await receiver?.decide(id, accept: accept) }
    }

    func pickFile(for peerID: String, conversation: Bool = false) {
        NSApp.activate()
        // One panel at a time: when it is already open, it now chooses files for the device just clicked.
        pickTarget = (peerID, conversation)
        if let filePicker {
            filePicker.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = localization.string("transfer_send")
        panel.message = localization.string("transfer_picker_hint", localization.count(LocalSend.maxFiles))
        filePicker = panel
        panel.begin { [weak self] response in
            guard let self else { return }
            self.filePicker = nil
            if response == .OK { self.send(panel.urls, to: self.pickTarget.peer, conversation: self.pickTarget.conversation) }
        }
    }

    func send(_ files: [URL], to peerID: String, conversation: Bool = false) {
        guard !files.isEmpty else { return }
        if peerID.hasPrefix("web-") {
            webUploads[peerID, default: 0] += 1
            Task {
                defer {
                    let left = webUploads[peerID, default: 1] - 1
                    webUploads[peerID] = left > 0 ? left : nil
                }
                do {
                    for url in files {
                        webActive()
                        let id = UUID()
                        let (payload, copy) = try await Self.webAttachment(url, id: id, to: peerID)
                        // Registered first: a sync running meanwhile may already list the message.
                        webSentFiles[id] = copy
                        do { _ = try await web.request("send", payload: payload) }
                        catch {
                            if webSentFiles.removeValue(forKey: id) != nil { try? FileManager.default.removeItem(at: copy.url) }
                            throw error
                        }
                    }
                    await syncWeb()
                } catch let error as WebFailure { notice = error.key }
                catch let error as HTTPFailure { notice = error.status == 413 ? "web_err_file_limit" : "transfer_unsupported" }
                catch { notice = FileStore.problem(error) == "transfer_disk_full" ? "transfer_disk_full" : "transfer_failed" }
            }
            return
        }
        guard files.count <= LocalSend.maxFiles else { notice = "transfer_file_limit"; return }
        if let peer = panelDevices.first(where: { $0.id == peerID && $0.info.arcusChat == true }) {
            handingOver += 1
            Task {
                defer { handingOver -= 1 }
                do {
                    try await outbox.enqueue(peer: peer, files: files, conversation: conversation)
                    await reloadOutbox()
                    checkOutbox(immediate: true)
                } catch is HTTPFailure { notice = "transfer_unsupported" }
                catch { notice = FileStore.problem(error) == "transfer_disk_full" ? "transfer_disk_full" : "outbox_storage_error" }
            }
            return
        }
        guard outgoing == nil, sendingPending == nil else { notice = "transfer_busy"; return }
        guard let peer = peersByID[peerID], peer.online else { notice = "device_offline"; return }
        let id = UUID()
        let task = Task { [self] in
            guard await slot.acquire(id) else {
                outgoing = nil
                notice = "transfer_busy"
                return
            }
            let sent: (@Sendable (URL, LocalSend.File) async throws -> Void)?
            if conversation {
                sent = { [weak self] url, file in
                    guard let self else { return }
                    do { try await self.archiveChatFile(url, file: file, peer: peerID, outgoing: true) }
                    catch { await MainActor.run { self.notice = "chat_storage_error" } }
                }
            } else { sent = nil }
            await LocalSendClient.send(id: id, files: files, to: peer, as: info, conversation: conversation,
                                       sent: sent) { [weak self] update in
                await self?.updateOutgoing(update)
            }
            await slot.release(id)
            if outgoing?.id == id { outgoing = nil }
        }
        outgoing = (id, task)
    }

    /// Reads a file for a web device off the main thread: a private copy, so the conversation keeps exactly the
    /// bytes that were sent, and the JSON body of the request (32 MiB at most, sent as base64).
    @concurrent
    private nonisolated static func webAttachment(_ source: URL, id: UUID, to peer: String) async throws
        -> (payload: Data, copy: (url: URL, bytes: Int64)) {
        let scope = source.startAccessingSecurityScopedResource()
        defer { if scope { source.stopAccessingSecurityScopedResource() } }
        guard FileStore.canSend(source) else { throw HTTPFailure(400) }
        guard try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max <= 33554432 else { throw HTTPFailure(413) }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.copyItem(at: source, to: copy)
        do {
            let data = try Data(contentsOf: copy)
            guard data.count <= 33554432 else { throw HTTPFailure(413) }
            let body: [String: Any] = ["id": id.uuidString, "to": peer, "body": "", "file": FileStore.webName(source.lastPathComponent),
                                       "data": data.base64EncodedString()]
            return (try JSONSerialization.data(withJSONObject: body), (copy, Int64(data.count)))
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }

    func loadChat(_ peer: String) async {
        chatHistory[peer] = await conversations.records(for: peer)
    }

    func chatVisibility(_ peer: String, visible: Bool) {
        if visible {
            visibleChat = peer
            if unreadChats.remove(peer) != nil { saveUnreadChats() }
        } else if visibleChat == peer {
            visibleChat = nil
        }
    }

    private func saveUnreadChats() {
        defaults.set(Array(unreadChats), forKey: Self.unreadChatsKey)
    }

    func clearChat(_ peer: String) async -> Bool {
        do {
            try await conversations.clear(peer)
            chatHistory[peer] = []
            chatContacts.removeValue(forKey: peer)
            if unreadChats.remove(peer) != nil { saveUnreadChats() }
            defaults.set(chatContacts, forKey: "arcus.chatContacts")
            return true
        } catch { return false }
    }

    /// Removes a device from this Mac: its conversation, attachment copies and queued sends.
    /// A web device is also deleted from the Arcus service together with its stored messages.
    func deleteDevice(_ peer: String) async -> Bool {
        do {
            if peer.hasPrefix("web-") {
                _ = try await web.request("remove", ["peer": peer])
                web.peers.removeAll { $0.id == peer }
            }
            for item in pendingSends where item.peer == peer && !isSending(item.id) {
                try await outbox.discard(item.id)
            }
            await reloadOutbox()
        } catch { return false }
        drafts[peer] = nil
        unconfirmedTexts[peer] = nil
        return await clearChat(peer)
    }

    func renameWebDevice(_ peer: String, to name: String) async -> Bool {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard peer.hasPrefix("web-"), !value.isEmpty, value.count <= 64 else { return false }
        do {
            _ = try await web.request("rename", ["peer": peer, "name": value])
            await syncWeb()
            return true
        } catch { return false }
    }

    func sendChat(_ value: String, to peerID: String) async -> Bool {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 4096,
              let peer = panelDevices.first(where: { $0.id == peerID && $0.info.arcusChat == true }) else {
            return false
        }
        handingOver += 1
        defer { handingOver -= 1 }
        do {
            if peerID.hasPrefix("web-") {
                webActive()
                let retry = unconfirmedTexts[peerID].flatMap { $0.text == text && $0.date.timeIntervalSinceNow > -300 ? $0.id : nil }
                let id = retry ?? UUID().uuidString
                unconfirmedTexts[peerID] = (text, id, .now)
                do { _ = try await web.request("send",["id":id,"to":peerID,"body":text]) }
                // A sync that ran meanwhile already found it delivered.
                catch { return deliveredIDs.contains(id) }
                if unconfirmedTexts[peerID]?.id == id { unconfirmedTexts[peerID] = nil }
                await syncWeb()
                return true
            }
            try await outbox.enqueue(peer: peer, text: text, conversation: true)
            await reloadOutbox()
            checkOutbox(immediate: true)
            return true
        } catch { return false }
    }

    func revisePending(_ item: PendingSend, discard: Bool) async {
        guard !isSending(item.id), editingPending.insert(item.id).inserted else { return }
        defer { editingPending.remove(item.id) }
        do {
            if discard { try await outbox.discard(item.id) }
            else { try await outbox.pause(item.id, false) }
            await reloadOutbox()
            checkOutbox(immediate: true)
        } catch { notice = "outbox_storage_error" }
    }

    /// Whether a queued message or file is being sent right now.
    func isSending(_ id: UUID) -> Bool { sendingPending == id || outgoing?.id == id }

    private func reloadOutbox() async {
        pendingSends = await outbox.all()
        let pendingIDs = Set(pendingSends.map(\.id))
        fileRetryAfter = fileRetryAfter.filter { pendingIDs.contains($0.key) }
        let pendingPeers = Set(pendingSends.map(\.peer))
        outboxRetryAfter = outboxRetryAfter.filter { pendingPeers.contains($0.key) }
        reminderRetryAfter = reminderRetryAfter.filter { pendingPeers.contains($0.key) }
        remindedItems.formIntersection(pendingSends.map(\.id))
    }

    private func checkOutbox(immediate: Bool = false) {
        guard !pendingSends.isEmpty, immediate || .now >= nextOutboxCheck else { return }
        nextOutboxCheck = Date.now.addingTimeInterval(5)
        let offlinePeers = Set(pendingSends.lazy.filter { !$0.paused }.map(\.peer))
        for peer in offlinePeers where peersByID[peer]?.online != true {
            notifyWaiting(peer)
        }
        guard outboxTask == nil else { return }
        outboxTask = Task { [weak self] in
            guard let self else { return }
            await drainOutbox()
            outboxTask = nil
        }
    }

    private func drainOutbox() async {
        let waiting = pendingSends.filter { !$0.paused && !editingPending.contains($0.id) && !isSending($0.id) }
        // Files wait while another transfer runs, here or on the other device; messages do not wait for them.
        let free = outgoing == nil && offer == nil && !transferring
        guard let item = waiting.first(where: {
            peersByID[$0.peer]?.online == true && (outboxRetryAfter[$0.peer] ?? .distantPast) <= .now
                && ($0.text != nil || free && (fileRetryAfter[$0.id] ?? .distantPast) <= .now)
        }), let peer = peersByID[item.peer] else { return }
        sendingPending = item.id
        defer { sendingPending = nil }
        do {
            let remote = try await LocalSendClient.register(with: peer, as: info)
            guard remote.fingerprint == peer.id, remote.arcusChat == true else { throw HTTPFailure(403) }
        } catch {
            outboxRetryAfter[item.peer] = Date.now.addingTimeInterval(15)
            notifyWaiting(item.peer)
            return
        }
        do {
            if let text = item.text {
                let envelope = ChatEnvelope(id: item.id, sender: fingerprint, text: text)
                let request = try LocalSendClient.json("arcus-chat", to: peer, envelope, timeout: 8)
                let client = LocalSendClient.session(for: peer)
                defer { client.finishTasksAndInvalidate() }
                let (_, response) = try await client.data(for: request)
                try LocalSendClient.validate(response)
                try await storeChat(envelope, peer: item.peer, outgoing: true, date: item.date)
                try await outbox.discard(item.id)
                nextOutboxCheck = .distantPast // the next one goes at once, not 5 s later
            } else {
                guard outgoing == nil else { return }
                let files = await outbox.sources(item)
                guard await slot.acquire(item.id) else { return }
                do { try await outbox.pause(item.id, true) }
                catch { await slot.release(item.id); throw error }
                let task = Task { [self] in
                    let result = await LocalSendClient.send(id: item.id, files: files, to: peer, as: info,
                                                             conversation: item.conversation, partial: false, sent: { [self] url, file in
                        if item.conversation {
                            do { try await archiveChatFile(url, file: file, peer: item.peer, outgoing: true) }
                            catch { await MainActor.run { self.notice = "chat_storage_error" } }
                        }
                        try await outbox.acknowledgeFile(item.id)
                    }) { [weak self] update in
                        await self?.updateOutgoing(update)
                    }
                    if case .busy = result {
                        try? await outbox.pause(item.id, false)
                        fileRetryAfter[item.id] = Date.now.addingTimeInterval(15)
                    }
                    await slot.release(item.id)
                    // Read the queue before letting go of the item, so it cannot be picked again as still waiting.
                    await reloadOutbox()
                    if outgoing?.id == item.id { outgoing = nil }
                    nextOutboxCheck = .distantPast
                }
                // Not awaited: messages keep going out during a long file.
                outgoing = (item.id, task)
                return
            }
        } catch let error as HTTPFailure where error.status == 503 {
            outboxRetryAfter[item.peer] = Date.now.addingTimeInterval(15)
            notifyWaiting(item.peer)
        } catch let error as HTTPFailure where [400, 403, 404].contains(error.status) {
            try? await outbox.pause(item.id, true)
        } catch {
            outboxRetryAfter[item.peer] = Date.now.addingTimeInterval(15)
        }
        await reloadOutbox()
    }

    private func notifyWaiting(_ peer: String) {
        guard (reminderRetryAfter[peer] ?? .distantPast) <= .now, !reminderTasks.contains(peer) else { return }
        let waiting = pendingSends.filter {
            $0.peer == peer && !$0.paused && !editingPending.contains($0.id) && !remindedItems.contains($0.id)
        }
        guard !waiting.isEmpty else { return }
        reminderTasks.insert(peer)
        Task { [weak self] in
            guard let self else { return }
            defer { reminderTasks.remove(peer) }
            if await PushReminder.send(for: peer) {
                let pending = Set(pendingSends.map(\.id))
                remindedItems.formUnion(waiting.lazy.map(\.id).filter { pending.contains($0) })
            }
            if pendingSends.contains(where: { $0.peer == peer }) {
                reminderRetryAfter[peer] = Date.now.addingTimeInterval(60)
            }
        }
    }

    private func receiveChat(_ envelope: ChatEnvelope, host: String) async throws {
        guard let peer = peersByID[envelope.sender], peer.host == host, peer.info.arcusChat == true else {
            throw HTTPFailure(403)
        }
        try await storeChat(envelope, peer: envelope.sender, outgoing: false)
    }

    private func storeChat(_ envelope: ChatEnvelope, peer: String, outgoing: Bool, date: Date = .now) async throws {
        let record = ChatRecord(id: envelope.id, date: date, outgoing: outgoing,
                                kind: .text, body: envelope.text, bytes: Int64(envelope.text.utf8.count))
        try await appendChat(record, peer: peer)
    }

    private func archiveChatFile(_ url: URL, file: LocalSend.File, peer: String, outgoing: Bool) async throws {
        let record = ChatRecord(id: UUID(), date: .now, outgoing: outgoing,
                                kind: ChatKind(filename: file.fileName, mime: file.fileType),
                                body: file.fileName, bytes: file.size)
        try await appendChat(record, peer: peer, attachment: url)
    }

    private func appendChat(_ record: ChatRecord, peer: String, attachment: URL? = nil) async throws {
        let result = try await conversations.append(record, peer: peer, attachment: attachment,
                                                    moveAttachment: !record.outgoing)
        chatHistory[peer] = result.records
        guard result.inserted else { return }
        rememberChatContact(peer)
        if !record.outgoing, visibleChat != peer, unreadChats.insert(peer).inserted { saveUnreadChats() }
    }

    private func rememberChatContact(_ peer: String) {
        let name = web.peers.first(where: { $0.id == peer })?.name ?? peersByID[peer]?.info.alias ?? chatContacts[peer] ?? pendingSends.first { $0.peer == peer }?.alias ?? peer
        guard chatContacts[peer] != name else { return }
        chatContacts[peer] = name
        defaults.set(chatContacts, forKey: "arcus.chatContacts")
    }

    private var transferring: Bool {
        switch transfer?.phase {
        case .awaitingApproval, .running: true
        default: false
        }
    }

    /// An idle Mac goes to sleep even with a transfer running, which would cut it off.
    private func keepAwake() {
        let busy = transferring || !webUploads.isEmpty
        if busy, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Transferring files")
        } else if !busy, let activity = awake {
            ProcessInfo.processInfo.endActivity(activity)
            awake = nil
        }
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
                case .complete, .rejected, .busy, .cancelled, .failed, .nothing: return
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
        // The card disappears after 3 s; a full disk or a missing folder is explained until it is dismissed.
        if let problem = update.problem { notice = problem }

        terminalClear?.cancel()
        transfer = update
        terminalClear = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) }
            catch { return }
            if self?.transfer?.id == update.id { self?.transfer = nil }
        }
        if !update.incomingChat, case .complete(let saved?) = update.phase {
            lastReceipt = update
            if update.acceptedAutomatically { hasUnseenAutoSave = true }
            await notifications.completed(saved, count: update.fileCount, using: localization)
        }
    }

    func dismissReceipt() {
        lastReceipt = nil
        hasUnseenAutoSave = false
    }

    func setAutoSave(_ enabled: Bool) {
        autoSaveIncoming = enabled
        defaults.set(enabled, forKey: Self.autoSaveKey)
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
        panel.prompt = localization.string("settings_select")
        // A menu bar app must come to the front first, or the panel can open behind other windows.
        NSApp.activate()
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
        localization = ArcusLocalization(language: value)
        defaults.set(value, forKey: "arcus.language")
        notifications.setLanguage(localization)
    }
}

struct ArcusLocalization {
    let locale: Locale
    private let bundle: Bundle

    init(language: String) {
        let system = CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication,
                                            kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
        let preferences = language == "system" ? (system ?? Locale.preferredLanguages) : [language]
        let selected = Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: preferences)
            .first ?? "en"
        let localizationURL = Bundle.main.url(forResource: selected, withExtension: "lproj")
        bundle = localizationURL.flatMap(Bundle.init(url:)) ?? .main
        locale = Locale(identifier: selected)
    }

    func string(_ key: String, _ arguments: CVarArg...) -> String {
        let value = bundle.localizedString(forKey: key, value: nil, table: nil)
        return arguments.isEmpty ? value : String(format: value, locale: locale, arguments: arguments)
    }

    func count(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    func bytes(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .file).locale(locale))
    }

    func fileName(_ name: String?, count number: Int) -> String {
        name ?? string("transfer_batch_name", count(number))
    }
}
