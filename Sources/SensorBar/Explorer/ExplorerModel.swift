import Combine
import Foundation
import PRTGKit

/// The sections of the main window, for each server.
enum ExplorerSection: String, CaseIterable, Identifiable {
    case alarms
    case devices
    case log

    var id: String { rawValue }

    var title: String {
        switch self {
        case .alarms: return L("Alarms", "Allarmi")
        case .devices: return L("Devices and Sensors", "Dispositivi e sensori")
        case .log: return "Log"
        }
    }

    var systemImage: String {
        switch self {
        case .alarms: return "bell.badge"
        case .devices: return "list.bullet.indent"
        case .log: return "list.bullet.rectangle"
        }
    }

    init?(argument: String) {
        switch argument.lowercased() {
        case "alarms", "allarmi": self = .alarms
        case "devices", "tree", "sensors": self = .devices
        case "log", "logs": self = .log
        default: return nil
        }
    }
}

struct SidebarItem: Hashable {
    let serverID: UUID
    let section: ExplorerSection
}

/// Data and state of the main window: the device tree and the log of each server.
///
/// The tree is loaded one level at a time, like the PRTG web interface: the probes
/// first, then the groups and devices of each probe or group when it is expanded,
/// and the sensors of a device when it is selected. Servers with tens of thousands of
/// sensors stay fast because nothing is loaded that is not on screen.
@MainActor
final class ExplorerModel: ObservableObject {
    struct TreeState {
        /// Probes, groups and devices loaded so far, by id.
        var objects: [Int: PRTGObject] = [:]
        /// Loaded children of each probe or group; key 0 holds the probes.
        var children: [Int: [Int]] = [:]
        var childrenLoadedAt: [Int: Date] = [:]
        /// Loaded sensors of each device.
        var sensors: [Int: [PRTGSensor]] = [:]
        var sensorsLoadedAt: [Int: Date] = [:]
        /// Containers (0 for the probes) and devices being loaded right now.
        var loading: Set<Int> = []
        var loadingSensors: Set<Int> = []
        var errorMessage: String?

        var probes: [PRTGObject]? { childObjects(of: PRTGTree.rootID) }
        var loadedAt: Date? { childrenLoadedAt[PRTGTree.rootID] }
        var isLoading: Bool { !loading.isEmpty || !loadingSensors.isEmpty }

        func childObjects(of id: Int) -> [PRTGObject]? {
            children[id].map { ids in ids.compactMap { objects[$0] } }
        }

        /// Ancestors of an object that are loaded, from the probe down (the object excluded).
        func path(to id: Int) -> [PRTGObject] {
            var result: [PRTGObject] = []
            var parent = objects[id]?.parentID
            var visited = Set<Int>([id])
            while let current = parent, current != PRTGTree.rootID, !visited.contains(current), let object = objects[current] {
                visited.insert(current)
                result.append(object)
                parent = object.parentID
            }
            return result.reversed()
        }

        /// Sensor counts of an object: from its loaded sensors for a device, otherwise as PRTG reports them.
        func counts(for object: PRTGObject) -> StatusCounts {
            if object.kind == .device, let sensors = sensors[object.id] {
                return StatusCounts(sensors: sensors)
            }
            return object.counts ?? StatusCounts()
        }

        /// Sensor counts of the whole server, summed over the probes.
        var totalCounts: StatusCounts? {
            guard let probes else { return nil }
            var total = StatusCounts()
            for probe in probes {
                total.add(probe.counts ?? StatusCounts())
            }
            return total
        }
    }

    struct LogState {
        var entries: [PRTGLogEntry] = []
        var range: PRTGLogRange = .sevenDays
        var loadedAt: Date?
        var errorMessage: String?
        var isLoading = false
    }

    @Published var selection: SidebarItem?
    /// Object selected in the device tree, per server.
    @Published var selectedObject: [UUID: Int] = [:]
    /// Expanded probes and groups in the device tree, per server.
    @Published var expanded: [UUID: Set<Int>] = [:]
    @Published private(set) var trees: [UUID: TreeState] = [:]
    @Published private(set) var logs: [UUID: LogState] = [:]

