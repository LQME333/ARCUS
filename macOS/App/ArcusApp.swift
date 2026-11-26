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

    private static let menuBarIcon: NSImage? = {
        let name = "MenuBarIcon"
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
        // The standalone build uses PNGs with one representation per scale.
        for suffix in ["", "@2x", "@3x"] {
            guard let url = Bundle.main.url(forResource: name + suffix, withExtension: "png"),
                  let data = try? Data(contentsOf: url),
                  let representation = NSBitmapImageRep(data: data) else { continue }
            representation.size = size
            image.addRepresentation(representation)
        }
        let template = image.representations.isEmpty ? NSImage(named: name)?.copy() as? NSImage : image
        template?.size = size
        template?.isTemplate = true
        return template
    }()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanel(state: delegate.state)
        } label: {
            Group {
                if delegate.state.offer == nil, !delegate.state.clipboardFlash, let icon = Self.menuBarIcon {
                    Image(nsImage: icon)
                        .renderingMode(.template)
                } else {
                    Image(systemName: delegate.state.menuSymbol)
                }
            }
            .accessibilityLabel("app_name")
        }
        .menuBarExtraStyle(.window)
    }
}
