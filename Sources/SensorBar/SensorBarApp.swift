import AppKit
import SwiftUI

@main
struct SensorBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // SensorBar has no main window: everything lives in the status item and in
        // the settings window managed by AppDelegate. SwiftUI needs at least one scene.
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {}
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var statusController: StatusItemController?
    private var settingsController: SettingsWindowController?
    private var keyMonitor: Any?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Menu bar only, also when launched outside the .app bundle (swift run).
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel(prefs: Preferences(), notifier: Notifier())
        self.model = model
        statusController = StatusItemController(model: model, openSettings: { [weak self] in
            self?.showSettings()
        })
        installEditingShortcuts()
        applyLaunchArguments(to: model)
        model.start()

        if model.servers.isEmpty {
            showSettings()
        }

        // Used by the CI smoke test (and handy for screenshots): open the panel right away.
        if ProcessInfo.processInfo.arguments.contains("--show-panel") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self.statusController?.togglePopover()
            }
        }
    }

    /// `--add-server URL --api-key KEY [--name NAME]` adds or updates a server (useful for scripted setups).
    private func applyLaunchArguments(to model: AppModel) {
        let arguments = ProcessInfo.processInfo.arguments
        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            return arguments[index + 1]
        }
        if let url = value(after: "--add-server"), let apiKey = value(after: "--api-key") {
            model.provisionServer(url: url, apiKey: apiKey, name: value(after: "--name"))
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Opening the app again from Finder or Spotlight shows the settings.
        showSettings()
        return false
    }

    func showSettings() {
        guard let model else { return }
        if settingsController == nil {
            settingsController = SettingsWindowController(model: model)
        }
        settingsController?.show()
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
final class SettingsWindowController {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        if window == nil {
            let view = SettingsView()
                .environmentObject(model)
                .environmentObject(model.prefs)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = L("SensorBar Settings", "Impostazioni di SensorBar")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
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
}
