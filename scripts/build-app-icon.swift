#!/usr/bin/env swift
// Draws Clip's logo, "Pile": three copies stacked, the newest in front in the
// accent blue, the older ones fading behind it, the way the history keeps them.
//
// One geometry feeds both outputs, so they cannot drift apart:
// - the app icon, Clip/Assets.xcassets/AppIcon.appiconset, drawn from vectors at
//   each size on the dark plate the sibling apps share;
// - the menu bar icon, clip-menubar.imageset, a vector template image. macOS
//   tints a template for a light or dark menu bar, so it has a single color.
//
// Usage: swift scripts/build-app-icon.swift [--preview <file.png>]
//   --preview also writes a sheet with the app icon at several sizes and the
//   menu bar icon at real size and zoomed, on light and dark grounds.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let catalog = root.appendingPathComponent("Clip/Assets.xcassets")
let iconset = catalog.appendingPathComponent("AppIcon.appiconset")
let menuBarSet = catalog.appendingPathComponent("clip-menubar.imageset")
let menuBarSVG = menuBarSet.appendingPathComponent("clip-menubar.svg")

// MARK: - Geometry

/// One copy of the stack, in the 18-point grid of the menu bar icon, origin at
/// the top left. Every straight edge sits on a whole point, so the template stays
/// sharp on 1x screens too. Each copy is 2 points narrower on each side than the
/// one in front of it, and the 1-point gaps keep the copies apart at 2x.
struct Card {
    let rect: CGRect
    let radius: CGFloat
}

let grid: CGFloat = 18
let oldest = Card(rect: CGRect(x: 7, y: 2, width: 4, height: 2), radius: 1)
let older = Card(rect: CGRect(x: 5, y: 5, width: 8, height: 2), radius: 1)
let newest = Card(rect: CGRect(x: 3, y: 8, width: 12, height: 8), radius: 2.25)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func bitmap(_ width: Int, _ height: Int) -> CGContext {
    let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.interpolationQuality = .high
    return ctx
}

func writePNG(_ image: CGImage, to url: URL) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Could not write \(url.path)") }
}

func writeJSON(_ object: [String: Any], to url: URL) throws {
    let json = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    try json.write(to: url)
}

// MARK: - App icon

