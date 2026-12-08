import SwiftUI
import AppKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var menuBar: MenuBarController?
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?

    // The app owns its windows directly. Never look them up through NSApp.windows:
    // that list also contains the status item's window, and restyling or hiding it
    // makes the menu bar icon disappear.
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?

    private var hidesDockIcon: Bool { UserDefaults.standard.bool(forKey: DefaultsKey.hideDockIcon) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = MenuBarController(
            openMainWindow: { [weak self] in self?.openMainWindow() },
            openSettings: { [weak self] in self?.openSettings() }
        )
        registerGlobalShortcut()

        if hidesDockIcon {
            NSApp.setActivationPolicy(.accessory)
        } else {
            openMainWindow()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openMainWindow()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let service = DownloaderService.shared
        switch service.state {
        case .downloading, .postProcessing: break
        default: return .terminateNow
        }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = service.language.t("Há um download em andamento", "A download is in progress")
        alert.informativeText = service.language.t("Se você encerrar o Tubo agora, o download será interrompido.",
                                                   "If you quit Tubo now, the download will stop.")
        alert.addButton(withTitle: service.language.t("Continuar baixando", "Keep Downloading"))
        alert.addButton(withTitle: service.language.t("Encerrar", "Quit"))
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        DownloaderService.shared.cancelCurrentOperation()
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let hotKeyHandlerRef { RemoveEventHandler(hotKeyHandlerRef) }
    }

    // MARK: - Windows

    func openMainWindow() {
        if let mainWindow { return present(mainWindow) }
        let controller = NSHostingController(
            rootView: ContentView(onOpenSettings: { [weak self] in self?.openSettings() })
        )
        controller.sceneBridgingOptions = .toolbars
        let window = makeWindow(
            controller,
            style: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            size: NSSize(width: 620, height: 600),
            autosave: "TuboMainWindow"
        )
        window.title = "Tubo"
        window.titleVisibility = .hidden
        mainWindow = window
        present(window)
    }

    func openSettings() {
        // Rebuilt after each close so the tab titles follow the chosen language.
        if settingsWindow?.isVisible != true, settingsWindow?.isMiniaturized != true {
            settingsWindow = makeWindow(
                SettingsTabs.makeController(onDockVisibilityChange: { [weak self] in self?.applyDockPolicy() }),
                style: [.titled, .closable], size: SettingsView.size, autosave: nil
            )
            settingsWindow?.toolbarStyle = .preference
        }
        if let settingsWindow { present(settingsWindow) }
    }

    private func makeWindow(
        _ controller: NSViewController, style: NSWindow.StyleMask, size: NSSize? = nil, autosave: String?
    ) -> NSWindow {
        let window = NSWindow(contentViewController: controller)
        window.styleMask = style
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.delegate = self
        if let size { window.setContentSize(size) }
        window.center()
        if let autosave { window.setFrameAutosaveName(autosave) }
        return window
    }

    private func present(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        applyDockPolicy(ignoring: closing)
    }

    /// With the Dock icon hidden, the app only shows in the Dock while a window is open.
    private func applyDockPolicy(ignoring closing: NSWindow? = nil) {
        let hasWindow = [mainWindow, settingsWindow].compactMap { $0 }
            .contains { $0 !== closing && ($0.isVisible || $0.isMiniaturized) }
        NSApp.setActivationPolicy(hidesDockIcon && !hasWindow ? .accessory : .regular)
    }

    // MARK: - Global shortcut (⌥⌘Y)

    private func registerGlobalShortcut() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in delegate.menuBar?.toggle() }
                return noErr
            },
            1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &hotKeyHandlerRef
        )
        let hotKeyID = EventHotKeyID(signature: OSType(0x5455424F), id: 1) // 'TUBO'
        RegisterEventHotKey(
            UInt32(kVK_ANSI_Y), UInt32(cmdKey | optionKey), hotKeyID,
            GetApplicationEventTarget(), 0, &hotKeyRef
        )
    }
}

@main
struct TuboApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var service = DownloaderService.shared

    var body: some Scene {
        // Windows are managed by AppDelegate; SwiftUI still requires one scene.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button(service.language == .pt ? "Ajustes…" : "Settings…") { appDelegate.openSettings() }
                        .keyboardShortcut(",")
                }
                CommandGroup(replacing: .newItem) {
                    Button(service.language == .pt ? "Abrir Tubo" : "Open Tubo") { appDelegate.openMainWindow() }
                        .keyboardShortcut("n")
                }
                CommandGroup(after: .appInfo) {
                    if let donate = ProjectLinks.donate {
                        Link(service.language.t("Apoiar o Tubo…", "Support Tubo…"), destination: donate)
                    }
                }
                CommandGroup(replacing: .help) {
                    Link(service.language.t("Tubo no GitHub", "Tubo on GitHub"), destination: ProjectLinks.repository)
                }
            }
    }
}
