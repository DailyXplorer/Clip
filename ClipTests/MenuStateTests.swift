import AppKit
import Testing

@MainActor @Suite struct MenuStateTests {

    private func makeHistory() -> (History, URL) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ClipTests-\(UUID().uuidString)")
        return (History(directory: dir, limit: 100), dir)
    }

    /// A real PNG: an image row is tall only when its preview decodes.
    private let image: Capture = .data([[Representation(type: "public.png", data: Self.png)]])

    private static let png: Data = {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        return bitmap.representation(using: .png, properties: [:])!
    }()

    @Test func hoveredIsTheRowUnderThePointer() throws {
        let (history, dir) = makeHistory()
        defer { try? FileManager.default.removeItem(at: dir) }
        history.add(.text("b"), sourceApp: nil)
        history.add(image, sourceApp: nil)
        history.add(.text("a"), sourceApp: nil)
        let ids = history.items.map(\.id)
        let menu = MenuState(history: history)
        menu.viewport = 0..<128

        // 6 pt of padding, then rows of 30, 56 and 30 pt.
        #expect(menu.hovered == nil)
        menu.pointer = 3
        #expect(menu.hovered == nil)
        menu.pointer = 6
        #expect(menu.hovered == ids[0])
        menu.pointer = 35
        #expect(menu.hovered == ids[0])
        menu.pointer = 36
        #expect(menu.hovered == ids[1])
        menu.pointer = 92
        #expect(menu.hovered == ids[2])
        menu.pointer = 122
        #expect(menu.hovered == nil)
        menu.pointer = nil
        #expect(menu.hovered == nil)
    }

    @Test func anImageWithoutPreviewTakesATextRow() throws {
        let (history, dir) = makeHistory()
        defer { try? FileManager.default.removeItem(at: dir) }
        history.add(.data([[Representation(type: "public.png", data: Data([1]))]]), sourceApp: nil)
        history.add(.text("a"), sourceApp: nil)
        let ids = history.items.map(\.id)
        let menu = MenuState(history: history)
        menu.viewport = 0..<128

        // 6 pt of padding, then two rows of 30 pt: the bytes are no image.
        menu.pointer = 35
        #expect(menu.hovered == ids[0])
        menu.pointer = 36
        #expect(menu.hovered == ids[1])
        menu.pointer = 66
        #expect(menu.hovered == nil)
    }

    @Test func rowsMovingUnderAStillPointerChangeTheHoveredRow() throws {
        let (history, dir) = makeHistory()
        defer { try? FileManager.default.removeItem(at: dir) }
        history.add(.text("c"), sourceApp: nil)
        history.add(.text("b"), sourceApp: nil)
        history.add(.text("a"), sourceApp: nil)
        let menu = MenuState(history: history)
        menu.viewport = 0..<420
        menu.pointer = 50
        let b = try #require(menu.hovered)
        #expect(history.items.first { $0.id == b }?.content == .text("b"))

        let newCopy = history.add(.text("new"), sourceApp: nil)
        #expect(menu.hovered == history.items.first { $0.content == .text("a") }?.id)

        history.remove(try #require(newCopy))
        #expect(menu.hovered == b)

        history.remove(b)
        #expect(menu.hovered == history.items.first { $0.content == .text("c") }?.id)

        menu.query = "a"
        #expect(menu.visibleItems.map(\.content) == [.text("a")])
        #expect(menu.hovered == nil)
    }

    @Test func theListMovingUnderAStillPointerChangesTheHoveredRow() throws {
        let (history, dir) = makeHistory()
        defer { try? FileManager.default.removeItem(at: dir) }
        history.add(.text("c"), sourceApp: nil)
        history.add(.text("b"), sourceApp: nil)
        history.add(.text("a"), sourceApp: nil)
        let ids = history.items.map(\.id)
        let menu = MenuState(history: history)
        menu.viewport = 0..<420
        menu.listTop = 40
        menu.pointer = 90
        #expect(menu.hovered == ids[1])

        // The search field appears above the list and pushes it down by 36 pt.
        menu.listTop = 76
        #expect(menu.hovered == ids[0])

        // The list scrolls up by two rows.
        menu.listTop = 16
        #expect(menu.hovered == ids[2])

        menu.listTop = 100
        #expect(menu.hovered == nil)
    }

    @Test func rowsOutsideTheVisibleListAreNeverHovered() throws {
        let (history, dir) = makeHistory()
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in 1...15 { history.add(.text("\(n)"), sourceApp: nil) }
        let ids = history.items.map(\.id)
        let menu = MenuState(history: history)

        // The search row (37 pt) sits above a full list. The pointer rests on the lowest visible row.
        menu.listTop = 37
        menu.viewport = 37..<457
        menu.pointer = 445
        #expect(menu.hovered == ids[13])

        // Escape collapses the search row: the list moves up and the footer is now under the still pointer.
        menu.listTop = 0
        menu.viewport = 0..<420
        #expect(menu.hovered == nil)

        // Scrolled down by 200 pt, the pointer above the list is not over the rows clipped there.
        menu.listTop = 37 - 200
        menu.viewport = 37..<457
        menu.pointer = 20
        #expect(menu.hovered == nil)
    }

    @Test func searchIgnoresCaseAndAccentsAndMatchesFileNames() {
        let (history, dir) = makeHistory()
        defer { try? FileManager.default.removeItem(at: dir) }
        history.add(.text("Crème brûlée"), sourceApp: nil)
        history.add(.files([URL(fileURLWithPath: "/tmp/Final report.pdf")]), sourceApp: nil)
        history.add(image, sourceApp: nil)
        let menu = MenuState(history: history)

        menu.query = "creme BRULEE"
        #expect(menu.visibleItems.map(\.content) == [.text("Crème brûlée")])
        menu.query = "report"
        #expect(menu.visibleItems.map(\.content) == [.files([URL(fileURLWithPath: "/tmp/Final report.pdf")])])
        menu.query = " "
        #expect(menu.visibleItems.count == 3)
    }

    @Test func clearAllNeedsASecondTapWithinThreeSeconds() async throws {
        let (history, dir) = makeHistory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let menu = MenuState(history: history)

        #expect(!menu.tapClear())
        #expect(menu.confirmsClear)
        #expect(menu.tapClear())
        #expect(!menu.confirmsClear)

        #expect(!menu.tapClear())
        menu.reset()
        #expect(!menu.confirmsClear)
        #expect(!menu.tapClear())

        try await Task.sleep(for: .seconds(3.3))
        #expect(!menu.confirmsClear)
        #expect(!menu.tapClear())
    }
}
