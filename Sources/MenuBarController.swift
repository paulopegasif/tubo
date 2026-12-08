import SwiftUI
import AppKit

/// Borderless panel that can take keyboard input without activating the app.
/// Not activating keeps the current app's menus in place, so macOS never has to
/// hide status items to make room for ours, and the browser stays frontmost.
private final class MenuBarPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Owns the status item and the panel that drops down from it.
@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let panel: MenuBarPanel
    private let hosting: NSHostingController<MenuBarPopoverView>
    private var eventMonitors: [Any] = []
    private var sizeObservation: NSKeyValueObservation?
    private var lastClose: TimeInterval = 0

    init(openMainWindow: @escaping () -> Void, openSettings: @escaping () -> Void) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        panel = MenuBarPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        var close: () -> Void = {}
        hosting = NSHostingController(rootView: MenuBarPopoverView(
            onOpenMainWindow: { close(); openMainWindow() },
            onOpenSettings: { close(); openSettings() },
            onClose: { close() }
        ))
        super.init()
        close = { [weak self] in self?.close() }

        statusItem.autosaveName = "TuboStatusItem"
        if let button = statusItem.button {
            button.image = MenuBarIcon.make()
            button.imagePosition = .imageOnly
            button.toolTip = "Tubo (⌥⌘Y)"
            button.setAccessibilityLabel("Tubo")
            button.target = self
            button.action = #selector(toggle)
            button.sendAction(on: .leftMouseDown)
        }

        hosting.sizingOptions = .preferredContentSize
        panel.contentView = Self.makeSurface(containing: hosting.view)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.onCancel = { [weak self] in self?.close() }

        sizeObservation = hosting.observe(\.preferredContentSize) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.panel.isVisible else { return }
                self.positionPanel()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
    }

    /// System popover material. The mask also gives the window shadow its rounded shape.
    private static func makeSurface(containing content: NSView) -> NSView {
        let radius: CGFloat = 16
        let surface = NSVisualEffectView()
        surface.material = .popover
        surface.state = .active
        let mask = NSImage(size: NSSize(width: radius * 2 + 1, height: radius * 2 + 1), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        surface.maskImage = mask
        content.autoresizingMask = [.width, .height]
        content.frame = surface.bounds
        surface.addSubview(content)
        return surface
    }

    @objc func toggle() {
        if panel.isVisible {
            close()
        } else if ProcessInfo.processInfo.systemUptime - lastClose > 0.25 {
            // The guard stops the click that just dismissed the panel from reopening it.
            open()
        }
    }

    private func open() {
        positionPanel()
        panel.makeKeyAndOrderFront(nil)
        installMonitors()
        DownloaderService.shared.detectOpenYouTubeVideoAndFetch()
        // The button resets its own highlight after the action, so set it on the next pass.
        DispatchQueue.main.async { self.statusItem.button?.highlight(self.panel.isVisible) }
    }

    func close() {
        guard panel.isVisible else { return }
        eventMonitors.forEach(NSEvent.removeMonitor)
        eventMonitors.removeAll()
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
        lastClose = ProcessInfo.processInfo.systemUptime
    }

    private func positionPanel() {
        guard let button = statusItem.button, let buttonWindow = button.window else { return }
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }

        var size = hosting.preferredContentSize
        if size.width < 1 || size.height < 1 { size = hosting.view.fittingSize }
        let x = min(max(anchor.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let top = min(anchor.minY, visible.maxY) - 6
        panel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)
        panel.invalidateShadow()
    }

    private func installMonitors() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            if !Self.isSystemPromptVisible() { self?.close() }
        }
        // Clicks in our own main window also dismiss; menus opened from the panel don't.
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            if let self, let window = event.window, window !== self.panel, window.level == .normal {
                self.close()
            }
            return event
        }
        eventMonitors = [global, local].compactMap { $0 }
    }

    /// The first detection shows the system's Automation prompt; answering it must not dismiss the panel.
    private static func isSystemPromptVisible() -> Bool {
        guard DownloaderService.shared.isDetecting else { return false }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { $0[kCGWindowOwnerName as String] as? String == "UserNotificationCenter" }
    }

    @objc private func appActivated(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.processIdentifier != ProcessInfo.processInfo.processIdentifier,
           app?.activationPolicy == .regular {
            close()
        }
    }
}
