import AppKit
import Foundation

@MainActor
final class PasteboardWatcher {
    private let pasteboard = NSPasteboard.general
    private var poll: Task<Void, Never>?
    private var debounce: Task<Void, Never>?
    private var changeCount = 0
    private var remoteChange: Int?
    private var lastHash: String?

    func setEnabled(_ enabled: Bool, send: @escaping @Sendable (String) async -> Void) {
        poll?.cancel()
        debounce?.cancel()
        poll = nil
        guard enabled else { return }
        lastHash = nil
        changeCount = pasteboard.changeCount
        poll = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) }
                catch { return }
                self?.check(send: send)
            }
        }
    }

    private func check(send: @escaping @Sendable (String) async -> Void) {
        let current = pasteboard.changeCount
        guard current != changeCount else { return }
        changeCount = current
        debounce?.cancel()
        if current == remoteChange {
            remoteChange = nil
            return
        }
        remoteChange = nil
        guard let text = pasteboard.string(forType: .string) else {
            lastHash = nil
            return
        }
        let hash = ClipboardWire.hash(text)
        guard hash != lastHash else { return }
        debounce = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) }
            catch { return }
            guard let self, pasteboard.changeCount == current else { return }
            lastHash = hash
            await send(text)
        }
    }

    func receive(_ text: String, hash: String) {
        lastHash = hash
        debounce?.cancel()
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        remoteChange = pasteboard.changeCount
    }
}
