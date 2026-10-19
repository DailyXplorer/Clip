import Testing
import Foundation

@MainActor @Suite struct HistoryTests {

    private func makeDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "ClipTests-\(UUID().uuidString)")
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    private func dataFolder(_ directory: URL, _ id: UUID) -> URL {
        directory.appending(path: "data").appending(path: id.uuidString)
    }

    private func dataEntries(_ directory: URL) -> [String] {
        let path = directory.appending(path: "data").path(percentEncoded: false)
        return (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
    }

    /// The folder where `History` put an index it could not read, nil if there is none.
    private func setAside(_ directory: URL) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
        return names.first { $0.hasPrefix("unreadable-") }.map { directory.appending(path: $0) }
    }

    private func isExcludedFromBackup(_ url: URL) -> Bool {
        // A fresh URL, since a URL caches the resource values it has read.
        let fresh = URL(filePath: url.path(percentEncoded: false))
        return (try? fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup == true
    }

    @Test func addsTextAndPersistsAcrossInstances() {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let history = History(directory: dir, limit: 100)
        history.add(.text("a"), sourceApp: "Notes")
        history.add(.text("b"), sourceApp: "Safari")

        #expect(history.items.map(\.content) == [.text("b"), .text("a")])
        #expect(exists(dir.appending(path: "history.json")))

        let reloaded = History(directory: dir, limit: 100)
        #expect(reloaded.items.map(\.id) == history.items.map(\.id))
        #expect(reloaded.items.map(\.content) == [.text("b"), .text("a")])
        #expect(reloaded.items.map(\.sourceApp) == ["Safari", "Notes"])
    }

    @Test func duplicateMovesExistingItemToTopWithSameIdAndNewSource() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let history = History(directory: dir, limit: 100)
        history.add(.text("a"), sourceApp: "Notes", at: Date(timeIntervalSince1970: 1_000))
        history.add(.text("b"), sourceApp: "Safari", at: Date(timeIntervalSince1970: 2_000))
        let originalID = try #require(history.items.last?.id)

        history.add(.text("a"), sourceApp: "Mail", at: Date(timeIntervalSince1970: 3_000))

        #expect(history.items.count == 2)
        #expect(history.items.map(\.content) == [.text("a"), .text("b")])
        let top = try #require(history.items.first)
        #expect(top.id == originalID)
        #expect(top.sourceApp == "Mail")
        #expect(top.copiedAt == Date(timeIntervalSince1970: 3_000))
    }

    @Test func limitDropsOldestText() {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let history = History(directory: dir, limit: 5)
        for n in 1...6 {
            history.add(.text("\(n)"), sourceApp: nil)
        }

        #expect(history.items.count == 5)
        #expect(history.items.map(\.content) == [.text("6"), .text("5"), .text("4"), .text("3"), .text("2")])
    }

    @Test func limitDeletesPrunedDataFolder() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let history = History(directory: dir, limit: 5)
        let blob: Representations = [[Representation(type: "com.example.blob", data: Data([9, 9]))]]
        history.add(.data(blob), sourceApp: nil)
        let dataItem = try #require(history.items.first)
        let folder = dataFolder(dir, dataItem.id)
        #expect(exists(folder))

        for n in 1...5 {
            history.add(.text("\(n)"), sourceApp: nil)
        }

        #expect(history.items.count == 5)
        #expect(!history.items.map(\.id).contains(dataItem.id))
        #expect(!exists(folder))
        #expect(dataEntries(dir).isEmpty)
    }

    @Test func dataRoundTripsRepresentationsAndImageFile() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input: Representations = [
            [
                Representation(type: "public.png", data: Data([1, 2, 3])),
                Representation(type: "com.example.custom", data: Data([4])),
            ],
            [
                Representation(type: "com.example.second", data: Data([5])),
            ],
        ]
        let history = History(directory: dir, limit: 100)
        history.add(.data(input), sourceApp: nil)
        let item = try #require(history.items.first)

        guard case .data(let primaryType, _) = item.content else {
            Issue.record("expected a .data item")
            return
        }
        #expect(primaryType == "public.png")
        let reps = try #require(history.representations(of: item))
        #expect(reps == input)
        let imageFile = try #require(history.imageFile(of: item))
        let bytes = try Data(contentsOf: imageFile)
        #expect(bytes == Data([1, 2, 3]))
    }

    @Test func dataWithoutImageUsesFirstTypeAndHasNoImageFile() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input: Representations = [
            [
                Representation(type: "com.example.first", data: Data([7])),
                Representation(type: "com.example.other", data: Data([8])),
            ],
            [
                Representation(type: "com.example.third", data: Data([9])),
            ],
        ]
        let history = History(directory: dir, limit: 100)
        history.add(.data(input), sourceApp: nil)
        let item = try #require(history.items.first)

        guard case .data(let primaryType, _) = item.content else {
            Issue.record("expected a .data item")
            return
        }
        #expect(primaryType == "com.example.first")
        #expect(history.imageFile(of: item) == nil)
        let reps = try #require(history.representations(of: item))
        #expect(reps == input)
    }

    @Test func identicalDataIsDeduplicatedDifferentBytesAreNot() {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let same: Representations = [[Representation(type: "public.png", data: Data([1, 2, 3]))]]
        let different: Representations = [[Representation(type: "public.png", data: Data([1, 2, 4]))]]
        #expect(History.content(of: .data(same)) == History.content(of: .data(same)))
        #expect(History.content(of: .data(same)) != History.content(of: .data(different)))

        let history = History(directory: dir, limit: 100)
        history.add(.data(same), sourceApp: nil)
        history.add(.data(same), sourceApp: nil)
        #expect(history.items.count == 1)
        history.add(.data(different), sourceApp: nil)
        #expect(history.items.count == 2)
    }

    @Test func textAndFilesItemsCreateNoDataFolder() {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = URL(fileURLWithPath: "/tmp/ClipTests-file-a.txt")
        let history = History(directory: dir, limit: 100)
        history.add(.text("plain"), sourceApp: nil)
        history.add(.files([fileURL]), sourceApp: nil)

        #expect(history.items.map(\.content) == [.files([fileURL]), .text("plain")])
        for item in history.items {
            #expect(!exists(dataFolder(dir, item.id)))
        }
        #expect(dataEntries(dir).isEmpty)
    }

    @Test func removeDeletesItemAndItsFolder() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let history = History(directory: dir, limit: 100)
        history.add(.text("keep"), sourceApp: nil)
        let blob: Representations = [[Representation(type: "public.png", data: Data([1]))]]
        history.add(.data(blob), sourceApp: nil)
        let dataItem = try #require(history.items.first)
        let folder = dataFolder(dir, dataItem.id)
        #expect(exists(folder))

        history.remove(dataItem.id)

        #expect(history.items.map(\.content) == [.text("keep")])
        #expect(!exists(folder))
        let reloaded = History(directory: dir, limit: 100)
        #expect(reloaded.items.map(\.content) == [.text("keep")])
        #expect(!reloaded.items.map(\.id).contains(dataItem.id))
    }

    @Test func removeAllDeletesDirectory() {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let history = History(directory: dir, limit: 100)
        history.add(.text("a"), sourceApp: nil)
        let blob: Representations = [[Representation(type: "public.png", data: Data([1]))]]
        history.add(.data(blob), sourceApp: nil)
        #expect(exists(dir))

        history.removeAll()

        #expect(history.items.isEmpty)
        #expect(!exists(dir))
    }

    @Test func setLimitPrunesAndClamps() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let history = History(directory: dir, limit: 100)
        var idsByNumber: [UUID] = []
        for n in 1...20 {
            let capture: Capture
            if n.isMultiple(of: 2) {
                capture = .text("t\(n)")
            } else {
                capture = .data([[Representation(type: "public.png", data: Data([UInt8(n)]))]])
            }
            history.add(capture, sourceApp: nil)
            let added = try #require(history.items.first)
            idsByNumber.append(added.id)
        }
        #expect(history.items.count == 20)
        for n in [1, 3, 5, 7, 9, 11, 13, 15, 17, 19] {
            #expect(exists(dataFolder(dir, idsByNumber[n - 1])))
        }

        history.setLimit(10)

        #expect(history.limit == 10)
        #expect(history.items.map(\.id) == Array(idsByNumber.reversed().prefix(10)))
        for n in [1, 3, 5, 7, 9] {
            #expect(!exists(dataFolder(dir, idsByNumber[n - 1])))
        }
        for n in [11, 13, 15, 17, 19] {
            #expect(exists(dataFolder(dir, idsByNumber[n - 1])))
        }

        history.setLimit(3)

        #expect(history.limit == 5)
        #expect(history.items.map(\.id) == Array(idsByNumber.reversed().prefix(5)))
        for n in [11, 13, 15] {
            #expect(!exists(dataFolder(dir, idsByNumber[n - 1])))
        }
        for n in [17, 19] {
            #expect(exists(dataFolder(dir, idsByNumber[n - 1])))
        }
        #expect(dataEntries(dir).count == 2)

        history.setLimit(500)

        #expect(history.limit == 100)
        #expect(history.items.count == 5)
    }

    @Test func moveToTopKeepsId() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let history = History(directory: dir, limit: 100)
        history.add(.text("a"), sourceApp: nil)
        history.add(.text("b"), sourceApp: nil)
        history.add(.text("c"), sourceApp: nil)
        let idOfA = try #require(history.items.last?.id)

        history.moveToTop(idOfA)

        #expect(history.items.count == 3)
        #expect(history.items.first?.id == idOfA)
        #expect(history.items.map(\.content) == [.text("a"), .text("c"), .text("b")])
    }

    @Test func oddTypeNamesRoundTrip() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let input: Representations = [
            [
                Representation(type: "Apple PDF pasteboard type", data: Data([1])),
                Representation(type: "CorePasteboardFlavorType 0x75726C20", data: Data([2])),
            ],
            [
                Representation(type: "dyn.ah62d4rv4gu8yc6durvwwaznwmuuha2pxsvw0e55bsmwca7d3sbwu", data: Data([3])),
            ],
        ]
        let history = History(directory: dir, limit: 100)
        history.add(.data(input), sourceApp: nil)
        let item = try #require(history.items.first)
        let reps = try #require(history.representations(of: item))
        #expect(reps == input)

        let reloaded = History(directory: dir, limit: 100)
        let reloadedItem = try #require(reloaded.items.first)
        let reloadedReps = try #require(reloaded.representations(of: reloadedItem))
        #expect(reloadedReps == input)
    }

    @Test func initDeletesOrphansTempFoldersAndStrayFiles() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = History(directory: dir, limit: 100)
        let blob: Representations = [[Representation(type: "public.png", data: Data([1, 2]))]]
        first.add(.data(blob), sourceApp: nil)
        let validItem = try #require(first.items.first)
        let validFolder = dataFolder(dir, validItem.id)

        let orphanFolder = dir.appending(path: "data").appending(path: UUID().uuidString)
        let tempFolder = dir.appending(path: "data").appending(path: "\(UUID().uuidString).tmp")
        let junkFile = dir.appending(path: "junk.txt")
        try FileManager.default.createDirectory(at: orphanFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempFolder, withIntermediateDirectories: true)
        try Data("junk".utf8).write(to: junkFile)

        let reopened = History(directory: dir, limit: 100)

        #expect(reopened.items.map(\.id) == [validItem.id])
        #expect(!exists(orphanFolder))
        #expect(!exists(tempFolder))
        #expect(!exists(junkFile))
        #expect(exists(validFolder))
        let topNames = try FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))
        #expect(Set(topNames) == ["history.json", "data"])
        #expect(dataEntries(dir) == [validItem.id.uuidString])
    }

    @Test func initDropsDataItemWhoseFolderIsMissing() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = History(directory: dir, limit: 100)
        first.add(.text("keep"), sourceApp: nil)
        let blob: Representations = [[Representation(type: "public.png", data: Data([1]))]]
        first.add(.data(blob), sourceApp: nil)
        let dataItem = try #require(first.items.first)
        let folder = dataFolder(dir, dataItem.id)
        #expect(exists(folder))
        try FileManager.default.removeItem(at: folder)

        let reopened = History(directory: dir, limit: 100)

        #expect(reopened.items.map(\.content) == [.text("keep")])
        let reopenedAgain = History(directory: dir, limit: 100)
        #expect(reopenedAgain.items.map(\.content) == [.text("keep")])
    }

    @Test func unreadableIndexIsSetAsideNotOverwritten() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: dir.appending(path: "history.json"))
        let id = UUID()
        try FileManager.default.createDirectory(at: dataFolder(dir, id), withIntermediateDirectories: true)
        try Data([1, 2]).write(to: dataFolder(dir, id).appending(path: "0_0_public.png"))

        let history = History(directory: dir, limit: 100)
        #expect(history.items.isEmpty)
        history.add(.text("new"), sourceApp: nil)

        let aside = try #require(setAside(dir))
        #expect(try Data(contentsOf: aside.appending(path: "history.json")) == Data("not json".utf8))
        let image = aside.appending(path: "data").appending(path: id.uuidString).appending(path: "0_0_public.png")
        #expect(try Data(contentsOf: image) == Data([1, 2]))
        let reopened = History(directory: dir, limit: 100)
        #expect(reopened.items.map(\.content) == [.text("new")])
        #expect(setAside(dir) == aside)
    }

    @Test func legacyIndexWithAnUnknownItemKeepsTheOthers() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let blob: Representations = [[Representation(type: "public.png", data: Data([1]))]]
        let first = History(directory: dir, limit: 100)
        first.add(.text("a"), sourceApp: nil)
        first.add(.data(blob), sourceApp: nil)
        let kept = first.items

        // An item this version can't decode, with its data folder, in the version 0 layout: a bare array.
        let unknown = UUID()
        try FileManager.default.createDirectory(at: dataFolder(dir, unknown), withIntermediateDirectories: true)
        try Data([7]).write(to: dataFolder(dir, unknown).appending(path: "0_0_public.png"))
        var array = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(kept)) as? [Any])
        array.insert(["id": unknown.uuidString, "content": ["pinned": [String: Int]()], "copiedAt": 0], at: 1)
        try JSONSerialization.data(withJSONObject: array).write(to: dir.appending(path: "history.json"))

        let reopened = History(directory: dir, limit: 100)

        #expect(reopened.items.map(\.id) == kept.map(\.id))
        #expect(reopened.items.map(\.content) == kept.map(\.content))
        #expect(reopened.representations(of: kept[0]) == blob)
        let aside = try #require(setAside(dir))
        #expect(exists(aside.appending(path: "history.json")))
        #expect(exists(aside.appending(path: "data").appending(path: unknown.uuidString)))
        #expect(!exists(dataFolder(dir, unknown)))
        #expect(History(directory: dir, limit: 100).items.map(\.id) == kept.map(\.id))
    }

    @Test func directoryIsExcludedFromBackups() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // A folder left by a version that didn't exclude it.
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let history = History(directory: dir, limit: 100)
        #expect(isExcludedFromBackup(dir))

        history.add(.text("a"), sourceApp: nil)
        history.removeAll()
        #expect(!exists(dir))
        history.add(.data([[Representation(type: "public.png", data: Data([1]))]]), sourceApp: nil)
        #expect(isExcludedFromBackup(dir))
    }

    @Test func initPrunesToGivenLimit() throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = History(directory: dir, limit: 10)
        var ids: [UUID] = []
        for n in 1...10 {
            first.add(.text("\(n)"), sourceApp: nil)
            let added = try #require(first.items.first)
            ids.append(added.id)
        }
        #expect(first.items.count == 10)

        let reopened = History(directory: dir, limit: 5)

        #expect(reopened.limit == 5)
        #expect(reopened.items.count == 5)
        #expect(reopened.items.map(\.id) == Array(ids.reversed().prefix(5)))
        #expect(reopened.items.map(\.content) == [.text("10"), .text("9"), .text("8"), .text("7"), .text("6")])
    }
}
