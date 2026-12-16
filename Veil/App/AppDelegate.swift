import AppKit
import Carbon.HIToolbox

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let delegate = AppDelegate()
    private var session: FocusSession!
    private var statusItem: NSStatusItem!
    private var toggleItem: NSMenuItem!
    private var shortcutItem: NSMenuItem!
    private var shortcutTaken = false

    static func main() {
        let app = NSApplication.shared
        // `-VeilRegularApp YES` gives a development run a Dock icon, so screenshot tools can see its windows.
        app.setActivationPolicy(UserDefaults.standard.bool(forKey: "VeilRegularApp") ? .regular : .accessory)
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        session = FocusSession()
        registerShortcut()
        buildStatusItem()
        session.onStateChange = { [weak self] in self?.refreshMenu() }
        runDevelopmentArguments()
    }

    // MARK: Shortcut

    /// ⌥ Space, or ⌃⌥ Space when another app (ChatGPT, Raycast, an input source) already owns it.
    private func registerShortcut() {
        let toggle: () -> Void = { [weak self] in self?.session.toggle() }
        if HotKeys.shared.register(keyCode: kVK_Space, modifiers: optionKey, action: toggle) != nil {
            session.model.shortcut = "⌥ Space"
        } else if HotKeys.shared.register(keyCode: kVK_Space, modifiers: controlKey | optionKey, action: toggle) != nil {
            session.model.shortcut = "⌃⌥ Space"
            shortcutTaken = true
        } else {
            session.model.shortcut = "menu bar"
            shortcutTaken = true
        }
    }

    // MARK: Menu bar

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = VeilMark.templateImage()
        statusItem.button?.setAccessibilityLabel("Veil")

        let menu = NSMenu()
        menu.delegate = self
        toggleItem = NSMenuItem(title: "Freeze", action: #selector(toggleFrost), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)
        shortcutItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        shortcutItem.isEnabled = false
        menu.addItem(shortcutItem)
        menu.addItem(.separator())
        let about = NSMenuItem(title: "Veil 0.1 — Only what you're working on.", action: nil, keyEquivalent: "")
        about.isEnabled = false
        menu.addItem(about)
        let coffee = NSMenuItem(title: "Buy me a coffee…", action: #selector(openCoffee), keyEquivalent: "")
        coffee.target = self
        menu.addItem(coffee)
        let quit = NSMenuItem(title: "Quit Veil", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        statusItem.menu = menu
        refreshMenu()
    }

    func menuNeedsUpdate(_ menu: NSMenu) { refreshMenu() }

    private func refreshMenu() {
        toggleItem?.title = session.isFrozen ? "Melt" : "Freeze"
        let shortcut = session.model.shortcut
        shortcutItem?.title = shortcutTaken
            ? "Shortcut: \(shortcut) (⌥ Space is taken by another app)"
            : "Shortcut: \(shortcut)"
    }

    /// Veil is free; this opens the tip page in the browser. Veil itself never goes online.
    @objc private func openCoffee() {
        NSWorkspace.shared.open(URL(string: "https://yorben.me/coffee/")!)
    }

    @objc private func toggleFrost() {
        // The menu closes first; give the app that was in front a moment to be in front again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.session.toggle() }
    }

    // MARK: Development

    /// `-VeilFreezeOnLaunch YES`, `-VeilPairWith <bundle id>`, `-VeilQuitAfter <seconds>`, `-VeilDebugLog YES`.
    private func runDevelopmentArguments() {
        let defaults = UserDefaults.standard
        #if DEBUG
        Shots.runIfAsked()
        #endif
        if defaults.bool(forKey: "VeilFreezeOnLaunch") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.session.freeze()
                if let bundleID = defaults.string(forKey: "VeilPairWith") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self?.session.pair(withBundleID: bundleID) }
                }
            }
        }
        let quitAfter = defaults.double(forKey: "VeilQuitAfter")
        if quitAfter > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + quitAfter) {
                self.session.melt()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { NSApp.terminate(nil) }
            }
        }
    }
}
