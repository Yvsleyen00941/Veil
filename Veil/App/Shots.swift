#if DEBUG
import AppKit
import ScreenCaptureKit
import SwiftUI

/// Debug builds only. Opened with `-VeilShots <folder>`, Veil photographs itself for the README and the
/// website, then quits. The ice and the Thaw menu are the real ones; the documents are made up. Everything
/// is drawn in Veil's own windows behind the desktop and only those are captured, so nothing of yours is
/// shown and no permission is needed.
@MainActor
enum Shots {
    private static let size = CGSize(width: 1512, height: 982)
    private static var kept: [NSWindow] = []

    static func runIfAsked() {
        guard let path = UserDefaults.standard.string(forKey: "VeilShots") else { return }
        Task { await run(into: URL(fileURLWithPath: path, isDirectory: true)) }
    }

    private static func run(into folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let screen = NSScreen.screens.first else { return quit() }

        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let lecture = await demo("Lecture 4.pdf", CGRect(x: 96, y: 138, width: 640, height: 790), LecturePage())
            let summary = await demo("Summary", CGRect(x: 776, y: 138, width: 640, height: 790), SummaryPage())
            let chat = await demo("Messages", CGRect(x: 40, y: 560, width: 520, height: 380), ChatPage())
            let feed = await demo("News", CGRect(x: 880, y: 60, width: 590, height: 560), FeedPage())
            let notes = await demo("Shopping", CGRect(x: 1060, y: 520, width: 400, height: 420), ListPage())
            guard let lecture, let summary, let chat, let feed, let notes else { return quit() }

            let surface = await surface(for: screen, dark: dark)
            let stage = Stage(size: size, screen: screen, surface: surface, wallpaper: wallpaper(for: screen))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.colorSpace = .sRGB
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            window.contentView = stage
            window.orderFrontRegardless()
            kept.append(window)
            let prefix = dark ? "dark-" : ""

            let preview = AppRef(demo: "com.apple.Preview", pid: 1)
            let pages = AppRef(demo: "com.apple.iWork.Pages", pid: 2) ?? AppRef(demo: "com.apple.TextEdit", pid: 2)
            let messages = AppRef(demo: "com.apple.MobileSMS", pid: 3)
            guard let preview, let pages, let messages else { return quit() }
            stage.model.shortcut = "⌥ Space"

            // Two apps clear, the menu resting as a pill.
            stage.show([chat, notes, feed, lecture, summary], clear: [lecture, summary])
            stage.model.slots = [preview, pages]
            stage.model.mode = .rest
            await pause(1.5)
            await capture(window, prefix + "pair", into: folder)

            // Full: the menu open.
            stage.model.mode = .two
            await pause(1.2)
            await capture(window, prefix + "two", into: folder)

            // A third app knocks.
            stage.model.knock = messages
            stage.model.mode = .knock
            await pause(2)
            await capture(window, prefix + "knock", into: folder)

            // One app clear, and the menu offers a second.
            stage.show([chat, notes, feed, lecture], clear: [lecture])
            stage.model.knock = nil
            stage.model.slots = [preview, nil]
            stage.model.candidates = [
                Candidate(demo: "com.apple.iWork.Pages", open: true) ?? Candidate(demo: "com.apple.TextEdit", open: true),
                Candidate(demo: "com.apple.Safari", open: true),
                Candidate(demo: "com.apple.Notes", open: false),
                Candidate(demo: "com.apple.Dictionary", open: false),
            ].compactMap { $0 }
            stage.model.mode = .pick
            await pause(1.5)
            await capture(window, prefix + "pick", into: folder)

            // The freeze, slowed down, over a busy desk.
            if !dark {
                stage.model.mode = .off
                stage.show([chat, notes, feed, lecture], clear: [lecture])
                stage.frost.setFrozen(false, duration: 0)
                await pause(1)
                await capture(window, "before", into: folder)
                stage.frost.setFrozen(true, duration: 24)
                for i in 1...10 {
                    await pause(0.3)
                    await capture(window, "freezing-\(i)", into: folder)
                }
            }
            window.orderOut(nil)
        }
        quit()
    }

    private static func quit() {
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    private static func surface(for screen: NSScreen, dark: Bool) async -> FrostRenderer.Surface {
        await withCheckedContinuation { continuation in
            FrostRenderer.shared.surface(for: screen, dark: dark) { continuation.resume(returning: $0) }
        }
    }

    private static func wallpaper(for screen: NSScreen) -> CGImage? {
        NSWorkspace.shared.desktopImageURL(for: screen).flatMap { NSImage(contentsOf: $0) }?
            .cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    // MARK: Made-up documents

    struct Demo {
        let frame: CGRect
        let image: CGImage
        let id: CGWindowID
    }

    /// A real window with made-up content, photographed on its own. `frame` has its origin at the top left.
    private static func demo<Content: View>(_ title: String, _ frame: CGRect, _ content: Content) async -> Demo? {
        let window = DemoWindow(contentRect: CGRect(origin: .zero, size: frame.size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = title
        window.titlebarAppearsTransparent = true
        // Veil never takes the keyboard here, so the system would draw these buttons grey. Draw them lit.
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(button)?.isHidden = true }
        window.titleVisibility = .hidden
        let host = NSHostingView(rootView: content.frame(width: frame.width, height: frame.height)
            .overlay(alignment: .topLeading) { TitleBar(title: title) }.ignoresSafeArea())
        host.sizingOptions = []
        window.contentView = host
        window.setFrame(CGRect(origin: .zero, size: frame.size), display: true)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.orderFrontRegardless()
        kept.append(window)
        await pause(0.6)
        guard let image = await image(of: window) else { return nil }
        window.orderOut(nil)
        return Demo(frame: frame, image: image, id: CGWindowID(window.windowNumber))
    }

    /// Looks active without taking the keyboard from anyone.
    private final class DemoWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }

    private static func image(of window: NSWindow) async -> CGImage? {
        do {
            let content = try await SCShareableContent.currentProcess
            guard let target = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { return nil }
            let config = SCStreamConfiguration()
            config.width = Int(window.frame.width * 2)
            config.height = Int(window.frame.height * 2)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            config.colorSpaceName = CGColorSpace.sRGB
            return try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: config)
        } catch {
            Log.debug("shots: \(window.title) \(window.frame) level \(window.level.rawValue): \(error)")
            return nil
        }
    }

    private static func capture(_ window: NSWindow, _ name: String, into folder: URL) async {
        guard let image = await image(of: window) else { return Log.debug("shots: \(name) failed") }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
            .write(to: folder.appendingPathComponent("\(name).png"))
    }

    /// The desk: wallpaper, made-up windows, then Veil's own ice and Thaw menu on top.
    private final class Stage: NSView {
        let frost: FrostView
        let model = ThawModel()
        private let desk = CALayer()
        private let screen: NSScreen

        init(size: CGSize, screen: NSScreen, surface: FrostRenderer.Surface, wallpaper: CGImage?) {
            self.screen = screen
            frost = FrostView(frame: CGRect(origin: .zero, size: size), overBars: false)
            super.init(frame: CGRect(origin: .zero, size: size))
            wantsLayer = true
            let back = NSView(frame: bounds)
            back.wantsLayer = true
            back.layer?.contents = wallpaper
            back.layer?.contentsGravity = .resizeAspectFill
            back.layer?.masksToBounds = true
            desk.frame = bounds
            back.layer?.addSublayer(desk)
            addSubview(back)
            // The ice works in screen coordinates; this stage stands in for the primary screen.
            frost.screenFrame = CGRect(x: 0, y: ScreenSpace.primaryHeight - size.height, width: size.width, height: size.height)
            addSubview(frost)
            frost.show(surface, crossfade: false)
            frost.setFrozen(true, duration: 0)
            let host = NSHostingView(rootView: ThawView(model: model, actions: ThawActions()))
            let top = size.height - 33 - 8
            host.frame = CGRect(x: (size.width - ThawPanel.size.width) / 2, y: top - ThawPanel.size.height, width: ThawPanel.size.width, height: ThawPanel.size.height)
            addSubview(host)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        /// Back to front.
        func show(_ demos: [Demo], clear: [Demo]) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            desk.sublayers = demos.map { demo in
                let layer = CALayer()
                layer.frame = CGRect(x: demo.frame.minX, y: bounds.height - demo.frame.maxY, width: demo.frame.width, height: demo.frame.height)
                layer.contents = demo.image
                layer.contentsScale = 2
                layer.shadowOpacity = 0.35
                layer.shadowRadius = 24
                layer.shadowOffset = CGSize(width: 0, height: -14)
                return layer
            }
            CATransaction.commit()
            let windows = demos.reversed().map { WindowInfo(id: $0.id, pid: 1, layer: 0, bounds: $0.frame) }
            frost.update(windows: Array(windows), clear: Set(clear.map(\.id)), bars: [:])
        }
    }
}

