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
        directory: URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "Clip"),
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
        AppFonts.register()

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
        // A template: macOS tints it for a light or dark menu bar. The drawing
        // is laid out on whole points at 18 pt, so the size must stay 18.
        if let image = NSImage(named: AppTheme.menuBarIcon) {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            item.button?.image = image
        }
        item.button?.setAccessibilityLabel("Clip")
        item.button?.toolTip = "Clip"
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        statusItem = item

        #if DEBUG
        applyCaptureArguments()
        #endif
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

#if DEBUG
extension ClipApp {
    /// Debug builds only, for `scripts/capture-menu.sh`: `--appearance light|dark` fixes the look,
    /// `--open-menu` opens the menu at launch, `--show-settings` and `--query <text>` set its state.
    private func applyCaptureArguments() {
        let arguments = CommandLine.arguments
        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        if let appearance = value(after: "--appearance") {
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        if let path = value(after: "--status-item-frame") {
            // Where the menu bar icon is, for scripts/capture-menu.sh. Its window
            // is not listed under Clip's process, so the script cannot find it
            // itself. In screencapture's points, origin at the top left of the
            // main screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
                guard let frame = statusItem?.button?.window?.frame,
                      let screenHeight = NSScreen.screens.first?.frame.height else { return }
                let rect = [frame.minX, screenHeight - frame.maxY, frame.width, frame.height]
                    .map { String(Int($0.rounded())) }.joined(separator: ",")
                try? rect.write(toFile: path, atomically: true, encoding: .utf8)
            }
        }
        guard arguments.contains("--open-menu") else { return }
        // The status item gets the window the menu anchors under some time after launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            // Launched in the background, the menu would lose the keyboard and close at once.
            panel?.closesOnResignKey = false
            togglePanel()
            menu.showsSettings = arguments.contains("--show-settings")
            if let query = value(after: "--query") { menu.query = query }
        }
    }
}
#endif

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
/// The window is clear: SwiftUI draws the menu's ground and rounded shape (`panelSurface()`).
final class Panel: NSPanel {
    var onClose: (() -> Void)?
    /// Off only while `scripts/capture-menu.sh` captures a copy of Clip launched in the background.
    var closesOnResignKey = true
    /// The window's top edge in screen coordinates, set once shown. It can be negative on a display below
    /// the main one. The menu itself sits below it by the shadow's top margin.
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
        // SwiftUI draws the shadow in the window's margins (`PanelMetrics`).
        hasShadow = false

        // The hosting view is pinned inside a plain container, so the window takes
        // the SwiftUI content's size through Auto Layout as it grows and shrinks.
        let container = NSView()
        let host = NSHostingView(rootView: content)
        host.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            host.topAnchor.constraint(equalTo: container.topAnchor),
            host.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        contentView = container
    }

    override var canBecomeKey: Bool { true }

    override func resignKey() {
        super.resignKey()
        if closesOnResignKey { close() }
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
        // The menu, not its window and shadow margins, lines up under the icon and stays on screen.
        let margins = PanelMetrics.shadowInsets
        let menuWidth = size.width - margins.leading - margins.trailing
        let top = anchor.minY - 4 + margins.top
        self.top = top
        let menuX = min(max(anchor.minX, visible.minX + 8), visible.maxX - menuWidth - 8)
        let frame = NSRect(x: menuX - margins.leading, y: top - size.height, width: size.width, height: size.height)
        super.setFrame(frame, display: false)
        makeKeyAndOrderFront(nil)
    }
}
