import AppKit
import CoreGraphics

/// One on-screen window as the window server reports it.
struct WindowInfo: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let layer: Int
    /// Global display coordinates: origin at the top left of the primary screen, y pointing down.
    let bounds: CGRect
}

/// What's on screen right now.
struct WindowScan {
    /// App windows under the frost, front to back.
    var windows: [WindowInfo] = []
    /// Open pop-up menus, in the same coordinates: a menu hanging from the menu bar keeps it thawed.
    var menus: [CGRect] = []
}

/// Reads the window list straight from the window server. Bounds and owners need no permission;
/// Veil never asks for window titles, so it needs neither Screen Recording nor Accessibility access.
@MainActor
enum WindowCatalog {
    /// The frost sits at the top of the ordinary levels: over windows and floating panels, under the Dock.
    static let frostLevel = Int(CGWindowLevelForKey(.utilityWindow))
    /// The ice over the menu bar and the Dock, just above the status items, so each bar can thaw on its own.
    static let capLevel = Int(CGWindowLevelForKey(.statusWindow)) + 1
    /// The Thaw menu, above all the ice.
    static let panelLevel = capLevel + 1

    /// Ordinary windows and floating panels. The Dock is left out: it owns a transparent window the size
    /// of the screen, which would otherwise count as lying on top of everything.
    private static let highestLayer = Int(CGWindowLevelForKey(.dockWindow)) - 1
    private static let menuLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))

    static func scan() -> WindowScan {
        let own = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return WindowScan()
        }
        var scan = WindowScan()
        scan.windows.reserveCapacity(list.count)
        for entry in list {
            guard
                let id = entry[kCGWindowNumber as String] as? CGWindowID,
                let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                let layer = entry[kCGWindowLayer as String] as? Int,
                layer >= 0,
                let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                bounds.width > 2, bounds.height > 2
            else { continue }
            if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha < 0.01 { continue }
            if layer <= highestLayer {
                // Veil's own windows are the ice itself and the menu, never something to freeze.
                guard pid != own else { continue }
                scan.windows.append(WindowInfo(id: id, pid: pid, layer: layer, bounds: bounds))
            } else if layer == menuLayer {
                scan.menus.append(bounds)
            }
        }
        return scan
    }

    static func snapshot() -> [WindowInfo] { scan().windows }

    /// Apps that have at least one ordinary window on screen.
    static func pidsWithWindows(in windows: [WindowInfo]) -> Set<pid_t> {
        Set(windows.lazy.filter { $0.layer == 0 && $0.bounds.width >= 80 && $0.bounds.height >= 60 }.map(\.pid))
    }

    /// Which windows stay clear, and which the frost should leave alone.
    struct Coverage {
        /// Every window of the apps in focus, so two documents in Preview are both readable, plus system
        /// windows that lie mostly on top of them: open and save dialogs, the handle between tiled windows.
        var clear = Set<CGWindowID>()
        /// Other system windows, like the preview of where a dragged window will tile. They never freeze
        /// over a clear window, and never open a hole of their own.
        var ignored = Set<CGWindowID>()
    }

    static func coverage(for pids: [pid_t], in windows: [WindowInfo]) -> Coverage {
        let focus = Set(pids)
        var coverage = Coverage()
        var clearBounds: [CGRect] = []
        for window in windows.reversed() {
            if focus.contains(window.pid) {
                coverage.clear.insert(window.id)
                clearBounds.append(window.bounds)
            } else if !isRegularApp(window.pid) {
                let area = window.bounds.width * window.bounds.height
                let over = clearBounds.reduce(0) { total, rect in
                    let shared = rect.intersection(window.bounds)
                    return shared.isNull ? total : total + shared.width * shared.height
                }
                if over >= area / 2 {
                    coverage.clear.insert(window.id)
                    clearBounds.append(window.bounds)
                } else {
                    coverage.ignored.insert(window.id)
                }
            }
        }
        return coverage
    }

    // MARK: Who owns a window

    private static var regular: [pid_t: Bool] = [:]
    private static var regularSince = 0.0

    /// Whether a process is an app with a Dock icon, as opposed to an agent, service or helper.
    private static func isRegularApp(_ pid: pid_t) -> Bool {
        // Process ids get reused; forget them now and then.
        let now = ProcessInfo.processInfo.systemUptime
        if now - regularSince > 30 {
            regular.removeAll()
            regularSince = now
        }
        if let known = regular[pid] { return known }
        let isRegular = NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular
        regular[pid] = isRegular
        return isRegular
    }
}
