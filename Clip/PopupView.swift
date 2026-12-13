import AppKit
import Astryx
import UniformTypeIdentifiers

struct PopupView: View {
    let permissions: Permissions
    let launch: LaunchAtLogin
    @Bindable var menu: MenuState
    let onPick: @MainActor (Item) -> Void
    let onClear: @MainActor () -> Void

    var body: some View {
        // The theme is set here and read below: `\.astryx` resolves in the
        // subtree of `astryxTheme`, not in the view that applies it.
        PopupContent(permissions: permissions, launch: launch, menu: menu, onPick: onPick, onClear: onClear)
            .astryxTheme(AppTheme.astryx)
    }
}

private struct PopupContent: View {
    let permissions: Permissions
    let launch: LaunchAtLogin
    @Bindable var menu: MenuState
    let onPick: @MainActor (Item) -> Void
    let onClear: @MainActor () -> Void
    @Environment(\.astryx) private var astryx

    static let width: CGFloat = 340
    private static let maxListHeight: CGFloat = 420
    /// The whole menu, whose top edge never moves while it is open.
    nonisolated private static let space = "menu"

    private var history: History { menu.history }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !permissions.canRead || !permissions.canPaste {
                banners
            }

            search

            if history.items.isEmpty {
                placeholder(icon: .clipboard, text: "Nothing copied yet")
            } else if menu.visibleItems.isEmpty {
                placeholder(icon: .search, text: "No results")
            } else {
                list
            }

            Separator()
            footer

            if menu.showsSettings {
                Separator()
                settings
            }
        }
        .frame(width: Self.width)
        .coordinateSpace(.named(Self.space))
        .panelSurface()
    }

    private var banners: some View {
        VStack(alignment: .leading, spacing: astryx.tokens.space.s1_5) {
            if !permissions.canRead {
                PermissionBanner(
                    title: "Clip can't read the clipboard",
                    description: "Until you allow it, the history stays empty.",
                    action: { permissions.requestRead() }
                )
            }
            if !permissions.canPaste {
                PermissionBanner(
                    title: "Clip can't paste for you",
                    description: "Until you allow it, a click copies without pasting.",
                    action: { permissions.requestPaste() }
                )
            }
        }
        .padding([.horizontal, .top], MenuState.listPadding)
    }

    /// Invisible and zero-height while empty, yet focused: the first key typed makes it appear.
    private var search: some View {
        VStack(spacing: 0) {
            TextInput(
                label: "Search",
                value: menu.query,
                onChange: { menu.query = $0 },
                size: .sm,
                isLabelHidden: true,
                hasClear: true,
                hasAutoFocus: true
            )
            // Without it AppKit draws its own bezel inside the Astryx field.
            // Astryx draws the field's outline across its 44-point target, so it keeps that height.
            .textFieldStyle(.plain)
            // A new field on each opening takes the keyboard again through `hasAutoFocus`.
            .id(menu.openings)
            .padding(MenuState.listPadding)
            Separator()
        }
        .frame(height: menu.query.isEmpty ? 0 : nil, alignment: .top)
        .opacity(menu.query.isEmpty ? 0 : 1)
        .clipped()
    }

    private func placeholder(icon: IconName, text: String) -> some View {
        VStack(spacing: astryx.tokens.space.s2) {
            Icon(icon, color: .secondary, size: .md)
            Text(text, color: .secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, astryx.tokens.space.s6)
    }

    private var list: some View {
        let items = menu.visibleItems
        let hovered = menu.hovered
        let height = items.reduce(MenuState.listPadding * 2) { $0 + $1.rowHeight(in: history) }
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    SwiftUI.Button { onPick(item) } label: {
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
        HStack(spacing: astryx.tokens.space.s1) {
            let clearLabel = menu.confirmsClear ? "Click again to clear all" : "Clear all"
            IconButton(icon: .trash, label: clearLabel, isDestructive: menu.confirmsClear) {
                if menu.tapClear() { onClear() }
            }
            .disabled(history.items.isEmpty)

            Spacer()

            IconButton(icon: .gear, label: "Settings", isActive: menu.showsSettings) {
                menu.showsSettings.toggle()
            }
        }
        .padding(MenuState.listPadding)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Heading("Settings", level: .v5, color: .secondary)
                Spacer()
                IconButton(icon: .power, label: "Quit Clip") { NSApp.terminate(nil) }
            }
            // Lines the heading up with the rows' icons below.
            .padding(.leading, astryx.tokens.space.s2)

            Astryx.Item(
                "Items kept",
                density: .compact,
                startContent: { Icon(.history, color: .secondary, size: .sm) },
                endContent: { limitStepper }
            )

            Astryx.Item(
                "Launch at login",
                description: launchHint,
                density: .compact,
                descriptionLines: 3,
                startContent: { Icon(.launch, color: .secondary, size: .sm) },
                endContent: {
                    ToggleSwitch(
                        label: "Launch at login",
                        isOn: Binding(get: { launch.isOn }, set: { launch.set($0) })
                    )
                }
            )
        }
        .padding(MenuState.listPadding)
    }

    /// Why the login item is not on as asked, when macOS says so.
    private var launchHint: String? {
        if let failure = launch.failure { return failure }
        if launch.status == .requiresApproval { return "Allow Clip in System Settings > General > Login Items." }
        return nil
    }

    private var limitStepper: some View {
        HStack(spacing: astryx.tokens.space.s0_5) {
            IconButton(icon: .minus, label: "Fewer") { setLimit(history.limit - 5) }
                .disabled(history.limit <= History.limitRange.lowerBound)
            Text("\(history.limit)", weight: .medium, hasTabularNumbers: true)
                .frame(minWidth: 26)
            IconButton(icon: .plus, label: "More") { setLimit(history.limit + 5) }
                .disabled(history.limit >= History.limitRange.upperBound)
        }
    }

    private func setLimit(_ value: Int) {
        history.setLimit(value)
        UserDefaults.standard.set(history.limit, forKey: "limit")
    }
}

