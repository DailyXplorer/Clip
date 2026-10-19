import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PopupView: View {
    let permissions: Permissions
    let launch: LaunchAtLogin
    @Bindable var menu: MenuState
    let onPick: @MainActor (Item) -> Void
    let onClear: @MainActor () -> Void
    @FocusState private var searchFocused: Bool

    private static let maxListHeight: CGFloat = 420
    /// The whole menu, whose top edge never moves while it is open.
    nonisolated private static let space = "menu"

    private var history: History { menu.history }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !permissions.canRead {
                Banner(text: "Allow Clip to read the clipboard, or the history stays empty.", action: "Open Settings") {
                    permissions.requestRead()
                }
            }
            if !permissions.canPaste {
                Banner(text: "Allow Clip to paste for you. Until then, a click copies without pasting.", action: "Open Settings") {
                    permissions.requestPaste()
                }
            }

            search

            if history.items.isEmpty {
                placeholder("Nothing copied yet")
            } else if menu.visibleItems.isEmpty {
                placeholder("No results")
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
        .coordinateSpace(.named(Self.space))
    }

    /// Invisible and zero-height while empty, yet focused: the first key typed makes it appear.
    private var search: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Icon(name: .magnifyingGlass).foregroundStyle(.secondary)
                TextField("", text: $menu.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .accessibilityLabel("Search")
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
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
    }

    private var list: some View {
        let items = menu.visibleItems
        let hovered = menu.hovered
        let height = items.reduce(MenuState.listPadding * 2) { $0 + $1.rowHeight }
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    Button { onPick(item) } label: {
                        ItemRow(item: item, history: history, hovered: hovered == item.id)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(MenuState.listPadding)
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .named(Self.space)) { phase in
                switch phase {
                case .active(let location): menu.pointer = location.y
                case .ended: menu.pointer = nil
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY } action: { menu.listTop = $0 }
        }
        .frame(height: min(height, Self.maxListHeight))
        .onGeometryChange(for: Range<CGFloat>.self) { proxy in
            let frame = proxy.frame(in: .named(Self.space))
            return frame.minY..<frame.maxY
        } action: { menu.viewport = $0 }
        // Hover reports stop with the list, so its last position says nothing about where the pointer is now.
        .onDisappear { menu.pointer = nil }
        // A new scroll view on each opening starts at the top, where the newest copy and the last paste are.
        .id(menu.openings)
    }

    private var footer: some View {
        HStack(spacing: 4) {
            let clearLabel = menu.confirmsClear ? "Click again to clear all" : "Clear all"
            Button { if menu.tapClear() { onClear() } } label: {
                Icon(name: .trash, size: 15)
            }
            .accessibilityLabel(clearLabel)
            .help(clearLabel)
            .buttonStyle(HoverStyle(square: true))
            .foregroundStyle(menu.confirmsClear ? Color(nsColor: .systemRed) : Color.primary)
            .disabled(history.items.isEmpty)

            Spacer()

            Button { menu.showsSettings.toggle() } label: {
                Icon(name: .gearSix, size: 15)
            }
            .accessibilityLabel("Settings")
            .help("Settings")
            .buttonStyle(HoverStyle(square: true, active: menu.showsSettings))
        }
        .padding(6)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 2) {
                Text("Items kept")
                Spacer()
                Button { setLimit(history.limit - 5) } label: { Icon(name: .minus, size: 12) }
                    .accessibilityLabel("Fewer")
                    .help("Fewer")
                    .buttonStyle(HoverStyle(square: true))
                    .disabled(history.limit <= History.limitRange.lowerBound)
                Text("\(history.limit)")
                    .monospacedDigit()
                    .frame(width: 30)
                Button { setLimit(history.limit + 5) } label: { Icon(name: .plus, size: 12) }
                    .accessibilityLabel("More")
                    .help("More")
                    .buttonStyle(HoverStyle(square: true))
                    .disabled(history.limit >= History.limitRange.upperBound)
            }
            .padding(.leading, 8)

            Toggle("Launch at login", isOn: Binding(get: { launch.isOn }, set: { launch.set($0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .padding(.horizontal, 8)
                .frame(height: 28)

            if let failure = launch.failure {
                hint(failure)
            } else if launch.status == .requiresApproval {
                hint("Allow Clip in System Settings > General > Login Items.")
            }

            Button { NSApp.terminate(nil) } label: {
                Icon(name: .power, size: 15)
            }
            .accessibilityLabel("Quit Clip")
            .help("Quit Clip")
            .buttonStyle(HoverStyle(square: true))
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

    var body: some View {
        HStack(spacing: 8) {
            preview
            Spacer(minLength: 0)
            if let icon = AppIcons.icon(for: item.sourceApp) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 14, height: 14)
                    .accessibilityHidden(true)
            } else {
                Icon(name: .appWindow).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: item.rowHeight)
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
                Text("Spaces").foregroundStyle(.secondary)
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
                    .accessibilityLabel(UTType(type)?.localizedDescription ?? "Image")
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
