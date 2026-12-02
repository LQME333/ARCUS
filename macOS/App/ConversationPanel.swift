import AppKit
import AVFoundation
import Quartz
import QuickLook
import QuickLookThumbnailing
import SwiftUI

private typealias ChatState<Value> = SwiftUI.State<Value>

struct ConversationPanel<WindowPin: View>: View {
    let state: AppState
    let peer: LocalSend.Peer
    let windowPin: WindowPin
    let back: () -> Void
    @Environment(\.appearsActive) private var appearsActive

    @ChatState private var draft = ""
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

    private var messages: [ChatRecord] { state.chatHistory[peer.id] ?? [] }
    private var active: LocalSend.Peer? { state.panelDevices.first { $0.id == peer.id && $0.online } }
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
                status[item.id] = state.sendingPending == item.id ? "outbox_sending" : "chat_pending"
            }
        }
        return (records.sorted { $0.date < $1.date }, status)
    }

    private func filtered(_ records: [ChatRecord]) -> [ChatRecord] {
        let since = days == 0 ? Date.distantPast : (Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .now)
        return records.filter {
            $0.date >= since && (kind == nil || $0.kind == kind)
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
                    Text(LocalizedStringKey(active == nil ? "device_offline" : "device_online"))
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
                        ForEach(visibleMessages) { message in
                            messageRow(message, status: message.outgoing ? transcript.status[message.id] : nil)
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
                case .complete: EmptyView()
                }
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
            if state.notice == "chat_storage_error" { Text("chat_storage_error").font(.caption).foregroundStyle(.red) }
            if state.notice == "outbox_storage_error" { Text("outbox_storage_error").font(.caption).foregroundStyle(.red) }
            HStack(spacing: 8) {
                Button { state.pickFile(for: peer.id, conversation: true) } label: {
                    Image(systemName: "paperclip").frame(width: 24, height: 24)
                }
                .disabled(active == nil && !canQueue)
                .accessibilityLabel(Text("chat_attach"))
                TextField(LocalizedStringKey(canQueue ? "chat_placeholder" : "chat_text_unavailable"),
                          text: $draft)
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
                        .opacity(sending || !canQueue || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                }
                    .disabled(sending || !canQueue || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel(Text("chat_send"))
            }
            .buttonStyle(.borderless)
        }
        .task(id: peer.id) { await state.loadChat(peer.id) }
        .onChange(of: appearsActive, initial: true) { _, active in state.chatVisibility(peer.id, visible: active) }
        .onDisappear { state.chatVisibility(peer.id, visible: false) }
        .quickLookPreview($preview)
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

    private func send() {
        guard !sending, canQueue, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        sending = true
        problem = nil
        let value = draft
        Task {
            if await state.sendChat(value, to: peer.id) { draft = "" }
            else { problem = value.utf8.count > 4096 ? "chat_too_long" : "chat_send_error" }
            sending = false
        }
    }

    private func messageRow(_ message: ChatRecord, status: LocalizedStringKey?) -> some View {
        VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
            if let url = message.attachment(in: peer.id) {
                Button { preview = url } label: { attachment(message, url: url) }
                    .buttonStyle(.plain)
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
            }
            HStack(spacing: 5) {
                if let status { Text(status) }
                Text(message.date, format: .dateTime.month(.abbreviated).day().hour().minute())
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: message.outgoing ? .trailing : .leading)
    }

    @ViewBuilder private func attachment(_ message: ChatRecord, url: URL) -> some View {
        if message.kind == .image || message.kind == .video {
            ChatThumbnail(url: url, video: message.kind == .video)
                .accessibilityLabel(Text(message.body))
        } else {
            HStack(spacing: 9) {
                Image(systemName: message.kind.symbol)
                    .font(.system(size: 19, weight: .medium)).foregroundStyle(message.kind.tint)
                    .frame(width: 35, height: 35)
                    .background(message.kind.tint.opacity(0.15), in: .rect(cornerRadius: 9))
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

    var body: some View {
        ZStack {
            Color.primary.opacity(0.08)
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFit()
            } else {
                Image(systemName: video ? "video" : "photo").font(.title2).foregroundStyle(.secondary)
            }
            if video {
                Image(systemName: "play.circle.fill").font(.system(size: 37))
                    .foregroundStyle(.white, .black.opacity(0.65))
            }
        }
        .frame(width: 208, height: 135)
        .clipShape(.rect(cornerRadius: 12))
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
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 260, height: 180),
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