    let app: AppModel
    private var cancellables = Set<AnyCancellable>()

    init(app: AppModel) {
        self.app = app
        app.$servers
            .receive(on: RunLoop.main)
            .sink { [weak self] servers in self?.serversChanged(servers) }
            .store(in: &cancellables)
    }

    /// Picks a sensible selection: the requested section, the first enabled server.
    func select(section: ExplorerSection?, objectID: Int? = nil) {
        let serverID = selection?.serverID ?? app.enabledServers.first?.id ?? app.servers.first?.id
        guard let serverID else {
            selection = nil
            return
        }
        selection = SidebarItem(serverID: serverID, section: section ?? selection?.section ?? .alarms)
        if let objectID {
            selectedObject[serverID] = objectID
        }
    }

    // MARK: - Device tree

    /// Loads the groups and devices directly below a probe or group (0 loads the probes).
    func loadChildren(serverID: UUID, parentID: Int, force: Bool = false, maxAge: TimeInterval = 60) async {
        if trees[serverID]?.loading.contains(parentID) == true { return }
        if !force, let loadedAt = trees[serverID]?.childrenLoadedAt[parentID], Date().timeIntervalSince(loadedAt) < maxAge {
            return
        }
        updateTree(serverID) { $0.loading.insert(parentID) }
        guard let client = await app.apiClient(serverID: serverID) else {
            updateTree(serverID) { state in
                state.loading.remove(parentID)
                state.errorMessage = Self.missingClientMessage
            }
            return
        }
        do {
            let children = try await client.fetchChildren(of: parentID)
            updateTree(serverID) { state in
                for child in children {
                    state.objects[child.id] = child
                }
                state.children[parentID] = children.map(\.id)
                state.childrenLoadedAt[parentID] = Date()
                state.loading.remove(parentID)
                state.errorMessage = nil
            }
        } catch is CancellationError {
            updateTree(serverID) { $0.loading.remove(parentID) }
        } catch {
            appLog.error("Loading children of \(parentID, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            updateTree(serverID) { state in
                state.loading.remove(parentID)
                state.errorMessage = ErrorText.describe(error)
            }
        }
    }

    /// Loads the sensors of one device.
    func loadSensors(serverID: UUID, deviceID: Int, force: Bool = false, maxAge: TimeInterval = 30) async {
        if trees[serverID]?.loadingSensors.contains(deviceID) == true { return }
        if !force, let loadedAt = trees[serverID]?.sensorsLoadedAt[deviceID], Date().timeIntervalSince(loadedAt) < maxAge {
            return
        }
        updateTree(serverID) { $0.loadingSensors.insert(deviceID) }
        guard let client = await app.apiClient(serverID: serverID) else {
            updateTree(serverID) { state in
                state.loadingSensors.remove(deviceID)
                state.errorMessage = Self.missingClientMessage
            }
            return
        }
        do {
            let sensors = try await client.fetchSensors(statuses: [], limit: 5000, parentID: deviceID)
                .filter { $0.parentID == nil || $0.parentID == deviceID }
            updateTree(serverID) { state in
                state.sensors[deviceID] = sensors
                state.sensorsLoadedAt[deviceID] = Date()
                state.loadingSensors.remove(deviceID)
                state.errorMessage = nil
            }
        } catch is CancellationError {
            updateTree(serverID) { $0.loadingSensors.remove(deviceID) }
        } catch {
            appLog.error("Loading sensors of \(deviceID, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            updateTree(serverID) { state in
                state.loadingSensors.remove(deviceID)
                state.errorMessage = ErrorText.describe(error)
            }
        }
    }

    func isExpanded(_ id: Int, serverID: UUID) -> Bool {
        expanded[serverID]?.contains(id) == true
    }

