import AppKit
import QuartzCore

/// The frost on one screen: Rime's frosted wallpaper, clear where the focus windows are, with a soft shadow
/// where they rest on the ice. It grows in from the screen edges and melts back to them.
///
/// Each screen has two: the ice itself, under the Dock and the menu bar, and an exact copy above them that
/// only shows over the bars. Because the copy draws the same frost, holes and shadows, the bars vanish
/// without a seam; thawing a bar fades the copy there, and the bar shows over the ice.
///
///     scope        over the bars only, in the copy
///       freezeHost masked by the freeze frames while the ice grows or melts
///         ice      masked by the holes
///           frost    the frosted wallpaper
///           shadows  the focus windows resting on the ice
///           glint    the bright front of fresh ice
final class FrostView: NSView {
    enum Bar: CaseIterable { case menu, dock }

    /// This screen's frame in Cocoa global coordinates.
    var screenFrame: CGRect = .zero

    private let overBars: Bool
    private let scope = CALayer()
    private let scopeMask = CALayer()
    private var barLayers: [Bar: CALayer] = [:]
    private let freezeHost = CALayer()
    private let freezeMask = CALayer()
    private let ice = CALayer()
    private let holes = CAShapeLayer()
    private let frost = CALayer()
    private let wideShadow = CAShapeLayer()
    private let closeShadow = CAShapeLayer()
    private let glint = CALayer()
    private let glintMask = CALayer()
    private var frames: FreezeFrames?
    private var generation = 0

    /// - Parameter overBars: draw only over the menu bar and the Dock, for the copy that lies above them.
    init(frame: NSRect, overBars: Bool) {
        self.overBars = overBars
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never

        frost.contentsGravity = .resize
        holes.fillColor = NSColor.black.cgColor
        ice.mask = holes
        for (shadow, radius, offset) in [(wideShadow, 28.0, -12.0), (closeShadow, 3.0, -1.0)] {
            shadow.fillColor = NSColor.black.cgColor
            shadow.shadowColor = NSColor.black.cgColor
            shadow.shadowRadius = radius
            shadow.shadowOffset = CGSize(width: 0, height: offset)
        }
        glint.backgroundColor = NSColor.white.cgColor
        glint.opacity = 0.55
        glint.isHidden = true
        glint.mask = glintMask
        for mask in [freezeMask, glintMask] {
            mask.contentsGravity = .resize
            mask.magnificationFilter = .linear
        }
        ice.addSublayer(frost)
        ice.addSublayer(wideShadow)
        ice.addSublayer(closeShadow)
        ice.addSublayer(glint)
        freezeHost.addSublayer(ice)
        freezeHost.isHidden = true
        scope.addSublayer(freezeHost)
        if overBars {
            for bar in Bar.allCases {
                let cover = CALayer()
                cover.backgroundColor = NSColor.black.cgColor
                cover.isHidden = true
                scopeMask.addSublayer(cover)
                barLayers[bar] = cover
            }
            scope.mask = scopeMask
        }
        layer?.addSublayer(scope)
        applyAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sublayer in [scope, scopeMask, freezeHost, freezeMask, ice, holes, frost, wideShadow, closeShadow, glint, glintMask] {
            sublayer.frame = bounds
        }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        wideShadow.shadowOpacity = dark ? 0.55 : 0.26
        closeShadow.shadowOpacity = dark ? 0.5 : 0.16
    }

    // MARK: Surface

    func show(_ surface: FrostRenderer.Surface, crossfade: Bool) {
        if crossfade, frost.contents != nil {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.4
            frost.add(fade, forKey: "surface")
        }
        frost.contents = surface.frost
        frames = surface.frames
    }

    // MARK: Holes

    /// Clears the focus windows. Back to front, so a frozen window lying over a clear one freezes over it
    /// again. The bars lie over every window, so they stay frozen even where a window reaches under them.
    func update(windows: [WindowInfo], clear: Set<CGWindowID>, bars: [Bar: CGRect]) {
        let screen = CGRect(origin: .zero, size: bounds.size)
        var open: CGPath = CGMutablePath()
        for window in windows.reversed() {
            let rect = local(window.bounds)
            guard rect.intersects(screen) else { continue }
            if clear.contains(window.id) {
                open = open.union(Self.roundedPath(rect))
            } else if !open.isEmpty, open.boundingBoxOfPath.intersects(rect) {
                open = open.subtracting(Self.roundedPath(rect))
            }
        }
        for rect in bars.values where !open.isEmpty && open.boundingBoxOfPath.intersects(rect) {
            open = open.subtracting(CGPath(rect: rect, transform: nil))
        }
        let iceArea = CGPath(rect: screen, transform: nil).subtracting(open)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        holes.path = iceArea
        for shadow in [wideShadow, closeShadow] {
            shadow.path = open
            shadow.shadowPath = open
        }
        if overBars {
            for (bar, cover) in barLayers {
                cover.isHidden = bars[bar] == nil
                if let rect = bars[bar] { cover.frame = rect }
            }
        }
        CATransaction.commit()
    }

    /// In the copy over the bars: fades the ice off a bar so it shows, or back over it.
    func setThawed(_ bar: Bar, _ thawed: Bool, animated: Bool) {
        guard let cover = barLayers[bar] else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? (thawed ? 0.2 : 0.35) : 0)
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        cover.opacity = thawed ? 0 : 1
        CATransaction.commit()
    }

    func local(_ cgRect: CGRect) -> CGRect {
        ScreenSpace.cocoa(fromCG: cgRect).offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }

    /// Window corners on macOS 26 are about this round; small panels get proportionally less.
    private static func roundedPath(_ rect: CGRect) -> CGPath {
        let radius = min(16, min(rect.width, rect.height) / 4)
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    // MARK: Freezing

    /// Frozen shows the ice; thawed hides it. With a duration, the ice grows in from the screen edges with a
    /// bright front (or recedes to them), and `completion` runs once it settles.
    func setFrozen(_ frozen: Bool, duration: CFTimeInterval, completion: (() -> Void)? = nil) {
        generation += 1
        let current = generation
        freezeMask.removeAllAnimations()
        glintMask.removeAllAnimations()

        guard duration > 0, let frames, frames.frost.count > 1 else {
            settle(frozen: frozen)
            completion?()
            return
        }

        let frostValues = frozen ? frames.frost : frames.frost.reversed()
        let glintValues = frozen ? frames.rim : frames.rim.reversed()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, current == self.generation else { return }
                self.settle(frozen: frozen)
                completion?()
            }
        }
        freezeHost.mask = freezeMask
        freezeHost.isHidden = false
        glint.isHidden = false
        freezeMask.contents = frostValues.last
        glintMask.contents = glintValues.last
        let timing = frozen
            ? CAMediaTimingFunction(controlPoints: 0.15, 0.6, 0.3, 1)
            : CAMediaTimingFunction(controlPoints: 0.5, 0, 0.85, 0.6)
        for (mask, values) in [(freezeMask, frostValues), (glintMask, glintValues)] {
            let animation = CAKeyframeAnimation(keyPath: "contents")
            animation.values = values
            animation.duration = duration
            animation.timingFunction = timing
            animation.calculationMode = .linear
            mask.add(animation, forKey: "freeze")
        }
        CATransaction.commit()
    }

    private func settle(frozen: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        freezeHost.mask = nil
        freezeHost.isHidden = !frozen
        glint.isHidden = true
        CATransaction.commit()
    }
}
