import AppKit
import AVFoundation
import ImageIO
import Quartz
import QuickLook
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

private typealias ChatState<Value> = SwiftUI.State<Value>

struct ConversationPanel<WindowPin: View>: View {
    let state: AppState
    let peer: LocalSend.Peer
    let windowPin: WindowPin
    let back: () -> Void
    @Environment(\.appearsActive) private var appearsActive

    @ChatState private var options = false
    @ChatState private var confirmingClear = false
    @ChatState private var deleting = false
    @ChatState private var renaming = false
    @ChatState private var newName = ""
    @ChatState private var sending = false
    @ChatState private var problem: LocalizedStringKey?
    @ChatState private var search = ""
    @ChatState private var days = 0
    @ChatState private var kind: ChatKind?
    @ChatState private var preview: URL?
    /// Files waiting to be sent from this conversation: picked, pasted (⌘V) or dropped.
    @ChatState private var staged: [URL] = []
    /// Cards of several files that are open as a list.
    @ChatState private var expanded: Set<UUID> = []
    @ChatState private var details: ChatRecord?

    private var draft: String { state.drafts[peer.id] ?? "" }
    private var messages: [ChatRecord] { state.chatHistory[peer.id] ?? [] }
    private var active: LocalSend.Peer? { state.panelDevices.first { $0.id == peer.id && $0.online } }
    /// What went wrong with something sent from here. The main page shows every notice; a conversation covers it.
    private var notice: String? {
        let own = ["chat_storage_error", "outbox_storage_error", "transfer_failed", "transfer_unsupported", "transfer_busy",
                   "transfer_file_limit", "transfer_disk_full", "transfer_pin", "transfer_insecure", "transfer_partial", "settings_directory_error", "device_offline"]
        return state.notice.flatMap { own.contains($0) || $0.hasPrefix("web_err_") ? $0 : nil }
    }
    private var canQueue: Bool { (active ?? peer).info.arcusChat == true }
    private var transcript: (records: [ChatRecord], status: [UUID: LocalizedStringKey]) {
        let archived = messages
        let delivered = Set(archived.filter(\.outgoing).map(\.id))
        var records = archived
        var status: [UUID: LocalizedStringKey] = [:]
        for item in state.pendingSends where item.peer == peer.id && item.conversation && !delivered.contains(item.id) {
            guard let text = item.text else { continue }
            records.append(ChatRecord(id: item.id, date: item.date, outgoing: true,
                                      kind: .text, body: text, bytes: Int64(text.utf8.count)))
            if item.paused {
                status[item.id] = "chat_paused"
            } else {
                status[item.id] = state.isSending(item.id) ? "outbox_sending" : "chat_pending"
            }
        }
        return (records.sorted { $0.date < $1.date }, status)
    }

    private func filtered(_ records: [ChatRecord]) -> [ChatRecord] {
        let since = days == 0 ? Date.distantPast : (Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .now)
        return records.filter {
            $0.date >= since && (kind == nil || $0.shownKind == kind)
                && (search.isEmpty || $0.body.localizedStandardContains(search))
        }
    }

