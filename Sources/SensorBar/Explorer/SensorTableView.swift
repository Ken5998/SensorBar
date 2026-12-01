import PRTGKit
import SwiftUI

/// Sensors of a server or device in a sortable table, with actions on the selection.
struct SensorTableView: View {
    let sensors: [PRTGSensor]
    let server: ServerConfig
    let permissions: PRTGSystemStatus?
    /// Show the device and group columns (the alarm list) or not (one device).
    let showLocation: Bool
    let emptyTitle: String

    @EnvironmentObject private var explorer: ExplorerModel
    @EnvironmentObject private var app: AppModel
    @State private var selection = Set<Int>()
    @State private var sortOrder: [KeyPathComparator<PRTGSensor>] = [KeyPathComparator(\PRTGSensor.status.severityRank)]
    @State private var ackRequest: AcknowledgeRequest?
    @State private var isBusy = false

    init(sensors: [PRTGSensor], server: ServerConfig, permissions: PRTGSystemStatus?, showLocation: Bool, emptyTitle: String) {
        self.sensors = sensors
        self.server = server
        self.permissions = permissions
        self.showLocation = showLocation
        self.emptyTitle = emptyTitle
    }

    private var canAcknowledge: Bool { permissions?.canAcknowledge ?? true }
    private var canModify: Bool { permissions?.canModify ?? true }

