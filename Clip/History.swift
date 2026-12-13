import CryptoKit
import Foundation
import Observation
import UniformTypeIdentifiers
import os

/// One representation of a pasteboard item, e.g. `public.png` and its bytes.
struct Representation: Equatable, Sendable {
    let type: String
    let data: Data
}

/// Every pasteboard item of a copy, each with its representations in the order the source app provided them.
typealias Representations = [[Representation]]

/// What the pasteboard held, as read by `Pasteboard`.
enum Capture: Sendable {
    case text(String)
    case files([URL])
    case data(Representations)
}

/// What the history keeps. Text and paths live in `history.json`, `.data` bytes live in `data/<id>/`.
enum Content: Codable, Equatable, Sendable {
    case text(String)
    case files([URL])
    case data(primaryType: String, digest: String)
}

struct Item: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var content: Content
    var sourceApp: String?
    var copiedAt: Date
}

/// The history and its files on disk. Newest item first.
///
/// Disk invariants: `data/` holds exactly one folder per `.data` item, named after its id, and nothing else.
/// Writes create the folder before `history.json` lists it; deletions unlist before removing the folder.
/// `init` reconciles whatever a crash left behind, so every launch starts from that invariant.
/// A `history.json` that can't be read in full is never overwritten or swept: it moves to `unreadable-<time>/`
/// with the data folders it alone lists, and Clip goes on with the items it could decode.
@MainActor
@Observable
final class History {
    static let limitRange = 5...100

    private(set) var items: [Item] = []
    let directory: URL

    private(set) var limit: Int

    private var indexURL: URL { directory.appending(path: "history.json") }
    private var dataURL: URL { directory.appending(path: "data") }
    private static let asidePrefix = "unreadable-"
    /// False while an unreadable `history.json` is still in place: saving would overwrite it.
    private var savesIndex = true
    private let files = FileManager.default
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Clip", category: "History")

    init(directory: URL, limit: Int) {
        self.directory = directory
        self.limit = Self.clamp(limit)
        do {
            try prepareDirectory()
        } catch {
            log.error("prepareDirectory failed: \(error.localizedDescription)")
        }
        switch load() {
        case .absent:
            reconcile()
        case .complete(let items):
            self.items = items
            reconcile()
        case .partial(let items):
            self.items = items
            if setAside() { reconcile() } else { savesIndex = false }
        }
    }

    /// Lowering the limit deletes the oldest items beyond it, files included.
    func setLimit(_ value: Int) {
        limit = Self.clamp(value)
        commit(removing: prune())
    }

    /// Adds a copy at the top. A copy equal to an existing item moves that item to the top instead.
    /// Returns the id of the item now at the top, or nil if the copy could not be stored.
    @discardableResult
    func add(_ capture: Capture, sourceApp: String?, at date: Date = .now) -> UUID? {
        let content = Self.content(of: capture)
        if let index = items.firstIndex(where: { $0.content == content }) {
            var item = items.remove(at: index)
            item.sourceApp = sourceApp
            item.copiedAt = date
            items.insert(item, at: 0)
            save()
            return item.id
        }
        let item = Item(id: UUID(), content: content, sourceApp: sourceApp, copiedAt: date)
        if case .data(let representations) = capture {
            guard write(representations, for: item.id) else { return nil }
        }
        items.insert(item, at: 0)
        commit(removing: prune())
        return item.id
    }