/// Draws the app icon in a 1024-unit space, origin at the bottom left, into a
/// bitmap `pixels` wide. Shadows ignore the context's scale, so their offset and
/// blur are scaled by hand: unscaled, a 32-pixel icon carries the shadow of a
/// 1024-pixel one, cut off at the edges of the bitmap.
func drawAppIcon(in ctx: CGContext, pixels: Int) {
    let shadowScale = CGFloat(pixels) / 1024
    func shadow(y: CGFloat, blur: CGFloat, alpha: CGFloat) {
        ctx.setShadow(
            offset: CGSize(width: 0, height: y * shadowScale), blur: blur * shadowScale, color: rgb(0, 0, 0, alpha)
        )
    }

    // macOS icon grid: an 824-unit plate in the 1024 canvas, which leaves room
    // for the shadow every Mac app icon carries. Same plate as NotifHUD's icon.
    let plateRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let plate = Path(roundedRect: plateRect, cornerRadius: 186, style: .continuous).cgPath

    ctx.saveGState()
    shadow(y: -12, blur: 24, alpha: 0.32)
    ctx.addPath(plate)
    ctx.setFillColor(rgb(0.10, 0.10, 0.11))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(plate)
    ctx.clip()
    let ground = CGGradient(
        colorsSpace: sRGB, colors: [rgb(0.215, 0.225, 0.25), rgb(0.075, 0.075, 0.085)] as CFArray, locations: [0, 1]
    )!
    ctx.drawLinearGradient(ground, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // A soft light from the top left, so the plate is not flat.
    let glow = CGGradient(colorsSpace: sRGB, colors: [rgb(1, 1, 1, 0.10), rgb(1, 1, 1, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(
        glow, startCenter: CGPoint(x: 330, y: 860), startRadius: 0,
        endCenter: CGPoint(x: 330, y: 860), endRadius: 620, options: []
    )
    ctx.addPath(plate)
    ctx.setStrokeColor(rgb(1, 1, 1, 0.10))
    ctx.setLineWidth(6)
    ctx.strokePath()
    ctx.restoreGState()

    // The 18-point grid, 30 units a point, centered on the plate: the stack is
    // 420 units tall, about the size of the bell in NotifHUD's icon.
    let unit: CGFloat = 30
    func path(_ card: Card) -> CGPath {
        let r = card.rect
        let rect = CGRect(
            x: 512 + (r.minX - grid / 2) * unit, y: 512 - (r.maxY - grid / 2) * unit,
            width: r.width * unit, height: r.height * unit
        )
        return Path(roundedRect: rect, cornerRadius: card.radius * unit, style: .continuous).cgPath
    }

    // Older copies fade with age. Nothing overlaps, so the alpha only reads as a
    // lighter gray on the plate.
    ctx.addPath(path(oldest))
    ctx.setFillColor(rgb(1, 1, 1, 0.45))
    ctx.fillPath()
    ctx.addPath(path(older))
    ctx.setFillColor(rgb(1, 1, 1, 0.80))
    ctx.fillPath()

    // The newest copy, in Astryx's accent blue (the gradient of NotifHUD's unread
    // dot), lifted off the plate by a soft shadow.
    let front = path(newest)
    ctx.saveGState()
    shadow(y: -10, blur: 28, alpha: 0.35)
    ctx.addPath(front)
    ctx.setFillColor(rgb(0.0, 0.45, 0.94))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(front)
    ctx.clip()
    let box = front.boundingBox
    let accent = CGGradient(
        colorsSpace: sRGB, colors: [rgb(0.24, 0.62, 0.98), rgb(0.0, 0.45, 0.94)] as CFArray, locations: [0, 1]
    )!
    ctx.drawLinearGradient(accent, start: CGPoint(x: box.midX, y: box.maxY), end: CGPoint(x: box.midX, y: box.minY), options: [])
    ctx.restoreGState()
}

func appIcon(pixels: Int) -> CGImage {
    let ctx = bitmap(pixels, pixels)
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    drawAppIcon(in: ctx, pixels: pixels)
    return ctx.makeImage()!
}

try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let file = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        writePNG(appIcon(pixels: points * scale), to: iconset.appendingPathComponent(file))
        images.append(["filename": file, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
    }
}
try writeJSON(["images": images, "info": ["author": "xcode", "version": 1]], to: iconset.appendingPathComponent("Contents.json"))
print("App icon -> \(iconset.path)")

// MARK: - Menu bar icon

func number(_ value: CGFloat) -> String { String(format: "%g", Double(value)) }

func svgRect(_ card: Card) -> String {
    let r = card.rect
    return "<rect x=\"\(number(r.minX))\" y=\"\(number(r.minY))\" width=\"\(number(r.width))\" "
        + "height=\"\(number(r.height))\" rx=\"\(number(card.radius))\"/>"
}

// width and height in points give the image its 18-point size; black is only
// the template's mask, macOS supplies the color.
let svg = """
<svg xmlns="http://www.w3.org/2000/svg" width="\(number(grid))" height="\(number(grid))" \
viewBox="0 0 \(number(grid)) \(number(grid))" fill="#000000">\
\([oldest, older, newest].map(svgRect).joined())</svg>

"""

try? FileManager.default.removeItem(at: menuBarSet)
try FileManager.default.createDirectory(at: menuBarSet, withIntermediateDirectories: true)
try svg.write(to: menuBarSVG, atomically: true, encoding: .utf8)
try writeJSON(
    [
        "images": [["filename": menuBarSVG.lastPathComponent, "idiom": "universal"]],
        "info": ["author": "xcode", "version": 1],
        "properties": ["preserves-vector-representation": true, "template-rendering-intent": "template"],
    ],
    to: menuBarSet.appendingPathComponent("Contents.json")
)
print("Menu bar icon -> \(menuBarSet.path)")

// MARK: - Preview

/// The menu bar icon as macOS draws it: the SVG just written, rasterized at
/// `pixels` and tinted with `color`. Reading the file back checks it renders.
func menuBarIcon(pixels: Int, color: CGColor) -> CGImage {
    guard let image = NSImage(contentsOf: menuBarSVG) else { fatalError("Could not read \(menuBarSVG.path)") }
    let ctx = bitmap(pixels, pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    ctx.setBlendMode(.sourceIn)
    ctx.setFillColor(color)
    ctx.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
    return ctx.makeImage()!
}

func renderPreview(to url: URL) {
    let width = 1180, half = 340
    let ctx = bitmap(width, half * 2)
    // Two grounds: a light window and a dark one, origin at the bottom left.
    let grounds: [(fill: CGColor, ink: CGColor, bar: CGColor, y: Int)] = [
        (rgb(0.93, 0.93, 0.94), rgb(0.11, 0.11, 0.12), rgb(0.86, 0.86, 0.87), half),
        (rgb(0.11, 0.11, 0.12), rgb(0.96, 0.96, 0.97), rgb(0.17, 0.17, 0.18), 0),
    ]
    for ground in grounds {
        let y = CGFloat(ground.y)
        ctx.setFillColor(ground.fill)
        ctx.fill(CGRect(x: 0, y: y, width: CGFloat(width), height: CGFloat(half)))

        // App icon at 256, then at the sizes macOS lists it in, each drawn at its
        // own size rather than scaled down.
        ctx.draw(appIcon(pixels: 256), in: CGRect(x: 24, y: y + 42, width: 256, height: 256))
        var x: CGFloat = 304
        for pixels in [128, 64, 32, 16] {
            let size = CGFloat(pixels)
            ctx.draw(appIcon(pixels: pixels), in: CGRect(x: x, y: y + 42 + (128 - size) / 2 + 64, width: size, height: size))
            x += size + 24
        }

        // A strip of menu bar with the icon at real size on a 2x screen (36 px).
        let strip = CGRect(x: 600, y: y + 250, width: 220, height: 48)
        ctx.addPath(CGPath(roundedRect: strip, cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.setFillColor(ground.bar)
        ctx.fillPath()
        ctx.draw(menuBarIcon(pixels: 36, color: ground.ink), in: CGRect(x: strip.midX - 18, y: strip.midY - 18, width: 36, height: 36))

        // The 2x and 1x rasters blown up pixel for pixel, to check the edges.
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.draw(menuBarIcon(pixels: 36, color: ground.ink), in: CGRect(x: 600, y: y + 42, width: 180, height: 180))
        ctx.draw(menuBarIcon(pixels: 18, color: ground.ink), in: CGRect(x: 820, y: y + 42, width: 180, height: 180))
        ctx.restoreGState()
    }
    writePNG(ctx.makeImage()!, to: url)
    print("Preview -> \(url.path)")
}

let arguments = CommandLine.arguments
if let flag = arguments.firstIndex(of: "--preview") {
    guard flag + 1 < arguments.count else { fatalError("--preview needs a file path") }
    renderPreview(to: URL(fileURLWithPath: arguments[flag + 1]))
}
