import AppKit
import SwiftUI

@main
struct SensorBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // SensorBar's windows are managed by AppDelegate (menu bar app). SwiftUI needs at
        // least one scene; the commands fill the menu bar while a window is open.
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(L("Settings…", "Impostazioni…")) {
                    AppDelegate.shared?.showSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button(L("Open SensorBar Window", "Apri finestra SensorBar")) {
                    AppDelegate.shared?.showMainWindow()
                }
                .keyboardShortcut("0", modifiers: .command)
                Button(L("Refresh Now", "Aggiorna ora")) {
                    AppDelegate.shared?.refreshNow()
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The running delegate, for menu commands.
    static weak var shared: AppDelegate?

    private var model: AppModel?
    private var statusController: StatusItemController?
    private var settingsController: SettingsWindowController?
    private var mainWindowController: MainWindowController?
    private var keyMonitor: Any?

    func applicationWillFinishLaunching(_ notification: Notification) {
        Self.shared = self
        // Menu bar only, also when launched outside the .app bundle (swift run).
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel(prefs: Preferences(), notifier: Notifier())
        self.model = model
        statusController = StatusItemController(
            model: model,
            openSettings: { [weak self] in self?.showSettings() },
            openWindow: { [weak self] in self?.showMainWindow() }
        )
        installEditingShortcuts()
        applyLaunchArguments(to: model)
        model.start()

        let arguments = ProcessInfo.processInfo.arguments
        if model.servers.isEmpty || arguments.contains("--show-settings") {
            showSettings()
        }

        // `--show-window [alarms|devices|log] [--select OBJECT-ID]` opens the main window,
        // `--show-panel` the menu bar panel. Used by the CI smoke test for screenshots.
        if let index = arguments.firstIndex(of: "--show-window") {
            let section = arguments.indices.contains(index + 1) ? ExplorerSection(argument: arguments[index + 1]) : nil
            let objectID = Self.value(after: "--select", in: arguments).flatMap(Int.init)
            showMainWindow(section: section, objectID: objectID)
        }
        if arguments.contains("--show-panel") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self.statusController?.togglePopover()
            }
        }
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    /// `--add-server URL --api-key KEY [--name NAME]` adds or updates a server (useful for scripted setups).
    private func applyLaunchArguments(to model: AppModel) {
        let arguments = ProcessInfo.processInfo.arguments
        if let url = Self.value(after: "--add-server", in: arguments), let apiKey = Self.value(after: "--api-key", in: arguments) {
            model.provisionServer(url: url, apiKey: apiKey, name: Self.value(after: "--name", in: arguments))
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Opening the app again from Finder, Spotlight or the Dock shows the main window
        // (or the settings, until a server is configured).
        if model?.servers.isEmpty ?? true {
            showSettings()
        } else {
            showMainWindow()
        }
        return false
    }

    func showSettings() {
        guard let model else { return }
        if settingsController == nil {
            let controller = SettingsWindowController(model: model)
            controller.onClose = { [weak self] in self?.updateActivationPolicy() }
            settingsController = controller
        }
        settingsController?.show()
        updateActivationPolicy()
    }

    func showMainWindow(section: ExplorerSection? = nil, objectID: Int? = nil) {
        guard let model else { return }
        if mainWindowController == nil {
            let controller = MainWindowController(app: model, openSettings: { [weak self] in self?.showSettings() })
            controller.onClose = { [weak self] in self?.updateActivationPolicy() }
            mainWindowController = controller
        }
        mainWindowController?.show(section: section, objectID: objectID)
        updateActivationPolicy()
    }

    func refreshNow() {
        guard let model else { return }
        Task { await model.refreshAll() }
    }

    /// While a window is open SensorBar shows up in the Dock and in ⌘-Tab like a regular
    /// app; with only the menu bar item it stays out of the way.
    private func updateActivationPolicy() {
        let hasWindow = (mainWindowController?.isVisible ?? false) || (settingsController?.isVisible ?? false)
        let policy: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            if hasWindow {
                NSApp.activate()
            }
        }
    }

    /// Accessory apps have no visible Edit menu, so make sure ⌘X/C/V/A/Z work in text fields
    /// (API keys are usually pasted).
    private func installEditingShortcuts() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == .command || flags == [.command, .shift],
                  let key = event.charactersIgnoringModifiers?.lowercased()
            else { return event }

            let selector: Selector?
            switch (key, flags == .command) {
            case ("x", true): selector = #selector(NSText.cut(_:))
            case ("c", true): selector = #selector(NSText.copy(_:))
            case ("v", true): selector = #selector(NSText.paste(_:))
            case ("a", true): selector = #selector(NSText.selectAll(_:))
            case ("z", true): selector = Selector(("undo:"))
            case ("z", false): selector = Selector(("redo:"))
            default: selector = nil
            }
            guard let selector else { return event }
            // Local monitors always run on the main thread.
            let handled = MainActor.assumeIsolated { () -> Bool in
                NSApp.sendAction(selector, to: nil, from: nil)
            }
            return handled ? nil : event
        }
    }
}

/// Hosts the SwiftUI settings in a regular window, so it can be brought to the front
/// reliably from a menu bar (accessory) app.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var window: NSWindow?

    /// Called after the window closed.
    var onClose: (() -> Void)?

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    var isVisible: Bool {
        window?.isVisible == true
    }

    func show() {
        if window == nil {
            let view = SettingsView()
                .environmentObject(model)
                .environmentObject(model.prefs)
            let controller = NSHostingController(rootView: view)
            controller.sizingOptions = [.minSize]
            let window = NSWindow(contentViewController: controller)
            window.title = L("SensorBar Settings", "Impostazioni di SensorBar")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.tabbingMode = .disallowed
            window.delegate = self
            self.window = window
        }
        guard let window else { return }
        if !window.isVisible {
            // The hosting controller only reports its SwiftUI size after layout, so size the
            // window explicitly before centering it; otherwise it grows past the screen edge.
            window.setContentSize(SettingsView.preferredSize)
            window.center()
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.onClose?()
        }
    }
}
