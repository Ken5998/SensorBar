import PRTGKit
import SwiftUI

/// The device tree of a server (probes, groups, devices) next to the selected object's
/// details. The tree loads one level at a time; see `ExplorerModel`.
struct DevicesView: View {
    let server: ServerConfig

    @EnvironmentObject private var explorer: ExplorerModel
    @EnvironmentObject private var app: AppModel
    @State private var search = ""
    @State private var searchResults: [PRTGSearchResult]?
    @State private var searchError: String?
    @State private var isSearching = false
    @State private var addRequest: AddDeviceRequest?
    @State private var discoveryTarget: PRTGObject?

    init(server: ServerConfig) {
        self.server = server
    }

    private var selectedID: Binding<Int?> {
        Binding(
            get: { explorer.selectedObject[server.id] },
            set: { explorer.selectedObject[server.id] = $0 }
        )
    }

    private var trimmedSearch: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let state = explorer.trees[server.id]
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                outline(state)
                    .frame(width: 260)
                Divider()
                detail(state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            StatusFooter(
                loadedAt: state?.loadedAt,
                isLoading: state?.isLoading == true || isSearching,
                itemCount: state?.totalCounts.map { L("\($0.total) sensors", "\($0.total) sensori") }
            )
        }
        .task(id: server.id) {
            await refreshLoop()
        }
        .task(id: trimmedSearch) {
            await runSearch(trimmedSearch)
        }
        .onChange(of: explorer.selectedObject[server.id]) { _, newValue in
            if let newValue {
                Task { await explorer.reveal(serverID: server.id, objectID: newValue) }
            }
        }
        .sheet(item: $addRequest) { request in
            AddDeviceSheet(server: server, request: request)
                .environmentObject(explorer)
                .environmentObject(app)
        }
        .confirmationDialog(
            L("Run auto-discovery?", "Avviare l'auto-discovery?"),
            isPresented: Binding(get: { discoveryTarget != nil }, set: { if !$0 { discoveryTarget = nil } }),
            titleVisibility: .visible,
            presenting: discoveryTarget
        ) { target in
            Button(L("Run Auto-Discovery", "Avvia auto-discovery")) {
                Task {
                    await explorer.perform(.autoDiscovery, objectIDs: [target.id], label: target.name, serverID: server.id)
                }
            }
            Button(L("Cancel", "Annulla"), role: .cancel) {}
        } message: { target in
            Text(L(
                "PRTG scans \(target.name) and adds the sensors it finds. This can take a few minutes; new sensors appear in the tree afterwards.",
                "PRTG analizza \(target.name) e aggiunge i sensori che trova. Può richiedere qualche minuto; i nuovi sensori compaiono poi nell'albero."
            ))
        }
    }

    // MARK: Outline

    @ViewBuilder
    private func outline(_ state: ExplorerModel.TreeState?) -> some View {
        VStack(spacing: 0) {
            SearchField(prompt: L("Search devices and sensors", "Cerca dispositivi e sensori"), text: $search)
                .padding(8)
            Divider()
            if trimmedSearch.count >= 2 {
                searchList
            } else if let probes = state?.probes {
                List(selection: selectedID) {
                    ForEach(probes) { probe in
                        TreeNodeRow(object: probe, serverID: server.id)
                    }
                }
                .listStyle(.sidebar)
            } else {
                Spacer()
            }
        }
    }

    @ViewBuilder
    private var searchList: some View {
        if let searchError {
            Text(searchError)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding()
            Spacer()
        } else if let results = searchResults {
            if results.isEmpty, !isSearching {
                Text(L("No matches", "Nessun risultato"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding()
                Spacer()
            } else {
                List(selection: selectedID) {
                    ForEach(results) { result in
                        SearchResultRow(result: result)
                    }
                }
                .listStyle(.sidebar)
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .padding()
            Spacer()
        }
    }

    private func runSearch(_ text: String) async {
        guard text.count >= 2 else {
            searchResults = nil
            searchError = nil
            isSearching = false
            return
        }
        // Wait for a pause in typing before asking the server.
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled else { return }
        isSearching = true
        do {
            let results = try await explorer.search(serverID: server.id, text: text)
            guard !Task.isCancelled else { return }
            searchResults = results
            searchError = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            searchResults = nil
            searchError = ErrorText.describe(error)
        }
        isSearching = false
    }

    // MARK: Detail

    @ViewBuilder
    private func detail(_ state: ExplorerModel.TreeState?) -> some View {
        if let state, let probes = state.probes {
            if let id = selectedID.wrappedValue {
                if let object = state.objects[id], object.kind != .sensor {
                    ObjectDetailView(
                        object: object,
                        path: state.path(to: id),
                        counts: state.counts(for: object),
                        sensors: state.sensors[id],
                        children: state.childObjects(of: id),
                        server: server,
                        permissions: app.states[server.id]?.systemStatus,
                        errorMessage: state.errorMessage,
                        onAddDevice: { addRequest = $0 },
                        onDiscover: { discoveryTarget = $0 },
                        onSelect: { selectedID.wrappedValue = $0 },
                        onRetry: { Task { await explorer.reveal(serverID: server.id, objectID: id) } }
                    )
                    .id(object.id)
                } else if let message = state.errorMessage {
                    errorView(message) {
                        Task { await explorer.reveal(serverID: server.id, objectID: id) }
                    }
                } else {
                    ProgressView(L("Loading…", "Caricamento…"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                overview(state, probes: probes)
            }
        } else if let message = state?.errorMessage {
            errorView(message) {
                Task { await explorer.loadChildren(serverID: server.id, parentID: PRTGTree.rootID, force: true) }
            }
        } else {
            ProgressView(L("Loading the probes…", "Caricamento delle sonde…"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func errorView(_ message: String, retry: @escaping () -> Void) -> some View {
        VStack {
            ErrorBanner(message: message, retry: retry)
            Spacer()
        }
    }

    private func overview(_ state: ExplorerModel.TreeState, probes: [PRTGObject]) -> some View {
        VStack(spacing: 0) {
            SectionHeader(title: server.displayName, subtitle: L("Select a probe, group or device", "Seleziona una sonda, un gruppo o un dispositivo")) {
                if let counts = state.totalCounts {
                    CountsView(counts: counts, showUp: true)
                }
                Button {
                    Task { await explorer.refreshVisible(serverID: server.id) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help(L("Reload", "Ricarica"))
                .disabled(state.isLoading)
            }
            Divider()
            if let message = state.errorMessage {
                ErrorBanner(message: message) {
                    Task { await explorer.refreshVisible(serverID: server.id) }
                }
            }
            ChildListView(objects: probes, onSelect: { selectedID.wrappedValue = $0 })
        }
    }

    // MARK: Loading

    private func refreshLoop() async {
        await explorer.loadChildren(serverID: server.id, parentID: PRTGTree.rootID)
        // A single probe is opened right away, like in the PRTG web interface.
        if let probes = explorer.trees[server.id]?.probes, probes.count == 1,
           explorer.expanded[server.id]?.isEmpty ?? true {
            explorer.setExpanded(true, id: probes[0].id, serverID: server.id)
        }
        if let selected = explorer.selectedObject[server.id] {
            await explorer.reveal(serverID: server.id, objectID: selected)
        }
        while !Task.isCancelled {
            let seconds = max(60, app.prefs.refreshInterval)
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if Task.isCancelled { break }
            await explorer.refreshVisible(serverID: server.id)
        }
    }
}

// MARK: - Outline rows

/// A probe, group or device in the outline. Expanding a probe or group loads its children.
struct TreeNodeRow: View {
    let object: PRTGObject
    let serverID: UUID

    @EnvironmentObject private var explorer: ExplorerModel

    var body: some View {
        let state = explorer.trees[serverID]
        let children = state?.childObjects(of: object.id)
        let isEmpty = children?.isEmpty == true
        if object.mayHaveChildren, !isEmpty {
            DisclosureGroup(isExpanded: isExpanded) {
                if let children {
                    ForEach(children) { child in
                        TreeNodeRow(object: child, serverID: serverID)
                    }
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(L("Loading…", "Caricamento…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .selectionDisabled()
                }
            } label: {
                TreeNodeLabel(object: object, counts: object.counts ?? StatusCounts())
            }
        } else {
            TreeNodeLabel(object: object, counts: state?.counts(for: object) ?? object.counts ?? StatusCounts())
        }
    }

    private var isExpanded: Binding<Bool> {
        Binding(
            get: { explorer.isExpanded(object.id, serverID: serverID) },
            set: { explorer.setExpanded($0, id: object.id, serverID: serverID) }
        )
    }
}

struct TreeNodeLabel: View {
    let object: PRTGObject
    let counts: StatusCounts

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: object.kind.systemImage)
                .foregroundStyle(object.status.isPaused ? SensorStatus.pausedByUser.color : Color.secondary)
                .frame(width: 16)
            Text(object.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(object.host.isEmpty ? object.name : "\(object.name) (\(object.host))")
            if object.status.isPaused {
                Image(systemName: "pause.circle.fill")
                    .foregroundStyle(SensorStatus.pausedByUser.color)
                    .help(L("Paused", "In pausa"))
            }
            Spacer(minLength: 4)
            if let worst = counts.worst {
                Text("\(badgeCount(for: worst))")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(worst == .warning ? Color.black : Color.white)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 18, minHeight: 15)
                    .background(Capsule().fill(worst.color))
                    .help(L("\(counts.alarms) down, \(counts.warning) warning", "\(counts.alarms) down, \(counts.warning) warning"))
            }
        }
    }
}

extension TreeNodeLabel {
    func badgeCount(for status: SensorStatus) -> Int {
        switch status {
        case .down, .downPartial: return counts.alarms
        case .warning: return counts.warning
        case .unusual: return counts.unusual
        default: return counts.acknowledged
        }
    }
}

struct SearchResultRow: View {
    let result: PRTGSearchResult

    private var detail: String {
        let object = result.object
        var parts: [String] = []
        if !result.matchingSensors.isEmpty {
            parts.append(L("Sensors: ", "Sensori: ") + result.matchingSensors.prefix(3).joined(separator: ", ")
                + (result.matchingSensors.count > 3 ? "…" : ""))
        }
        if object.kind == .device, !object.host.isEmpty, object.host != object.name {
            parts.append(object.host)
        }
        let place = object.kind == .device ? object.groupName : object.probeName
        if !place.isEmpty, place != object.name {
            parts.append(place)
        }
        return parts.isEmpty ? object.kind.title : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TreeNodeLabel(object: result.object, counts: result.object.counts ?? StatusCounts())
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.leading, 22)
        }
    }
}

// MARK: - Object details

struct ObjectDetailView: View {
    let object: PRTGObject
    /// Loaded ancestors, from the probe down.
    let path: [PRTGObject]
    let counts: StatusCounts
    /// Sensors of a device, nil while loading.
    let sensors: [PRTGSensor]?
    /// Children of a probe or group, nil while loading.
    let children: [PRTGObject]?
    let server: ServerConfig
    let permissions: PRTGSystemStatus?
    let errorMessage: String?
    let onAddDevice: (AddDeviceRequest) -> Void
    let onDiscover: (PRTGObject) -> Void
    let onSelect: (Int) -> Void
    let onRetry: () -> Void

    @EnvironmentObject private var explorer: ExplorerModel
    @EnvironmentObject private var app: AppModel
    @State private var isBusy = false

    init(
        object: PRTGObject,
        path: [PRTGObject],
        counts: StatusCounts,
        sensors: [PRTGSensor]?,
        children: [PRTGObject]?,
        server: ServerConfig,
        permissions: PRTGSystemStatus?,
        errorMessage: String?,
        onAddDevice: @escaping (AddDeviceRequest) -> Void,
        onDiscover: @escaping (PRTGObject) -> Void,
        onSelect: @escaping (Int) -> Void,
        onRetry: @escaping () -> Void
    ) {
        self.object = object
        self.path = path
        self.counts = counts
        self.sensors = sensors
        self.children = children
        self.server = server
        self.permissions = permissions
        self.errorMessage = errorMessage
        self.onAddDevice = onAddDevice
        self.onDiscover = onDiscover
        self.onSelect = onSelect
        self.onRetry = onRetry
    }

    private var isReal: Bool { object.id > 0 }
    private var canModify: Bool { isReal && (permissions?.canModify ?? true) }

    private var subtitle: String {
        var parts = [object.kind.title]
        if !object.host.isEmpty {
            parts.append(object.host)
        }
        let names = path.map(\.name)
        if !names.isEmpty {
            parts.append(names.joined(separator: " › "))
        }
        if object.status.isPaused {
            parts.append(L("Paused", "In pausa"))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            SectionHeader(title: object.name, subtitle: subtitle) {
                CountsView(counts: counts, showUp: true)
            }
            ViewThatFits(in: .horizontal) {
                actions
                    .labelStyle(.titleAndIcon)
                actions
                    .labelStyle(.iconOnly)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            if !object.message.isEmpty, object.message.lowercased() != "ok" {
                Text(object.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }
            Divider()
            if let errorMessage, object.kind == .device ? sensors == nil : children == nil {
                ErrorBanner(message: errorMessage, retry: onRetry)
                Spacer()
            } else if object.kind == .device {
                if let sensors {
                    SensorTableView(
                        sensors: sensors,
                        server: server,
                        permissions: permissions,
                        showLocation: false,
                        emptyTitle: L("This device has no sensors", "Questo dispositivo non ha sensori")
                    )
                } else {
                    ProgressView(L("Loading the sensors…", "Caricamento dei sensori…"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ChildListView(objects: children, onSelect: onSelect)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if canModify {
                Menu {
                    ForEach(PauseOption.all) { option in
                        Button(option.title) {
                            run(.pause(message: L("Paused with SensorBar", "Messo in pausa da SensorBar"), minutes: option.minutes))
                        }
                    }
                } label: {
                    Label(L("Pause", "Pausa"), systemImage: "pause.circle")
                }
                .fixedSize()
                .help(L("Pause", "Metti in pausa"))
                if object.status.isPaused {
                    Button {
                        run(.resume)
                    } label: {
                        Label(L("Resume", "Riprendi"), systemImage: "play.circle")
                    }
                    .help(L("Resume", "Riprendi"))
                }
                Button {
                    run(.scanNow)
                } label: {
                    Label(L("Scan Now", "Scansiona"), systemImage: "arrow.triangle.2.circlepath")
                }
                .help(L("Scan now", "Scansiona ora"))
                if object.kind == .device || object.kind == .group {
                    Button {
                        onDiscover(object)
                    } label: {
                        Label(L("Auto-Discovery", "Auto-discovery"), systemImage: "sparkle.magnifyingglass")
                    }
                    .help(L("Run auto-discovery", "Avvia auto-discovery"))
                }
                if object.kind.isContainer {
                    Button {
                        onAddDevice(AddDeviceRequest(target: object, source: nil))
                    } label: {
                        Label(L("Add Device…", "Aggiungi dispositivo…"), systemImage: "plus.circle")
                    }
                    .help(L("Add a device to this group", "Aggiungi un dispositivo a questo gruppo"))
                } else if object.kind == .device {
                    Button {
                        onAddDevice(AddDeviceRequest(target: path.last, source: object))
                    } label: {
                        Label(L("Clone…", "Clona…"), systemImage: "plus.square.on.square")
                    }
                    .help(L("Add a copy of this device with a new name and address", "Aggiungi una copia di questo dispositivo con nome e indirizzo nuovi"))
                }
            }
            Spacer()
            if isBusy {
                ProgressView().controlSize(.small)
            }
            if isReal {
                Button {
                    app.openObject(id: object.id, kind: object.kind, serverID: server.id)
                } label: {
                    Label(L("Open in PRTG", "Apri in PRTG"), systemImage: "safari")
                }
                .help(L("Open in the PRTG web interface", "Apri nell'interfaccia web di PRTG"))
            }
        }
        .controlSize(.small)
        .disabled(isBusy)
    }

    private func run(_ action: SensorAction) {
        isBusy = true
        Task { @MainActor in
            await explorer.perform(action, objectIDs: [object.id], label: object.name, serverID: server.id)
            isBusy = false
        }
    }
}

// MARK: - Children of a probe or group

struct ChildRow: Identifiable {
    let object: PRTGObject
    /// Position in tree order, so the table can go back to it.
    let order: Int

    var id: Int { object.id }
    var counts: StatusCounts { object.counts ?? StatusCounts() }
    var totalSensors: Int { counts.total }
    var name: String { object.name }
    var host: String { object.host }
    var severity: Int {
        if let worst = counts.worst { return worst.severityRank }
        return object.status.isPaused ? 7 : 8
    }
}

/// The groups and devices directly below a probe or group (or the probes of a server).
struct ChildListView: View {
    /// Nil while loading.
    let objects: [PRTGObject]?
    let onSelect: (Int) -> Void

    @State private var selection = Set<Int>()
    @State private var sortOrder: [KeyPathComparator<ChildRow>] = [KeyPathComparator(\ChildRow.order)]

    init(objects: [PRTGObject]?, onSelect: @escaping (Int) -> Void) {
        self.objects = objects
        self.onSelect = onSelect
    }

    private var rows: [ChildRow] {
        (objects ?? []).enumerated()
            .map { ChildRow(object: $0.element, order: $0.offset) }
            .sorted(using: sortOrder)
    }

    var body: some View {
        if objects == nil {
            ProgressView(L("Loading…", "Caricamento…"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if objects?.isEmpty == true {
            ContentUnavailableView(L("Nothing here", "Niente qui"), systemImage: "folder")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn(L("Status", "Stato"), value: \.severity) { row in
                    HStack(spacing: 6) {
                        StatusDot(status: row.counts.worst ?? (row.object.status.isPaused ? .pausedByUser : .up))
                        if row.object.status.isPaused {
                            Text(L("Paused", "In pausa"))
                        } else if let worst = row.counts.worst {
                            Text(worst.label)
                        } else {
                            Text("Up")
                        }
                    }
                }
                .width(min: 70, ideal: 110, max: 170)
                TableColumn(L("Name", "Nome"), value: \.name) { row in
                    HStack(spacing: 6) {
                        Image(systemName: row.object.kind.systemImage)
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text(row.name).fontWeight(.medium)
                    }
                }
                .width(min: 110, ideal: 200)
                TableColumn(L("Address", "Indirizzo"), value: \.host)
                    .width(min: 60, ideal: 120)
                TableColumn(L("Sensors", "Sensori"), value: \.totalSensors) { row in
                    HStack(spacing: 6) {
                        CountsView(counts: row.counts)
                        Text("\(row.counts.total)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .width(min: 70, ideal: 160)
            }
            .contextMenu(forSelectionType: Int.self) { ids in
                if let id = ids.first {
                    Button(L("Show", "Mostra")) {
                        onSelect(id)
                    }
                }
            } primaryAction: { ids in
                if let id = ids.first {
                    onSelect(id)
                }
            }
        }
    }
}
