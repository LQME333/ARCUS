import AppKit
import Observation
import SwiftUI

@MainActor
private final class ArcusDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var panel: ArcusPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        state.start()
        panel = ArcusPanelController(state: state)
    }
}

@main
struct ArcusApp: App {
    @NSApplicationDelegateAdaptor(ArcusDelegate.self) private var delegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

@MainActor @Observable
final class ArcusPanelPresentation {
    var pinned = false
}

private final class ArcusFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class MenuIndicators: NSView {
    var hasUnread = false { didSet { needsDisplay = true } }
    var hasAutoSave = false { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        if hasUnread {
            drawDot(at: 0, color: NSColor(srgbRed: 0.10, green: 0.74, blue: 0.42, alpha: 1))
        }
        if hasAutoSave {
            drawDot(at: hasUnread ? 9 : 0, color: NSColor(srgbRed: 1, green: 0.62, blue: 0.16, alpha: 1))
        }
    }

    private func drawDot(at y: CGFloat, color: NSColor) {
        let circle = NSBezierPath(ovalIn: NSRect(x: 0.5, y: y + 0.5, width: 6, height: 6))
        color.setFill()
        circle.fill()
        NSColor.white.withAlphaComponent(0.8).setStroke()
        circle.lineWidth = 1
        circle.stroke()
    }
}

@MainActor
private final class ArcusPanelController: NSObject {
    private let state: AppState
    private let presentation = ArcusPanelPresentation()
    private let statusItem = NSStatusBar.system.statusItem(withLength: max(34, NSStatusBar.system.thickness))
    private let indicators = MenuIndicators()
    private let popover = NSPopover()
    private let floating = ArcusFloatingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                              backing: .buffered, defer: true)
    private var contentSize = CGSize(width: 352, height: 274)
    private lazy var host = NSHostingController(rootView: MenuBarPanel(
        state: state, presentation: presentation,
        togglePin: { [weak self] in self?.togglePin() },
        resize: { [weak self] size in self?.resize(size) }
    ))

    init(state: AppState) {
        self.state = state
        super.init()

        host.sizingOptions = []
        popover.behavior = .transient
        // The hosting controller moves between windows, so its former window must close immediately.
        popover.animates = false
        popover.contentSize = contentSize
        popover.contentViewController = host

        floating.level = .floating
        floating.hidesOnDeactivate = false
        floating.becomesKeyOnlyIfNeeded = false
        floating.isOpaque = false
        floating.backgroundColor = .clear
        floating.hasShadow = true
        floating.isMovableByWindowBackground = true
        floating.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked)
            indicators.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(indicators)
            NSLayoutConstraint.activate([
                indicators.topAnchor.constraint(equalTo: button.topAnchor, constant: 2),
                indicators.leadingAnchor.constraint(equalTo: button.centerXAnchor, constant: 9),
                indicators.widthAnchor.constraint(equalToConstant: 7),
                indicators.heightAnchor.constraint(equalToConstant: 16),
            ])
        }
        updateStatusIcon()
    }

    @objc private func statusItemClicked() {
        if presentation.pinned {
            floating.makeKeyAndOrderFront(nil)
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button, button.window != nil else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private func togglePin() {
        if presentation.pinned {
            floating.orderOut(nil)
            floating.contentViewController = nil
            presentation.pinned = false
            popover.contentViewController = host
            popover.contentSize = contentSize
            showPopover()
        } else {
            guard let sourceWindow = host.view.window else { return }
            let anchor = sourceWindow.convertToScreen(host.view.convert(host.view.bounds, to: nil))
            let screen = sourceWindow.screen
            popover.close()
            popover.contentViewController = nil

            presentation.pinned = true
            floating.contentViewController = host
            positionFloating(anchoredTo: anchor, on: screen)
            floating.makeKeyAndOrderFront(nil)
        }
    }

    private func resize(_ size: CGSize) {
        guard size != contentSize else { return }
        contentSize = size
        if presentation.pinned {
            positionFloating(anchoredTo: floating.frame, on: floating.screen)
        } else {
            popover.contentSize = size
        }
    }

    private func positionFloating(anchoredTo anchor: CGRect, on screen: NSScreen?) {
        var origin = CGPoint(x: anchor.maxX - contentSize.width, y: anchor.maxY - contentSize.height)
        if let bounds = (screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, bounds.minX), max(bounds.minX, bounds.maxX - contentSize.width))
            origin.y = min(max(origin.y, bounds.minY), max(bounds.minY, bounds.maxY - contentSize.height))
        }
        floating.setFrame(CGRect(origin: origin, size: contentSize), display: true)
    }

    private func updateStatusIcon() {
        let (image, hasUnread, hasAutoSave, label) = withObservationTracking {
            let hasUnread = !state.unreadChats.isEmpty
            let hasAutoSave = state.hasUnseenAutoSave
            let labelKey = switch (hasUnread, hasAutoSave) {
            case (true, true): "app_menu_unread_auto_save"
            case (true, false): "app_menu_unread"
            case (false, true): "app_menu_auto_save"
            case (false, false): "app_name"
            }
            let label = state.localization.string(labelKey)
            let image = state.offer == nil && !state.clipboardFlash ? Self.menuBarIcon : nil
            return (image ?? NSImage(systemSymbolName: state.menuSymbol, accessibilityDescription: nil),
                    hasUnread, hasAutoSave, label)
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateStatusIcon() }
        }
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.setAccessibilityLabel(label)
        indicators.hasUnread = hasUnread
        indicators.hasAutoSave = hasAutoSave
        indicators.isHidden = !hasUnread && !hasAutoSave
    }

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

}
