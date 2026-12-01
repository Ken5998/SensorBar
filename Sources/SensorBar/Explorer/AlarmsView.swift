import PRTGKit
import SwiftUI

/// Every sensor that needs attention on one server, in a table.
struct AlarmsView: View {
    let server: ServerConfig

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var prefs: Preferences
    @State private var filter: PanelFilter = .all
    @State private var search = ""

    init(server: ServerConfig) {
        self.server = server
    }

    var body: some View {
        let state = app.states[server.id]
        let sensors = state?.sensors ?? []
        let visible = filtered(sensors)
        var counts = StatusCounts()
        sensors.forEach { counts.add($0.status) }

        return VStack(spacing: 0) {
            SectionHeader(title: L("Alarms", "Allarmi"), subtitle: subtitle(state)) {
                CountsView(counts: counts)
                Button {
                    Task { await app.refresh(server) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help(L("Refresh now", "Aggiorna ora"))
                .disabled(state?.isLoading == true)
            }
            HStack(spacing: 10) {
                Picker("", selection: $filter) {
                    ForEach(PanelFilter.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 380)
                Spacer(minLength: 8)
                SearchField(prompt: L("Search sensor, device or group", "Cerca sensore, dispositivo o gruppo"), text: $search)
                    .frame(maxWidth: 260)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            Divider()
            if let message = state?.errorMessage {
                ErrorBanner(message: message) {
                    Task { await app.refresh(server) }
                }
            }
            if state?.lastUpdated == nil, state?.errorMessage == nil {
                ProgressView(L("Loading…", "Caricamento…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                SensorTableView(
                    sensors: visible,
                    server: server,
                    permissions: state?.systemStatus,
                    showLocation: true,
                    emptyTitle: sensors.isEmpty
                        ? L("All sensors are OK", "Tutti i sensori sono OK")
                        : L("No sensors match the current filter", "Nessun sensore corrisponde al filtro")
                )
            }
            Divider()
            StatusFooter(
                loadedAt: state?.lastUpdated,
                isLoading: state?.isLoading == true,
                itemCount: L("\(visible.count) of \(sensors.count) sensors", "\(visible.count) di \(sensors.count) sensori")
            )
        }
    }

    private func subtitle(_ state: ServerState?) -> String {
        var parts = [server.displayName]
        if let version = state?.systemStatus?.version {
            parts.append("PRTG \(version)")
        }
        return parts.joined(separator: " · ")
    }

    private func filtered(_ sensors: [PRTGSensor]) -> [PRTGSensor] {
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
}
