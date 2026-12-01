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

/// A row of the device tree as shown in the outline.
struct TreeItem: Identifiable, Hashable {
    let object: PRTGObject
    let counts: StatusCounts
    let children: [TreeItem]?

    var id: Int { object.id }
}

/// Data and state of the main window: the device tree and the log of each server.
@MainActor
final class ExplorerModel: ObservableObject {
    struct TreeState {
        var tree: PRTGTree?
        var items: [TreeItem] = []
        var loadedAt: Date?
        var errorMessage: String?
        var isLoading = false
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

    func loadTree(serverID: UUID, force: Bool = false, maxAge: TimeInterval = 30) async {
        var state = trees[serverID] ?? TreeState()
        if state.isLoading { return }
        if !force, let loadedAt = state.loadedAt, Date().timeIntervalSince(loadedAt) < maxAge { return }
        guard let client = await app.apiClient(serverID: serverID) else {
            state.errorMessage = L(
                "Missing URL or credentials. Open Settings to complete this server.",
                "URL o credenziali mancanti: completa questo server nelle Impostazioni."
            )
            trees[serverID] = state
            return
        }
        state.isLoading = true
        trees[serverID] = state
        do {
            let tree = try await client.fetchTree()
            let items = Self.makeItems(tree.roots, in: tree)
            updateTree(serverID) { state in
                state.tree = tree
                state.items = items
                state.loadedAt = Date()
                state.errorMessage = nil
                state.isLoading = false
            }
            let objectCount = tree.objectsByID.count
            let sensorCount = tree.sensorsByID.count
            appLog.info("Loaded device tree: \(objectCount, privacy: .public) objects, \(sensorCount, privacy: .public) sensors")
        } catch is CancellationError {
            updateTree(serverID) { $0.isLoading = false }
        } catch {
            appLog.error("Device tree failed: \(String(describing: error), privacy: .public)")
            updateTree(serverID) { state in
                state.errorMessage = ErrorText.describe(error)
                state.isLoading = false
            }
        }
    }

    private static func makeItems(_ ids: [Int], in tree: PRTGTree) -> [TreeItem] {
        ids.compactMap { id in
            guard let object = tree.object(id) else { return nil }
            let children: [TreeItem]?
            if object.kind == .device {
                children = nil
            } else {
                let childIDs = tree.childIDs[id] ?? []
                children = childIDs.isEmpty ? [] : makeItems(childIDs, in: tree)
            }
            return TreeItem(object: object, counts: tree.counts(for: id), children: children)
        }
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

    /// Runs an action and reloads both the alarm list and the device tree.
    @discardableResult
    func perform(_ action: SensorAction, objectIDs: [Int], label: String, serverID: UUID) async -> Bool {
        let succeeded = await app.perform(action, objectIDs: objectIDs, label: label, serverID: serverID)
        if succeeded, trees[serverID]?.tree != nil {
            await loadTree(serverID: serverID, force: true)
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
        await loadTree(serverID: serverID, force: true)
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
        if let selection, !ids.contains(selection.serverID) {
            self.selection = nil
        }
        if selection == nil, let first = servers.first(where: \.isEnabled) ?? servers.first {
            selection = SidebarItem(serverID: first.id, section: .alarms)
        }
    }
}
