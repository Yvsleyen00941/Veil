// Renders Veil's app icon (the brand kit's frosted squircle with the two-pane V) into the asset catalog.
// Run from the repository root: swift scripts/render-icon.swift
import AppKit

let size = 1024
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, a])!
}

// macOS icon grid: an 824 pt body centred in 1024, with a soft drop shadow.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: color(0x0B0D13, 0.35))
ctx.addPath(squircle); ctx.setFillColor(color(0xE6ECF8)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(squircle); ctx.clip()
// Frost: periwinkle at the top to peach at the bottom (Rime's pastels, at dusk).
let frost = CGGradient(colorsSpace: rgb, colors: [color(0xDCE5F8), color(0xE9E5F1), color(0xF6DCCF)] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(frost, start: CGPoint(x: 512, y: body.maxY), end: CGPoint(x: 512, y: body.minY), options: [])
// Grain.
var seed: UInt32 = 0x9E3779B9
for _ in 0..<90_000 {
    seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
    let x = CGFloat(seed % 824) + 100
    seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
    let y = CGFloat(seed % 824) + 100
    ctx.setFillColor(color(0xFFFFFF, CGFloat(seed % 100) / 100 * 0.35))
    ctx.fill(CGRect(x: x, y: y, width: 1.6, height: 1.6))
}
// Sheen from the top left.
let sheen = CGGradient(colorsSpace: rgb, colors: [color(0xFFFFFF, 0.7), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(sheen, startCenter: CGPoint(x: 300, y: 880), startRadius: 0, endCenter: CGPoint(x: 300, y: 880), endRadius: 640, options: [])

// The mark: two panes on a 96-unit grid, leaned 15°, widths 21 : 13.
let s: CGFloat = 824 / 96 * 0.86
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: 512 + (x - 48) * s, y: 512 - (y - 48) * s) }
let mark = CGMutablePath()
for pane in [[(13, 18), (34, 18), (50, 78), (29, 78)], [(70, 18), (83, 18), (67, 78), (54, 78)]] as [[(CGFloat, CGFloat)]] {
    mark.addLines(between: pane.map { p($0.0, $0.1) }); mark.closeSubpath()
}
ctx.setLineJoin(.round)
// Thaw rim, then the clear glass showing dusk through it.
ctx.addPath(mark); ctx.setStrokeColor(color(0xF4C6AE)); ctx.setLineWidth(4.6 * s); ctx.strokePath()
ctx.saveGState()
ctx.addPath(mark); ctx.setLineWidth(3 * s); ctx.replacePathWithStrokedPath(); ctx.addPath(mark); ctx.clip()
let night = CGGradient(colorsSpace: rgb, colors: [color(0x121A3E), color(0x2B3168), color(0x7E6890), color(0xE9B49E)] as CFArray, locations: [0, 0.5, 0.8, 1])!
ctx.drawLinearGradient(night, start: p(0, 18), end: p(0, 78), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
ctx.restoreGState()
ctx.restoreGState()

// Hairline edge.
ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 1, dy: 1), cornerWidth: 184, cornerHeight: 184, transform: nil))
ctx.setStrokeColor(color(0xFFFFFF, 0.55)); ctx.setLineWidth(2); ctx.strokePath()

let image = ctx.makeImage()!
let out = URL(fileURLWithPath: "Veil/Assets.xcassets/AppIcon.appiconset")
for (name, px) in [("icon_16x16@1x", 16), ("icon_16x16@2x", 32), ("icon_32x32@1x", 32), ("icon_32x32@2x", 64),
                   ("icon_128x128@1x", 128), ("icon_128x128@2x", 256), ("icon_256x256@1x", 256), ("icon_256x256@2x", 512),
                   ("icon_512x512@1x", 512), ("icon_512x512@2x", 1024)] {
    let small = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    small.interpolationQuality = .high
    small.draw(image, in: CGRect(x: 0, y: 0, width: px, height: px))
    let rep = NSBitmapImageRep(cgImage: small.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("\(name).png"))
}
print("icon written")