    func moveToTop(_ id: UUID, at date: Date = .now) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items.remove(at: index)
        item.copiedAt = date
        items.insert(item, at: 0)
        save()
    }

    func remove(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        commit(removing: [items.remove(at: index)])
    }

    /// Removes the whole directory: `history.json`, every data folder, anything else in it.
    /// The index goes first, so a crash midway leaves only unlisted folders, which `init` deletes.
    func removeAll() {
        do {
            if files.fileExists(atPath: indexURL.path) { try files.removeItem(at: indexURL) }
        } catch {
            log.error("removeAll failed: \(error.localizedDescription)")
            return
        }
        items = []
        savesIndex = true
        try? files.removeItem(at: directory)
    }

    func representations(of item: Item) -> Representations? {
        guard case .data = item.content else { return nil }
        guard let names = try? files.contentsOfDirectory(atPath: folder(of: item.id).path) else { return nil }
        let entries = names.compactMap(FileName.init).sorted { ($0.item, $0.index) < ($1.item, $1.index) }
        var result: Representations = []
        for entry in entries {
            guard let data = try? Data(contentsOf: folder(of: item.id).appending(path: entry.raw)) else { return nil }
            while result.count <= entry.item { result.append([]) }
            result[entry.item].append(Representation(type: entry.type, data: data))
        }
        return result.isEmpty ? nil : result
    }

    /// The file holding the item's image representation, for thumbnails. Nil unless the item is an image.
    func imageFile(of item: Item) -> URL? {
        guard case .data(let primaryType, _) = item.content, Self.isImage(primaryType),
              let names = try? files.contentsOfDirectory(atPath: folder(of: item.id).path)
        else { return nil }
        let match = names.compactMap(FileName.init)
            .filter { $0.type == primaryType }
            .min { ($0.item, $0.index) < ($1.item, $1.index) }
        return match.map { folder(of: item.id).appending(path: $0.raw) }
    }

    static func content(of capture: Capture) -> Content {
        switch capture {
        case .text(let string): return .text(string)
        case .files(let urls): return .files(urls)
        case .data(let representations): return .data(primaryType: primaryType(of: representations), digest: digest(of: representations))
        }
    }

    /// The first image type, or else the first type of the first pasteboard item.
    static func primaryType(of representations: Representations) -> String {
        let all = representations.flatMap { $0 }
        return (all.first { isImage($0.type) } ?? all.first)?.type ?? ""
    }

    static func digest(of representations: Representations) -> String {
        var hash = SHA256()
        for (item, list) in representations.enumerated() {
            for representation in list {
                hash.update(data: Data("\(item)\u{0}\(representation.type)\u{0}\(representation.data.count)\u{0}".utf8))
                hash.update(data: representation.data)
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func isImage(_ type: String) -> Bool {
        UTType(type)?.conforms(to: .image) ?? false
    }

    // MARK: Disk

    private func folder(of id: UUID) -> URL { dataURL.appending(path: id.uuidString) }

    /// Drops items beyond the limit, oldest first, and returns them.
    private func prune() -> [Item] {
        guard items.count > limit else { return [] }
        let removed = Array(items[limit...])
        items.removeLast(items.count - limit)
        return removed
    }

    /// Saves the index, then deletes the data folders of `removed`. A failed save keeps them, since the index on disk still lists them.
    private func commit(removing removed: [Item]) {
        guard save() else { return }
        for item in removed where Self.isData(item) {
            try? files.removeItem(at: folder(of: item.id))
        }
    }

    @discardableResult
    private func save() -> Bool {
        guard savesIndex else { return false }
        do {
            try prepareDirectory()
            try JSONEncoder().encode(IndexFile(items: items)).write(to: indexURL, options: .atomic)
            return true
        } catch {
            log.error("save failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Creates the directory if needed and keeps it out of Time Machine, so clear all leaves no copy in a backup.
    /// The flag is on the folder itself: `removeAll` deletes it, so every creation sets it again.
    private func prepareDirectory() throws {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var directory = directory
        try directory.setResourceValues(values)
    }

    /// Writes into a temporary folder, then renames it, so a data folder is either complete or absent.
    private func write(_ representations: Representations, for id: UUID) -> Bool {
        let temporary = dataURL.appending(path: "\(id.uuidString).tmp")
        do {
            try prepareDirectory()
            try files.createDirectory(at: temporary, withIntermediateDirectories: true)
            for (item, list) in representations.enumerated() {
                for (index, representation) in list.enumerated() {
                    let name = FileName(item: item, index: index, type: representation.type).raw
                    try representation.data.write(to: temporary.appending(path: name))
                }
            }
            try files.moveItem(at: temporary, to: folder(of: id))
            return true
        } catch {
            log.error("write failed: \(error.localizedDescription)")
            try? files.removeItem(at: temporary)
            return false
        }
    }

    /// Restores the disk invariants after a crash, a manual edit or a lower limit. Anything unexpected is deleted.
    private func reconcile() {
        var folders: Set<String> = []
        if files.fileExists(atPath: dataURL.path) {
            do {
                folders = Set(try files.contentsOfDirectory(atPath: dataURL.path))
            } catch {
                log.error("reconcile skipped: \(error.localizedDescription)")
                return
            }
        }
        let before = items
        items.removeAll { Self.isData($0) && !folders.contains($0.id.uuidString) }
        _ = prune()
        // The index must stop listing pruned items before their folders go.
        guard items == before || save() else { return }
        let expected = Set(items.filter(Self.isData).map(\.id.uuidString))
        for name in folders where !expected.contains(name) {
            try? files.removeItem(at: dataURL.appending(path: name))
        }
        let stray = ((try? files.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0 != "history.json" && $0 != "data" && !$0.hasPrefix(Self.asidePrefix) }
        for name in stray { try? files.removeItem(at: directory.appending(path: name)) }
    }

    /// What `history.json` holds, as far as this version can tell.
    private enum Loaded {
        case absent
        case complete([Item])
        /// Unreadable, from a newer version, or with items this version can't decode. These are the ones it could.
        case partial([Item])
    }

    private func load() -> Loaded {
        guard files.fileExists(atPath: indexURL.path) else { return .absent }
        guard let json = try? Data(contentsOf: indexURL),
              let index = try? JSONDecoder().decode(LossyIndex.self, from: json)
        else { return .partial([]) }
        let decoded = index.items.compactMap { $0 }
        return index.version <= IndexFile.version && decoded.count == index.items.count ? .complete(decoded) : .partial(decoded)
    }

    /// Moves the data folders `items` doesn't list into `unreadable-<time>/`, copies `history.json` there, then saves `items`
    /// over it. Each step leaves the original index in place until the last, so a failure loses nothing.
    private func setAside() -> Bool {
        let aside = directory.appending(path: "\(Self.asidePrefix)\(Int(Date.now.timeIntervalSince1970))")
        let listed = Set(items.map(\.id.uuidString))
        do {
            try files.createDirectory(at: aside.appending(path: "data"), withIntermediateDirectories: true)
            if files.fileExists(atPath: dataURL.path) {
                for name in try files.contentsOfDirectory(atPath: dataURL.path) where !listed.contains(name) {
                    try files.moveItem(at: dataURL.appending(path: name), to: aside.appending(path: "data").appending(path: name))
                }
            }
            try files.copyItem(at: indexURL, to: aside.appending(path: "history.json"))
        } catch {
            log.error("unreadable history.json left in place: \(error.localizedDescription)")
            return false
        }
        log.error("unreadable history.json set aside in \(aside.lastPathComponent), \(self.items.count) items recovered")
        return save()
    }

    private static func clamp(_ limit: Int) -> Int {
        min(max(limit, limitRange.lowerBound), limitRange.upperBound)
    }

    private static func isData(_ item: Item) -> Bool {
        if case .data = item.content { return true }
        return false
    }
}

/// `history.json` from version 1 on. Version 0 was the bare array of items.
private struct IndexFile: Encodable {
    static let version = 1
    var version = IndexFile.version
    let items: [Item]
}

/// Either version, each item decoded on its own: one this version can't read leaves a nil, not an empty history.
private struct LossyIndex: Decodable {
    let version: Int
    let items: [Item?]

    private enum CodingKeys: String, CodingKey { case version, items }

    private struct Entry: Decodable {
        let item: Item?
        init(from decoder: any Decoder) throws { item = try? Item(from: decoder) }
    }

    init(from decoder: any Decoder) throws {
        if let entries = try? decoder.singleValueContainer().decode([Entry].self) {
            version = 0
            items = entries.map(\.item)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        items = try container.decode([Entry].self, forKey: .items).map(\.item)
    }
}

/// `<item>_<index>_<percent-encoded type>`, so a data folder needs no manifest.
private struct FileName {
    let item: Int
    let index: Int
    let type: String

    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")

    var raw: String {
        "\(item)_\(index)_\(type.addingPercentEncoding(withAllowedCharacters: Self.allowed) ?? "")"
    }

    init(item: Int, index: Int, type: String) {
        self.item = item
        self.index = index
        self.type = type
    }

    init?(_ raw: String) {
        let parts = raw.split(separator: "_", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let item = Int(parts[0]), let index = Int(parts[1]),
              let type = String(parts[2]).removingPercentEncoding
        else { return nil }
        self.init(item: item, index: index, type: type)
    }
}
