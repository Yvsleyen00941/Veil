import AppKit
import Carbon.HIToolbox

/// The rules of Veil: which two apps stay clear, how the third one is turned away, and when the menu speaks up.
@MainActor
final class FocusSession {
    let model = ThawModel()
    var onStateChange: (() -> Void)?

    private let frost = FrostController()
    private lazy var panel = ThawPanel(model: model, actions: makeActions())
    private var pairs = PairBook()
    /// Apps in the order they were last in front, most recent first.
    private var recent: [pid_t] = []
    /// The pair from the last freeze, restored when you freeze again from one of them.
    private var lastPair: [pid_t] = []
    private var menuKeys: [UInt32] = []
    private var restTimer: Timer?
    private var hovering = false
    private var observers: [NSObjectProtocol] = []
    private var clickMonitor: Any?
    private var lastClick: (time: TimeInterval, point: CGPoint)?
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    var isFrozen: Bool { model.mode != .off }

    init() {
        frost.clearPIDs = { [weak self] in self?.model.filled.map(\.pid) ?? [] }
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                MainActor.assumeIsolated { self?.didActivate(app) }
            },
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                MainActor.assumeIsolated { self?.didTerminate(app) }
            },
        ]
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            let point = ScreenSpace.cg(fromCocoa: NSEvent.mouseLocation)
            MainActor.assumeIsolated { self?.didClick(at: point) }
        }
        if let front = NSWorkspace.shared.frontmostApplication { noteInFront(front) }
    }

    // MARK: Freezing

    func toggle() {
        isFrozen ? melt() : freeze()
    }

    func freeze() {
        guard !isFrozen, let front = frontApp() else { return }
        let pid = front.processIdentifier
        if lastPair.contains(pid), let otherPID = lastPair.first(where: { $0 != pid }),
           let other = NSRunningApplication(processIdentifier: otherPID), !other.isTerminated {
            model.slots = [AppRef(front), AppRef(other)]
        } else {
            model.slots = [AppRef(front), nil]
        }
        model.knock = nil
        Log.debug("freeze with \(model.filled.map(\.name))")
        frost.freeze()
        panel.present(on: screen(of: pid))
        setMode(model.slots[1] == nil ? .pick : .two)
    }

    func melt() {
        guard isFrozen else { return }
        lastPair = model.filled.map(\.pid)
        setMode(.off)
        frost.melt()
        panel.dismiss()
    }

    /// Thaws a second app by bundle identifier, as if picked from the menu. Used by `-VeilPairWith`.
    func pair(withBundleID bundleID: String) {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let candidate = Candidate(running: app) {
            pick(candidate)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            pick(Candidate(bundleID: bundleID, url: url))
        }
    }

    // MARK: Menu actions

    private func makeActions() -> ThawActions {
        ThawActions(
            pick: { [weak self] in self?.pick($0) },
            free: { [weak self] in self?.free($0) },
            swap: { [weak self] in self?.swap($0) },
            keep: { [weak self] in self?.keepPair() },
            open: { [weak self] in self?.setMode(.two) },
            hover: { [weak self] in self?.setHovering($0) }
        )
    }

    private func pick(_ candidate: Candidate) {
        guard isFrozen, let primary = model.primary else { return }
        if let pid = candidate.pid, let app = NSRunningApplication(processIdentifier: pid) {
            model.slots[1] = AppRef(app)
            pairs.record(primary.bundleID, candidate.bundleID)
            setMode(.two)
            // Bring the new app's window above the frozen ones, then hand the keyboard back to the first app.
            AppActivator.raise(app) {
                if let first = primary.running { AppActivator.raise(first) }
            }
        } else {
            // Not open yet: launch it. It takes the empty slot when its window comes to the front.
            pairs.record(primary.bundleID, candidate.bundleID)
            setMode(.rest)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: candidate.url, configuration: configuration) { _, error in
                if let error { Log.debug("launch failed: \(error.localizedDescription)") }
            }
        }
    }

    private func free(_ index: Int) {
        guard model.slots.indices.contains(index) else { return }
        var slots = model.slots
        slots.remove(at: index)
        slots.append(nil)
        model.slots = slots
        if slots[0] == nil {
            melt()
        } else {
            setMode(.pick)
            if let first = slots[0]?.running { AppActivator.raise(first) }
        }
    }

    private func swap(_ index: Int) {
        guard let newcomer = model.knock, model.slots.indices.contains(index) else { return }
        let stays = model.slots[1 - index]
        model.slots[index] = newcomer
        model.knock = nil
        pairs.record(stays?.bundleID, newcomer.bundleID)
        setMode(.two)
    }

    private func keepPair() {
        model.knock = nil
        setMode(.rest)
        let back = recent.first { model.contains($0) } ?? model.primary?.pid
        if let back, let app = NSRunningApplication(processIdentifier: back) { AppActivator.raise(app) }
    }

    /// While the pointer rests on the menu it stays open; the rest timer checks again when it fires.
    private func setHovering(_ hovering: Bool) {
        self.hovering = hovering
    }

    // MARK: Modes

    private func setMode(_ mode: ThawMode) {
        if mode == .pick { model.candidates = candidates() }
        model.mode = mode
        restTimer?.invalidate()
        if mode == .two { scheduleRest() }
        // An offer nobody takes up folds away, so 1–4 aren't held for long.
        if mode == .pick { scheduleRest(after: 12, from: .pick) }
        updateMenuKeys()
        frost.refreshNow()
        onStateChange?()
        Log.debug("mode \(mode.rawValue) slots \(model.filled.map(\.name)) knock \(model.knock?.name ?? "-")")
    }

    private func scheduleRest(after delay: TimeInterval = 2, from mode: ThawMode = .two) {
        restTimer?.invalidate()
        restTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.model.mode == mode else { return }
                if self.hovering {
                    self.scheduleRest(after: delay, from: mode)
                } else {
                    self.setMode(.rest)
                }
            }
        }
    }

    /// While the menu is asking something, its number keys and Esc work from anywhere.
    private func updateMenuKeys() {
        menuKeys.forEach { HotKeys.shared.unregister($0) }
        menuKeys = []
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4]
        func bind(_ code: Int, _ action: @escaping () -> Void) {
            if let id = HotKeys.shared.register(keyCode: code, modifiers: 0, action: action) { menuKeys.append(id) }
        }
        switch model.mode {
        case .pick:
            for (index, candidate) in model.candidates.prefix(4).enumerated() {
                bind(digits[index]) { [weak self] in self?.pick(candidate) }
            }
            bind(kVK_Escape) { [weak self] in self?.setMode(.rest) }
        case .knock:
            bind(digits[0]) { [weak self] in self?.swap(0) }
            bind(digits[1]) { [weak self] in self?.swap(1) }
            bind(kVK_Escape) { [weak self] in self?.keepPair() }
        case .two:
            bind(kVK_Escape) { [weak self] in self?.setMode(.rest) }
        case .off, .rest:
            break
        }
    }

    // MARK: What the system tells us

    private func didActivate(_ app: NSRunningApplication) {
        noteInFront(app)
        guard isFrozen, app.processIdentifier != ownPID, app.activationPolicy == .regular else { return }
        let pid = app.processIdentifier
        if model.contains(pid) {
            frost.refreshNow()
            return
        }
        if model.mode == .knock, model.knock?.pid == pid { return }
        admit(app, attempt: 0)
    }

    /// A new app is in front while frozen: it fills the empty slot, or knocks.
    private func admit(_ app: NSRunningApplication, attempt: Int) {
        let pid = app.processIdentifier
        guard isFrozen, !model.contains(pid), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
        let windows = WindowCatalog.snapshot()
        guard WindowCatalog.pidsWithWindows(in: windows).contains(pid) else {
            // An app that's launching comes to the front a moment before its window does.
            let delays = [0.15, 0.3, 0.5, 1.0]
            if attempt < delays.count {
                DispatchQueue.main.asyncAfter(deadline: .now() + delays[attempt]) { [weak self] in self?.admit(app, attempt: attempt + 1) }
            }
            return
        }

        // A click on frozen desktop wakes Finder without meaning to. Hand the keyboard back instead.
        if let click = lastClick, ProcessInfo.processInfo.systemUptime - click.time < 0.6,
           !windows.contains(where: { $0.bounds.contains(click.point) }) {
            if let back = recent.first(where: { model.contains($0) }), let focus = NSRunningApplication(processIdentifier: back) {
                AppActivator.raise(focus)
            }
            return
        }

        if model.slots[0] == nil {
            model.slots[0] = AppRef(app)
            setMode(.pick)
        } else if model.slots[1] == nil {
            model.slots[1] = AppRef(app)
            pairs.record(model.slots[0]?.bundleID, app.bundleIdentifier)
            setMode(.two)
        } else {
            model.knock = AppRef(app)
            setMode(.knock)
        }
    }

    private func didTerminate(_ app: NSRunningApplication) {
        recent.removeAll { $0 == app.processIdentifier }
        guard isFrozen else { return }
        if model.knock?.pid == app.processIdentifier {
            model.knock = nil
            setMode(.rest)
        }
        guard let index = model.slots.firstIndex(where: { $0?.pid == app.processIdentifier }) else { return }
        var slots = model.slots
        slots.remove(at: index)
        slots.append(nil)
        model.slots = slots
        if slots[0] == nil { melt() } else { setMode(.rest) }
    }

    private func didClick(at point: CGPoint) {
        lastClick = (ProcessInfo.processInfo.systemUptime, point)
        // Clicking away from the menu while it offers apps closes it; one clear app is fine.
        if model.mode == .pick { setMode(.rest) }
    }

    private func noteInFront(_ app: NSRunningApplication) {
        guard app.processIdentifier != ownPID, app.activationPolicy == .regular else { return }
        recent.removeAll { $0 == app.processIdentifier }
        recent.insert(app.processIdentifier, at: 0)
    }

    // MARK: Helpers

    private func frontApp() -> NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID, front.activationPolicy == .regular {
            return front
        }
        return recent.lazy.compactMap { NSRunningApplication(processIdentifier: $0) }.first { !$0.isTerminated }
    }

    /// The screen that holds the app's frontmost window, so the menu appears where you're looking.
    private func screen(of pid: pid_t) -> NSScreen {
        let windows = WindowCatalog.snapshot()
        if let window = windows.first(where: { $0.pid == pid && $0.layer == 0 }) {
            let frame = ScreenSpace.cocoa(fromCG: window.bounds)
            let center = CGPoint(x: frame.midX, y: frame.midY)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) { return screen }
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    /// Open apps first (the ones you pair with this app most, then the most recent), then frosted suggestions.
    private func candidates() -> [Candidate] {
        guard let primary = model.primary else { return [] }
        let windows = WindowCatalog.snapshot()
        let withWindows = WindowCatalog.pidsWithWindows(in: windows)
        let rank: (pid_t) -> Int = { [recent] pid in recent.firstIndex(of: pid) ?? Int.max }
        let open = NSWorkspace.shared.runningApplications
            .filter {
                $0.activationPolicy == .regular && withWindows.contains($0.processIdentifier)
                    && !model.contains($0.processIdentifier) && $0.processIdentifier != ownPID
                    && !Distractions.contains($0.bundleIdentifier)
            }
            .sorted { a, b in
                let countA = pairs.count(primary.bundleID, a.bundleIdentifier)
                let countB = pairs.count(primary.bundleID, b.bundleIdentifier)
                return countA != countB ? countA > countB : rank(a.processIdentifier) < rank(b.processIdentifier)
            }
            .compactMap(Candidate.init(running:))

        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var seen = Set<String>()
        let suggested = (pairs.partners(of: primary.bundleID) + FirstGuess.partners(for: primary))
            .filter { !running.contains($0) && !Distractions.contains($0) && seen.insert($0).inserted }
            .compactMap { id in NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { Candidate(bundleID: id, url: $0) } }

        let openTaken = Array(open.prefix(4 - min(2, suggested.count)))
        return openTaken + suggested.prefix(4 - openTaken.count)
    }
}

/// Bringing another app to the front from a background app.
@MainActor
enum AppActivator {
    static func raise(_ app: NSRunningApplication, then completion: (() -> Void)? = nil) {
        let accepted = app.activate(options: [])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                Log.debug("raised \(app.localizedName ?? "?") (accepted: \(accepted))")
                completion?()
                return
            }
            // macOS can turn down activation requests from apps in the background; opening the app always works.
            guard let url = app.bundleURL else { completion?(); return }
            Log.debug("raise \(app.localizedName ?? "?") through NSWorkspace")
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { completion?() }
            }
        }
    }
}