    private var rows: [PRTGSensor] {
        sensors.sorted(by: AppModel.isOrderedBefore).sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            if sensors.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: "checkmark.circle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if showLocation {
                locationTable
            } else {
                deviceTable
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                actionBar(showsCount: true)
                    .labelStyle(.titleAndIcon)
                actionBar(showsCount: false)
                    .labelStyle(.titleAndIcon)
                actionBar(showsCount: false)
                    .labelStyle(.iconOnly)
            }
        }
        .sheet(item: $ackRequest) { request in
            AcknowledgeSheet(request: request) { message, minutes in
                run(.acknowledge(message: message, minutes: minutes), ids: Set(request.sensorIDs))
            }
        }
        .onChange(of: sensors) { _, newValue in
            let ids = Set(newValue.map(\.id))
            selection = selection.intersection(ids)
        }
    }

    // MARK: Tables

    private var locationTable: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn(L("Status", "Stato"), value: \.status.severityRank) { sensor in
                StatusLabel(status: sensor.status)
            }
            .width(min: 90, ideal: 120, max: 190)
            TableColumn(L("Sensor", "Sensore"), value: \.name) { sensor in
                Text(sensor.name).fontWeight(.medium)
            }
            .width(min: 110, ideal: 160)
            TableColumn(L("Device", "Dispositivo"), value: \.device)
                .width(min: 90, ideal: 130)
            TableColumn(L("Group", "Gruppo"), value: \.group)
                .width(min: 60, ideal: 90)
            TableColumn(L("Message", "Messaggio"), value: \.message) { sensor in
                Text(sensor.message)
                    .foregroundStyle(.secondary)
                    .help(sensor.message)
            }
            .width(min: 140, ideal: 220)
            TableColumn(L("Since", "Da"), value: \.downtimeSince)
                .width(min: 50, ideal: 70, max: 120)
            TableColumn(L("Priority", "Priorità"), value: \.priority) { sensor in
                Text(String(repeating: "★", count: sensor.priority))
                    .foregroundStyle(.secondary)
            }
            .width(min: 55, ideal: 65, max: 90)
        }
        .contextMenu(forSelectionType: Int.self) { ids in
            menuItems(for: ids)
        } primaryAction: { ids in
            openFirst(of: ids)
        }
    }

    private var deviceTable: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn(L("Status", "Stato"), value: \.status.severityRank) { sensor in
                StatusLabel(status: sensor.status)
            }
            .width(min: 90, ideal: 130, max: 190)
            TableColumn(L("Sensor", "Sensore"), value: \.name) { sensor in
                Text(sensor.name).fontWeight(.medium)
            }
            .width(min: 110, ideal: 170)
            TableColumn(L("Last value", "Ultimo valore"), value: \.lastValue)
                .width(min: 60, ideal: 90)
            TableColumn(L("Message", "Messaggio"), value: \.message) { sensor in
                Text(sensor.message)
                    .foregroundStyle(.secondary)
                    .help(sensor.message)
            }
            .width(min: 120, ideal: 200)
            TableColumn(L("Priority", "Priorità"), value: \.priority) { sensor in
                Text(String(repeating: "★", count: sensor.priority))
                    .foregroundStyle(.secondary)
            }
            .width(min: 55, ideal: 65, max: 90)
        }
        .contextMenu(forSelectionType: Int.self) { ids in
            menuItems(for: ids)
        } primaryAction: { ids in
            openFirst(of: ids)
        }
    }

    // MARK: Actions

    private func targets(_ ids: Set<Int>) -> [PRTGSensor] {
        rows.filter { ids.contains($0.id) }
    }

    @ViewBuilder
    private func menuItems(for ids: Set<Int>) -> some View {
        let selected = targets(ids)
        if !selected.isEmpty {
            if selected.count == 1, let sensor = selected.first {
                Button(L("Open in PRTG", "Apri in PRTG")) {
                    app.openObject(id: sensor.id, kind: .sensor, serverID: server.id)
                }
                Divider()
            }
            if canAcknowledge, selected.contains(where: { $0.status.isAlarm }) {
                Button(L("Acknowledge Alarm…", "Conferma allarme…")) {
                    requestAcknowledge(selected)
                }
            }
            if canModify {
                Menu(L("Pause", "Metti in pausa")) {
                    pauseButtons(for: ids)
                }
                if selected.contains(where: { $0.status.isPaused }) {
                    Button(L("Resume", "Riprendi")) {
                        run(.resume, ids: Set(selected.filter { $0.status.isPaused }.map(\.id)))
                    }
                }
                Button(L("Scan Now", "Scansiona ora")) {
                    run(.scanNow, ids: ids)
                }
            }
            Divider()
            Button(L("Copy Name", "Copia nome")) {
                Pasteboard.copy(selected.map(\.name).joined(separator: "\n"))
            }
        }
    }

    @ViewBuilder
    private func pauseButtons(for ids: Set<Int>) -> some View {
        ForEach(PauseOption.all) { option in
            Button(option.title) {
                run(.pause(message: L("Paused with SensorBar", "Messo in pausa da SensorBar"), minutes: option.minutes), ids: ids)
            }
        }
    }

    private func actionBar(showsCount: Bool) -> some View {
        let selected = targets(selection)
        let hasAlarm = selected.contains { $0.status.isAlarm }
        let hasPaused = selected.contains { $0.status.isPaused }
        return HStack(spacing: 8) {
            if showsCount {
                Text(selected.isEmpty
                    ? L("Select one or more sensors", "Seleziona uno o più sensori")
                    : L("\(selected.count) selected", "\(selected.count) selezionati"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            if isBusy {
                ProgressView().controlSize(.small)
            }
            if canAcknowledge {
                Button {
                    requestAcknowledge(selected)
                } label: {
                    Label(L("Acknowledge…", "Conferma…"), systemImage: "checkmark.seal")
                }
                .help(L("Acknowledge the selected alarms", "Conferma gli allarmi selezionati"))
                .disabled(!hasAlarm)
            }
            if canModify {
                Menu {
                    pauseButtons(for: selection)
                } label: {
                    Label(L("Pause", "Pausa"), systemImage: "pause.circle")
                }
                .fixedSize()
                .help(L("Pause the selected sensors", "Metti in pausa i sensori selezionati"))
                .disabled(selected.isEmpty)
                Button {
                    run(.resume, ids: Set(selected.filter { $0.status.isPaused }.map(\.id)))
                } label: {
                    Label(L("Resume", "Riprendi"), systemImage: "play.circle")
                }
                .help(L("Resume the selected sensors", "Riprendi i sensori selezionati"))
                .disabled(!hasPaused)
                Button {
                    run(.scanNow, ids: selection)
                } label: {
                    Label(L("Scan Now", "Scansiona"), systemImage: "arrow.triangle.2.circlepath")
                }
                .help(L("Scan the selected sensors now", "Scansiona ora i sensori selezionati"))
                .disabled(selected.isEmpty)
            }
            Button {
                openFirst(of: selection)
            } label: {
                Label(L("Open", "Apri"), systemImage: "safari")
            }
            .help(L("Open in the PRTG web interface", "Apri nell'interfaccia web di PRTG"))
            .disabled(selected.count != 1)
        }
        .controlSize(.small)
        .disabled(isBusy)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func requestAcknowledge(_ selected: [PRTGSensor]) {
        let alarms = selected.filter { $0.status.isAlarm }
        guard !alarms.isEmpty else { return }
        let title = alarms.count == 1
            ? alarms[0].name + (alarms[0].device.isEmpty ? "" : " · " + alarms[0].device)
            : L("\(alarms.count) alarms", "\(alarms.count) allarmi")
        ackRequest = AcknowledgeRequest(sensorIDs: alarms.map(\.id), title: title)
    }

    private func openFirst(of ids: Set<Int>) {
        guard let sensor = targets(ids).first else { return }
        app.openObject(id: sensor.id, kind: .sensor, serverID: server.id)
    }

    private func run(_ action: SensorAction, ids: Set<Int>) {
        let selected = targets(ids)
        guard !selected.isEmpty else { return }
        let label = selected.count == 1 ? selected[0].name : L("\(selected.count) sensors", "\(selected.count) sensori")
        isBusy = true
        Task { @MainActor in
            await explorer.perform(action, objectIDs: selected.map(\.id), label: label, serverID: server.id)
            isBusy = false
        }
    }
}

// MARK: - Acknowledge sheet

struct AcknowledgeRequest: Identifiable {
    let id = UUID()
    let sensorIDs: [Int]
    let title: String
}

struct AcknowledgeSheet: View {
    let request: AcknowledgeRequest
    let onConfirm: (String, Int?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var message = ""
    @State private var minutes = 0

    init(request: AcknowledgeRequest, onConfirm: @escaping (String, Int?) -> Void) {
        self.request = request
        self.onConfirm = onConfirm
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Acknowledge Alarm", "Conferma allarme"))
                    .font(.headline)
                Text(request.title)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            TextField(L("Message (optional)", "Messaggio (facoltativo)"), text: $message)
                .textFieldStyle(.roundedBorder)
                .onSubmit(confirm)
            Picker(L("For", "Durata"), selection: $minutes) {
                Text(L("Until it recovers", "Finché non torna Up")).tag(0)
                Text("15 min").tag(15)
                Text("1 h").tag(60)
                Text("3 h").tag(180)
                Text(L("1 day", "1 giorno")).tag(1440)
            }
            .fixedSize()
            HStack {
                Spacer()
                Button(L("Cancel", "Annulla")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(L("Acknowledge", "Conferma"), action: confirm)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func confirm() {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        onConfirm(text.isEmpty ? L("Acknowledged with SensorBar", "Confermato da SensorBar") : text, minutes == 0 ? nil : minutes)
        dismiss()
    }
}
