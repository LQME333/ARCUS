import AppKit
import SwiftUI

@MainActor
private final class ArcusDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()

    func applicationDidFinishLaunching(_ notification: Notification) {
        state.start()
    }
}

@main
struct ArcusApp: App {
    @NSApplicationDelegateAdaptor(ArcusDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanel(state: delegate.state)
        } label: {
            Image(systemName: delegate.state.menuSymbol)
                .accessibilityLabel("app_name")
        }
        .menuBarExtraStyle(.window)
    }
}