private extension AppRef {
    init?(demo bundleID: String, pid: pid_t) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        self.pid = pid
        self.bundleID = bundleID
        name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        self.url = url
    }
}

private extension Candidate {
    init?(demo bundleID: String, open: Bool) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        self.bundleID = bundleID
        name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        self.url = url
        pid = open ? 9 : nil
    }
}

// MARK: - Pages

private struct TitleBar: View {
    let title: String

    var body: some View {
        HStack(spacing: 9) {
            ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.78, blue: 0.25)], id: \.self) {
                Circle().fill($0).frame(width: 13, height: 13)
            }
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 8)
        }
        .padding(.leading, 16).padding(.top, 13)
    }
}

private struct LecturePage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("PHYSICAL GEOGRAPHY · LECTURE 4")
                Spacer()
                Text("Phase Transitions of Water")
            }
            .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            Text("Phase Transitions of Water").font(.system(size: 30, weight: .bold, design: .serif)).padding(.top, 10)
            Text("From vapour to frost: how ice forms, why it floats, and what rime is.")
                .font(.system(size: 14, design: .serif)).italic().foregroundStyle(.secondary)
            Divider()
            heading("1  Introduction")
            text("Water is the only common substance that occurs naturally on Earth as a solid, a liquid and a gas. Its changes of phase move enormous amounts of energy through the climate system: every gram of ice that melts takes up heat from its surroundings.")
            heading("2  Why ice floats")
            text("In liquid water, molecules are held together by hydrogen bonds that constantly break and re-form. When water freezes, each molecule locks into place with four neighbours, building an open hexagonal lattice.")
            Diagram().frame(height: 170).padding(.vertical, 6)
            heading("3  Latent heat")
            text("A phase change happens at constant temperature. Melting one gram of ice at 0 °C takes 334 J, enough to warm the same gram of liquid water by about 80 °C.")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 64).padding(.top, 62).padding(.bottom, 30)
        .background(Color.white)
        .overlay(alignment: .topLeading) { TitleBar(title: "Lecture 4.pdf") }
        .environment(\.colorScheme, .light)
    }

    private func heading(_ text: String) -> some View { Text(text).font(.system(size: 16, weight: .semibold)).padding(.top, 4) }
    private func text(_ text: String) -> some View { Text(text).font(.system(size: 14, design: .serif)).lineSpacing(4).fixedSize(horizontal: false, vertical: true) }
}

