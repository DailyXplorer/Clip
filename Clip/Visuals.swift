import AppKit
import ImageIO
import SwiftUI

/// Downsampled previews of image items, decoded from disk on first display and kept in memory only.
@MainActor
enum Thumbnails {
    private static var cache: [UUID: NSImage] = [:]
    /// Images that would not decode. Remembered so the row keeps one height while the menu is open
    /// (`Item.rowHeight(in:)`) and the file is not read again on every render; retried on the next opening.
    private static var missing: Set<UUID> = []

    static func image(for item: Item, in history: History) -> NSImage? {
        if let image = cache[item.id] { return image }
        guard !missing.contains(item.id) else { return nil }
        guard let image = decode(item, in: history) else {
            missing.insert(item.id)
            return nil
        }
        cache[item.id] = image
        return image
    }

    private static func decode(_ item: Item, in history: History) -> NSImage? {
        guard case .data(let type, _) = item.content, let url = history.imageFile(of: item),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceTypeIdentifierHint: type] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 440,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2))
    }

    /// Called on each opening and after deletions: drops the previews of items gone, and forgets the
    /// failures so they get one more try.
    static func keep(only ids: Set<UUID>) {
        cache = cache.filter { ids.contains($0.key) }
        missing = []
    }
}

/// A string that is nothing but a hexadecimal colour, the `#` included, as in Maccy.
struct HexColor: Equatable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    /// `#RGB`, `#RGBA`, `#RRGGBB` or `#RRGGBBAA`, and nothing else in the string.
    init?(_ text: String) {
        guard text.hasPrefix("#") else { return nil }
        let digits = Array(text.dropFirst())
        let widths = [3: 1, 4: 1, 6: 2, 8: 2]
        guard let width = widths[digits.count], digits.allSatisfy(\.isHexDigit) else { return nil }
        var values: [Double] = []
        for start in stride(from: 0, to: digits.count, by: width) {
            let pair = width == 2 ? String(digits[start...start + 1]) : String(repeating: digits[start], count: 2)
            guard let byte = UInt8(pair, radix: 16) else { return nil }
            values.append(Double(byte) / 255)
        }
        red = values[0]
        green = values[1]
        blue = values[2]
        alpha = values.count == 4 ? values[3] : 1
    }

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

/// The icons of the apps items were copied from, resolved once per bundle id.
@MainActor
enum AppIcons {
    private static var icons: [String: NSImage] = [:]
    private static var missing: Set<String> = []

    static func icon(for bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let icon = icons[bundleID] { return icon }
        guard !missing.contains(bundleID) else { return nil }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            missing.insert(bundleID)
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = icon
        return icon
    }
}
