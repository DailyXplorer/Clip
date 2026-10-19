import Foundation
import Testing

@MainActor @Suite struct AppIconsTests {

    @Test func resolvesAnInstalledAppAndNothingElse() {
        #expect(AppIcons.icon(for: "com.apple.finder") != nil)
        #expect(AppIcons.icon(for: "com.example.ClipTests.absent") == nil)
        #expect(AppIcons.icon(for: "") == nil)
        #expect(AppIcons.icon(for: nil) == nil)
    }
}

@Suite struct HexColorTests {

    @Test func readsSixDigits() throws {
        let color = try #require(HexColor("#FF5733"))
        #expect(color.red == 1)
        #expect(color.green == 87.0 / 255)
        #expect(color.blue == 51.0 / 255)
        #expect(color.alpha == 1)
    }

    @Test func readsEightDigits() throws {
        let color = try #require(HexColor("#FF573380"))
        #expect(color.red == 1)
        #expect(color.green == 87.0 / 255)
        #expect(color.blue == 51.0 / 255)
        #expect(color.alpha == 128.0 / 255)
    }

    @Test func shortFormMatchesLongForm() throws {
        let short = try #require(HexColor("#F53"))
        let long = try #require(HexColor("#FF5533"))
        #expect(short == long)
        let shortWithAlpha = try #require(HexColor("#F538"))
        let longWithAlpha = try #require(HexColor("#FF553388"))
        #expect(shortWithAlpha == longWithAlpha)
    }

    @Test func caseDoesNotMatter() {
        #expect(HexColor("#ff5733") == HexColor("#FF5733"))
    }

    @Test func rejectsAnythingButAWholeCode() {
        #expect(HexColor("FF5733") == nil)
        #expect(HexColor("#") == nil)
        #expect(HexColor("") == nil)
        #expect(HexColor("#FF") == nil)
        #expect(HexColor("#FF573") == nil)
        #expect(HexColor("#FF57330") == nil)
        #expect(HexColor("#GGGGGG") == nil)
        #expect(HexColor("#FF5733 ") == nil)
        #expect(HexColor("couleur #FF5733") == nil)
    }
}
