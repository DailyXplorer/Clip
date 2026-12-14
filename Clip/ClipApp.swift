import AppKit
import Astryx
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
            prepareMenu()
            panel.show(below: button)
        }
    }

    /// Brings what the menu shows up to date before it opens.
    private func prepareMenu() {
        pasteboard.check()
        permissions.refresh()
        launch.refresh()
        Thumbnails.keep(only: Set(history.items.map(\.id)))
        menu.didOpen()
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
    /// `--open-menu` opens the menu at launch, out of sight, `--show-settings` and `--query <text>`
    /// set its state, `--status-item-frame <file>` writes where the menu bar icon is.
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
        // Nothing of the copy shows while the script runs: no menu bar icon, and the
        // menu opens behind the desktop picture without taking the keyboard.
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
        prepareMenu()
        menu.showsSettings = arguments.contains("--show-settings")
        if let query = value(after: "--query") { menu.query = query }
        panel?.showHidden()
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
/// The window is clear and exactly the menu's size: SwiftUI draws the menu's ground and rounded shape
/// (`panelSurface()`).
final class Panel: NSPanel {
    var onClose: (() -> Void)?
    /// The top edge in screen coordinates, set once shown. It can be negative on a display below the main one.
    private var top: CGFloat?
    /// The menu's shadow, in a child window behind the menu that lets every click through. The shadow
    /// spreads well past the menu: in the menu's own window, those margins would catch the clicks meant
    /// for the windows around it, and for the lower half of the menu bar icon, which the top margin covers.
    private let shadowWindow: NSWindow

    init(content: some View) {
        shadowWindow = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        shadowWindow.isOpaque = false
        shadowWindow.backgroundColor = .clear
        shadowWindow.hasShadow = false
        shadowWindow.ignoresMouseEvents = true
        shadowWindow.isReleasedWhenClosed = false
        shadowWindow.animationBehavior = .none
        shadowWindow.contentView = NSHostingView(rootView: PanelShadow().astryxTheme(AppTheme.astryx))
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
        // The shadow is `shadowWindow`'s.
        hasShadow = false
        shadowWindow.level = level
        shadowWindow.collectionBehavior = collectionBehavior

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
        close()
    }

    override func close() {
        removeChildWindow(shadowWindow)
        shadowWindow.orderOut(nil)
        super.close()
        onClose?()
    }

    /// Keeps the top edge under the menu bar icon while SwiftUI grows or shrinks the content,
    /// and the shadow around the menu as it does.
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var frame = frameRect
        if let top { frame.origin.y = top - frame.height }
        super.setFrame(frame, display: flag)
        let margins = PanelMetrics.shadowInsets
        shadowWindow.setFrame(
            NSRect(
                x: frame.minX - margins.leading,
                y: frame.minY - margins.bottom,
                width: frame.width + margins.leading + margins.trailing,
                height: frame.height + margins.top + margins.bottom
            ),
            display: flag
        )
    }

    func show(below button: NSStatusBarButton) {
        guard let buttonWindow = button.window, let screen = buttonWindow.screen else { return }
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        contentView?.layoutSubtreeIfNeeded()
        let size = contentView?.fittingSize ?? frame.size
        let visible = screen.visibleFrame
        top = anchor.minY - 4
        let x = min(max(anchor.minX, visible.minX + 8), visible.maxX - size.width - 8)
        setFrame(NSRect(x: x, y: 0, width: size.width, height: size.height), display: false)
        makeKeyAndOrderFront(nil)
        // A child moves and orders with the menu, always just below it.
        addChildWindow(shadowWindow, ordered: .below)
    }
}

#if DEBUG
extension Panel {
    /// For `scripts/capture-menu.sh`: the menu and its shadow on the main display but behind the
    /// desktop picture, where nobody sees them and the script still captures the menu's window
    /// (it cannot capture a window placed off every display). Ordered in without becoming key, so
    /// it never takes the keyboard, and so never closes on losing it.
    func showHidden() {
        let behindDesktop = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        level = behindDesktop
        shadowWindow.level = behindDesktop
        contentView?.layoutSubtreeIfNeeded()
        let size = contentView?.fittingSize ?? frame.size
        let visible = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame ?? .zero
        top = visible.maxY - 40
        setFrame(NSRect(x: visible.minX + 40, y: 0, width: size.width, height: size.height), display: true)
        orderFrontRegardless()
        addChildWindow(shadowWindow, ordered: .below)
    }
}
#endif
