import AppKit
import Astryx
import CoreText

/// Clip's one Astryx theme: Meta's default tokens, the app's two type families
/// and Phosphor for every icon. Nothing in it is a user setting.
enum AppTheme {
    /// How big the menu draws compared with Astryx's designed sizes. Applied to
    /// the tokens rather than as a scale effect, so text and the search field
    /// stay crisp. 0.9 keeps Clip's 13-point menu density and matches the
    /// sibling apps built on the same theme.
    static let scale: CGFloat = 0.9

    /// The logo's menu bar drawing, a template image written by
    /// scripts/build-app-icon.swift from the same geometry as the app icon.
    static let menuBarIcon = "clip-menubar"

    static let astryx: Astryx.Theme = {
        var theme = Astryx.Theme.default
        theme.icons = PhosphorIcons.themeIcons
        for mode in [\Astryx.Theme.light, \Astryx.Theme.dark] {
            // Astryx components read their font from these two stacks, so setting
            // them here puts every label, row and field in the app's faces.
            // The system font stays last in each stack as the fallback.
            theme[keyPath: mode].font.family.heading = [AppFonts.displayFamily, "-apple-system"]
            theme[keyPath: mode].font.family.body = [AppFonts.textFamily, "-apple-system"]
            // Rounder than Meta's defaults (12, 8, 4), to sit with the system's
            // Liquid Glass surfaces. Every component reads these three, so the
            // panel, rows and buttons change together.
            theme[keyPath: mode].radius.container = 20
            theme[keyPath: mode].radius.element = 12
            theme[keyPath: mode].radius.inner = 6
            theme[keyPath: mode] = theme[keyPath: mode].scaled(by: scale)
        }
        return theme
    }()
}

extension Astryx.Tokens {
    /// Every length scaled by `factor`: spacing, radii, control sizes and type
    /// sizes. Hairline borders stay one point, and line heights are ratios of
    /// the type size, so they follow it. Astryx's fixed icon sizes and 44-point
    /// touch targets are not tokens: the views that meet them account for them.
    func scaled(by factor: CGFloat) -> Astryx.Tokens {
        var tokens = self
        let spaces: [WritableKeyPath<SpaceTokens, CGFloat>] = [
            \.s0_5, \.s1, \.s1_5, \.s2, \.s3, \.s4, \.s5, \.s6, \.s7, \.s8, \.s9, \.s10, \.s11, \.s12,
        ]
        for key in spaces { tokens.space[keyPath: key] *= factor }
        let radii: [WritableKeyPath<RadiusTokens, CGFloat>] = [\.chat, \.container, \.element, \.inner, \.page]
        for key in radii { tokens.radius[keyPath: key] *= factor }
        let sizes: [WritableKeyPath<SizeTokens, CGFloat>] = [\.elementSm, \.elementMd, \.elementLg]
        for key in sizes { tokens.size[keyPath: key] *= factor }
        let styles: [WritableKeyPath<FontTokens, TypeStyleTokens>] = [
            \.body, \.code, \.display1, \.display2, \.display3, \.heading1, \.heading2, \.heading3,
            \.heading4, \.heading5, \.heading6, \.label, \.large, \.supporting,
        ]
        for key in styles { tokens.font[keyPath: key].size *= factor }
        let typeSizes: [WritableKeyPath<FontSizeTokens, CGFloat>] = [
            \.base, \.lg, \.s2xl, \.s2xs, \.s3xl, \.s3xs, \.s4xl, \.s4xs, \.s5xl, \.sm, \.xl, \.xs,
        ]
        for key in typeSizes { tokens.font.size[keyPath: key] *= factor }
        return tokens
    }
}

/// The two families Clip ships, built by `scripts/build-fonts.py`:
/// "Clip Display" is Libre Franklin with a wider word space, for titles;
/// "Clip Text" is Hubot Sans at width 108, for everything else.
@MainActor
enum AppFonts {
    nonisolated static let displayFamily = "Clip Display"
    nonisolated static let textFamily = "Clip Text"

    /// Registers the bundled faces for this process only, so they never depend
    /// on a system install. Call before any view draws.
    static func register() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        // Astryx falls back to the system font without a word when a family is
        // missing, so say it here: the fallback is otherwise easy to miss.
        // Checked by family: `NSFont(name:)` takes a face's name, not its family's.
        for family in [displayFamily, textFamily] where NSFontManager.shared.availableMembers(ofFontFamily: family) == nil {
            NSLog("Clip: font family \"%@\" is missing from the app bundle; text falls back to the system font", family)
        }
    }
}
