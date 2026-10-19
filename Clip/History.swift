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
@MainActor
@Observable
final class History {
    static let limitRange = 5...100

    private(set) var items: [Item] = []
    let directory: URL

    private(set) var limit: Int

    private var indexURL: URL { directory.appending(path: "history.json") }
    private var dataURL: URL { directory.appending(path: "data") }
    private let files = FileManager.default
    private let log = Logger(subsystem: "com.example.Clip", category: "History")

    init(directory: URL, limit: Int) {
        self.directory = directory
        self.limit = Self.clamp(limit)
        if let json = try? Data(contentsOf: indexURL) {
            items = (try? JSONDecoder().decode([Item].self, from: json)) ?? []
        }
        reconcile()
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
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: indexURL, options: .atomic)
            return true
        } catch {
            log.error("save failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Writes into a temporary folder, then renames it, so a data folder is either complete or absent.
    private func write(_ representations: Representations, for id: UUID) -> Bool {
        let temporary = dataURL.appending(path: "\(id.uuidString).tmp")
        do {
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
        let stray = ((try? files.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0 != "history.json" && $0 != "data" }
        for name in stray { try? files.removeItem(at: directory.appending(path: name)) }
    }

    private static func clamp(_ limit: Int) -> Int {
        min(max(limit, limitRange.lowerBound), limitRange.upperBound)
    }

    private static func isData(_ item: Item) -> Bool {
        if case .data = item.content { return true }
        return false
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