private struct Diagram: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            var solid = Path()
            solid.move(to: CGPoint(x: 0, y: h)); solid.addLine(to: .zero); solid.addLine(to: CGPoint(x: w * 0.3, y: 0))
            solid.addLine(to: CGPoint(x: w * 0.36, y: h * 0.55))
            solid.addQuadCurve(to: CGPoint(x: 0, y: h), control: CGPoint(x: w * 0.18, y: h * 0.86))
            context.fill(solid, with: .color(Color(red: 0.87, green: 0.93, blue: 0.98)))
            var liquid = Path()
            liquid.move(to: CGPoint(x: w * 0.3, y: 0)); liquid.addLine(to: CGPoint(x: w * 0.36, y: h * 0.55))
            liquid.addQuadCurve(to: CGPoint(x: w * 0.84, y: h * 0.12), control: CGPoint(x: w * 0.62, y: h * 0.42))
            liquid.addLine(to: CGPoint(x: w * 0.84, y: 0)); liquid.closeSubpath()
            context.fill(liquid, with: .color(Color(red: 0.93, green: 0.96, blue: 0.99)))
            var lines = Path()
            lines.move(to: CGPoint(x: 0, y: h)); lines.addQuadCurve(to: CGPoint(x: w * 0.36, y: h * 0.55), control: CGPoint(x: w * 0.18, y: h * 0.86))
            lines.addLine(to: CGPoint(x: w * 0.3, y: 0))
            lines.move(to: CGPoint(x: w * 0.36, y: h * 0.55)); lines.addQuadCurve(to: CGPoint(x: w * 0.84, y: h * 0.12), control: CGPoint(x: w * 0.62, y: h * 0.42))
            context.stroke(lines, with: .color(.black.opacity(0.8)), lineWidth: 1.4)
            var axes = Path()
            axes.move(to: .zero); axes.addLine(to: CGPoint(x: 0, y: h)); axes.addLine(to: CGPoint(x: w, y: h))
            context.stroke(axes, with: .color(.black.opacity(0.5)), lineWidth: 1)
            context.fill(Path(ellipseIn: CGRect(x: w * 0.36 - 3.5, y: h * 0.55 - 3.5, width: 7, height: 7)), with: .color(.black))
            for (name, x, y) in [("Solid", 0.15, 0.35), ("Liquid", 0.55, 0.18), ("Vapour", 0.66, 0.74)] {
                context.draw(Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(Color(red: 0.16, green: 0.38, blue: 0.6)), at: CGPoint(x: w * x, y: h * y))
            }
            context.draw(Text("Triple point").font(.system(size: 10)).foregroundStyle(.gray), at: CGPoint(x: w * 0.46, y: h * 0.6))
        }
    }
}