    var body: some View {
        let transcript = transcript
        let visibleMessages = filtered(transcript.records)
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button(action: back) { Image(systemName: "chevron.left").frame(width: 24, height: 24) }
                    .accessibilityLabel(Text("settings_back"))
                VStack(alignment: .leading, spacing: 3) {
                    Text(active?.info.alias ?? peer.info.alias).font(.headline).lineLimit(1)
                    Text(LocalizedStringKey(active == nil ? "device_offline" : !peer.id.hasPrefix("web-") ? "device_online" :
                                                state.webAway(peer.id) ? "device_web_offline" : "device_web"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                OutboxQueueButton(state: state, peer: peer.id)
                windowPin
                PanelIconButton("chat_filters", symbol: "line.3.horizontal") {
                    options.toggle()
                }
                .popover(isPresented: $options) { filterOptions }
            }
            .buttonStyle(.borderless)
            Divider()
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if visibleMessages.isEmpty {
                            // Empty because nothing was said yet, or because the filters hide every message.
                            Text(transcript.records.isEmpty ? "chat_no_messages" : "chat_empty")
                                .font(.callout).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity).padding(.top, 28)
                        }
                        ForEach(ChatItem.make(visibleMessages)) { item in
                            let last = item.records[item.records.count - 1]
                            let status = last.outgoing ? transcript.status[last.id] : nil
                            if item.isGroup { groupRow(item, status: status) } else { messageRow(last, status: status) }
                        }
                        Color.clear.frame(height: 1).id("latest")
                    }
                    .padding(.horizontal, 2)
                }
                .onAppear { scroll.scrollTo("latest", anchor: .bottom) }
                .onChange(of: transcript.records.count, initial: true) { _, _ in
                    scroll.scrollTo("latest", anchor: .bottom)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let transfer = state.transfer, transfer.peerID == peer.id {
                switch transfer.phase {
                case .awaitingApproval:
                    Text("transfer_waiting").font(.caption).foregroundStyle(.secondary)
                case .running:
                    ProgressView(value: Double(transfer.received), total: Double(max(1, transfer.total)))
                case .failed, .rejected, .busy, .cancelled:
                    Text("transfer_failed").font(.caption).foregroundStyle(.secondary)
                case .nothing: Text("transfer_nothing").font(.caption).foregroundStyle(.secondary)
                case .complete: EmptyView()
                }
            }
            if state.webUploads[peer.id] != nil {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("outbox_sending").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
            if let notice {
                Text(state.localization.string(notice)).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !staged.isEmpty { tray }
            HStack(spacing: 8) {
                Button { pickFiles() } label: {
                    Image(systemName: "paperclip").frame(width: 24, height: 24)
                }
                .disabled(active == nil && !canQueue)
                .accessibilityLabel(Text("chat_attach"))
                TextField(LocalizedStringKey(canQueue ? "chat_placeholder" : "chat_text_unavailable"),
                          text: Binding { draft } set: { state.drafts[peer.id] = $0 })
                    .textFieldStyle(.roundedBorder)
                    .disabled(!canQueue || sending)
                    .onSubmit(send)
                // Shared design: the send button uses the orange-to-violet brand gradient on every platform.
                Button(action: send) {
                    Text("chat_send_short").font(.callout.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(LinearGradient(colors: [Color(red: 1, green: 0.54, blue: 0.24),
                                                            Color(red: 0.55, green: 0.36, blue: 0.96)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: .rect(cornerRadius: 12))
                        .opacity(canSend ? 1 : 0.45)
                }
                    .disabled(!canSend)
                    .accessibilityLabel(Text("chat_send"))
            }
            .buttonStyle(.borderless)
        }
        .background(PasteCatcher { stage($0) })
        .dropDestination(for: URL.self) { urls, _ in
            guard active != nil || canQueue else { return false }
            stage(urls.filter(\.isFileURL))
            return true
        }
        .onChange(of: peer.id) { _, _ in staged = [] }
        .onChange(of: draft) { _, text in if text.isEmpty, problem == "chat_send_error" { problem = nil } }
        .task(id: peer.id) { await state.loadChat(peer.id) }
        .onChange(of: appearsActive, initial: true) { _, active in state.chatVisibility(peer.id, visible: active) }
        .onDisappear { state.chatVisibility(peer.id, visible: false) }
        .quickLookPreview($preview)
        .alert(Text("file_details"), isPresented: Binding(get: { details != nil }, set: { if !$0 { details = nil } }),
               presenting: details) { record in
            if let url = record.attachment(in: peer.id) {
                Button("file_show_in_finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Button("ok", role: .cancel) {}
        } message: { record in Text(detailText(record)) }
        .alert("chat_clear", isPresented: $confirmingClear) {
            Button("chat_clear", role: .destructive) {
                Task { if !(await state.clearChat(peer.id)) { problem = "chat_storage_error" } }
            }
            Button("transfer_cancel", role: .cancel) {}
        } message: { Text("chat_clear_help") }
        .confirmDeviceDeletion($deleting, web: peer.id.hasPrefix("web-")) {
            Task {
                if await state.deleteDevice(peer.id) { back() } else { problem = "device_delete_failed" }
            }
        }
        .deviceRename($renaming, name: $newName) {
            Task { if !(await state.renameWebDevice(peer.id, to: newName)) { problem = "device_rename_failed" } }
        }
    }

    private var filterOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("chat_search", text: $search).textFieldStyle(.roundedBorder)
            Picker("chat_time", selection: $days) {
                Text("chat_all").tag(0)
                Text("chat_week").tag(7)
                Text("chat_month").tag(30)
            }
            Picker("chat_type", selection: $kind) {
                Text("chat_all").tag(ChatKind?.none)
                ForEach(ChatKind.allCases, id: \.self) { type in
                    Text(LocalizedStringKey("chat_kind_" + type.rawValue)).tag(Optional(type))
                }
            }
            Divider()
            Text(state.localization.string("chat_storage", ByteCountFormatter.string(
                fromByteCount: messages.reduce(Int64(0)) { $0 + $1.bytes }, countStyle: .file)))
                .font(.caption).foregroundStyle(.secondary)
            Button("chat_clear", role: .destructive) { options = false; confirmingClear = true }
                .disabled(messages.isEmpty)
            Divider()
            if peer.id.hasPrefix("web-") {
                Button("device_rename") {
                    options = false
                    newName = active?.info.alias ?? peer.info.alias
                    renaming = true
                }
            }
            Button("device_delete", role: .destructive) { options = false; deleting = true }
        }
        .padding(14)
        .frame(width: 270)
    }

    private var canSend: Bool {
        guard !sending else { return false }
        if !staged.isEmpty { return active != nil || canQueue }
        return canQueue && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = state.localization.string("transfer_picker_hint", state.localization.count(LocalSend.maxFiles))
        NSApp.activate()
        panel.begin { response in
            if response == .OK { stage(panel.urls) }
        }
    }

    private func stage(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let usable = urls.filter(FileStore.canSend)
        problem = usable.count < urls.count ? "transfer_unsupported" : nil
        for url in usable where !staged.contains(url) { staged.append(url) }
        if staged.count > LocalSend.maxFiles {
            staged = Array(staged.prefix(LocalSend.maxFiles))
            problem = "transfer_file_limit"
        }
    }

    private var tray: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(state.localization.string("tray_count", staged.count, LocalSend.maxFiles))
                .font(.caption).foregroundStyle(.secondary)
            // Swipe or scroll sideways to see every file.
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(staged, id: \.self) { url in
                        VStack(spacing: 3) {
                            ZStack(alignment: .topTrailing) {
                                TrayThumbnail(url: url)
                                Button { staged.removeAll { $0 == url } } label: {
                                    Image(systemName: "xmark.circle.fill").font(.system(size: 16))
                                        .foregroundStyle(.white, .black.opacity(0.6))
                                }
                                .buttonStyle(.plain).padding(3)
                                .accessibilityLabel(Text("file_remove"))
                            }
                            Text(url.lastPathComponent).font(.caption2).lineLimit(1).truncationMode(.middle)
                                .frame(width: 70)
                        }
                        .help(url.lastPathComponent)
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func send() {
        guard canSend else { return }
        if notice != nil { state.notice = nil }
        if !staged.isEmpty {
            let files = staged
            staged = []
            problem = nil
            state.send(files, to: peer.id, conversation: true)
            if !canQueue || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        }
        guard !sending, canQueue, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        sending = true
        problem = nil
        let value = draft
        Task {
            // What was typed meanwhile stays.
            if await state.sendChat(value, to: peer.id) { if draft == value { state.drafts[peer.id] = nil } }
            else { problem = value.utf8.count > 4096 ? "chat_too_long" : "chat_send_error" }
            sending = false
        }
    }

    private func messageRow(_ message: ChatRecord, status: LocalizedStringKey?) -> some View {
        VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
            if let url = message.attachment(in: peer.id) {
                Button { open(url) } label: { attachment(message, url: url) }
                    .buttonStyle(.plain)
                    .contextMenu { fileMenu(message, url: url) }
            } else {
                // Shared design: outgoing bubbles use the orange-to-violet brand gradient with white text.
                Text(message.body).font(.body).textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .foregroundStyle(message.outgoing ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                    .background(message.outgoing
                                ? AnyShapeStyle(LinearGradient(colors: [Color(red: 1, green: 0.54, blue: 0.24),
                                                                        Color(red: 0.55, green: 0.36, blue: 0.96)],
                                                               startPoint: .topLeading, endPoint: .bottomTrailing))
                                : AnyShapeStyle(Color.primary.opacity(0.08)),
                                in: UnevenRoundedRectangle(topLeadingRadius: 16,
                                                           bottomLeadingRadius: message.outgoing ? 16 : 6,
                                                           bottomTrailingRadius: message.outgoing ? 6 : 16,
                                                           topTrailingRadius: 16))
                    .contextMenu {
                        Button("file_copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(message.body, forType: .string)
                        }
                    }
            }
            HStack(spacing: 5) {
                if let status { Text(status) }
                Text(message.date, format: .dateTime.month(.abbreviated).day().hour().minute())
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: message.outgoing ? .trailing : .leading)
    }

    @ViewBuilder private func fileMenu(_ message: ChatRecord, url: URL) -> some View {
        Button("file_open") { open(url) }
        Button("file_open_with_app") { NSWorkspace.shared.open(url) }
        Button("file_copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([url as NSURL])
        }
        Button("file_save") { save(url) }
        Button("file_show_in_finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Divider()
        Button("file_details") { details = message }
    }

    /// Name, kind, exact size, picture size, when and with whom: what the menu's "File details" shows.
    private func detailText(_ record: ChatRecord) -> String {
        let text = state.localization
        let ext = (record.body as NSString).pathExtension
        let kind = UTType(filenameExtension: ext)?.localizedDescription ?? ext.uppercased()
        let size = ByteCountFormatter.string(fromByteCount: record.bytes, countStyle: .file)
        var lines = [text.string("details_name", record.body),
                     text.string("details_kind", kind.isEmpty ? "—" : kind),
                     // Below 1,000 bytes the short form already is the exact size; digits follow Arcus's language.
                     record.bytes < 1000 ? text.string("details_size_short", size) :
                        text.string("details_size", size, record.bytes.formatted(.number.locale(text.locale)))]
        if record.shownKind == .image, let url = record.attachment(in: peer.id),
           let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int {
            lines.append(text.string("details_dimensions", width, height))
        }
        let when = record.date.formatted(date: .long, time: .shortened)
        let who = active?.info.alias ?? peer.info.alias
        lines.append(text.string(record.outgoing ? "details_sent" : "details_received", when))
        lines.append(text.string(record.outgoing ? "details_to" : "details_from", who))
        return lines.joined(separator: "\n")
    }

    /// Several files sent together: one card with the first pictures and the count; a click lists them all.
    private func groupRow(_ item: ChatItem, status: LocalizedStringKey?) -> some View {
        let records = item.records
        let isOpen = expanded.contains(item.id)
        let total = records.reduce(Int64(0)) { $0 + $1.bytes }
        let outgoing = records[0].outgoing
        return VStack(alignment: outgoing ? .trailing : .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 9) {
                Button {
                    withAnimation(.snappy(duration: 0.28)) {
                        if isOpen { expanded.remove(item.id) } else { expanded.insert(item.id) }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 6) {
                            ForEach(Array(records.prefix(4).enumerated()), id: \.element.id) { index, record in
                                GroupTile(url: record.attachment(in: peer.id), kind: record.shownKind, name: record.body,
                                          more: index == 3 ? records.count - 4 : 0)
                            }
                        }
                        HStack(spacing: 6) {
                            Text(state.localization.string("group_summary", records.count,
                                                           ByteCountFormatter.string(fromByteCount: total, countStyle: .file)))
                                .font(.callout.weight(.medium))
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isOpen ? 180 : 0))
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                if isOpen {
                    Divider()
                    ForEach(records) { record in
                        if let url = record.attachment(in: peer.id) {
                            Button { open(url) } label: {
                                HStack(spacing: 9) {
                                    GroupTile(url: url, kind: record.shownKind, name: record.body, more: 0, side: 36)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(record.body).font(.callout).lineLimit(1).truncationMode(.middle)
                                        Text(ByteCountFormatter.string(fromByteCount: record.bytes, countStyle: .file))
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .help(record.body)
                            .contextMenu { fileMenu(record, url: url) }
                        }
                    }
                }
            }
            .padding(10).frame(width: 286, alignment: .leading)
            .background(.thinMaterial, in: .rect(cornerRadius: 14))
            HStack(spacing: 5) {
                if let status { Text(status) }
                Text(records[records.count - 1].date, format: .dateTime.month(.abbreviated).day().hour().minute())
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: outgoing ? .trailing : .leading)
    }

    /// Quick Look keeps the last address after its window closes, so the same file would not open a second
    /// time: clear it first, then show the file on the next turn of the run loop.
    private func open(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { problem = "chat_file_missing"; return }
        preview = nil
        DispatchQueue.main.async { preview = url }
    }

    private func save(_ url: URL) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        NSApp.activate()
        panel.begin { response in
            guard response == .OK, let target = panel.url else { return }
            do {
                if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
                try FileManager.default.copyItem(at: url, to: target)
            } catch { problem = "transfer_failed" }
        }
    }

    @ViewBuilder private func attachment(_ message: ChatRecord, url: URL) -> some View {
        let kind = message.shownKind
        if kind == .image || kind == .video {
            ChatThumbnail(url: url, video: kind == .video)
                .accessibilityLabel(Text(message.body))
        } else {
            HStack(spacing: 9) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 19, weight: .medium)).foregroundStyle(kind.tint)
                    .frame(width: 35, height: 35)
                    .background(kind.tint.opacity(0.15), in: .rect(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 3) {
                    Text(message.body).lineLimit(2).font(.callout)
                    Text(ByteCountFormatter.string(fromByteCount: message.bytes, countStyle: .file))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(8).frame(maxWidth: 265, alignment: .leading)
            .background(.thinMaterial, in: .rect(cornerRadius: 12))
        }
    }
}

private struct ChatThumbnail: View {
    let url: URL
    let video: Bool
    @ChatState private var thumbnail: NSImage?

    /// The bubble takes the picture's own shape, so there are no empty bands beside it: at most 240 × 260 points.
    /// Very wide or very tall pictures (long screenshots) stop at 120 × 90 points and are cropped to fill.
    private var box: CGSize {
        guard let size = thumbnail?.size, size.width > 0, size.height > 0 else { return CGSize(width: 208, height: 135) }
        let ratio = size.width / size.height
        if ratio >= 240.0 / 260.0 {
            return CGSize(width: 240, height: max(90, (240 / ratio).rounded()))
        }
        return CGSize(width: max(120, (260 * ratio).rounded()), height: 260)
    }

    var body: some View {
        ZStack {
            Color.primary.opacity(0.08)
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFill()
            } else {
                Image(systemName: video ? "video" : "photo").font(.title2).foregroundStyle(.secondary)
            }
            if video {
                Image(systemName: "play.circle.fill").font(.system(size: 37))
                    .foregroundStyle(.white, .black.opacity(0.65))
            }
        }
        .frame(width: box.width, height: box.height)
        .clipShape(.rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
        .task(id: url) {
            if video {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 480, height: 360)
                if let result = try? await generator.image(at: .zero) {
                    thumbnail = NSImage(cgImage: result.image, size: .zero)
                    return
                }
            }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 260, height: 260),
                                                       scale: 2, representationTypes: .thumbnail)
            thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}

private extension ChatKind {
    var symbol: String {
        switch self {
        case .pdf: "doc.richtext"
        case .spreadsheet: "tablecells"
        case .document: "doc.text"
        case .audio: "waveform"
        case .archive: "archivebox"
        default: "doc"
        }
    }

    var tint: Color {
        switch self {
        case .pdf: .red
        case .spreadsheet: .green
        case .document: .blue
        case .audio: .purple
        case .archive: .orange
        default: .secondary
        }
    }
}

/// A square in a card of several files: the picture, or the kind's symbol and extension; the fourth shows "+N".
private struct GroupTile: View {
    let url: URL?
    let kind: ChatKind
    let name: String
    let more: Int
    var side: CGFloat = 62
    @ChatState private var picture: NSImage?

    var body: some View {
        ZStack {
            Color.primary.opacity(0.08)
            if let picture {
                Image(nsImage: picture).resizable().scaledToFill()
            } else {
                VStack(spacing: 2) {
                    Image(systemName: kind == .image ? "photo" : kind == .video ? "video" : kind.symbol)
                        .font(.system(size: side * 0.3, weight: .medium)).foregroundStyle(kind.tint)
                    if side > 40 {
                        Text((name as NSString).pathExtension.uppercased()).font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            if kind == .video, picture != nil {
                Image(systemName: "play.circle.fill").font(.system(size: side * 0.32))
                    .foregroundStyle(.white, .black.opacity(0.6))
            }
            if more > 0 {
                Color.black.opacity(0.45)
                Text("+\(more)").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: side > 40 ? 10 : 8))
        .task(id: url) {
            guard let url, kind == .image || kind == .video else { return }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side),
                                                       scale: 2, representationTypes: .thumbnail)
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}

/// Small picture of a file waiting in the tray (Finder's icon when there is no preview).
private struct TrayThumbnail: View {
    let url: URL
    @ChatState private var picture: NSImage?

    var body: some View {
        ZStack {
            Color.primary.opacity(0.08)
            if let picture { Image(nsImage: picture).resizable().scaledToFill() }
        }
        .frame(width: 70, height: 70)
        .clipShape(.rect(cornerRadius: 10))
        .task(id: url) {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 70, height: 70),
                                                       scale: 2, representationTypes: .all)
            picture = (try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage)
                ?? NSWorkspace.shared.icon(forFile: url.path)
        }
    }
}

/// ⌘V in a conversation: files copied in Finder, or a picture such as a screenshot taken with
/// ⌃⇧⌘4, go to the tray. Plain text still goes into the message field as usual.
private struct PasteCatcher: NSViewRepresentable {
    let onFiles: ([URL]) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onFiles = onFiles
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) { view.onFiles = onFiles }

    final class CatcherView: NSView {
        var onFiles: (([URL]) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.window,
                      event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                      event.charactersIgnoringModifiers?.lowercased() == "v",
                      let files = Self.pastedFiles(), !files.isEmpty else { return event }
                self.onFiles?(files)
                return nil
            }
        }


        static func pastedFiles() -> [URL]? {
            let board = NSPasteboard.general
            if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
               !urls.isEmpty {
                return urls
            }
            // A picture without a file (screenshots copied to the clipboard, images copied from a browser).
            guard board.string(forType: .string) == nil else { return nil }
            let png: Data?
            if let data = board.data(forType: .png) { png = data }
            else if let data = board.data(forType: .tiff), let image = NSBitmapImageRep(data: data) {
                png = image.representation(using: .png, properties: [:])
            } else { png = nil }
            guard let png else { return nil }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let folder = FileManager.default.temporaryDirectory
                .appending(path: "Arcus-pasted/" + UUID().uuidString, directoryHint: .isDirectory)
            let file = folder.appending(path: "Arcus " + formatter.string(from: .now) + ".png")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try png.write(to: file)
                return [file]
            } catch { return nil }
        }
    }
}
