import AppKit
import Observation

/// What the Thaw menu is showing.
enum ThawMode: String {
    /// Nothing is frozen.
    case off
    /// The screen just froze; the second slot is open and the menu offers apps for it.
    case pick
    /// Both slots are full.
    case two
    /// A third app came to the front. It stays frozen until you swap it in or keep the pair.
    case knock
    /// The menu has shrunk to a pill with both icons.
    case rest
}

/// The state the Thaw menu draws. FocusSession owns it and is the only thing that changes it.
@MainActor
@Observable
final class ThawModel {
    var mode: ThawMode = .off
    var slots: [AppRef?] = [nil, nil]
    var knock: AppRef?
    var candidates: [Candidate] = []
    var shortcut = "⌥ Space"

    var filled: [AppRef] { slots.compactMap { $0 } }
    var primary: AppRef? { slots[0] }

    func contains(_ pid: pid_t) -> Bool { slots.contains { $0?.pid == pid } }
}

/// What the menu can ask for. FocusSession supplies these.
struct ThawActions {
    var pick: (Candidate) -> Void = { _ in }
    var free: (Int) -> Void = { _ in }
    var swap: (Int) -> Void = { _ in }
    var keep: () -> Void = {}
    var open: () -> Void = {}
    var hover: (Bool) -> Void = { _ in }
}