private struct SummaryPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Lecture 4, in my own words").font(.system(size: 26, weight: .bold)).padding(.bottom, 4)
            bullet("Ice floats because its hexagonal lattice holds molecules further apart: 0.917 g/cm³, against 1.000 g/cm³ for water just above freezing.")
            bullet("Water is densest at about 4 °C. That water sinks, so lakes freeze from the top and fish survive the winter.")
            bullet("Latent heat: melting takes 334 J per gram, evaporating about 2,260 J per gram. The temperature stays the same while it happens.")
            bullet("The triple point is the one pressure and temperature where solid, liquid and vapour exist together.")
            Text("Rime or hoar frost?").font(.system(size: 18, weight: .semibold)).padding(.top, 10)
            bullet("Hoar frost grows straight from vapour, on still and clear nights.")
            bullet("Rime is fog that freezes on contact. It grows into the wind.")
            Text("To ask on Thursday").font(.system(size: 18, weight: .semibold)).padding(.top, 10)
            bullet("Why does squeezing ice lower its melting point?")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 52).padding(.top, 70).padding(.bottom, 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("•").foregroundStyle(.secondary)
            Text(text).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 15))
    }
}

private struct ChatPage: View {
    private let lines: [(String, Bool)] = [("Are you coming tonight?", false), ("Maybe, still studying", true), ("Everyone's already here", false), ("Did you see the photos??", false), ("Hello??", false)]

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack {
                    if line.1 { Spacer() }
                    Text(line.0).font(.system(size: 14)).foregroundStyle(line.1 ? .white : .primary)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(line.1 ? Color.blue : Color.gray.opacity(0.18), in: .rect(cornerRadius: 17))
                    if !line.1 { Spacer() }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(22).padding(.top, 36)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct FeedPage: View {
    private let stories: [(String, Color)] = [("Ten things you missed this morning", .orange), ("The match everyone is talking about", .green), ("You won't believe this recipe", .pink), ("Live: updates as they happen", .red), ("Our picks for the weekend", .purple)]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Today").font(.system(size: 26, weight: .bold))
            ForEach(stories, id: \.0) { story in
                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 10).fill(story.1.gradient).frame(width: 96, height: 66)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(story.0).font(.system(size: 16, weight: .semibold))
                        RoundedRectangle(cornerRadius: 3).fill(.gray.opacity(0.22)).frame(width: 260, height: 8)
                        RoundedRectangle(cornerRadius: 3).fill(.gray.opacity(0.22)).frame(width: 190, height: 8)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(28).padding(.top, 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct ListPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Shopping").font(.system(size: 24, weight: .bold))
            ForEach(["Bread", "Oat milk", "Tomatoes", "Batteries", "Birthday card"], id: \.self) { item in
                Label(item, systemImage: "circle").font(.system(size: 15))
            }
            Spacer(minLength: 0)
        }
        .padding(26).padding(.top, 34)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 1, green: 0.97, blue: 0.85))
        .environment(\.colorScheme, .light)
    }
}
#endif
