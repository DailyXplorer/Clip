import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

@main
@MainActor
final class ClipApp: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var panel: Panel?
    private let pasteboard = Pasteboard()
    private let permissions = Permissions()
    private let launch = LaunchAtLogin()
    private var keyMonitor: Any?
    private let history = History(
        directory: URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "com.example.Clip"),
        limit: UserDefaults.standard.object(forKey: "limit") as? Int ?? 20
    )
    private lazy var menu = MenuState(history: history)

    static func main() {
        let app = NSApplication.shared
        let delegate = ClipApp()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DMSans.register()

        let panel = Panel(content: PopupView(
            permissions: permissions,
            launch: launch,
            menu: menu,
            onPick: { [weak self] item in self?.paste(item) },
            onClear: { [weak self] in self?.clearAll() }
        ))
        panel.onClose = { [menu] in menu.reset() }
        self.panel = panel

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = Int(event.keyCode)
            let flags = event.modifierFlags
            let isRepeat = event.isARepeat
            let handled = MainActor.assumeIsolated { self?.handleKey(keyCode, flags, isRepeat: isRepeat) ?? false }
            return handled ? nil : event
        }

        pasteboard.onChange = { [weak self] capture, sourceApp in
            guard let self, let capture else { return }
            history.add(capture, sourceApp: sourceApp)
        }
        pasteboard.start()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let image = Phosphor.clipboard.nsImage {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            item.button?.image = image
        }
        item.button?.setAccessibilityLabel("Clip")
        item.button?.toolTip = "Clip"
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        statusItem = item
    }

    @objc private func togglePanel() {
        guard let panel, let button = statusItem?.button else { return }
        if panel.isVisible {
            panel.close()
        } else {
            pasteboard.check()
            permissions.refresh()
            launch.refresh()
            Thumbnails.keep(only: Set(history.items.map(\.id)))
            menu.didOpen()
            panel.show(below: button)
        }
    }
}

extension ClipApp {
    /// Closes the menu first: Clip never took focus, so ⌘V lands in the app the user was in.
    /// No ⌘V when files answered too late, or when the user pasted, deleted, cleared or copied meanwhile.
    private func paste(_ item: Item) {
        panel?.close()
        let representations = history.representations(of: item)
        history.moveToTop(item.id)
        Task {
            guard await pasteboard.write(item.content, representations: representations) else { return }
            if AXIsProcessTrusted() { Pasteboard.sendPasteShortcut() }
        }
    }

    /// Deleting an item the pasteboard still holds empties the pasteboard too, so nothing of it remains.
    /// The comparison is on content, so it still works after a relaunch, when the item's id is long gone.
    /// A file paste still waiting on its files is dropped, so it cannot bring the deleted item back.
    private func delete(_ id: UUID) {
        guard let item = history.items.first(where: { $0.id == id }) else { return }
        pasteboard.cancelPendingWrite()
        history.remove(id)
        Thumbnails.keep(only: Set(history.items.map(\.id)))
        if pasteboard.holds(item.content) { pasteboard.clear() }
    }

    /// Empties the history, its files on disk and the pasteboard in one go.
    private func clearAll() {
        history.removeAll()
        pasteboard.clear()
        Thumbnails.keep(only: [])
    }

    /// Keys the menu handles before the search field sees them. Everything else is typing.
    /// A held ⌘⌫ deletes once: each repeat would take the next row, which slides under the still pointer.
    private func handleKey(_ keyCode: Int, _ flags: NSEvent.ModifierFlags, isRepeat: Bool) -> Bool {
        guard let panel, panel.isKeyWindow else { return false }
        switch keyCode {
        case kVK_Escape:
            if menu.query.isEmpty { panel.close() } else { menu.query = "" }
            return true
        case kVK_Delete where flags.contains(.command):
            if !isRepeat, let id = menu.hovered { delete(id) }
            return true
        default:
            return false
        }
    }
}

/// The login item macOS keeps for Clip. Its state is read from `SMAppService`, never from a copy of our own.
@MainActor
@Observable
final class LaunchAtLogin {
    private(set) var status = SMAppService.mainApp.status
    private(set) var failure: String?

    var isOn: Bool { status == .enabled }

    func refresh() { status = SMAppService.mainApp.status }

    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
        refresh()
    }
}

/// A floating panel that takes the keyboard without activating Clip, so the app the user was in stays frontmost.
final class Panel: NSPanel {
    var onClose: (() -> Void)?
    /// The top edge in screen coordinates, set once shown. It can be negative on a display below the main one.
    private var top: CGFloat?

    init(content: some View) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 100),
            styleMask: [.nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.auxiliary, .stationary, .moveToActiveSpace, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true

        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = Self.roundedMask(radius: 12)

        let host = NSHostingView(rootView: content)
        host.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            host.topAnchor.constraint(equalTo: background.topAnchor),
            host.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
        contentView = background
    }

    override var canBecomeKey: Bool { true }

    override func resignKey() {
        super.resignKey()
        close()
    }

    override func close() {
        super.close()
        onClose?()
    }

    /// Keeps the top edge under the menu bar icon while SwiftUI grows or shrinks the content.
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var frame = frameRect
        if let top { frame.origin.y = top - frame.height }
        super.setFrame(frame, display: flag)
    }

    func show(below button: NSStatusBarButton) {
        guard let buttonWindow = button.window, let screen = buttonWindow.screen else { return }
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        contentView?.layoutSubtreeIfNeeded()
        let size = contentView?.fittingSize ?? frame.size
        let visible = screen.visibleFrame
        let top = anchor.minY - 4
        self.top = top
        let x = min(max(anchor.minX, visible.minX + 8), visible.maxX - size.width - 8)
        super.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: false)
        makeKeyAndOrderFront(nil)
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
