import AppKit
import CoreText
import ImageIO
import SwiftUI

/// The Phosphor Regular icons bundled in Assets.xcassets. Every interface icon goes through this list.
enum Phosphor: String {
    case clipboard
    case magnifyingGlass = "magnifying-glass"
    case gearSix = "gear-six"
    case trash
    case power
    case warningCircle = "warning-circle"
    case file
    case appWindow = "app-window"
    case cube
    case image
    case minus
    case plus

    var nsImage: NSImage? { NSImage(named: rawValue) }
}

/// Decorative: VoiceOver would read the asset name. A button showing only an icon gets its own label.
struct Icon: View {
    let name: Phosphor
    var size: CGFloat = 14

    var body: some View {
        Image(decorative: name.rawValue)
            .resizable()
            .renderingMode(.template)
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

enum DMSans {
    /// Registers the bundled variable font for this process only, so it never depends on a system install.
    static func register() {
        guard let url = Bundle.main.url(forResource: "DMSans", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}

extension Font {
    static func dmSans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("DM Sans", size: size).weight(weight)
    }
}

/// Downsampled previews of image items, decoded from disk on first display and kept in memory only.
@MainActor
enum Thumbnails {
    private static var cache: [UUID: NSImage] = [:]

    static func image(for item: Item, in history: History) -> NSImage? {
        if let image = cache[item.id] { return image }
        guard case .data(let type, _) = item.content, let url = history.imageFile(of: item),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceTypeIdentifierHint: type] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 440,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2))
        cache[item.id] = image
        return image
    }

    static func keep(only ids: Set<UUID>) {
        cache = cache.filter { ids.contains($0.key) }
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
