import AppKit

/// A running app that holds, or wants, one of the two clear slots.
struct AppRef: Hashable, Identifiable {
    let pid: pid_t
    let bundleID: String?
    let name: String
    let url: URL?

    var id: pid_t { pid }

    init(_ app: NSRunningApplication) {
        pid = app.processIdentifier
        bundleID = app.bundleIdentifier
        name = app.localizedName ?? app.bundleIdentifier ?? "App"
        url = app.bundleURL
    }

    var running: NSRunningApplication? { NSRunningApplication(processIdentifier: pid) }
    var icon: NSImage { Icons.icon(for: url) }
}

/// An app offered for the second slot: one that is open, or one you usually use with the first, not yet open.
struct Candidate: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let url: URL
    let pid: pid_t?

    var id: String { bundleID }
    var isOpen: Bool { pid != nil }
    var icon: NSImage { Icons.icon(for: url) }

    init?(running app: NSRunningApplication) {
        guard let url = app.bundleURL else { return nil }
        bundleID = app.bundleIdentifier ?? "pid-\(app.processIdentifier)"
        name = app.localizedName ?? url.deletingPathExtension().lastPathComponent
        self.url = url
        pid = app.processIdentifier
    }

    init(bundleID: String, url: URL) {
        self.bundleID = bundleID
        self.url = url
        name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        pid = nil
    }
}

enum Icons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for url: URL?) -> NSImage {
        guard let url else { return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage() }
        if let cached = cache[url.path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[url.path] = image
        return image
    }
}

/// Apps Veil never offers, because they're the ones that pull you out of focus. They can still be thawed by hand.
enum Distractions {
    static let bundleIDs: Set<String> = [
        "com.apple.mail", "com.apple.MobileSMS", "com.apple.FaceTime",
        "com.microsoft.Outlook", "com.microsoft.teams", "com.microsoft.teams2",
        "com.tinyspeck.slackmacgap", "com.hnc.Discord", "net.whatsapp.WhatsApp", "desktop.WhatsApp",
        "ru.keepcoder.Telegram", "org.telegram.desktop", "com.facebook.archon", "org.whispersystems.signal-desktop",
        "com.readdle.smartemail-Mac", "com.superhuman.electron", "com.google.Chrome.app.Gmail",
    ]

    static func contains(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return bundleIDs.contains(bundleID)
    }
}

/// Which apps you keep clear together, counted per pair and kept between launches.
struct PairBook {
    private static let key = "VeilPairs"
    private var counts: [String: [String: Int]]

    init() {
        counts = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: [String: Int]] ?? [:]
    }

    func count(_ a: String?, _ b: String?) -> Int {
        guard let a, let b else { return 0 }
        return counts[a]?[b] ?? 0
    }

    func partners(of a: String?) -> [String] {
        guard let a, let row = counts[a] else { return [] }
        return row.sorted { $0.value > $1.value }.map(\.key)
    }

    mutating func record(_ a: String?, _ b: String?) {
        guard let a, let b, a != b else { return }
        counts[a, default: [:]][b, default: 0] += 1
        counts[b, default: [:]][a, default: 0] += 1
        UserDefaults.standard.set(counts, forKey: Self.key)
    }
}

/// A sensible first guess before Veil has learned your pairs, based on the kind of app in front.
enum FirstGuess {
    static func partners(for app: AppRef) -> [String] {
        let browser = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
        let category = app.url.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String } ?? ""
        var guesses: [String?]
        switch category {
        case "public.app-category.developer-tools":
            guesses = [browser, "com.apple.Terminal", "com.apple.Notes"]
        case "public.app-category.graphics-design", "public.app-category.photography":
            guesses = [browser, "com.apple.Notes", "com.apple.finder"]
        case "public.app-category.education", "public.app-category.reference":
            guesses = ["com.apple.Notes", browser, "com.apple.Preview"]
        case "public.app-category.web-browsers":
            guesses = ["com.apple.Notes", "com.apple.TextEdit"]
        default:
            guesses = [browser, "com.apple.Notes"]
        }
        return guesses.compactMap { $0 }.filter { $0 != app.bundleID }
    }
}
