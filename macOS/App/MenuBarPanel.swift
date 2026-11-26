import AppKit
import Foundation
import SwiftUI

// The SwiftUI property wrapper also builds with the standalone command line tools.
private typealias ViewState<Value> = SwiftUI.State<Value>

struct MenuBarPanel: View {
    let state: AppState
    @ViewState private var settings = false
    @ViewState private var explainClipboard = false
    @ViewState private var alias = ""
    @ViewState private var themeButtonCenter: CGPoint?
    @ViewState private var themeDestination: PanelAppearance?
    @ViewState private var themeRevealProgress: CGFloat = 0

    @AppStorage("arcus.appearance") private var appearance: PanelAppearance = .system
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var localization: ArcusLocalization { state.localization }
    private var scheme: ColorScheme { appearance.colorScheme ?? systemScheme }

    private var panelHeight: CGFloat {
        if settings || state.offer != nil || state.transfer != nil { return 448 }
        let receiptSpace: CGFloat = state.lastReceipt == nil ? 0 : 80
        return min(448, 274 + receiptSpace + CGFloat(max(0, state.devices.count - 1)) * 64
            + (state.notice != nil || state.networkIssue ? 48 : 0))
    }

    var body: some View {
        panel(in: scheme, measuresThemeButton: true)
            .mask {
                ThemeRevealMask(origin: themeButtonCenter ?? .zero, progress: themeRevealProgress, outside: true)
                    .fill(style: FillStyle(eoFill: true))
            }
            .overlay {
                if let destination = themeDestination?.colorScheme, let origin = themeButtonCenter {
                    panel(in: destination, measuresThemeButton: false)
                        .mask { ThemeRevealMask(origin: origin, progress: themeRevealProgress, outside: false) }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.identity)
                }
            }
            .coordinateSpace(name: "arcus-menu-panel")
            .preferredColorScheme(appearance.colorScheme)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.devices.map(\.id))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.transfer?.id)
            .alert("clipboard_explain_title", isPresented: $explainClipboard) {
                Button("clipboard_enable") { state.setClipboard(true) }
                Button("transfer_cancel", role: .cancel) {}
            } message: { Text("clipboard_explain_body") }
    }

    private func panel(in scheme: ColorScheme, measuresThemeButton: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            header(in: scheme, measuresThemeButton: measuresThemeButton)
            if settings { settingsPanel }
            else { mainPanel(in: scheme) }
        }
        .padding(18)
        .frame(width: 352, height: panelHeight, alignment: .topLeading)
        .background { backdrop(in: scheme) }
        .environment(\.locale, localization.locale)
        .environment(\.colorScheme, scheme)
    }

    private func toggleAppearance() {
        guard themeDestination == nil else { return }
        let destination: PanelAppearance = scheme == .dark ? .light : .dark
        guard !reduceMotion, themeButtonCenter != nil else {
            appearance = destination
            return
        }

        themeDestination = destination
        withAnimation(.easeInOut(duration: 0.34), completionCriteria: .logicallyComplete) {
            themeRevealProgress = 1
        } completion: {
            withTransaction(Transaction(animation: nil)) {
                appearance = destination
                themeDestination = nil
                themeRevealProgress = 0
            }
        }
    }

    private func backdrop(in scheme: ColorScheme) -> some View {
        ZStack {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            } else {
                Rectangle().fill(.regularMaterial)
                PanelPalette.background(in: scheme)
                    // Keep dark mode legible over a bright desktop.
                    .opacity(scheme == .dark ? 0.92 : 0.66)
                RadialGradient(colors: [(scheme == .dark ? PanelPalette.darkViolet : PanelPalette.violet)
                    .opacity(scheme == .dark ? 0.44 : 0.40), .clear],
                               center: .topLeading, startRadius: 8, endRadius: 285)
                RadialGradient(colors: [(scheme == .dark ? PanelPalette.darkOrange : PanelPalette.apricot)
                    .opacity(scheme == .dark ? 0.30 : 0.43), .clear],
                               center: UnitPoint(x: 1, y: 0.43), startRadius: 8, endRadius: 265)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func header(in scheme: ColorScheme, measuresThemeButton: Bool) -> some View {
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
            PanelIconButton(themeAction, symbol: scheme == .dark ? "sun.max" : "moon", action: toggleAppearance)
                .onGeometryChange(for: CGPoint.self) { geometry in
                    let frame = geometry.frame(in: .named("arcus-menu-panel"))
                    return CGPoint(x: frame.midX, y: frame.midY)
                } action: { center in
                    if measuresThemeButton { themeButtonCenter = center }
                }
        }
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
    }

    private func mainPanel(in scheme: ColorScheme) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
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
                    if state.devices.isEmpty {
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
                    ForEach(state.devices) { device in
                        VStack(alignment: .leading, spacing: 8) {
                            DeviceRow(device: device, isTransferring: activePeer(device),
                                      pick: { state.pickFile(for: device.id) },
                                      send: { state.send($0, to: device.id) })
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
        guard let transfer = state.transfer, transfer.peerID == peer.id else { return false }
        if case .running = transfer.phase { return true }
        return false
    }

    private var settingsPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Label("settings_device_name", systemImage: "laptopcomputer").font(.callout.weight(.semibold))
                    HStack {
                        TextField("settings_device_name", text: $alias)
                            .labelsHidden()
                            .onSubmit { state.setAlias(alias); alias = state.alias }
                        Button("settings_save") { state.setAlias(alias); alias = state.alias }
                            .buttonStyle(.glass)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    Label("settings_directory", systemImage: "folder").font(.callout.weight(.semibold))
                    Text(state.saveDirectory.path(percentEncoded: false))
                        .font(.callout)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Button("settings_select") { state.changeSaveDirectory() }
                        .buttonStyle(.glass)
                    Toggle("settings_auto_save", isOn: Binding(get: { state.autoSaveIncoming }, set: state.setAutoSave))
                        .toggleStyle(.switch)
                        .tint(PanelPalette.apricot)
                        .help("settings_auto_save_help")
                }
                Divider()
                Toggle("settings_login", isOn: Binding(get: { state.loginEnabled }, set: state.setLogin))
                    .toggleStyle(.switch)
                Picker("settings_language", selection: Binding(get: { state.language }, set: state.setLanguage)) {
                    Text("settings_language_system").tag("system")
                    Text("settings_language_en").tag("en")
                    Text("settings_language_es").tag("es")
                    Text("settings_language_zh").tag("zh-Hans")
                }
                if let notice = state.notice { Text(localization.string(notice)).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(12)
            .modifier(PanelSurface())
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
        if let transfer = state.transfer, transfer.savedFiles.isEmpty,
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
                Button { state.lastReceipt = nil } label: {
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
        case .failed: localization.string("transfer_failed")
        }
    }
}

private struct ThemeRevealMask: Shape {
    let origin: CGPoint
    var progress: CGFloat
    let outside: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if outside { path.addRect(rect) }
        guard progress > 0 else { return path }
        let furthestX = max(abs(rect.minX - origin.x), abs(rect.maxX - origin.x))
        let furthestY = max(abs(rect.minY - origin.y), abs(rect.maxY - origin.y))
        let radius = (hypot(furthestX, furthestY) + 2) * progress
        path.addEllipse(in: CGRect(x: origin.x - radius, y: origin.y - radius,
                                   width: radius * 2, height: radius * 2))
        return path
    }
}

private struct DeviceRow: View {
    let device: LocalSend.Peer
    let isTransferring: Bool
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
            deviceGlyph
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(PanelPalette.deviceInk(in: scheme))
                .frame(width: 38, height: 38)
                .background(PanelPalette.deviceBackground(in: scheme), in: .rect(cornerRadius: 11))
                .accessibilityHidden(true)
            Text(device.info.alias).font(.body.weight(.medium)).lineLimit(2)
            Spacer()
            if isTransferring {
                ProgressView().controlSize(.mini)
            } else {
                Circle()
                    .fill(device.online ? Color.green : Color.secondary.opacity(0.6))
                    .frame(width: 6, height: 6)
                    .accessibilityLabel(device.online ? Text("device_online") : Text("device_offline"))
            }
            PanelIconButton("transfer_send", symbol: "arrow.up.right", action: pick)
                .disabled(!device.online)
        }
        .padding(10)
        .modifier(PanelSurface())
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 16).strokeBorder(PanelPalette.orange(in: scheme), lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { files, _ in
            guard device.online, !files.isEmpty, files.allSatisfy(\.isFileURL) else { return false }
            send(files)
            return true
        } isTargeted: { targeted = device.online && $0 }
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
    static let apricot = Color(red: 1, green: 0.61, blue: 0.32)
    static let violet = Color(red: 0.55, green: 0.41, blue: 0.88)
    static let darkBase = Color(red: 0.10, green: 0.086, blue: 0.106)
    static let darkViolet = Color(red: 0.43, green: 0.32, blue: 0.71)
    static let darkOrange = Color(red: 0.68, green: 0.36, blue: 0.21)

    static func background(in scheme: ColorScheme) -> LinearGradient {
        let colors: [Color] = scheme == .dark
            ? [Color(red: 0.125, green: 0.094, blue: 0.176), darkBase]
            : [Color(red: 0.98, green: 0.965, blue: 0.996), Color(red: 0.984, green: 0.961, blue: 0.937)]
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
        scheme == .dark ? Color(red: 1, green: 0.73, blue: 0.47)
                        : Color(red: 0.52, green: 0.22, blue: 0.07)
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

private struct PanelIconButton: View {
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
