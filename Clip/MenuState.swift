import Foundation
import Observation

/// What the menu shows right now. Reset each time it closes.
@MainActor
@Observable
final class MenuState {
    /// Space between the list's edges and its first and last rows.
    static let listPadding: CGFloat = 6

    let history: History
    var query = ""
    /// The pointer's distance from the list's top edge, nil while it is outside the list.
    var pointer: CGFloat?
    var showsSettings = false
    /// Bumped on each opening, so the hidden search field takes the keyboard again.
    private(set) var openings = 0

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

    /// The row under the pointer, worked out from the rows shown now. A row that slides under a still pointer
    /// (a new copy, a deletion, a search) is the hovered one, without waiting for the pointer to move.
    var hovered: UUID? {
        guard var distance = pointer.map({ $0 - Self.listPadding }), distance >= 0 else { return nil }
        for item in visibleItems {
            distance -= item.rowHeight
            if distance < 0 { return item.id }
        }
        return nil
    }

    func didOpen() { openings += 1 }

    func reset() {
        query = ""
        pointer = nil
        showsSettings = false
    }
}

extension Item {
    /// Images show a thumbnail, every other item one line of text.
    var rowHeight: CGFloat {
        if case .data(let type, _) = content, History.isImage(type) { return 56 }
        return 30
    }
}
