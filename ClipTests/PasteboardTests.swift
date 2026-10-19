import AppKit
import Testing

/// Each test uses its own named pasteboard, never the general one. A new `Pasteboard` stands for a relaunched Clip.
@MainActor @Suite struct PasteboardTests {

    private func makeBoard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("ClipTests-\(UUID().uuidString)"))
    }

    @Test func holdsWhatClipWroteBeforeARelaunch() async throws {
        let board = makeBoard()
        defer { board.releaseGlobally() }
        let file = FileManager.default.temporaryDirectory.appending(path: "ClipTests-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let representations: Representations = [
            [Representation(type: "public.png", data: Data([1, 2, 3])), Representation(type: "public.tiff", data: Data([4]))],
            [Representation(type: "com.example.second", data: Data([5]))],
        ]
        let items: [(Content, Representations?)] = [
            (.text("Bonjour"), nil),
            (.files([file]), nil),
            (History.content(of: .data(representations)), representations),
        ]
        for (content, representations) in items {
            #expect(await Pasteboard(board).write(content, representations: representations))
            #expect(Pasteboard(board).holds(content))
        }
    }

    @Test func holdsAnotherAppsCopyByItsPlainText() {
        let board = makeBoard()
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("Gras de test", forType: .string)
        board.setData(Data("{\\rtf1 Gras de test}".utf8), forType: .rtf)

        let relaunched = Pasteboard(board)
        #expect(relaunched.holds(.text("Gras de test")))
        #expect(!relaunched.holds(.text("Autre chose")))
    }

    @Test func clearLeavesNothingHeld() async {
        let board = makeBoard()
        defer { board.releaseGlobally() }
        let pasteboard = Pasteboard(board)
        await pasteboard.write(.text("secret"), representations: nil)

        pasteboard.clear()

        #expect(!Pasteboard(board).holds(.text("secret")))
        #expect(board.pasteboardItems?.isEmpty ?? true)
    }

    /// A named pipe opens only once a writer shows up. Pasting one must not wait for that.
    @Test func writingANamedPipeDoesNotWaitForAWriter() async throws {
        let board = makeBoard()
        defer { board.releaseGlobally() }
        let fifo = FileManager.default.temporaryDirectory.appending(path: "ClipTests-\(UUID().uuidString).fifo")
        let path = fifo.path(percentEncoded: false)
        try #require(mkfifo(path, 0o600) == 0)
        defer { try? FileManager.default.removeItem(at: fifo) }
        // Releases a reader stuck on the pipe, so a failing run ends instead of hanging.
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            let descriptor = open(path, O_WRONLY | O_NONBLOCK)
            if descriptor >= 0 { close(descriptor) }
        }

        let start = ContinuousClock.now
        #expect(await Pasteboard(board).write(.files([fifo]), representations: nil))

        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(Pasteboard(board).holds(.files([fifo])))
    }
}
