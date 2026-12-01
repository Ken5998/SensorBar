import PRTGKit
import SwiftUI

/// The device tree of a server (probes, groups, devices) next to the selected object's details.
struct DevicesView: View {
    let server: ServerConfig

    @EnvironmentObject private var explorer: ExplorerModel
    @EnvironmentObject private var app: AppModel
    @State private var search = ""
    @State private var expanded = Set<Int>()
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

    var body: some View {
        let state = explorer.trees[server.id]
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                outline(state)
                    .frame(width: 250)
                Divider()
                detail(state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            StatusFooter(
                loadedAt: state?.loadedAt,
                isLoading: state?.isLoading == true,
                itemCount: state?.tree.map { tree in
                    let counts = tree.totalCounts
                    return L("\(tree.allDevices.count) devices, \(counts.total) sensors", "\(tree.allDevices.count) dispositivi, \(counts.total) sensori")
                }
            )
        }
        .task(id: server.id) {
            await refreshLoop()
        }
        .onChange(of: explorer.selectedObject[server.id]) { _, newValue in
            if let newValue {
                expandPath(to: newValue)
            }
        }
        .sheet(item: $addRequest) { request in
            if let tree = explorer.trees[server.id]?.tree {
                AddDeviceSheet(server: server, tree: tree, request: request)
                    .environmentObject(explorer)
                    .environmentObject(app)
            }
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
            if let tree = state?.tree {
                List(selection: selectedID) {
                    if search.trimmingCharacters(in: .whitespaces).isEmpty {
                        ForEach(state?.items ?? []) { item in
                            TreeNodeRow(item: item, expanded: $expanded)
                        }
                    } else {
                        ForEach(searchResults(in: tree)) { object in
                            SearchResultRow(object: object, tree: tree)
                        }
                    }
                }
                .listStyle(.sidebar)
            } else {
                Spacer()
            }
        }
    }

