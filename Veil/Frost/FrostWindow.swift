import AppKit

/// A click-through window over one whole screen, at a fixed level, that never takes focus.
final class OverlayWindow: NSWindow {
    init(screen: NSScreen, level: Int, content: NSView) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        self.level = NSWindow.Level(rawValue: level)
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        // Show up in screenshots and screen sharing, so what's frozen stays hidden there too.
        sharingType = .readOnly
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        content.frame = NSRect(origin: .zero, size: screen.frame.size)
        contentView = content
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Windows normally get pushed below the menu bar; these start at the very top of the screen.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
