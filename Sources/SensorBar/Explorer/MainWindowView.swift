import AppKit
import PRTGKit
import SwiftUI

/// The main window: servers and sections on the left, the selected section on the right.
struct MainWindowView: View {
    static let minimumSize = CGSize(width: 860, height: 520)

    @EnvironmentObject private var explorer: ExplorerModel
    @EnvironmentObject private var app: AppModel

    let openSettings: () -> Void

    init(openSettings: @escaping () -> Void) {
        self.openSettings = openSettings
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 300)
        } detail: {
            detail
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
    }

    private var sidebar: some View {
        List(selection: $explorer.selection) {
            ForEach(app.servers) { server in
                Section(server.displayName) {
                    ForEach(ExplorerSection.allCases) { section in
                        Label(section.title, systemImage: section.systemImage)
                            .badge(badge(for: section, server: server))
                            .tag(SidebarItem(serverID: server.id, section: section))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button(action: openSettings) {
                    Label(L("Settings", "Impostazioni"), systemImage: "gearshape")
                }
                .buttonStyle(.borderless)
                Spacer()
            }
            .padding(10)
        }
    }

    private func badge(for section: ExplorerSection, server: ServerConfig) -> Int {
        guard section == .alarms, server.isEnabled else { return 0 }
        return app.states[server.id]?.sensors.filter { $0.status.isAlarm }.count ?? 0
    }

    @ViewBuilder
    private var detail: some View {
        if app.servers.isEmpty {
            ContentUnavailableView {
                Label(L("No PRTG server configured", "Nessun server PRTG configurato"), systemImage: "server.rack")
            } description: {
                Text(L(
                    "Add your PRTG server with an API key, or with username and passhash.",
                    "Aggiungi il tuo server PRTG con una API key oppure con utente e passhash."
                ))
            } actions: {
                Button(L("Add Server…", "Aggiungi server…"), action: openSettings)
                    .buttonStyle(.borderedProminent)
            }
        } else if let selection = explorer.selection, let server = app.server(selection.serverID) {
            if !server.isEnabled {
                ContentUnavailableView {
                    Label(L("Server disabled", "Server disattivato"), systemImage: "pause.circle")
                } description: {
                    Text(L("Enable it in Settings to see its sensors.", "Attivalo nelle Impostazioni per vederne i sensori."))
                } actions: {
                    Button(L("Open Settings", "Apri Impostazioni"), action: openSettings)
                }
            } else {
                switch selection.section {
                case .alarms:
                    AlarmsView(server: server)
                        .id(server.id)
                case .devices:
                    DevicesView(server: server)
                        .id(server.id)
                case .log:
                    LogView(server: server)
                        .id(server.id)
                }
            }
        } else {
            ContentUnavailableView(L("Select a section", "Seleziona una sezione"), systemImage: "sidebar.left")
        }
    }
}

/// Hosts the main window. Opening it gives SensorBar a Dock icon until it closes again.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    let explorer: ExplorerModel
    private let app: AppModel
    private let openSettings: () -> Void
    private var window: NSWindow?

    /// Called after the window closed.
    var onClose: (() -> Void)?

    private static let autosaveName = "SensorBarMainWindow"

    init(app: AppModel, openSettings: @escaping () -> Void) {
        self.app = app
        self.openSettings = openSettings
        self.explorer = ExplorerModel(app: app)
        super.init()
    }

    var isVisible: Bool {
        window?.isVisible == true
    }

    func show(section: ExplorerSection? = nil, objectID: Int? = nil) {
        if section != nil || objectID != nil || explorer.selection == nil {
            explorer.select(section: section, objectID: objectID)
        }
        if window == nil {
            let view = MainWindowView(openSettings: openSettings)
                .environmentObject(app)
                .environmentObject(app.prefs)
                .environmentObject(explorer)
            let controller = NSHostingController(rootView: view)
            // Respect the window's own size instead of resizing it to the SwiftUI content.
            controller.sizingOptions = [.minSize]
            let window = NSWindow(contentViewController: controller)
            window.title = "SensorBar"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.minSize = MainWindowView.minimumSize
            window.tabbingMode = .disallowed
            if !window.setFrameUsingName(Self.autosaveName) {
                window.setContentSize(Self.defaultSize(for: NSScreen.main))
                window.center()
            }
            window.setFrameAutosaveName(Self.autosaveName)
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.onClose?()
        }
    }

    private static func defaultSize(for screen: NSScreen?) -> NSSize {
        let visible = screen?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        return NSSize(
            width: max(MainWindowView.minimumSize.width, min(1200, visible.width - 60)),
            height: max(MainWindowView.minimumSize.height, min(780, visible.height - 60))
        )
    }
}
