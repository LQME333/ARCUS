import AppKit
import CryptoKit
import Foundation

/// Update check against GitHub Releases. Once a day (or when asked in Settings) it reads the latest release; when
/// it is newer than this copy the panel offers: update now, remind me later (tomorrow) or skip this version.
/// "Update now" downloads Arcus-macOS.dmg into Downloads, checks it against the release's SHA256SUMS and opens it:
/// the user drags Arcus to Applications and chooses Replace. The sandbox keeps Arcus from replacing itself, and
/// its data lives in its own container, so replacing the app keeps chats and settings.
@MainActor @Observable
final class Updater {
    struct Release: Equatable {
        let version: String
        let page: URL?
        let dmg: URL
        let sums: URL
    }

    enum Phase: Equatable {
        case idle
        case downloading(Double)
        case ready(URL)
        case failed(String)
    }

    private static let api = URL(string: "https://api.github.com/repos/LQME333/ARCUS/releases/latest")!
    private nonisolated static let asset = "Arcus-macOS.dmg"
    private let defaults = UserDefaults.standard
    private(set) var available: Release?
    private(set) var phase: Phase = .idle
    /// Set when a check finds a release; AppState shows a notification when the panel is closed.
    var found: ((Release) -> Void)?
    /// Whether Arcus may quit by itself once the installer is open (nothing is being sent or received).
    var mayQuit: (() -> Bool)?

    var enabled: Bool {
        get { defaults.object(forKey: "arcus.updates") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "arcus.updates") }
    }

    /// Test copies can point at another address (`defaults write app.arcus.transfer arcus.updateURL …`).
    private var endpoint: URL { defaults.string(forKey: "arcus.updateURL").flatMap(URL.init(string:)) ?? Self.api }
    private func trusted(_ url: URL) -> Bool {
        endpoint != Self.api || (url.scheme == "https" && url.host == "github.com")
    }

    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// True when version a is newer than version b ("1.0.10" > "1.0.9").
    nonisolated static func newer(_ a: String, than b: String) -> Bool {
        let parts = { (v: String) in v.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count, 3) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// A check is running; Settings disables "Check now" meanwhile.
    private(set) var checking = false

    /// Automatic check: at most once a day, and never for a version the user skipped.
    func maybeCheck() {
        guard enabled, available == nil, !checking else { return }
        let last = defaults.object(forKey: "arcus.updateChecked") as? Date ?? .distantPast
        guard Date.now.timeIntervalSince(last) > 86400 else { return }
        Task { _ = await check(manual: false) }
    }

    /// Returns "update_none", "update_failed" or nil when a release is now offered.
    /// GitHub is slow or blocked on some networks (mainland China): the check gives up after 15 s.
    @discardableResult
    func check(manual: Bool) async -> String? {
        guard !checking else { return nil }
        // An update is being downloaded or its installer is open: its card is showing already.
        switch phase { case .downloading, .ready: return nil; default: break }
        checking = true
        defer { checking = false }
        defaults.set(Date.now, forKey: "arcus.updateChecked")
        do {
            var request = URLRequest(url: endpoint, timeoutInterval: 15)
            request.setValue("Arcus-Updater", forHTTPHeaderField: "User-Agent")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let release = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return failed() }
            let version = ((release["tag_name"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            let assets = (release["assets"] as? [[String: Any]]) ?? []
            func link(_ name: String) -> URL? {
                guard let raw = assets.first(where: { $0["name"] as? String == name })?["browser_download_url"] as? String,
                      let url = URL(string: raw), trusted(url) else { return nil }
                return url
            }
            guard Self.newer(version, than: Self.current),
                  manual || version != defaults.string(forKey: "arcus.skipVersion") else { return "update_none" }
            // A release whose files are still being uploaded is not "up to date".
            guard let dmg = link(Self.asset), let sums = link("SHA256SUMS") else { return failed() }
            let offer = Release(version: version, page: (release["html_url"] as? String).flatMap(URL.init(string:)), dmg: dmg, sums: sums)
            available = offer
            phase = .idle
            found?(offer)
            return nil
        } catch { return failed() }
    }

    /// Offline, or GitHub did not give a usable answer: the automatic check tries again in an hour, not tomorrow.
    private func failed() -> String {
        defaults.set(Date.now.addingTimeInterval(-86400 + 3600), forKey: "arcus.updateChecked")
        return "update_failed"
    }

    func later() { available = nil; phase = .idle }

    func skip() {
        if let available { defaults.set(available.version, forKey: "arcus.skipVersion") }
        later()
    }

    func install() {
        guard let release = available else { return }
        if case .downloading = phase { return }
        phase = .downloading(0)
        Task {
            do {
                let target = try await Self.download(release) { progress in
                    if case .downloading = self.phase { self.phase = .downloading(progress) }
                }
                phase = .ready(target)
                NSWorkspace.shared.open(target)
                // The installer window is open: quit, so dragging Arcus to Applications can replace this copy
                // ("Arcus is in use" otherwise), after a moment to read the card. A running transfer finishes first;
                // "Later" on the card cancels this.
                for attempt in 0..<400 {
                    try? await Task.sleep(for: .seconds(attempt == 0 ? 6 : 1.5))
                    guard phase == .ready(target) else { break }
                    if mayQuit?() == true { NSApp.terminate(nil); break }
                }
            }
            catch let failure as UpdateFailure { phase = .failed(failure.key) }
            catch { phase = .failed("update_failed") }
        }
    }

    private struct UpdateFailure: Error { let key: String }

    /// Runs off the main thread: the DMG arrives byte by byte. A request that stays silent for 30 s fails
    /// (GitHub downloads are often cut off in mainland China) instead of waiting forever.
    @concurrent
    private nonisolated static func download(_ release: Release,
                                             progress: @escaping @MainActor @Sendable (Double) -> Void) async throws -> URL {
        var request = URLRequest(url: release.sums, timeoutInterval: 30)
        request.setValue("Arcus-Updater", forHTTPHeaderField: "User-Agent")
        let (list, listed) = try await URLSession.shared.data(for: request)
        guard (listed as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateFailure(key: "update_failed") }
        let sums = String(decoding: list, as: UTF8.self)
        guard let expected = sums.split(whereSeparator: \.isNewline).first(where: { $0.hasSuffix(" " + asset) })?
            .split(separator: " ").first.map({ $0.lowercased() }) else { throw UpdateFailure(key: "update_failed") }
        request.url = release.dmg
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateFailure(key: "update_failed") }
        let total = max(response.expectedContentLength, 1)
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let target = folder.appendingPathComponent("Arcus-\(release.version).dmg")
        let partial = folder.appendingPathComponent("Arcus-\(release.version).dmg.part")
        FileManager.default.createFile(atPath: partial.path, contents: nil)
        let handle = try FileHandle(forWritingTo: partial)
        var hash = SHA256(), buffer = Data(), done: Int64 = 0
        do {
            for try await byte in bytes {
                buffer.append(byte)
                if buffer.count >= 262_144 {
                    hash.update(data: buffer); try handle.write(contentsOf: buffer)
                    done += Int64(buffer.count); buffer.removeAll(keepingCapacity: true)
                    await progress(min(1, Double(done) / Double(total)))
                }
            }
            hash.update(data: buffer); try handle.write(contentsOf: buffer)
            try handle.close()
        } catch { try? handle.close(); try? FileManager.default.removeItem(at: partial); throw error }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == expected else {
            try? FileManager.default.removeItem(at: partial)
            throw UpdateFailure(key: "update_corrupt")
        }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: partial, to: target)
        return target
    }
}