/// A permission Clip lacks, what it costs, and the button to grant it.
/// The button sits under the Astryx banner, not in it: the banner reads as one
/// element to VoiceOver, which would hide a control inside it.
private struct PermissionBanner: View {
    let title: String
    let description: String
    let action: () -> Void
    @Environment(\.astryx) private var astryx

    var body: some View {
        VStack(alignment: .trailing, spacing: astryx.tokens.space.s1_5) {
            Banner(status: .warning, title: title, description: description)
            Astryx.Button(label: "Open Settings", variant: .secondary, size: .sm, onClick: action)
                .pointerHeight(astryx.tokens.size.elementSm)
        }
    }
}

struct ItemRow: View {
    let item: Item
    let history: History
    let hovered: Bool
    @Environment(\.astryx) private var astryx

    var body: some View {
        // A blank copy's label is empty and its placeholder goes in the leading
        // slot: Astryx draws the label in the primary color only, where the
        // placeholder would read like a copy of the word itself.
        Astryx.Item(
            label,
            density: .compact,
            labelLines: 1,
            isHighlighted: hovered,
            startContent: { leading },
            endContent: { source }
        )
        // File names keep their extension in view.
        .truncationMode(isFiles ? .middle : .tail)
        .frame(height: item.rowHeight(in: history))
        .contentShape(Rectangle())
    }

    private var label: String {
        switch item.content {
        case .text(let text):
            return Self.oneLine(text)
        case .files(let urls):
            return urls.map(\.lastPathComponent).joined(separator: ", ")
        case .data(let type, _):
            return UTType(type)?.localizedDescription ?? type
        }
    }

    /// A text of spaces and line breaks only, which has nothing to show.
    private var isBlank: Bool {
        if case .text(let text) = item.content { return Self.oneLine(text).isEmpty }
        return false
    }

    private var isFiles: Bool {
        if case .files = item.content { return true }
        return false
    }

    @ViewBuilder private var leading: some View {
        switch item.content {
        case .text(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let color = HexColor(trimmed) {
                Swatch(color: color)
            } else if isBlank {
                HStack(spacing: astryx.tokens.space.s2) {
                    Icon(.text, color: .secondary, size: .sm)
                    Text("Spaces", color: .secondary)
                }
            } else {
                Icon(Self.isLink(trimmed) ? .link : .text, color: .secondary, size: .sm)
            }
        case .files(let urls):
            Icon(urls.count > 1 ? .files : .file, color: .secondary, size: .sm)
        case .data(let type, _):
            if let thumbnail = Thumbnails.image(for: item, in: history) {
                ItemThumbnail(image: thumbnail)
            } else {
                Icon(History.isImage(type) ? .image : .data, color: .secondary, size: .sm)
            }
        }
    }

    @ViewBuilder private var source: some View {
        if let icon = AppIcons.icon(for: item.sourceApp) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
        } else {
            Icon(.appWindow, color: .secondary, size: .sm)
        }
    }

    /// A text that is one web address and nothing else.
    private static func isLink(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace), let scheme = URL(string: text)?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    /// Long texts are cut before layout: a row shows one line anyway.
    private static func oneLine(_ text: String) -> String {
        text.prefix(300)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

/// The sample Maccy shows next to an item whose whole text is a hexadecimal code.
private struct Swatch: View {
    let color: HexColor
    @Environment(\.astryx) private var astryx

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: astryx.tokens.radius.inner, style: .continuous)
        shape
            .fill(color.color)
            .overlay(shape.strokeBorder(astryx.tokens.color.border))
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}

/// An image item's preview. The row's label already names the image type.
private struct ItemThumbnail: View {
    let image: NSImage
    @Environment(\.astryx) private var astryx

    private static let bounds = CGSize(width: 96, height: 40)

    var body: some View {
        // Sized to the image itself, so the label starts right after it. A small
        // image keeps its own size rather than being blown up.
        let natural = image.size
        let scale = min(Self.bounds.width / max(natural.width, 1), Self.bounds.height / max(natural.height, 1), 1)
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: natural.width * scale, height: natural.height * scale)
            .clipShape(RoundedRectangle(cornerRadius: astryx.tokens.radius.inner, style: .continuous))
            .accessibilityHidden(true)
    }
}
