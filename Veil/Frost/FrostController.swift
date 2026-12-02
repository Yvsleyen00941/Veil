import AppKit
import QuartzCore

/// Keeps a sheet of ice over every screen, clear where the focus windows are, with caps over the menu bar
/// and the Dock that thaw while the pointer is on them.
///
/// Window positions come from the window server: at display rate while something is moving (a mouse
/// button is down, or a window moved in the last half second), four times a second otherwise.
@MainActor
final class FrostController: NSObject {
    /// The apps whose windows stay clear.
    var clearPIDs: () -> [pid_t] = { [] }

    private var sheets: [Sheet] = []
    private(set) var isFrozen = false
    private var link: CADisplayLink?
    private var idleTimer: Timer?
    private var signature = 0
    private var hotUntil: CFTimeInterval = 0
    private var mouseDown = false
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var menus: [CGRect] = []
    private var lastSurfaceCheck: CFTimeInterval = 0
    private var barCheck: DispatchWorkItem?
    private var stats = (frames: 0, updates: 0, busy: 0.0, since: CACurrentMediaTime())

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var isDark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    override init() {
        super.init()
        // Render the frost ahead of time, so the first freeze doesn't wait for it.
        DispatchQueue.main.async { [weak self] in self?.prepareSurfaces() }
    }

    private func prepareSurfaces() {
        let dark = isDark
        for screen in NSScreen.screens {
            FrostRenderer.shared.surface(for: screen, dark: dark) { _ in }
        }
    }

    // MARK: Freezing

    func freeze() {
        guard !isFrozen else { return }
        isFrozen = true
        sheets = NSScreen.screens.map(Sheet.init)
        signature = 0
        tick()
        updateBars(animated: false)
        let dark = isDark
        for sheet in sheets {
            FrostRenderer.shared.surface(for: sheet.screen, dark: dark) { [weak self, weak sheet] surface in
                guard let self, let sheet, self.isFrozen, self.sheets.contains(where: { $0 === sheet }) else { return }
                self.present(sheet, surface: surface, animated: true)
            }
        }
        startLoop()
    }

