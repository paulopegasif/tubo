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

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(hidesDockIcon ? .accessory : .regular)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = MenuBarController(
            openMainWindow: { [weak self] in self?.openMainWindow() },
            openSettings: { [weak self] in self?.openSettings() }
        )
        registerGlobalShortcut()
        UpdateChecker.shared.start()

        if !hidesDockIcon { openMainWindow() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openMainWindow()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let service = DownloaderService.shared
        let pending = service.pendingCount
        guard pending > 0 else { return .terminateNow }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = pending == 1
            ? service.language.t("Há um download em andamento", "A download is in progress")
            : service.language.t("Há \(pending) downloads na fila", "There are \(pending) downloads in the queue")
        alert.informativeText = pending == 1
            ? service.language.t("Se você encerrar o Tubo agora, o download será interrompido.",
                                 "If you quit Tubo now, the download will stop.")
            : service.language.t("Se você encerrar o Tubo agora, eles serão interrompidos e a fila será perdida.",
                                 "If you quit Tubo now, they will stop and the queue will be lost.")
        alert.addButton(withTitle: service.language.t("Continuar baixando", "Keep Downloading"))
        alert.addButton(withTitle: service.language.t("Encerrar", "Quit"))
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        DownloaderService.shared.cancelAll()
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
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func applyDockPolicy() {
        // A window minimized to the Dock would be hard to find once the Dock icon is gone.
        if hidesDockIcon, mainWindow?.isMiniaturized == true { mainWindow?.deminiaturize(nil) }
        NSApp.setActivationPolicy(hidesDockIcon ? .accessory : .regular)
        // Changing the policy deactivates the app, so bring Settings back to the front.
        DispatchQueue.main.async {
            if let window = self.settingsWindow, window.isVisible { self.present(window) }
        }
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
