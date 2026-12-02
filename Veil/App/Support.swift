import AppKit
import SwiftUI

enum Palette {
    /// The warm edge around a clear window: "you are here".
    static let thaw = NSColor(srgbRed: 0.957, green: 0.776, blue: 0.682, alpha: 1)
    static let thawDeep = NSColor(srgbRed: 0.878, green: 0.612, blue: 0.494, alpha: 1)
    static let rime = NSColor(srgbRed: 0.769, green: 0.824, blue: 0.945, alpha: 1)
    static let frost = NSColor(srgbRed: 0.933, green: 0.945, blue: 0.969, alpha: 1)
    static let dusk = NSColor(srgbRed: 0.106, green: 0.129, blue: 0.192, alpha: 1)
}

extension Color {
    static let thaw = Color(nsColor: Palette.thaw)
    static let thawDeep = Color(nsColor: Palette.thawDeep)
}

/// Debug output for development runs, switched on with `-VeilDebugLog YES`.
enum Log {
    static let enabled = UserDefaults.standard.bool(forKey: "VeilDebugLog")

    static func debug(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        FileHandle.standardError.write(Data((message() + "\n").utf8))
    }
}

/// Converts between Cocoa's global coordinates (origin bottom left, y up) and the window server's
/// (origin top left of the primary screen, y down).
enum ScreenSpace {
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func cocoa(fromCG rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func cg(fromCocoa point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }
}

/// The Veil mark: two panes leaned 15° toward each other, 21 and 13 units wide on a 96-unit grid.
enum VeilMark {
    private static let panes: [[CGPoint]] = [
        [CGPoint(x: 13, y: 18), CGPoint(x: 34, y: 18), CGPoint(x: 50, y: 78), CGPoint(x: 29, y: 78)],
        [CGPoint(x: 70, y: 18), CGPoint(x: 83, y: 18), CGPoint(x: 67, y: 78), CGPoint(x: 54, y: 78)],
    ]

    /// The scale that fits the mark (with its rounded outline) into a rect.
    static func scale(fitting rect: CGRect) -> CGFloat {
        min(rect.width / 73, rect.height / 63)
    }

    /// The mark's outline in a y-up rect.
    static func path(fitting rect: CGRect) -> CGPath {
        let s = scale(fitting: rect)
        let path = CGMutablePath()
        for pane in panes {
            let points = pane.map { CGPoint(x: rect.midX + ($0.x - 48) * s, y: rect.midY - ($0.y - 48) * s) }
            path.addLines(between: points)
            path.closeSubpath()
        }
        return path
    }

    static func draw(in rect: CGRect, context: CGContext, color: CGColor) {
        let path = path(fitting: rect)
        context.setFillColor(color)
        context.setStrokeColor(color)
        context.setLineJoin(.round)
        context.setLineWidth(3 * scale(fitting: rect))
        context.addPath(path)
        context.drawPath(using: .fillStroke)
    }

    /// The menu bar icon.
    static func templateImage(height: CGFloat = 15) -> NSImage {
        let size = NSSize(width: (height * 73 / 63).rounded(.up), height: height)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: rect, context: context, color: NSColor.black.cgColor)
            return true
        }
        image.isTemplate = true
        return image
    }
}