    func melt() {
        guard isFrozen else { return }
        isFrozen = false
        stopLoop()
        let leaving = sheets
        sheets = []
        for sheet in leaving where sheet.shown {
            if reduceMotion {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.2
                    sheet.base.animator().alphaValue = 0
                    sheet.cap.animator().alphaValue = 0
                } completionHandler: {
                    MainActor.assumeIsolated { sheet.close() }
                }
            } else {
                sheet.caps.setFrozen(false, duration: 0.6)
                sheet.frost.setFrozen(false, duration: 0.6) { sheet.close() }
            }
        }
    }

    /// Re-reads the windows now and keeps watching closely for a moment, e.g. after an app came to the front.
    func refreshNow() {
        guard isFrozen else { return }
        hotUntil = CACurrentMediaTime() + 0.6
        tick()
    }

    private func present(_ sheet: Sheet, surface: FrostRenderer.Surface, animated: Bool) {
        sheet.surfaceKey = surface.key
        sheet.frost.show(surface, crossfade: false)
        sheet.caps.show(surface, crossfade: false)
        sheet.shown = true
        sheet.base.alphaValue = 1
        sheet.cap.alphaValue = 1
        sheet.base.orderFrontRegardless()
        sheet.cap.orderFrontRegardless()
        if !animated {
            sheet.frost.setFrozen(true, duration: 0)
            sheet.caps.setFrozen(true, duration: 0)
        } else if reduceMotion {
            sheet.frost.setFrozen(true, duration: 0)
            sheet.caps.setFrozen(true, duration: 0)
            sheet.base.alphaValue = 0
            sheet.cap.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                sheet.base.animator().alphaValue = 1
                sheet.cap.animator().alphaValue = 1
            }
        } else {
            // Rime's freeze: the ice grows in from the screen edges, with a bright front.
            sheet.frost.setFrozen(true, duration: 0.95)
            sheet.caps.setFrozen(true, duration: 0.95)
        }
    }

    // MARK: Loop

    private func startLoop() {
        if link == nil, let screen = NSScreen.main {
            let link = screen.displayLink(target: self, selector: #selector(step(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        idleTimer = timer

        let buttons = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .leftMouseDragged]) { [weak self] event in
            let down = event.type != .leftMouseUp
            MainActor.assumeIsolated {
                guard let self else { return }
                self.mouseDown = down
                if !down { self.hotUntil = CACurrentMediaTime() + 0.5 }
                self.link?.isPaused = false
                self.updateBars(animated: true)
            }
        }
        let moves = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateBars(animated: true) }
        }
        monitors = [buttons, moves].compactMap { $0 }

        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        observers = [
            (center, center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screensChanged() }
            }),
            // Each Space can have its own wallpaper.
            (workspace, workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSurfaces() }
            }),
            (distributed, distributed.addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
                // The appearance settles a moment after the notification.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self?.refreshSurfaces() }
            }),
        ]
    }

    private func stopLoop() {
        link?.invalidate()
        link = nil
        idleTimer?.invalidate()
        idleTimer = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        barCheck?.cancel()
        barCheck = nil
        mouseDown = false
    }

    @objc private func step(_ link: CADisplayLink) {
        tick()
    }

    private func tick() {
        guard isFrozen else { return }
        let started = CACurrentMediaTime()
        stats.frames += 1
        let scan = WindowCatalog.scan()
        menus = scan.menus
        let coverage = WindowCatalog.coverage(for: clearPIDs(), in: scan.windows)
        let clear = coverage.clear
        let windows = coverage.ignored.isEmpty ? scan.windows : scan.windows.filter { !coverage.ignored.contains($0.id) }

        var hasher = Hasher()
        for window in windows {
            hasher.combine(window.id)
            hasher.combine(Int(window.bounds.minX))
            hasher.combine(Int(window.bounds.minY))
            hasher.combine(Int(window.bounds.width))
            hasher.combine(Int(window.bounds.height))
            hasher.combine(clear.contains(window.id))
        }
        let now = CACurrentMediaTime()
        let newSignature = hasher.finalize()
        if newSignature != signature {
            signature = newSignature
            hotUntil = now + 0.5
            for sheet in sheets {
                // An app in full screen has no menu bar or Dock to freeze.
                let screen = sheet.screen.frame
                let cgScreen = CGRect(x: screen.minX, y: ScreenSpace.primaryHeight - screen.maxY, width: screen.width, height: screen.height)
                let fullScreen = windows.contains { clear.contains($0.id) && $0.bounds.insetBy(dx: -1, dy: -1).contains(cgScreen) }
                let bars = fullScreen ? [:] : sheet.bars
                sheet.frost.update(windows: windows, clear: clear, bars: bars)
                sheet.caps.update(windows: windows, clear: clear, bars: bars)
            }
            stats.updates += 1
        }
        link?.isPaused = !(mouseDown || now < hotUntil)
        // A menu that closed lets the menu bar freeze over again.
        if !sheets.isEmpty, sheets.contains(where: { !$0.thawed.isEmpty }) { updateBars(animated: true) }
        if now - lastSurfaceCheck > 2 {
            lastSurfaceCheck = now
            refreshSurfaces()
        }
        stats.busy += CACurrentMediaTime() - started

        if Log.enabled, now - stats.since > 2 {
            let span = now - stats.since
            Log.debug(String(format: "frost: %.0f ticks/s, %.0f mask updates/s, %.1f ms per tick", Double(stats.frames) / span, Double(stats.updates) / span, stats.busy / Double(max(stats.frames, 1)) * 1000))
            stats = (0, 0, 0, now)
        }
    }

    // MARK: Menu bar and Dock

    /// Like a bar set to hide itself: it thaws when the pointer is pushed against its screen edge (never in
    /// the middle of a drag), stays while the pointer is on it or a menu hangs from it, and freezes over
    /// again a moment after the pointer leaves.
    private func updateBars(animated: Bool) {
        guard isFrozen else { return }
        let mouse = NSEvent.mouseLocation
        let now = CACurrentMediaTime()
        var recheck: CFTimeInterval?
        for sheet in sheets {
            let frame = sheet.screen.frame
            let onScreen = frame.insetBy(dx: -1, dy: -1).contains(mouse)
            let point = CGPoint(x: mouse.x - frame.minX, y: mouse.y - frame.minY)
            var thawed = Set<FrostView.Bar>()
            for (bar, rect) in sheet.bars {
                var wants: Bool
                if sheet.thawed.contains(bar) {
                    wants = onScreen && rect.insetBy(dx: -1, dy: -1).contains(point)
                    if bar == .menu, menuHangs(from: sheet) { wants = true }
                } else {
                    wants = onScreen && !mouseDown && Self.isAtEdge(point, of: rect, in: frame.size)
                }
                if wants { sheet.wanted[bar] = now }
                // Linger a moment, so brushing past doesn't flicker.
                if let last = sheet.wanted[bar], now - last < 0.35 {
                    thawed.insert(bar)
                    if !wants { recheck = min(recheck ?? .infinity, last + 0.36 - now) }
                }
            }
            if thawed != sheet.thawed {
                sheet.thawed = thawed
                applyBars(sheet, animated: animated)
            }
        }
        barCheck?.cancel()
        barCheck = nil
        if let recheck {
            let work = DispatchWorkItem { [weak self] in self?.updateBars(animated: true) }
            barCheck = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(recheck, 0.02), execute: work)
        }
    }

    /// Whether the pointer is pressed against the screen edge a bar sits on.
    private static func isAtEdge(_ point: CGPoint, of bar: CGRect, in size: CGSize) -> Bool {
        let reach: CGFloat = 3
        guard bar.insetBy(dx: -1, dy: -1).contains(point) else { return false }
        if bar.maxY >= size.height, bar.width >= size.width { return point.y >= size.height - reach }
        if bar.minY <= 0, bar.width >= size.width { return point.y <= reach }
        if bar.minX <= 0 { return point.x <= reach }
        return point.x >= size.width - reach
    }

    private func applyBars(_ sheet: Sheet, animated: Bool) {
        for bar in FrostView.Bar.allCases {
            sheet.caps.setThawed(bar, sheet.thawed.contains(bar), animated: animated)
        }
    }

    /// A menu opened from the menu bar hangs from its bottom edge.
    private func menuHangs(from sheet: Sheet) -> Bool {
        guard let bar = sheet.bars[.menu] else { return false }
        let frame = sheet.screen.frame
        let top = ScreenSpace.primaryHeight - frame.maxY
        return menus.contains { $0.minY <= top + bar.height + 8 && $0.maxX > frame.minX && $0.minX < frame.maxX }
    }

    // MARK: Screens and wallpaper

    /// Re-renders the frost after the wallpaper, the appearance or the Space changed, and follows the Dock
    /// when it moves or resizes.
    private func refreshSurfaces() {
        guard isFrozen else { return }
        let dark = isDark
        for sheet in sheets where sheet.shown {
            let bars = Sheet.bars(of: sheet.screen)
            if bars != sheet.bars {
                sheet.bars = bars
                signature = 0
            }
            guard FrostRenderer.key(for: sheet.screen, dark: dark) != sheet.surfaceKey else { continue }
            FrostRenderer.shared.surface(for: sheet.screen, dark: dark) { [weak self, weak sheet] surface in
                guard let self, let sheet, self.isFrozen, self.sheets.contains(where: { $0 === sheet }) else { return }
                sheet.surfaceKey = surface.key
                sheet.frost.show(surface, crossfade: true)
                sheet.caps.show(surface, crossfade: true)
            }
        }
    }

    private func screensChanged() {
        guard isFrozen else { return }
        let old = sheets
        sheets = NSScreen.screens.map(Sheet.init)
        signature = 0
        tick()
        updateBars(animated: false)
        let dark = isDark
        for sheet in sheets {
            FrostRenderer.shared.surface(for: sheet.screen, dark: dark) { [weak self, weak sheet] surface in
                guard let self, let sheet, self.isFrozen, self.sheets.contains(where: { $0 === sheet }) else { return }
                self.present(sheet, surface: surface, animated: false)
            }
        }
        old.forEach { $0.close() }
    }
}

