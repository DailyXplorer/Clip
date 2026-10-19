import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the menu shows right now. Reset each time it closes.
@MainActor
@Observable
final class MenuState {
    var query = ""
    var hovered: UUID?
    var showsSettings = false
    /// Bumped on each opening, so the hidden search field takes the keyboard again.
    private(set) var openings = 0

    func didOpen() { openings += 1 }

    func reset() {
        query = ""
        hovered = nil
        showsSettings = false
    }
}

struct PopupView: View {
    let history: History
    let permissions: Permissions
    let launch: LaunchAtLogin
    @Bindable var menu: MenuState
    let onPick: @MainActor (Item) -> Void
    let onClear: @MainActor () -> Void
    @FocusState private var searchFocused: Bool

    private static let maxListHeight: CGFloat = 420

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !permissions.canRead {
                Banner(text: "Autorise Clip à lire le presse-papiers, sinon l'historique reste vide.", action: "Ouvrir les réglages") {
                    permissions.requestRead()
                }
            }
            if !permissions.canPaste {
                Banner(text: "Autorise Clip à coller pour toi. En attendant, un clic copie sans coller.", action: "Ouvrir les réglages") {
                    permissions.requestPaste()
                }
            }

            search

            if history.items.isEmpty {
                placeholder("Rien de copié pour l'instant")
            } else if visibleItems.isEmpty {
                placeholder("Aucun résultat")
            } else {
                list
            }

            Divider()
            footer

            if menu.showsSettings {
                Divider()
                settings
            }
        }
        .frame(width: 340)
        .font(.dmSans(13))
    }

    /// Invisible and zero-height while empty, yet focused: the first key typed makes it appear.
    private var search: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Icon(name: .magnifyingGlass).foregroundStyle(.secondary)
                TextField("", text: $menu.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            Divider()
        }
        .frame(height: menu.query.isEmpty ? 0 : nil, alignment: .top)
        .opacity(menu.query.isEmpty ? 0 : 1)
        .clipped()
        .onAppear { searchFocused = true }
        .onChange(of: menu.openings) { searchFocused = true }
        .onChange(of: menu.query) { menu.hovered = nil }
    }

    private var visibleItems: [Item] {
        let query = menu.query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return history.items }
        return history.items.filter { Self.matches($0, query) }
    }

    /// Case- and accent-insensitive, on text and file names. Images and other data have no text to match.
    private static func matches(_ item: Item, _ query: String) -> Bool {
        switch item.content {
        case .text(let text): text.localizedStandardContains(query)
        case .files(let urls): urls.contains { $0.lastPathComponent.localizedStandardContains(query) }
        case .data: false
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
    }

    private var list: some View {
        let items = visibleItems
        let height = items.reduce(12) { $0 + ItemRow.height(of: $1) }
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    Button { onPick(item) } label: {
                        ItemRow(item: item, history: history, hovered: menu.hovered == item.id)
                    }
                    .buttonStyle(.plain)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active: menu.hovered = item.id
                        case .ended: if menu.hovered == item.id { menu.hovered = nil }
                        }
                    }
                }
            }
            .padding(6)
            .background(PointerTracker { y in menu.hovered = Self.row(at: y, in: items) })
        }
        .frame(height: min(height, Self.maxListHeight))
    }

    /// The row under a position in the list's own top-down coordinates, nil on the padding around it.
    private static func row(at y: CGFloat?, in items: [Item]) -> UUID? {
        guard var distance = y else { return nil }
        distance -= 6
        guard distance >= 0 else { return nil }
        for item in items {
            distance -= ItemRow.height(of: item)
            if distance < 0 { return item.id }
        }
        return nil
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Spacer()
            Button { menu.showsSettings.toggle() } label: {
                Icon(name: .gearSix, size: 15)
            }
            .buttonStyle(HoverStyle(square: true, active: menu.showsSettings))
        }
        .padding(6)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 2) {
                Text("Éléments gardés")
                Spacer()
                Button { setLimit(history.limit - 5) } label: { Icon(name: .minus, size: 12) }
                    .buttonStyle(HoverStyle(square: true))
                    .disabled(history.limit <= History.limitRange.lowerBound)
                Text("\(history.limit)")
                    .monospacedDigit()
                    .frame(width: 30)
                Button { setLimit(history.limit + 5) } label: { Icon(name: .plus, size: 12) }
                    .buttonStyle(HoverStyle(square: true))
                    .disabled(history.limit >= History.limitRange.upperBound)
            }
            .padding(.leading, 8)

            Toggle("Lancer au démarrage", isOn: Binding(get: { launch.isOn }, set: { launch.set($0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .padding(.horizontal, 8)
                .frame(height: 28)

            if let failure = launch.failure {
                hint(failure)
            } else if launch.status == .requiresApproval {
                hint("Autorise Clip dans Réglages Système > Général > Ouverture.")
            }

            SettingsRow(icon: .trash, title: "Tout effacer")
                .onTapGesture(count: 2) { onClear() }

            Button { NSApp.terminate(nil) } label: {
                Label { Text("Quitter Clip") } icon: { Icon(name: .power) }
            }
            .buttonStyle(HoverStyle())
        }
        .padding(6)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.dmSans(11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
    }
}

extension PopupView {
    private func setLimit(_ value: Int) {
        history.setLimit(value)
        UserDefaults.standard.set(history.limit, forKey: "limit")
    }
}

/// Menu-like button: no chrome, a soft highlight on hover.
struct HoverStyle: ButtonStyle {
    var square = false
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration, square: square, active: active)
    }

    private struct HoverBody: View {
        let configuration: Configuration
        let square: Bool
        let active: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .opacity(isEnabled ? 1 : 0.35)
                .frame(maxWidth: square ? nil : .infinity, alignment: .leading)
                .frame(width: square ? 28 : nil, height: 28)
                .padding(.horizontal, square ? 0 : 8)
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.primary.opacity(!isEnabled ? 0 : configuration.isPressed ? 0.16 : hovered || active ? 0.08 : 0))
                )
                .onHover { hovered = $0 }
        }
    }
}

