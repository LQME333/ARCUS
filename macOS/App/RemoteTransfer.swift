import Foundation
import SwiftUI
import CryptoKit
private typealias RemoteViewState<Value> = SwiftUI.State<Value>

struct WebPeer: Codable, Identifiable { let id: String; let name: String }
struct WebMessage: Codable {
    let seq: Int
    let id: UUID
    let sender, recipient, body: String
    let date: Double
    let file: String?
}
struct WebSnapshot: Codable { let peers: [WebPeer]; let messages: [WebMessage] }
@MainActor @Observable
final class WebConnection {
    var peers: [WebPeer] = []
    var code = ""
    var expires = Date.distantPast
    var notice = ""
    var busy = false
    var base = UserDefaults.standard.string(forKey: "arcus.webBase") ?? "https://arcus-transfer.arcus-lqme.workers.dev"
    private let defaults = UserDefaults.standard
    private var secret: String { defaults.string(forKey: "arcus.webSecret") ?? "" }
    var enrolled: Bool { !secret.isEmpty }
    var cursor: Int { get { defaults.integer(forKey: "arcus.webCursor") } set { defaults.set(newValue, forKey:"arcus.webCursor") } }
    func request(_ route: String, _ body: [String:Any], key: String? = nil, address: String? = nil) async throws -> Data {
        guard let url = URL(string: address ?? base), url.host != nil,
              url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1","localhost"].contains(url.host)) else {
            throw NSError(domain:"Arcus",code:1,userInfo:[NSLocalizedDescriptionKey:"请输入 HTTPS 服务地址，或本机回环地址。"])
        }
        var req = URLRequest(url:url.appendingPathComponent("api").appendingPathComponent(route))
        req.httpMethod = "POST"; req.timeoutInterval = 10
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        req.setValue("Bearer " + (key ?? secret),forHTTPHeaderField:"Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject:body)
        let (data,response) = try await URLSession.shared.data(for:req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            let msg = (try? JSONDecoder().decode([String:String].self,from:data))?["error"] ?? "服务连接失败"
            throw NSError(domain:"Arcus",code:2,userInfo:[NSLocalizedDescriptionKey:msg])
        }
        return data
    }
    func enroll(address: String, admin: String, id: String, name: String) async throws {
        let token = SymmetricKey(size:.bits256).withUnsafeBytes { Data($0).map { String(format:"%02x",$0) }.joined() }
        _ = try await request("enroll",["id":id,"name":name,"secret":token],key:admin,address:address)
        base = address; defaults.set(address,forKey:"arcus.webBase");defaults.set(token,forKey:"arcus.webSecret");cursor = 0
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
        let result = try JSONDecoder().decode(Result.self,from:try await request("code",[:]))
        code = result.code; expires = Date(timeIntervalSince1970:result.expires/1000)
    }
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
    @RemoteViewState private var address = "https://arcus-transfer.arcus-lqme.workers.dev"
    @RemoteViewState private var admin = ""
    @RemoteViewState private var target: WebPeer?
    @RemoteViewState private var deleting = false
    @RemoteViewState private var renaming = false
    @RemoteViewState private var newName = ""
    var body: some View {
        let web = state.web
        VStack(alignment:.leading,spacing:14) {
            Text("配对网页版").font(.title2.bold())
            if !web.enrolled {
                TextField("独立站地址",text:$address)
                SecureField("一次性设备注册凭据",text:$admin)
            } else { Text(web.base).textSelection(.enabled) }
            Button(web.busy ? "正在生成…" : (web.code.isEmpty ? "显示配对码" : "换一个码")) {
                Task {
                    guard !web.busy else { return }; web.busy = true; defer { web.busy = false }
                    do {
                        if !web.enrolled { try await web.enroll(address:address,admin:admin,id:state.fingerprint,name:state.alias); admin = "" }
                        try await web.issue(); web.notice = ""
                    } catch { web.notice = error.localizedDescription }
                }
            }.disabled(web.busy)
            if !web.code.isEmpty {
                TimelineView(.periodic(from:.now,by:1)) { tick in
                    if tick.date < web.expires {
                        Text(web.code).font(.largeTitle.monospacedDigit()).textSelection(.enabled)
                        Text("在网页输入，5 分钟内有效，仅可使用一次。").font(.caption)
                    } else { Text("配对码已过期") }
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
                catch { web.notice = error.localizedDescription }
            }
        }
    }
}