    /// Expands or collapses a probe or group; expanding loads its children.
    func setExpanded(_ isExpanded: Bool, id: Int, serverID: UUID) {
        if isExpanded {
            expanded[serverID, default: []].insert(id)
            Task { await loadChildren(serverID: serverID, parentID: id) }
        } else {
            expanded[serverID]?.remove(id)
        }
    }

    /// Shows an object in the tree: loads it and its ancestors if needed, expands the
    /// path to it and loads what the detail view needs (its sensors or its children).
    /// A sensor selects its device instead.
    func reveal(serverID: UUID, objectID: Int) async {
        guard objectID > PRTGTree.rootID, let client = await app.apiClient(serverID: serverID) else { return }
        do {
            guard let object = try await cachedOrFetched(objectID, serverID: serverID, client: client, kinds: [.device, .group, .sensor]) else {
                return
            }
            if object.kind == .sensor {
                if let deviceID = object.parentID, selectedObject[serverID] == objectID {
                    selectedObject[serverID] = deviceID
                }
                return
            }
            // Walk up to the probe.
            var ancestors: [Int] = []
            var parent = object.parentID
            while let current = parent, current != PRTGTree.rootID, !ancestors.contains(current), ancestors.count < 32 {
                ancestors.append(current)
                parent = try await cachedOrFetched(current, serverID: serverID, client: client, kinds: [.group])?.parentID
            }
            await loadChildren(serverID: serverID, parentID: PRTGTree.rootID)
            for id in ancestors.reversed() {
                await loadChildren(serverID: serverID, parentID: id)
            }
            expanded[serverID, default: []].formUnion(ancestors)
            if object.kind == .device {
                await loadSensors(serverID: serverID, deviceID: object.id)
            } else {
                await loadChildren(serverID: serverID, parentID: object.id)
            }
        } catch is CancellationError {
            return
        } catch {
            appLog.error("Revealing \(objectID, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            updateTree(serverID) { $0.errorMessage = ErrorText.describe(error) }
        }
    }

    private func cachedOrFetched(_ id: Int, serverID: UUID, client: PRTGClient, kinds: [PRTGObjectKind]) async throws -> PRTGObject? {
        if let object = trees[serverID]?.objects[id] {
            return object
        }
        guard let object = try await client.fetchObject(id: id, kinds: kinds) else { return nil }
        if object.kind != .sensor {
            updateTree(serverID) { $0.objects[object.id] = object }
        }
        return object
    }

    /// Reloads what is on screen: the probes, every expanded probe or group whose
    /// parents are expanded too, and the selected object.
    func refreshVisible(serverID: UUID) async {
        guard let state = trees[serverID] else { return }
        let open = expanded[serverID] ?? []
        var containers = [PRTGTree.rootID]
        var queue = state.children[PRTGTree.rootID] ?? []
        while !queue.isEmpty {
            let id = queue.removeFirst()
            guard open.contains(id) else { continue }
            containers.append(id)
            queue += state.children[id] ?? []
        }
        var device: Int?
        if let selected = selectedObject[serverID], let object = state.objects[selected] {
            if object.kind == .device {
                device = selected
            } else if !containers.contains(selected) {
                containers.append(selected)
            }
        }
        await withTaskGroup(of: Void.self) { group in
            for id in containers {
                group.addTask { await self.loadChildren(serverID: serverID, parentID: id, force: true) }
            }
            if let device {
                group.addTask { await self.loadSensors(serverID: serverID, deviceID: device, force: true) }
            }
        }
    }

    /// Searches the server (not only what is loaded).
    func search(serverID: UUID, text: String) async throws -> [PRTGSearchResult] {
        guard let client = await app.apiClient(serverID: serverID) else {
            throw PRTGError.invalidURL
        }
        return try await client.search(text)
    }

    /// All probes and groups of a server, for choosing where to add a device.
    func containers(serverID: UUID) async throws -> PRTGTree {
        guard let client = await app.apiClient(serverID: serverID) else {
            throw PRTGError.invalidURL
        }
        return try await client.fetchContainers()
    }

    private static var missingClientMessage: String {
        L(
            "Missing URL or credentials. Open Settings to complete this server.",
            "URL o credenziali mancanti: completa questo server nelle Impostazioni."
        )
    }

    private func updateTree(_ id: UUID, _ change: (inout TreeState) -> Void) {
        var state = trees[id] ?? TreeState()
        change(&state)
        trees[id] = state
    }

    // MARK: - Log

    func loadLog(serverID: UUID, range: PRTGLogRange? = nil) async {
        var state = logs[serverID] ?? LogState()
        if let range {
            state.range = range
        }
        guard let client = await app.apiClient(serverID: serverID) else {
            state.errorMessage = L("This server is not configured.", "Questo server non è configurato.")
            logs[serverID] = state
            return
        }
        state.isLoading = true
        logs[serverID] = state
        let requestedRange = state.range
        do {
            let entries = try await client.fetchLog(range: requestedRange, limit: 1000)
            updateLog(serverID) { state in
                guard state.range == requestedRange else { return }
                state.entries = entries
                state.loadedAt = Date()
                state.errorMessage = nil
                state.isLoading = false
            }
        } catch is CancellationError {
            updateLog(serverID) { $0.isLoading = false }
        } catch {
            appLog.error("Log failed: \(String(describing: error), privacy: .public)")
            updateLog(serverID) { state in
                state.errorMessage = ErrorText.describe(error)
                state.isLoading = false
            }
        }
    }

    private func updateLog(_ id: UUID, _ change: (inout LogState) -> Void) {
        var state = logs[id] ?? LogState()
        change(&state)
        logs[id] = state
    }

    // MARK: - Actions

    /// Runs an action and reloads both the alarm list and what the device tree shows.
    @discardableResult
    func perform(_ action: SensorAction, objectIDs: [Int], label: String, serverID: UUID) async -> Bool {
        let succeeded = await app.perform(action, objectIDs: objectIDs, label: label, serverID: serverID)
        if succeeded, trees[serverID] != nil {
            await refreshVisible(serverID: serverID)
        }
        return succeeded
    }

    /// Adds a device by cloning an existing one (the only way the PRTG HTTP API offers),
    /// then optionally resumes it and runs auto-discovery. Returns the new device id if known.
    func addDevice(
        serverID: UUID,
        sourceID: Int,
        name: String,
        host: String,
        targetGroupID: Int,
        resume: Bool,
        discover: Bool
    ) async throws -> Int? {
        guard let client = await app.apiClient(serverID: serverID) else {
            throw PRTGError.invalidURL
        }
        let newID = try await client.cloneDevice(sourceID: sourceID, name: name, host: host, targetGroupID: targetGroupID)
        if let newID {
            if resume {
                try await client.resume(objectID: newID)
            }
            if discover {
                try await client.runAutoDiscovery(objectID: newID)
            }
            app.showToast(L("Device added: ", "Dispositivo aggiunto: ") + name)
        } else {
            app.showToast(L(
                "Device cloned. It starts paused: resume it from the tree.",
                "Dispositivo clonato. Parte in pausa: riprendilo dall'albero."
            ))
        }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        await loadChildren(serverID: serverID, parentID: targetGroupID, force: true)
        if let newID {
            selectedObject[serverID] = newID
        }
        return newID
    }

    // MARK: - Private

    private func serversChanged(_ servers: [ServerConfig]) {
        let ids = Set(servers.map(\.id))
        trees = trees.filter { ids.contains($0.key) }
        logs = logs.filter { ids.contains($0.key) }
        expanded = expanded.filter { ids.contains($0.key) }
        selectedObject = selectedObject.filter { ids.contains($0.key) }
        if let selection, !ids.contains(selection.serverID) {
            self.selection = nil
        }
        if selection == nil, let first = servers.first(where: \.isEnabled) ?? servers.first {
            selection = SidebarItem(serverID: first.id, section: .alarms)
        }
    }
}