/// A row with the menu's own look, for a row whose click means something else than a button's single click.
struct SettingsRow: View {
    let icon: Phosphor
    let title: String
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 8) {
            Icon(name: icon)
            Text(title)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .contentShape(Rectangle())
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovered ? 0.08 : 0)))
        .onHover { hovered = $0 }
    }
}

struct Banner: View {
    let text: String
    let action: String
    let perform: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Icon(name: .warningCircle, size: 16).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(text).fixedSize(horizontal: false, vertical: true)
                Button(action: perform) { Text(action).fontWeight(.medium) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
        .padding([.horizontal, .top], 6)
    }
}

struct ItemRow: View {
    let item: Item
    let history: History
    let hovered: Bool

    static func height(of item: Item) -> CGFloat {
        if case .data(let type, _) = item.content, History.isImage(type) { return 56 }
        return 30
    }

    var body: some View {
        HStack(spacing: 8) {
            preview
            Spacer(minLength: 0)
            if let icon = AppIcons.icon(for: item.sourceApp) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 14, height: 14)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.height(of: item))
        .contentShape(Rectangle())
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovered ? 0.08 : 0)))
    }

    @ViewBuilder private var preview: some View {
        switch item.content {
        case .text(let text):
            if let color = HexColor(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                swatch(color)
            }
            let line = Self.oneLine(text)
            if line.isEmpty {
                Text("Espaces").foregroundStyle(.secondary)
            } else {
                Text(line).lineLimit(1).truncationMode(.tail)
            }
        case .files(let urls):
            Icon(name: .file).foregroundStyle(.secondary)
            Text(urls.map(\.lastPathComponent).joined(separator: ", ")).lineLimit(1).truncationMode(.middle)
        case .data(let type, _):
            if let thumbnail = Thumbnails.image(for: item, in: history) {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .frame(maxWidth: 220, maxHeight: 44, alignment: .leading)
            } else {
                Icon(name: History.isImage(type) ? .image : .cube).foregroundStyle(.secondary)
                Text(UTType(type)?.localizedDescription ?? type).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    /// The sample Maccy shows next to an item whose whole text is a hexadecimal code.
    private func swatch(_ color: HexColor) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(color.color)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15)))
            .frame(width: 14, height: 14)
    }

    /// Long texts are cut before layout: a row shows one line anyway.
    private static func oneLine(_ text: String) -> String {
        text.prefix(300)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

/// Reports where the pointer is in the list, in the list's own top-down coordinates, and nil once it leaves.
/// The rows keep their own `onContinuousHover` for the row the pointer is on, because the two APIs miss
/// different events: a missed exit here would leave a highlight a later ⌘⌫ deletes the wrong item from.
private struct PointerTracker: NSViewRepresentable {
    let onMove: @MainActor (CGFloat?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = Tracker()
        view.onMove = onMove
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view as? Tracker)?.onMove = onMove
    }

    final class Tracker: NSView {
        var onMove: (@MainActor (CGFloat?) -> Void)?
        private var area: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self
            )
            addTrackingArea(area)
            self.area = area
        }

        override func mouseMoved(with event: NSEvent) { report(event) }
        override func mouseEntered(with event: NSEvent) { report(event) }
        override func mouseExited(with event: NSEvent) { onMove?(nil) }

        /// Clicks belong to the rows above: this view only watches the pointer.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func report(_ event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            onMove?(bounds.contains(point) ? bounds.height - point.y : nil)
        }
    }
}
