import AppKit
import SwiftUI

/// The borderless panel that holds the Thaw menu at the top centre of the screen, under the menu bar or notch.
/// It never activates Veil, so the app you're working in keeps the keyboard.
final class ThawPanel: NSPanel {
    /// Big enough for the widest state; the glass itself is only as large as its contents and the rest is clear.
    static let size = NSSize(width: 900, height: 132)

    init(model: ThawModel, actions: ThawActions) {
        super.init(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        // Above the ice that covers the menu bar.
        level = NSWindow.Level(rawValue: WindowCatalog.panelLevel)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = true
        sharingType = .readOnly
        let host = NSHostingView(rootView: ThawView(model: model, actions: actions))
        host.frame = NSRect(origin: .zero, size: Self.size)
        host.autoresizingMask = [.width, .height]
        contentView = host
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func present(on screen: NSScreen) {
        let top = min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top) - 8
        setFrameOrigin(NSPoint(x: (screen.frame.midX - Self.size.width / 2).rounded(), y: top - Self.size.height))
        orderFrontRegardless()
    }

    func dismiss() {
        // Let the glass slide away before the panel goes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let host = self.contentView as? NSHostingView<ThawView>, host.rootView.model.mode == .off else { return }
                self.orderOut(nil)
            }
        }
    }
}
