import PRTGKit
import SwiftUI

enum PanelFilter: String, CaseIterable, Identifiable {
    case all
    case alarms
    case warnings
    case acknowledged

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L("All", "Tutti")
        case .alarms: return "Down"
        case .warnings: return "Warning"
        case .acknowledged: return L("Acknowledged", "Confermati")
        }
    }

    func includes(_ status: SensorStatus) -> Bool {
        switch self {
        case .all: return true
        case .alarms: return status.isAlarm
        case .warnings: return status.isWarning
        case .acknowledged: return status == .downAcknowledged
        }
    }
}

/// The popover shown when clicking the menu bar icon.
struct PanelView: View {
    static let width: CGFloat = 440
    static let height: CGFloat = 560

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var prefs: Preferences
    @State private var filter: PanelFilter = .all
    @State private var search = ""
    @State private var expanded: SensorKey?

    let openSettings: () -> Void
    let openWindow: () -> Void

    init(openSettings: @escaping () -> Void, openWindow: @escaping () -> Void) {
        self.openSettings = openSettings
        self.openWindow = openWindow
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if model.servers.isEmpty {
                emptyState
            } else {
                controls
                Divider()
                sensorList
            }
            Divider()
            footer
        }
        .frame(width: Self.width, height: Self.height)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("SensorBar")
                .font(.headline)
            Spacer()
            CountPill(count: model.summary.alarms, color: SensorStatus.down.color, textColor: .white, help: "Down")
            CountPill(count: model.summary.warning, color: SensorStatus.warning.color, textColor: .black, help: "Warning")
            CountPill(count: model.summary.unusual, color: SensorStatus.unusual.color, textColor: .white, help: L("Unusual", "Insoliti"))
            Button {
                Task { await model.refreshAll() }
            } label: {
                Group {
                    if model.isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .disabled(model.isRefreshing)
            .help(L("Refresh now", "Aggiorna ora"))

            Button(action: openWindow) {
                Image(systemName: "macwindow")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .help(L("Open the SensorBar window: all sensors, devices and the log", "Apri la finestra di SensorBar: tutti i sensori, i dispositivi e il log"))

            Button(action: openSettings) {
                Image(systemName: "gearshape")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .help(L("Settings", "Impostazioni"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: Filter and search

    private var controls: some View {
        VStack(spacing: 8) {
            Picker("", selection: $filter) {
                ForEach(PanelFilter.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(L("Search sensor, device or group", "Cerca sensore, dispositivo o gruppo"), text: $search)
                    .textFieldStyle(.plain)
                if !search.isEmpty {
                    Button {
                        search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: List

    private var sensorList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                if model.enabledServers.isEmpty {
                    Text(L("All servers are disabled. Enable one in Settings.", "Tutti i server sono disattivati. Attivane uno nelle Impostazioni."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(16)
                }
                ForEach(model.enabledServers) { server in
                    Section {
                        serverContent(server)
                    } header: {
                        ServerHeaderView(server: server, state: model.states[server.id])
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func serverContent(_ server: ServerConfig) -> some View {
        let state = model.states[server.id]
        if let message = state?.errorMessage {
            ErrorBanner(message: message) {
                Task { await model.refresh(server) }
            }
        }
        if let state, state.lastUpdated != nil {
            let sensors = visibleSensors(state.sensors)
            if state.sensors.isEmpty {
                AllClearView()
            } else if sensors.isEmpty {
                Text(L("No sensors match the current filter.", "Nessun sensore corrisponde al filtro."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            } else {
                ForEach(sensors) { sensor in
                    let key = SensorKey(serverID: server.id, sensorID: sensor.id)
                    SensorRowView(
                        sensor: sensor,
                        server: server,
                        permissions: state.systemStatus,
                        isExpanded: expanded == key,
                        onToggle: {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                expanded = (expanded == key) ? nil : key
                            }
                        }
                    )
                    Divider().padding(.leading, 30)
                }
            }
        } else if state?.errorMessage == nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("Loading…", "Caricamento…"))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
    }

    private func visibleSensors(_ sensors: [PRTGSensor]) -> [PRTGSensor] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return sensors.filter { sensor in
            if filter == .all, sensor.status == .downAcknowledged, !prefs.showAcknowledged {
                return false
            }
            guard filter.includes(sensor.status) else { return false }
            guard !query.isEmpty else { return true }
            return [sensor.name, sensor.device, sensor.group, sensor.probe, sensor.message]
                .contains { $0.lowercased().contains(query) }
        }
    }

    // MARK: Empty state and footer

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "server.rack")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(L("No PRTG server configured", "Nessun server PRTG configurato"))
                .font(.headline)
            Text(L(
                "Add your PRTG server with an API key, or with username and passhash.",
                "Aggiungi il tuo server PRTG con una API key oppure con utente e passhash."
            ))
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            Button(L("Add Server…", "Aggiungi server…"), action: openSettings)
                .buttonStyle(.borderedProminent)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let toast = model.toast {
                Text(toast)
                    .font(.caption)
                    .lineLimit(2)
            } else if let last = model.lastRefresh {
                Text(L("Updated at ", "Aggiornato alle ") + last.formatted(date: .omitted, time: .standard))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("Quit", "Esci")) {
                NSApp.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

// MARK: - Small views

struct CountPill: View {
    let count: Int
    let color: Color
    let textColor: Color
    let help: String

    var body: some View {
        if count > 0 {
            Text("\(count)")
                .font(.system(size: 11, weight: .bold).monospacedDigit())
                .foregroundStyle(textColor)
                .padding(.horizontal, 6)
                .frame(minWidth: 20, minHeight: 18)
                .background(Capsule().fill(color))
                .help(help)
        }
    }
}

struct ServerHeaderView: View {
    let server: ServerConfig
    let state: ServerState?

    @EnvironmentObject private var model: AppModel

    init(server: ServerConfig, state: ServerState?) {
        self.server = server
        self.state = state
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "server.rack")
                .foregroundStyle(.secondary)
            Text(server.displayName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if let version = state?.systemStatus?.version {
                Text("PRTG \(version)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer()
            if state?.isLoading == true {
                ProgressView().controlSize(.mini)
            }
            Button {
                model.openWebInterface(serverID: server.id)
            } label: {
                Image(systemName: "arrow.up.right.square")
            }
            .buttonStyle(.borderless)
            .help(L("Open the PRTG web interface", "Apri l'interfaccia web di PRTG"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

struct ErrorBanner: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(L("Retry", "Riprova"), action: retry)
                .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

struct AllClearView: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(L("All sensors are OK", "Tutti i sensori sono OK"))
                .font(.callout)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }
}
