import AppKit
import Foundation
import SwiftUI

// The SwiftUI property wrapper also builds with the standalone command line tools.
private typealias ViewState<Value> = SwiftUI.State<Value>

struct OutboxQueueButton: View {
    let state: AppState
    let peer: String
    @ViewState private var expanded = false

    private var items: [PendingSend] { state.pendingSends.filter { $0.peer == peer } }

    var body: some View {
        if !items.isEmpty {
            Button { expanded.toggle() } label: {
                Label(state.localization.string("outbox_count", state.localization.count(items.count)),
                      systemImage: "clock")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .popover(isPresented: $expanded) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(items) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: item.title).lineLimit(2)
                                    Text(status(item)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if item.paused {
                                    Button { Task { await state.revisePending(item, discard: false) } } label: {
                                        Image(systemName: "arrow.clockwise")
                                    }.accessibilityLabel(Text("outbox_retry"))
                                }
                                Button { Task { await state.revisePending(item, discard: true) } } label: {
                                    Image(systemName: "xmark.circle")
                                }
                                .accessibilityLabel(Text("outbox_discard"))
                            }
                            .buttonStyle(.borderless)
                            .disabled(state.isSending(item.id))
                        }
                    }
                    .padding(12)
                }
                .frame(width: 274, height: min(235, CGFloat(items.count) * 66 + 16))
            }
        }
    }

    private func status(_ item: PendingSend) -> LocalizedStringKey {
        if state.isSending(item.id) { return "outbox_sending" }
        return item.paused ? "outbox_paused" : "outbox_waiting"
    }
}

struct MenuBarPanel: View {
    let state: AppState
    let presentation: ArcusPanelPresentation
    let togglePin: () -> Void
    let resize: (CGSize) -> Void
    @ViewState private var settings = false
    @ViewState private var pairingWeb = false
    @ViewState private var conversation: LocalSend.Peer?
    @ViewState private var explainClipboard = false
    @ViewState private var alias = ""
    @ViewState private var themeOpacity = 1.0
    @ViewState private var switchingTheme = false

    @AppStorage("arcus.appearance") private var appearance: PanelAppearance = .system
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var localization: ArcusLocalization { state.localization }
    private var scheme: ColorScheme { appearance.colorScheme ?? systemScheme }

    private var panelHeight: CGFloat {
        if conversation != nil { return 535 }
        if settings || state.offer != nil || state.directTransfer != nil { return 448 }
        let receiptSpace: CGFloat = state.lastReceipt == nil ? 0 : 80
        return min(448, 274 + receiptSpace + CGFloat(max(0, state.panelDevices.count - 1)) * 64
            + (state.notice != nil || state.networkIssue ? 48 : 0))
    }

    private var panelSize: CGSize {
        CGSize(width: conversation == nil ? 352 : 416, height: panelHeight)
    }