/// One screen's ice, under the Dock and the menu bar, and its copy over them.
@MainActor
private final class Sheet {
    let screen: NSScreen
    let frost: FrostView
    let caps: FrostView
    let base: OverlayWindow
    let cap: OverlayWindow
    var bars: [FrostView.Bar: CGRect]
    var thawed: Set<FrostView.Bar> = []
    /// When the pointer last wanted each bar.
    var wanted: [FrostView.Bar: CFTimeInterval] = [:]
    var surfaceKey: FrostRenderer.Key?
    var shown = false

    init(screen: NSScreen) {
        self.screen = screen
        let size = NSRect(origin: .zero, size: screen.frame.size)
        frost = FrostView(frame: size, overBars: false)
        caps = FrostView(frame: size, overBars: true)
        frost.screenFrame = screen.frame
        caps.screenFrame = screen.frame
        base = OverlayWindow(screen: screen, level: WindowCatalog.frostLevel, content: frost)
        cap = OverlayWindow(screen: screen, level: WindowCatalog.capLevel, content: caps)
        bars = Self.bars(of: screen)
    }

    func close() {
        base.orderOut(nil)
        cap.orderOut(nil)
    }

    /// The menu bar, and a Dock that stays on screen, from what they take off the screen's usable area.
    /// A menu bar or Dock that hides itself isn't capped: it slides in over the ice when you ask for it.
    static func bars(of screen: NSScreen) -> [FrostView.Bar: CGRect] {
        let frame = screen.frame, visible = screen.visibleFrame
        var bars: [FrostView.Bar: CGRect] = [:]
        let top = frame.maxY - visible.maxY
        if top > 0 {
            bars[.menu] = CGRect(x: 0, y: frame.height - top, width: frame.width, height: top)
        }
        let bottom = visible.minY - frame.minY, left = visible.minX - frame.minX, right = frame.maxX - visible.maxX
        if bottom > 12 {
            bars[.dock] = CGRect(x: 0, y: 0, width: frame.width, height: bottom)
        } else if left > 12 {
            bars[.dock] = CGRect(x: 0, y: 0, width: left, height: frame.height)
        } else if right > 12 {
            bars[.dock] = CGRect(x: frame.width - right, y: 0, width: right, height: frame.height)
        }
        return bars
    }
}
