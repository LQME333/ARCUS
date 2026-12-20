import Foundation
import SwiftUI
import CryptoKit
import CoreImage.CIFilterBuiltins
import AppKit
private typealias RemoteViewState<Value> = SwiftUI.State<Value>

/// `online`: the browser is open now (the service heard from it in the last 75 s). It can be messaged either way.
struct WebPeer: Codable, Identifiable { let id: String; let name: String; var online: Bool? }
struct WebMessage: Codable {
    let seq: Int
    let id: UUID
    let sender, recipient, body: String
    let date: Double
    let file: String?
}
struct WebSnapshot: Codable { let peers: [WebPeer]; let messages: [WebMessage] }
/// A failed request to the Arcus service; `key` names its explanation in the string catalog.
struct WebFailure: Error { let key: String }
@MainActor @Observable
final class WebConnection {
    var peers: [WebPeer] = []
    var code = ""
    var expires = Date.distantPast
    var notice = ""
    var busy = false
    var base = UserDefaults.standard.string(forKey: "arcus.webBase") ?? WebConnection.service
    private let defaults = UserDefaults.standard
    private var secret: String { defaults.string(forKey: "arcus.webSecret") ?? "" }
    var enrolled: Bool { !secret.isEmpty }
    var cursor: Int { get { defaults.integer(forKey: "arcus.webCursor") } set { defaults.set(newValue, forKey:"arcus.webCursor") } }
    static let service = "https://arcus-transfer.arcus-lqme.workers.dev"
    /// Cloudflare address that answered after the usual ones were intercepted (see EdgeFallback).
    private var edge: String?
    /// Every request counts against the free service limits: ask every 3 s only for 2 minutes after web activity
    /// (pairing, sending, receiving), every 30 s while web devices are paired, and every 10 minutes when there are none.
    private(set) var activeUntil = Date.distantPast
    func active() { activeUntil = .now.addingTimeInterval(120) }
    /// Failed requests in a row: retried after 5, 10, 20… up to 60 s instead of waiting the full interval.
    var failures = 0
    var syncDelay: TimeInterval {
        if Date.now < activeUntil { return 3 }
        let normal: TimeInterval = peers.isEmpty ? 600 : 30
        return failures > 0 ? min(normal, 60, 5 * pow(2, Double(min(failures - 1, 4)))) : normal
    }

