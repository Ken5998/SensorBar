import PRTGKit
import SwiftUI

/// The server's log: state changes, acknowledgements, pauses and system events.
struct LogView: View {
    let server: ServerConfig

    @EnvironmentObject private var explorer: ExplorerModel
    @EnvironmentObject private var app: AppModel
    @State private var search = ""
    @State private var onlyProblems = false
    @State private var selection = Set<Int>()

    init(server: ServerConfig) {
        self.server = server
    }

    private var rangeBinding: Binding<PRTGLogRange> {
        Binding(
            get: { explorer.logs[server.id]?.range ?? .sevenDays },
            set: { range in
                Task { await explorer.loadLog(serverID: server.id, range: range) }
            }
        )
    }

    var body: some View {
        let state = explorer.logs[server.id]
        let entries = filtered(state?.entries ?? [])
        return VStack(spacing: 0) {
            SectionHeader(title: "Log", subtitle: server.displayName) {
                Picker("", selection: rangeBinding) {
                    ForEach(PRTGLogRange.allCases) { range in
                        Text(range.title).tag(range)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Button {
                    Task { await explorer.loadLog(serverID: server.id) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help(L("Reload the log", "Ricarica il log"))
                .disabled(state?.isLoading == true)
            }
            HStack(spacing: 10) {
                Toggle(L("Only alarms and warnings", "Solo allarmi e warning"), isOn: $onlyProblems)
                    .toggleStyle(.checkbox)
                Spacer(minLength: 8)
                SearchField(prompt: L("Search the log", "Cerca nel log"), text: $search)
                    .frame(maxWidth: 260)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            Divider()
            if let message = state?.errorMessage {
                ErrorBanner(message: message) {
                    Task { await explorer.loadLog(serverID: server.id) }
                }
            }
            if state?.loadedAt == nil, state?.errorMessage == nil {
                ProgressView(L("Loading the log…", "Caricamento del log…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                ContentUnavailableView(L("No log entries", "Nessuna voce nel log"), systemImage: "list.bullet.rectangle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                table(entries)
            }
            Divider()
            StatusFooter(
                loadedAt: state?.loadedAt,
                isLoading: state?.isLoading == true,
                itemCount: L("\(entries.count) entries", "\(entries.count) voci")
            )
        }
        .task(id: server.id) {
            if explorer.logs[server.id]?.loadedAt == nil {
                await explorer.loadLog(serverID: server.id)
            }
        }
    }

    private func table(_ entries: [PRTGLogEntry]) -> some View {
        Table(entries, selection: $selection) {
            TableColumn(L("Date", "Data")) { entry in
                Text(entry.dateText)
                    .monospacedDigit()
            }
            .width(min: 110, ideal: 135, max: 180)
            TableColumn(L("Event", "Evento")) { entry in
                HStack(spacing: 6) {
                    StatusDot(status: entry.eventStatus)
                    Text(entry.event)
                        .lineLimit(1)
                }
            }
            .width(min: 80, ideal: 110, max: 200)
            TableColumn(L("Object", "Oggetto")) { entry in
                Text(entry.name)
                    .fontWeight(.medium)
            }
            .width(min: 90, ideal: 140)
            TableColumn(L("Device", "Dispositivo")) { entry in
                Text(entry.parent)
            }
            .width(min: 80, ideal: 110)
            TableColumn(L("Message", "Messaggio")) { entry in
                Text(entry.message)
                    .foregroundStyle(.secondary)
                    .help(entry.message)
            }
            .width(min: 140, ideal: 220)
        }
        .contextMenu(forSelectionType: Int.self) { ids in
            let selected = entries.filter { ids.contains($0.id) }
            if selected.count == 1, let entry = selected.first, let objectID = entry.objectID, objectID > 0 {
                Button(L("Open in PRTG", "Apri in PRTG")) {
                    app.openObject(id: objectID, kind: entry.type.lowercased() == "device" ? .device : .sensor, serverID: server.id)
                }
            }
            if !selected.isEmpty {
                Button(L("Copy", "Copia")) {
                    Pasteboard.copy(selected.map { [$0.dateText, $0.event, $0.name, $0.parent, $0.message].joined(separator: "\t") }.joined(separator: "\n"))
                }
            }
        }
    }

    private func filtered(_ entries: [PRTGLogEntry]) -> [PRTGLogEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries.filter { entry in
            if onlyProblems {
                guard let status = entry.eventStatus, status.isAlarm || status.isWarning || status == .downAcknowledged else {
                    return false
                }
            }
            guard !query.isEmpty else { return true }
            return [entry.name, entry.parent, entry.event, entry.message, entry.type]
                .contains { $0.lowercased().contains(query) }
        }
    }
}
