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

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                if settings { settingsPanel }
                else { mainPanel }
            }
            .padding(14)
        }
        .frame(width: 328, height: 428)
        .animation(.easeOut(duration: 0.2), value: state.devices.map(\.id))
        .animation(.easeOut(duration: 0.2), value: state.transfer?.id)
        .alert("clipboard_explain_title", isPresented: $explainClipboard) {
            Button("clipboard_enable") { state.setClipboard(true) }
            Button("transfer_cancel", role: .cancel) {}
        } message: { Text("clipboard_explain_body") }

    }

    private var mainPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(state.alias)
                .font(.title3.weight(.semibold))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)

            Toggle("clipboard_sync", isOn: Binding(get: { state.clipboardEnabled }, set: { value in
                if value && state.needsClipboardExplanation { explainClipboard = true }
                else { state.setClipboard(value) }
            }))
            .toggleStyle(.switch)
            .padding(10)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))

            if state.networkIssue {
                Text("device_network_issue")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let offer = state.offer { offerView(offer) }
            if let transfer = state.transfer { progress(transfer) }
            if let notice = state.notice {
                HStack(alignment: .top) {
                    Text(notice).font(.caption)
                    Spacer()
                    Button { state.notice = nil } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("notice_dismiss")
                }
            }

            ScrollView {
                VStack(spacing: 8) {
                    if state.devices.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "wifi").font(.title2)
                            Text("device_list_empty").multilineTextAlignment(.center)
                        }
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    }
                    ForEach(state.devices) { device in
                        DeviceRow(device: device, isTransferring: activePeer(device),
                                  pick: { state.pickFile(for: device.id) },
                                  send: { state.send($0, to: device.id) })
                            .transition(.offset(y: 8).combined(with: .opacity))
                    }
                }
            }

            HStack {
                Button("settings_title", systemImage: "gearshape") {
                    alias = state.alias
                    settings = true
                }
                .buttonStyle(.glass)
                Spacer()
                Button { NSApplication.shared.terminate(nil) } label: {
                    Image(systemName: "power")
                }
                .buttonStyle(.glass)
                .help("app_quit")
                .accessibilityLabel("app_quit")
            }
        }
    }

    private func activePeer(_ peer: LocalSend.Peer) -> Bool {
        guard let transfer = state.transfer, transfer.peerID == peer.id else { return false }
        if case .running = transfer.phase { return true }
        return false
    }

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button("settings_back", systemImage: "chevron.left") {
                    state.setAlias(alias)
                    settings = false
                }
                .buttonStyle(.glass)
                Spacer()
            }
            Text("settings_title").font(.title3.weight(.semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("settings_device_name").font(.caption)
                        HStack {
                            TextField("settings_device_name", text: $alias)
                                .labelsHidden()
                                .onSubmit { state.setAlias(alias); alias = state.alias }
                            Button("settings_save") { state.setAlias(alias); alias = state.alias }
                                .buttonStyle(.glass)
                        }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("settings_directory").font(.caption)
                        Text(state.saveDirectory.path(percentEncoded: false))
                            .font(.callout)
                            .lineLimit(2)
                            .truncationMode(.middle)
                        Button("settings_select") { state.changeSaveDirectory() }
                            .buttonStyle(.glass)
                    }
                    Toggle("settings_login", isOn: Binding(get: { state.loginEnabled }, set: state.setLogin))
                        .toggleStyle(.switch)
                    Picker("settings_language", selection: Binding(get: { state.language }, set: state.setLanguage)) {
                        Text("settings_language_system").tag("system")
                        Text("settings_language_en").tag("en")
                        Text("settings_language_es").tag("es")
                        Text("settings_language_zh").tag("zh-Hans")
                    }
                    if let notice = state.notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
                }
                .padding(12)
                .glassEffect(.regular, in: .rect(cornerRadius: 14))
            }
        }
    }

    private func offerView(_ offer: IncomingOffer) -> some View {
        let size = ByteCountFormatter.string(fromByteCount: offer.total, countStyle: .file)
        let description = String(format: String(localized: "transfer_offer_body"),
                                 offer.device.alias, offer.displayName, size)
        return VStack(alignment: .leading, spacing: 7) {
            Text(description).font(.callout)
            HStack {
                Button("transfer_reject", role: .destructive) { state.decide(offer.id, accept: false) }
                    .buttonStyle(.glass)
                Button("transfer_accept") { state.decide(offer.id, accept: true) }
                    .buttonStyle(.glassProminent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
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
                Text(value.fileName).font(.callout.weight(.semibold)).lineLimit(2)
                Text(progressLabel(value)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if canCancel(value.phase) {
                Button { state.cancel(value.id) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.glass)
                    .help("transfer_cancel")
                    .accessibilityLabel("transfer_cancel")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    private func canCancel(_ phase: TransferUpdate.Phase) -> Bool {
        switch phase {
        case .awaitingApproval, .running: true
        default: false
        }
    }

    private func progressLabel(_ value: TransferUpdate) -> String {
        switch value.phase {
        case .awaitingApproval: String(localized: "transfer_waiting")
        case .running:
            String(format: String(localized: "transfer_speed"),
                   ByteCountFormatter.string(fromByteCount: Int64(Double(value.received)
                        / max(0.2, Date.now.timeIntervalSince(value.started))), countStyle: .file))
        case .complete: String(localized: "transfer_complete")
        case .rejected: String(localized: "transfer_rejected")
        case .busy: String(localized: "transfer_busy")
        case .cancelled: String(localized: "transfer_cancelled")
        case .failed: String(localized: "transfer_failed")
        }
    }
}

private struct DeviceRow: View {
    let device: LocalSend.Peer
    let isTransferring: Bool
    let pick: () -> Void
    let send: ([URL]) -> Void
    @ViewState private var targeted = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: device.info.deviceType == "mobile" ? "iphone" : "desktopcomputer")
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(device.info.alias).lineLimit(2)
            Spacer()
            if isTransferring {
                ProgressView().controlSize(.mini)
            } else {
                Circle()
                    .fill(device.online ? Color.green : Color.secondary.opacity(0.6))
                    .frame(width: 6, height: 6)
                    .accessibilityLabel(device.online ? Text("device_online") : Text("device_offline"))
            }
            Button("transfer_send", systemImage: "arrow.up", action: pick)
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .help("transfer_send")
                .disabled(!device.online)
        }
        .padding(8)
        .glassEffect(.regular.tint(targeted ? .accentColor.opacity(0.35) : nil), in: .rect(cornerRadius: 14))
        .dropDestination(for: URL.self) { files, _ in
            guard device.online, !files.isEmpty, files.allSatisfy(\.isFileURL) else { return false }
            send(files)
            return true
        } isTargeted: { targeted = device.online && $0 }
    }
}
