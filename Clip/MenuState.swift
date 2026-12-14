import Foundation
import Observation

/// What the menu shows right now. Reset each time it closes.
@MainActor
@Observable
final class MenuState {
    /// Space between the list's edges and its first and last rows.
    static let listPadding: CGFloat = 6
    private static let clearConfirmation: Duration = .seconds(3)

    let history: History
    var query = ""
    /// The pointer's distance from the menu's top edge, nil while it is outside the list.
    /// The menu's top edge stays under the menu bar icon, so a still pointer keeps its value.
    var pointer: CGFloat?
    /// The list's top edge, padding included, measured like `pointer`. The search field appearing
    /// and scrolling move it under a still pointer.
    var listTop: CGFloat = 0
    /// The list's visible part, measured like `pointer`. Rows scrolled or pushed out of it are never hovered.
    var viewport: Range<CGFloat> = 0..<0
    var showsSettings = false
    /// Clear all was tapped once and waits for the second tap.
    private(set) var confirmsClear = false
    /// Bumped on each opening, so the hidden search field takes the keyboard again and the list starts at the top.
    private(set) var openings = 0
    private var clearTimeout: Task<Void, Never>?

    init(history: History) {
        self.history = history
    }

    /// Case- and accent-insensitive, on text and file names. Images and other data have no text to match.
    var visibleItems: [Item] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return history.items }
        return history.items.filter { item in
            switch item.content {
            case .text(let text): text.localizedStandardContains(query)
            case .files(let urls): urls.contains { $0.lastPathComponent.localizedStandardContains(query) }
            case .data: false
            }
        }
    }

    /// The row under the pointer, worked out from the rows shown now and where the list is. A row that slides
    /// under a still pointer (a new copy, a deletion, a search, a scroll) is the hovered one, without waiting
    /// for the pointer to move.
    var hovered: UUID? {
        guard let pointer, viewport.contains(pointer) else { return nil }
        var distance = pointer - listTop - Self.listPadding
        guard distance >= 0 else { return nil }
        for item in visibleItems {
            distance -= item.rowHeight(in: history)
            if distance < 0 { return item.id }
        }
        return nil
    }

    func didOpen() { openings += 1 }

    /// The first tap arms clear all for 3 seconds. Returns true for a second tap within that time.
    func tapClear() -> Bool {
        if confirmsClear {
            disarmClear()
            return true
        }
        confirmsClear = true
        clearTimeout = Task { [weak self] in
            try? await Task.sleep(for: Self.clearConfirmation)
            guard !Task.isCancelled else { return }
            self?.confirmsClear = false
        }
        return false
    }

    func reset() {
        query = ""
        pointer = nil
        showsSettings = false
        disarmClear()
    }

    private func disarmClear() {
        clearTimeout?.cancel()
        clearTimeout = nil
        confirmsClear = false
    }
}

extension Item {
    /// Images show a thumbnail, every other item one line of text. An image whose
    /// preview does not decode shows an icon and one line, so it gets a text row.
    /// The list and the hover maths both read this, so they agree on every row.
    @MainActor func rowHeight(in history: History) -> CGFloat {
        if case .data(let type, _) = content, History.isImage(type), Thumbnails.image(for: self, in: history) != nil {
            return 56
        }
        return 30
    }
}