    /// POSTs to the Arcus service. Failures are `WebFailure`, whose key is in the string catalog.
    func request(_ route: String, _ body: [String:Any], key: String? = nil) async throws -> Data {
        guard let url = URL(string: base), let host = url.host,
              url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1","localhost"].contains(host)) else {
            throw WebFailure(key: "web_err_address")
        }
        let endpoint = url.appendingPathComponent("api").appendingPathComponent(route)
        let headers = ["Content-Type": "application/json", "Authorization": "Bearer " + (key ?? secret)]
        let payload = try JSONSerialization.data(withJSONObject: body)
        let timeout: TimeInterval = route == "send" || route == "file" ? 120 : 20
        var reply: EdgeFallback.Reply?
        if let edge, url.scheme == "https" {
            reply = try? await EdgeFallback.post(ip: edge, url: endpoint, headers: headers, body: payload, timeout: timeout)
            if reply == nil { self.edge = nil }
        }
        if reply == nil {
            var req = URLRequest(url: endpoint)
            req.httpMethod = "POST"; req.timeoutInterval = 20
            for (name, value) in headers { req.setValue(value, forHTTPHeaderField: name) }
            req.httpBody = payload
            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                reply = .init(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
            } catch {
                let code = (error as? URLError)?.code
                let retry = url.scheme == "https" && ![.cannotFindHost, .dnsLookupFailed, .notConnectedToInternet, .cancelled].contains(code)
                guard retry, let other = await viaOtherEdge(endpoint, headers: headers, body: payload, timeout: timeout) else {
                    throw WebFailure(key: Self.networkKey(code))
                }
                reply = other
            }
        }
        guard let reply, reply.status == 200 else { throw WebFailure(key: Self.statusKey(reply?.status ?? 0, route: route)) }
        return reply.body
    }

    private func viaOtherEdge(_ url: URL, headers: [String: String], body: Data, timeout: TimeInterval) async -> EdgeFallback.Reply? {
        guard let host = url.host else { return nil }
        let candidates = await Task.detached { EdgeFallback.candidates(for: host, skipping: nil) }.value
        for ip in candidates {
            guard let reply = try? await EdgeFallback.post(ip: ip, url: url, headers: headers, body: body, timeout: timeout) else { continue }
            // Cloudflare answers "error code: 10xx" from addresses that do not serve this hostname.
            if String(decoding: reply.body.prefix(16), as: UTF8.self).hasPrefix("error code: 10") { continue }
            edge = ip
            return reply
        }
        return nil
    }

    private static func networkKey(_ code: URLError.Code?) -> String {
        switch code {
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid, .secureConnectionFailed: "web_err_cert"
        case .cannotFindHost, .dnsLookupFailed: "web_err_dns"
        case .timedOut: "web_err_timeout"
        default: "web_err_offline"
        }
    }

    private static func statusKey(_ status: Int, route: String) -> String {
        switch status {
        case 401: "web_err_unpaired"
        case 400 where route == "enroll", 403 where route == "enroll": "web_err_code"
        case 403: "web_err_rejected"
        case 404: "web_err_gone"
        case 409: "web_err_conflict"
        case 413: "web_err_file_limit"
        case 429: "web_err_too_many"
        case 507: "web_err_full"
        default: "web_err_server"
        }
    }

    /// Registers this Mac. Without a code it starts its own group; with the 8-digit code shown by another of the
    /// user's devices it joins that device's group, sharing its web devices.
    func enroll(code: String, id: String, name: String, type: String) async throws {
        let token = SymmetricKey(size:.bits256).withUnsafeBytes { Data($0).map { String(format:"%02x",$0) }.joined() }
        base = Self.service
        _ = try await request("enroll",["id":id,"name":name,"type":type,"secret":token],key:code.filter { !$0.isWhitespace })
        defaults.set(base,forKey:"arcus.webBase");defaults.set(token,forKey:"arcus.webSecret");cursor = 0
    }
    init() {
        struct Registration: Decodable { let id, address, secret: String }
        guard !enrolled,
              let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let data = try? Data(contentsOf: root.appendingPathComponent("Arcus/web-device.json")),
              let registration = try? JSONDecoder().decode(Registration.self, from: data),
              registration.id == defaults.string(forKey:"arcus.fingerprint")?.lowercased(),
              registration.secret.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil
        else { return }
        base = registration.address
        defaults.set(base,forKey:"arcus.webBase")
        defaults.set(registration.secret,forKey:"arcus.webSecret")
    }
    func issue() async throws {
        struct Result: Decodable { let code: String; let expires: Double }
        active()
        let result = try JSONDecoder().decode(Result.self,from:try await request("code",[:]))
        code = result.code; expires = Date(timeIntervalSince1970:result.expires/1000)
    }
}

/// The QR code opens Arcus Web as …/#pair=<code>, which pairs the browser by itself.
func pairingQR(_ text: String) -> NSImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8); filter.correctionLevel = "M"
    guard let output = filter.outputImage,
          let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
    return NSImage(cgImage: image, size: NSSize(width: output.extent.width, height: output.extent.height))
}

extension View {
    /// Asks twice before a device and its local data are deleted.
    func confirmDeviceDeletion(_ isPresented: Binding<Bool>, web: Bool, perform: @escaping () -> Void) -> some View {
        modifier(DeviceDeletion(first: isPresented, web: web, perform: perform))
    }