    var body: some View {
        panel(in: scheme)
            .clipShape(.rect(cornerRadius: presentation.pinned ? 16 : 0))
            .preferredColorScheme(appearance.colorScheme)
            .onChange(of: panelSize, initial: true) { _, size in resize(size) }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.devices.map(\.id))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.directTransfer?.id)
            .alert("clipboard_explain_title", isPresented: $explainClipboard) {
                Button("clipboard_enable") { state.setClipboard(true) }
                Button("transfer_cancel", role: .cancel) {}
            } message: { Text("clipboard_explain_body") }
    }

    private func panel(in scheme: ColorScheme) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let conversation {
                ConversationPanel(state: state, peer: conversation, windowPin: pinButton,
                                  back: { self.conversation = nil })
                if let offer = state.offer { offerView(offer) }
            } else {
                header(in: scheme)
                if settings { settingsPanel }
                else { mainPanel(in: scheme) }
            }
        }
        .padding(18)
        .frame(width: panelSize.width, height: panelSize.height, alignment: .topLeading)
        .opacity(themeOpacity)
        .background { backdrop(in: scheme) }
        .environment(\.locale, localization.locale)
        .environment(\.colorScheme, scheme)
    }

    /// Same globe button as on the other platforms: pairs browsers and lists web devices.
    private var webButton: some View {
        Button { pairingWeb.toggle() } label: {
            Label("web_button", systemImage: "globe")
                .font(.callout.weight(.semibold))
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.thinMaterial, in: .capsule)
        }
        .buttonStyle(.plain)
        .help(Text("web_button_help"))
        .popover(isPresented: $pairingWeb) { RemoteTransferView(state: state) }
    }

    private var pinButton: some View {
        PanelIconButton(presentation.pinned ? "window_unpin" : "window_pin",
                        symbol: presentation.pinned ? "pin.fill" : "pin", compact: true, action: togglePin)
    }

    private func toggleAppearance() {
        guard !switchingTheme else { return }
        let destination: PanelAppearance = scheme == .dark ? .light : .dark
        guard !reduceMotion else {
            appearance = destination
            return
        }

        switchingTheme = true
        withAnimation(.easeOut(duration: 0.11), completionCriteria: .logicallyComplete) {
            themeOpacity = 0.8
        } completion: {
            withAnimation(nil) {
                appearance = destination
            }
            withAnimation(.easeInOut(duration: 0.22), completionCriteria: .logicallyComplete) {
                themeOpacity = 1
            } completion: {
                switchingTheme = false
            }
        }
    }

    private func backdrop(in scheme: ColorScheme) -> some View {
        ZStack {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            } else {
                PanelPalette.background(in: scheme)
                GeometryReader { geometry in
                    let radius = max(geometry.size.width, geometry.size.height)
                    let dark = scheme == .dark
                    RadialGradient(colors: [PanelPalette.srgb(dark ? 0x6F52B4 : 0x8D69E1,
                                                             opacity: (dark ? 98 : 101) / 255.0 * 0.87), .clear],
                                   center: UnitPoint(x: 0, y: 0.09), startRadius: 0, endRadius: radius * 0.88)
                    RadialGradient(colors: [PanelPalette.srgb(dark ? 0xC47C53 : 0xF3AD71,
                                                             opacity: (dark ? 72 : 109) / 255.0 * 0.87), .clear],
                                   center: UnitPoint(x: 1, y: 0.43), startRadius: 0, endRadius: radius * 0.88)
                    RadialGradient(stops: [.init(color: .clear, location: 0.43),
                                           .init(color: PanelPalette.srgb(dark ? 0xE8B392 : 0xFFF9F0,
                                                                         opacity: (dark ? 28 : 50) / 255.0),
                                                 location: 0.58),
                                           .init(color: .clear, location: 0.74)],
                                   center: UnitPoint(x: -0.2, y: 0.03), startRadius: 0, endRadius: radius)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func header(in scheme: ColorScheme) -> some View {
        let themeAction: LocalizedStringKey = scheme == .dark ? "settings_theme_light" : "settings_theme_dark"
        return HStack(spacing: 10) {
            if settings {
                PanelIconButton("settings_back", symbol: "chevron.left") {
                    state.setAlias(alias)
                    settings = false
                }
                Text("settings_title").font(.title2.weight(.semibold))
            } else {
                PanelIconButton("settings_title", symbol: "gearshape") {
                    alias = state.alias
                    settings = true
                }
                Text(state.alias)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if !settings { webButton }
            pinButton
            PanelIconButton(themeAction, symbol: scheme == .dark ? "sun.max" : "moon", action: toggleAppearance)
        }
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    }

    private func mainPanel(in scheme: ColorScheme) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let release = state.updater.available {
                        UpdateCard(updater: state.updater, release: release, localization: localization)
                    }
                    if let notice = state.notice {
                        HStack(alignment: .top) {
                            Text(localization.string(notice)).font(.callout)
                            Spacer()
                            Button { state.notice = nil } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain)
                                .accessibilityLabel("notice_dismiss")
                        }
                    }
                    Text("device_discovery_title")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    if state.networkIssue {
                        Label("device_network_issue", systemImage: "wifi.exclamationmark")
                            .font(.callout)
                    }
                    if state.panelDevices.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "wifi")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(PanelPalette.orange(in: scheme))
                                .accessibilityHidden(true)
                            Text("device_list_empty")
                                .font(.callout)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(22)
                        .modifier(PanelSurface())
                    }
                    ForEach(state.panelDevices) { device in
                        VStack(alignment: .leading, spacing: 8) {
                            DeviceRow(device: device, isTransferring: activePeer(device),
                                      away: state.webAway(device.id),
                                      hasUnreadChat: state.unreadChats.contains(device.id),
                                      openChat: {
                                          state.chatVisibility(device.id, visible: true)
                                          conversation = device
                                      },
                                      pick: { state.pickFile(for: device.id) },
                                      send: { state.send($0, to: device.id) })
                            OutboxQueueButton(state: state, peer: device.id)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            transferMessages(for: device.id)
                        }
                        .transition(.offset(y: 8).combined(with: .opacity))
                    }
                    transferMessages(for: nil)
                }
                .padding(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 7) {
                Toggle(isOn: Binding(get: { state.clipboardEnabled }, set: { value in
                    if value && state.needsClipboardExplanation { explainClipboard = true }
                    else { state.setClipboard(value) }
                })) {
                    Label("clipboard_sync", systemImage: "list.clipboard")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Color.primary)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(PanelPalette.deviceInk(in: scheme))
                .layoutPriority(1)
                Spacer(minLength: 0)
                Divider().frame(height: 14)
                PanelIconButton("app_quit", symbol: "power", compact: true) { NSApplication.shared.terminate(nil) }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 3)
            .background {
                if scheme == .dark {
                    RoundedRectangle(cornerRadius: 12).fill(PanelPalette.darkBase.opacity(0.70))
                }
            }
            .glassEffect(.regular, in: .rect(cornerRadius: 12))
            .background(PanelPalette.violet.opacity(0.08), in: .rect(cornerRadius: 12))
        }
    }

    private func activePeer(_ peer: LocalSend.Peer) -> Bool {
        if state.webUploads[peer.id] != nil { return true }
        guard let transfer = state.directTransfer, transfer.peerID == peer.id else { return false }
        if case .running = transfer.phase { return true }
        return false
    }

    private func settingRow<Control: View>(_ title: LocalizedStringKey, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 4)
            control()
        }.frame(minHeight: 25)
    }

    private var settingsPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("settings_device_name").font(.callout)
                    HStack {
                        TextField("settings_device_name", text: $alias)
                            .labelsHidden()
                            .onSubmit { state.setAlias(alias); alias = state.alias }
                        Button("settings_save") { state.setAlias(alias); alias = state.alias }
                            .buttonStyle(.bordered)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    settingRow("settings_auto_save") {
                        Toggle("settings_auto_save", isOn: Binding(get: { state.autoSaveIncoming }, set: state.setAutoSave))
                            .labelsHidden().toggleStyle(.switch).controlSize(.mini).font(.callout)
                    }
                    Button { state.changeSaveDirectory() } label: {
                        HStack {
                            Text("settings_directory")
                            Spacer()
                            Text(verbatim: state.saveDirectory.lastPathComponent).foregroundStyle(PanelPalette.deviceInk(in: scheme)).lineLimit(1)
                            Image(systemName: "chevron.right")
                        }
                    }.buttonStyle(.plain).help(state.saveDirectory.path)
                }
                Divider()
                settingRow("settings_login") {
                    Toggle("settings_login", isOn: Binding(get: { state.loginEnabled }, set: state.setLogin))
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                }
                settingRow("settings_updates") {
                    Toggle("settings_updates", isOn: Binding(get: { state.updater.enabled }, set: { state.updater.enabled = $0 }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                }
                settingRow("settings_language") {
                    Picker("settings_language", selection: Binding(get: { state.language }, set: state.setLanguage)) {
                        Text("settings_language_system").tag("system")
                        Text("settings_language_en").tag("en")
                        Text("settings_language_es").tag("es")
                        Text("settings_language_zh").tag("zh-Hans")
                    }.labelsHidden().fixedSize()
                }
                // Last row, as on the other Arcus apps: the version and Check now.
                HStack {
                    Text(verbatim: "Arcus " + Updater.current).foregroundStyle(.secondary)
                    Spacer()
                    Button("settings_check_update") {
                        state.notice = nil // an earlier "up to date" must not stay next to a new offer
                        Task { if let key = await state.updater.check(manual: true) { state.notice = key } }
                    }
                    .buttonStyle(.bordered)
                    .disabled(state.updater.checking)
                }
                if let notice = state.notice { Text(localization.string(notice)).font(.caption).foregroundStyle(.secondary) }
                // Check now found a release: offer it right here, not only on the main page behind Settings.
                if let release = state.updater.available {
                    UpdateCard(updater: state.updater, release: release, localization: localization)
                }
            }
            .font(.callout)
            .controlSize(.small)
            .padding(14)
            .background(PanelPalette.surfaceForSettings(in: scheme), in: .rect(cornerRadius: 16))
            .tint(PanelPalette.deviceInk(in: scheme))
        }
    }

    private func messageBelongs(to deviceID: String?, sender: String) -> Bool {
        if let deviceID { return sender == deviceID }
        return !state.devices.contains { $0.id == sender }
    }

    @ViewBuilder private func transferMessages(for peerID: String?) -> some View {
        if let offer = state.offer, messageBelongs(to: peerID, sender: offer.device.fingerprint) {
            offerView(offer)
        }
        if let transfer = state.directTransfer, transfer.savedFiles.isEmpty,
           messageBelongs(to: peerID, sender: transfer.peerID) {
            progress(transfer)
        }
        if let receipt = state.lastReceipt, messageBelongs(to: peerID, sender: receipt.peerID) {
            receiptView(receipt)
                .id(receipt.id)
        }
    }

    private func receiptView(_ receipt: TransferUpdate) -> some View {
        let names = receipt.savedFiles.map { $0.lastPathComponent }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                if names.count == 1, let file = names.first {
                    Text(localization.string("transfer_received", file))
                        .font(.callout.weight(.medium))
                        .lineLimit(2)
                        .help(Text(verbatim: file))
                } else {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(receipt.savedFiles, id: \.self) { file in
                                Text(verbatim: file.lastPathComponent)
                                    .lineLimit(2)
                                    .help(Text(verbatim: file.lastPathComponent))
                            }
                        }
                        .font(.callout)
                        .padding(.top, 5)
                    } label: {
                        Text(localization.string("transfer_batch_received", localization.count(names.count)))
                            .font(.callout.weight(.medium))
                    }
                }
                Spacer(minLength: 2)
                Button(action: state.dismissReceipt) {
                    Image(systemName: "xmark").padding(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("notice_dismiss")
                .help("notice_dismiss")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .modifier(PanelSurface())
    }

    private func offerView(_ offer: IncomingOffer) -> some View {
        let size = localization.bytes(offer.total)
        let name = localization.fileName(offer.singleFileName, count: offer.files.count)
        let description = localization.string("transfer_offer_body", offer.device.alias, name, size)
        return VStack(alignment: .leading, spacing: 7) {
            Text(description).font(.callout)
            HStack {
                Button("transfer_reject", role: .destructive) { state.decide(offer.id, accept: false) }
                    .buttonStyle(.glass)
                Button("transfer_accept") { state.decide(offer.id, accept: true) }
                    .buttonStyle(.glassProminent)
                    .tint(PanelPalette.apricot)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .modifier(PanelSurface())
    }

    private func progress(_ value: TransferUpdate) -> some View {
        HStack(spacing: 9) {
            switch value.phase {
            case .awaitingApproval:
                ProgressView().controlSize(.small)
            case .running:
                ProgressView(value: Double(value.received), total: Double(max(1, value.total)))
                    .progressViewStyle(.circular)
                    .controlSize(.small)
            case .complete:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            default:
                Image(systemName: "info.circle").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(localization.fileName(value.fileName, count: value.fileCount)).font(.callout.weight(.semibold)).lineLimit(2)
                Text(progressLabel(value)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if canCancel(value.phase) {
                PanelIconButton("transfer_cancel", symbol: "xmark") { state.cancel(value.id) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PanelSurface())
    }

    private func canCancel(_ phase: TransferUpdate.Phase) -> Bool {
        switch phase {
        case .awaitingApproval, .running: true
        default: false
        }
    }

    private func progressLabel(_ value: TransferUpdate) -> String {
        switch value.phase {
        case .awaitingApproval: localization.string("transfer_waiting")
        case .running:
            localization.string("transfer_speed", localization.bytes(
                Int64(Double(value.received) / max(0.2, Date.now.timeIntervalSince(value.started)))))
        case .complete: localization.string("transfer_complete")
        case .rejected: localization.string("transfer_rejected")
        case .busy: localization.string("transfer_busy")
        case .cancelled: localization.string("transfer_cancelled")
        case .nothing: localization.string("transfer_nothing")
        case .failed: localization.string(value.problem ?? "transfer_failed")
        }
    }
}

private struct DeviceRow: View {
    let device: LocalSend.Peer
    let isTransferring: Bool
    /// A web device whose browser is closed: grey dot, but files and messages can still be sent.
    var away = false
    let hasUnreadChat: Bool
    let openChat: () -> Void
    let pick: () -> Void
    let send: ([URL]) -> Void
    @ViewState private var targeted = false
    @Environment(\.colorScheme) private var scheme

    private var symbol: String {
        switch device.info.arcusFormFactor {
        case "widephone": return "widephone"
        case "tablet": return "ipad.landscape"
        case "laptop": return "laptopcomputer"
        case "desktop": return "desktopcomputer"
        case "phone": return "iphone"
        default: break
        }
        let model = (device.info.deviceModel ?? "").lowercased()
        let name = model.isEmpty || model == "mac" ? device.info.alias.lowercased() : model
        let type = device.info.deviceType.lowercased()
        let identity = name + " " + type
        if identity.range(of: "wide[ _-]?(phone|slab)|阔直板|闊直板", options: .regularExpression) != nil { return "widephone" }
        if identity.range(of: "tablet|ipad|matepad|平板|galaxy tab|xiaomi pad|oneplus pad|honor pad", options: .regularExpression) != nil { return "ipad.landscape" }
        if identity.range(of: "laptop|notebook|macbook|matebook|thinkpad|笔记本|筆電", options: .regularExpression) != nil { return "laptopcomputer" }
        if identity.range(of: "desktop|imac|mac mini|mac studio|mac pro|台式|桌上型", options: .regularExpression) != nil { return "desktopcomputer" }
        return type == "pc" ? "desktopcomputer" : "iphone"
    }

    @ViewBuilder private var deviceGlyph: some View {
        if symbol == "widephone" {
            RoundedRectangle(cornerRadius: 3).strokeBorder(lineWidth: 2.1)
                .frame(width: 19, height: 23)
                .overlay(alignment: .top) { Capsule().frame(width: 6, height: 1.5).padding(.top, 3) }
        } else {
            Image(systemName: symbol)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            if isTransferring {
                ProgressView().controlSize(.mini)
            } else {
                Circle()
                    .fill(device.online && !away ? Color.green : Color.secondary.opacity(0.6))
                    .frame(width: 6, height: 6)
                    .accessibilityLabel(away ? Text("device_web_offline") : device.online ? Text("device_online") : Text("device_offline"))
            }
            deviceGlyph
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(PanelPalette.deviceInk(in: scheme))
                .frame(width: 38, height: 38)
                .background(PanelPalette.deviceBackground(in: scheme), in: .rect(cornerRadius: 11))
                .accessibilityHidden(true)
            Text(device.info.alias).font(.body.weight(.medium)).lineLimit(2)
            Spacer()
            // Same order on every platform: send files first, then chat.
            PanelIconButton("transfer_send", symbol: "arrow.up.right", action: pick)
                .disabled(!device.online && device.info.arcusChat != true)
            PanelIconButton(hasUnreadChat ? "chat_open_unread" : "chat_open", symbol: "bubble.left", action: openChat)
                .overlay(alignment: .topTrailing) {
                    if hasUnreadChat {
                        Circle().fill(Color(red: 0.10, green: 0.74, blue: 0.42))
                            .frame(width: 8, height: 8)
                            .overlay { Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1) }
                            .padding(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }
        .padding(10)
        .modifier(PanelSurface())
        .contentShape(.rect(cornerRadius: 16))
        .onTapGesture(perform: openChat) // the rest of the row opens the conversation too
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 16).strokeBorder(PanelPalette.orange(in: scheme), lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { files, _ in
            guard device.online || device.info.arcusChat == true else { return false }
            guard !files.isEmpty, files.allSatisfy(\.isFileURL) else { return false }
            send(files)
            return true
        } isTargeted: { targeted = $0 && (device.online || device.info.arcusChat == true) }
    }
}

private enum PanelAppearance: String {
    case system, light, dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

private enum PanelPalette {
    static func surfaceForSettings(in scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.17, green: 0.14, blue: 0.21).opacity(0.88) : Color.white.opacity(0.70)
    }

    static let apricot = Color(red: 1, green: 0.61, blue: 0.32)
    static let violet = Color(red: 0.55, green: 0.41, blue: 0.88)
    static let darkBase = Color(red: 0.10, green: 0.086, blue: 0.106)
    static func srgb(_ rgb: UInt32, opacity: Double = 1) -> Color {
        Color(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
              blue: Double(rgb & 0xFF) / 255, opacity: opacity)
    }

    static func background(in scheme: ColorScheme) -> LinearGradient {
        let colors: [Color] = scheme == .dark
            ? [srgb(0x20182D), srgb(0x19161B)]
            : [srgb(0xFAF6FE), srgb(0xFBF5EF)]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func deviceInk(in scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.86, green: 0.745, blue: 0.965)
                        : Color(red: 0.40, green: 0.243, blue: 0.537)
    }

    static func deviceBackground(in scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.56, green: 0.44, blue: 0.67).opacity(0.20)
                        : Color(red: 0.50, green: 0.325, blue: 0.70).opacity(0.11)
    }

    static func orange(in scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.961, green: 0.733, blue: 0.565)
                        : Color(red: 0.565, green: 0.286, blue: 0.137)
    }

    static func actionGradient(in scheme: ColorScheme) -> LinearGradient {
        let colors: [Color] = scheme == .dark
            ? [Color(red: 1, green: 0.77, blue: 0.48), Color(red: 0.82, green: 0.68, blue: 1)]
            : [Color(red: 0.60, green: 0.23, blue: 0.03), Color(red: 0.38, green: 0.19, blue: 0.64)]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func iconBackground(in scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.173, green: 0.145, blue: 0.208).opacity(0.75)
                        : Color(red: 0.992, green: 0.984, blue: 1).opacity(0.81)
    }
}

struct PanelIconButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let compact: Bool
    let action: () -> Void

    init(_ title: LocalizedStringKey, symbol: String, compact: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.compact = compact
        self.action = action
    }

    var body: some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(PanelIconStyle(compact: compact))
            .accessibilityLabel(Text(title))
            .help(Text(title))
    }
}

private struct PanelIconStyle: ButtonStyle {
    let compact: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let rim = PanelPalette.deviceInk(in: scheme)
        let diameter: CGFloat = compact ? 24 : 36
        let hitSize: CGFloat = compact ? 30 : 36
        return configuration.label
            .font(.system(size: compact ? 12 : 17, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(PanelPalette.actionGradient(in: scheme))
            .frame(width: diameter, height: diameter)
            .background(PanelPalette.iconBackground(in: scheme), in: .circle)
            .overlay { Circle().strokeBorder(rim.opacity(configuration.isPressed ? 0.8 : 0.25)) }
            .frame(width: hitSize, height: hitSize)
            .contentShape(.circle)
            .opacity(enabled ? 1 : 0.45)
    }
}

private struct PanelSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content
            .background {
                if reduceTransparency {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else if scheme == .dark {
                    shape.fill(.ultraThinMaterial).opacity(0.42)
                        .overlay { shape.fill(PanelPalette.darkBase.opacity(0.62)) }
                } else {
                    shape.fill(.ultraThinMaterial).opacity(0.76)
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.21 : 0.78), .primary.opacity(0.11)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1
                )
                    .allowsHitTesting(false)
            }
    }
}

/// A newer Arcus: update now, remind me later or skip this version; then the download and what to do next.
private struct UpdateCard: View {
    let updater: Updater
    let release: Updater.Release
    let localization: ArcusLocalization

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                Text(localization.string("update_title", release.version)).font(.callout.weight(.semibold))
                Spacer()
                if let page = release.page {
                    Button("update_notes") { NSWorkspace.shared.open(page) }.buttonStyle(.link).font(.caption)
                }
            }
            switch updater.phase {
            case .downloading(let progress):
                ProgressView(value: progress)
            case .ready:
                Text("update_ready").font(.caption).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("update_later") { updater.later() }
                    Button("update_quit") { NSApp.terminate(nil) }.buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.55, green: 0.36, blue: 0.96))
                }
            case .idle, .failed:
                if case .failed(let key) = updater.phase {
                    Text(localization.string(key)).font(.caption).foregroundStyle(.red)
                } else {
                    Text(localization.string("update_text", Updater.current)).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("update_skip") { updater.skip() }
                    Spacer()
                    Button("update_later") { updater.later() }
                    Button("update_now") { updater.install() }.buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.55, green: 0.36, blue: 0.96))
                }
            }
        }
        .controlSize(.small)
        .padding(11)
        .background(.thinMaterial, in: .rect(cornerRadius: 13))
    }
}