    private func searchResults(in tree: PRTGTree) -> [PRTGObject] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return [] }
        var ids = Set<Int>()
        for object in tree.objectsByID.values where object.name.lowercased().contains(query) || object.host.lowercased().contains(query) {
            ids.insert(object.id)
        }
        for sensor in tree.sensorsByID.values where sensor.name.lowercased().contains(query) {
            if let parent = sensor.parentID, tree.object(parent) != nil {
                ids.insert(parent)
            }
        }
        return ids.compactMap(tree.object)
            .sorted { lhs, rhs in
                if lhs.kind != rhs.kind { return lhs.kind == .device }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            .prefix(300)
            .map { $0 }
    }

    // MARK: Detail

    @ViewBuilder
    private func detail(_ state: ExplorerModel.TreeState?) -> some View {
        if let tree = state?.tree {
            if let id = selectedID.wrappedValue, let object = tree.object(id) {
                ObjectDetailView(
                    object: object,
                    tree: tree,
                    server: server,
                    permissions: app.states[server.id]?.systemStatus,
                    onAddDevice: { addRequest = $0 },
                    onDiscover: { discoveryTarget = $0 },
                    onSelect: { selectedID.wrappedValue = $0 }
                )
                .id(object.id)
            } else {
                overview(tree)
            }
        } else if let message = state?.errorMessage {
            VStack {
                ErrorBanner(message: message) {
                    Task { await explorer.loadTree(serverID: server.id, force: true) }
                }
                Spacer()
            }
        } else {
            ProgressView(L("Loading the device tree…", "Caricamento dell'albero dei dispositivi…"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func overview(_ tree: PRTGTree) -> some View {
        VStack(spacing: 0) {
            SectionHeader(title: server.displayName, subtitle: L("Select a probe, group or device", "Seleziona una sonda, un gruppo o un dispositivo")) {
                CountsView(counts: tree.totalCounts, showUp: true)
                Button {
                    Task { await explorer.loadTree(serverID: server.id, force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help(L("Reload the tree", "Ricarica l'albero"))
            }
            Divider()
            if let message = explorer.trees[server.id]?.errorMessage {
                ErrorBanner(message: message) {
                    Task { await explorer.loadTree(serverID: server.id, force: true) }
                }
            }
            DeviceListView(devices: tree.allDevices, tree: tree, onSelect: { selectedID.wrappedValue = $0 })
        }
    }

    // MARK: Loading

    private func refreshLoop() async {
        await explorer.loadTree(serverID: server.id)
        if expanded.isEmpty, let tree = explorer.trees[server.id]?.tree {
            expanded = Set(tree.roots)
        }
        if let selected = explorer.selectedObject[server.id] {
            expandPath(to: selected)
        }
        while !Task.isCancelled {
            let seconds = max(30, app.prefs.refreshInterval)
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if Task.isCancelled { break }
            await explorer.loadTree(serverID: server.id, force: true)
        }
    }

    private func expandPath(to id: Int) {
        guard let tree = explorer.trees[server.id]?.tree else { return }
        for object in tree.path(to: id).dropLast() {
            expanded.insert(object.id)
        }
    }
}

// MARK: - Outline rows

struct TreeNodeRow: View {
    let item: TreeItem
    @Binding var expanded: Set<Int>

    var body: some View {
        if let children = item.children, !children.isEmpty {
            DisclosureGroup(isExpanded: isExpanded) {
                ForEach(children) { child in
                    TreeNodeRow(item: child, expanded: $expanded)
                }
            } label: {
                TreeNodeLabel(object: item.object, counts: item.counts)
            }
        } else {
            TreeNodeLabel(object: item.object, counts: item.counts)
        }
    }

    private var isExpanded: Binding<Bool> {
        Binding(
            get: { expanded.contains(item.id) },
            set: { value in
                if value {
                    expanded.insert(item.id)
                } else {
                    expanded.remove(item.id)
                }
            }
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
    let object: PRTGObject
    let tree: PRTGTree

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TreeNodeLabel(object: object, counts: tree.counts(for: object.id))
            Text(tree.path(to: object.id).dropLast().map(\.name).joined(separator: " › "))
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
    let tree: PRTGTree
    let server: ServerConfig
    let permissions: PRTGSystemStatus?
    let onAddDevice: (AddDeviceRequest) -> Void
    let onDiscover: (PRTGObject) -> Void
    let onSelect: (Int) -> Void

    @EnvironmentObject private var explorer: ExplorerModel
    @EnvironmentObject private var app: AppModel
    @State private var isBusy = false

    init(
        object: PRTGObject,
        tree: PRTGTree,
        server: ServerConfig,
        permissions: PRTGSystemStatus?,
        onAddDevice: @escaping (AddDeviceRequest) -> Void,
        onDiscover: @escaping (PRTGObject) -> Void,
        onSelect: @escaping (Int) -> Void
    ) {
        self.object = object
        self.tree = tree
        self.server = server
        self.permissions = permissions
        self.onAddDevice = onAddDevice
        self.onDiscover = onDiscover
        self.onSelect = onSelect
    }

    private var isReal: Bool { object.id > 0 }
    private var canModify: Bool { isReal && (permissions?.canModify ?? true) }

    private var subtitle: String {
        var parts = [object.kind.title]
        if !object.host.isEmpty {
            parts.append(object.host)
        }
        let path = tree.path(to: object.id).dropLast().map(\.name)
        if !path.isEmpty {
            parts.append(path.joined(separator: " › "))
        }
        if object.status.isPaused {
            parts.append(L("Paused", "In pausa"))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            SectionHeader(title: object.name, subtitle: subtitle) {
                CountsView(counts: tree.counts(for: object.id), showUp: true)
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
            if object.kind == .device {
                SensorTableView(
                    sensors: tree.sensors(ofDevice: object.id),
                    server: server,
                    permissions: permissions,
                    showLocation: false,
                    emptyTitle: L("This device has no sensors", "Questo dispositivo non ha sensori")
                )
            } else {
                DeviceListView(devices: tree.devices(under: object.id), tree: tree, onSelect: onSelect)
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
                        onAddDevice(AddDeviceRequest(targetGroupID: object.id, sourceDeviceID: nil))
                    } label: {
                        Label(L("Add Device…", "Aggiungi dispositivo…"), systemImage: "plus.circle")
                    }
                    .help(L("Add a device to this group", "Aggiungi un dispositivo a questo gruppo"))
                } else if object.kind == .device {
                    Button {
                        onAddDevice(AddDeviceRequest(targetGroupID: object.parentID ?? 0, sourceDeviceID: object.id))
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

// MARK: - Device list (for probes and groups)

struct DeviceRow: Identifiable {
    let device: PRTGObject
    let counts: StatusCounts
    let groupName: String

    var id: Int { device.id }
    var totalSensors: Int { counts.total }
    var name: String { device.name }
    var host: String { device.host }
    var severity: Int {
        if let worst = counts.worst { return worst.severityRank }
        return device.status.isPaused ? 7 : 8
    }
}

struct DeviceListView: View {
    let devices: [PRTGObject]
    let tree: PRTGTree
    let onSelect: (Int) -> Void

    @State private var selection = Set<Int>()
    @State private var sortOrder: [KeyPathComparator<DeviceRow>] = [KeyPathComparator(\DeviceRow.severity)]

    init(devices: [PRTGObject], tree: PRTGTree, onSelect: @escaping (Int) -> Void) {
        self.devices = devices
        self.tree = tree
        self.onSelect = onSelect
    }

    private var rows: [DeviceRow] {
        devices.map { device in
            DeviceRow(
                device: device,
                counts: tree.counts(for: device.id),
                groupName: device.parentID.flatMap { tree.object($0)?.name } ?? device.groupName
            )
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        .sorted(using: sortOrder)
    }

    var body: some View {
        if devices.isEmpty {
            ContentUnavailableView(L("No devices here", "Nessun dispositivo qui"), systemImage: "desktopcomputer")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn(L("Status", "Stato"), value: \.severity) { row in
                    HStack(spacing: 6) {
                        StatusDot(status: row.counts.worst ?? (row.device.status.isPaused ? .pausedByUser : .up))
                        if row.device.status.isPaused {
                            Text(L("Paused", "In pausa"))
                        } else if let worst = row.counts.worst {
                            Text(worst.label)
                        } else {
                            Text("Up")
                        }
                    }
                }
                .width(min: 70, ideal: 110, max: 170)
                TableColumn(L("Device", "Dispositivo"), value: \.name) { row in
                    Text(row.name).fontWeight(.medium)
                }
                .width(min: 90, ideal: 170)
                TableColumn(L("Address", "Indirizzo"), value: \.host)
                    .width(min: 60, ideal: 120)
                TableColumn(L("Group", "Gruppo"), value: \.groupName)
                    .width(min: 50, ideal: 100)
                TableColumn(L("Sensors", "Sensori"), value: \.totalSensors) { row in
                    HStack(spacing: 6) {
                        CountsView(counts: row.counts)
                        Text("\(row.counts.total)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .width(min: 70, ideal: 140)
            }
            .contextMenu(forSelectionType: Int.self) { ids in
                if let id = ids.first {
                    Button(L("Show Device", "Mostra dispositivo")) {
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