    func deviceRename(_ isPresented: Binding<Bool>, name: Binding<String>, perform: @escaping () -> Void) -> some View {
        alert("device_rename", isPresented: isPresented) {
            TextField("device_name", text: name)
            Button("settings_save", action: perform)
            Button("transfer_cancel", role: .cancel) {}
        }
    }
}

private struct DeviceDeletion: ViewModifier {
    @Binding var first: Bool
    let web: Bool
    let perform: () -> Void
    @RemoteViewState private var second = false

    func body(content: Content) -> some View {
        content
            .alert("device_delete_title", isPresented: $first) {
                Button("device_delete", role: .destructive) { Task { @MainActor in second = true } }
                Button("transfer_cancel", role: .cancel) {}
            } message: { Text(LocalizedStringKey(web ? "device_delete_help_web" : "device_delete_help_local")) }
            .alert("device_delete_confirm", isPresented: $second) {
                Button("device_delete", role: .destructive, action: perform)
                Button("transfer_cancel", role: .cancel) {}
            } message: { Text("device_delete_confirm_help") }
    }
}

struct RemoteTransferView: View {
    let state: AppState
    @RemoteViewState private var admin = ""
    @RemoteViewState private var target: WebPeer?
    @RemoteViewState private var deleting = false
    @RemoteViewState private var renaming = false
    @RemoteViewState private var newName = ""
    var body: some View {
        let web = state.web
        VStack(alignment:.leading,spacing:14) {
            Text("web_pair_title").font(.title2.bold())
            if !web.enrolled {
                Text("web_join_hint").font(.callout).fixedSize(horizontal: false, vertical: true)
                TextField("web_ticket",text:$admin)
            } else {
                Text("web_step").font(.callout)
                Text(web.base).textSelection(.enabled).font(.callout.monospaced())
            }
            Button(web.busy ? "web_generating" : (web.code.isEmpty ? "web_show_code" : "web_new_code")) {
                Task {
                    guard !web.busy else { return }; web.busy = true; defer { web.busy = false }
                    do {
                        if !web.enrolled { try await web.enroll(code:admin,id:state.fingerprint,name:state.alias,type:AppState.webDeviceType); admin = "" }
                        try await web.issue(); web.notice = ""
                    } catch { web.notice = state.webMessage(error) }
                }
            }.disabled(web.busy)
            if !web.code.isEmpty {
                TimelineView(.periodic(from:.now,by:1)) { tick in
                    if tick.date < web.expires {
                        if let qr = pairingQR(web.base + "/#pair=" + web.code) {
                            Image(nsImage: qr).interpolation(.none).resizable().frame(width:168,height:168)
                                .padding(8).background(.white,in:RoundedRectangle(cornerRadius:14)).accessibilityHidden(true)
                        }
                        Text(web.code).font(.largeTitle.monospacedDigit()).textSelection(.enabled)
                        Text("web_code_hint").font(.caption)
                    } else { Text("web_code_expired") }
                }
            }
            ForEach(web.peers) { peer in
                HStack {
                    Text(peer.name)
                    Spacer()
                    Button("device_rename") { target = peer; newName = peer.name; renaming = true }
                    Button("device_delete", role: .destructive) { target = peer; deleting = true }
                }
            }
            Text(web.notice).font(.caption)
        }.padding(20).frame(minWidth:340)
        .confirmDeviceDeletion($deleting, web: true) {
            guard let peer = target else { return }
            Task {
                web.notice = await state.deleteDevice(peer.id) ? "" : state.localization.string("device_delete_failed")
            }
        }
        .deviceRename($renaming, name: $newName) {
            guard let peer = target else { return }
            Task {
                web.notice = await state.renameWebDevice(peer.id, to: newName) ? "" : state.localization.string("device_rename_failed")
            }
        }
        .environment(\.locale, state.localization.locale)
        .task {
            if web.enrolled && web.expires <= .now && !web.busy {
                web.busy = true
                defer { web.busy = false }
                do { try await web.issue(); web.notice = "" }
                catch { web.notice = state.webMessage(error) }
            }
        }
    }
}
