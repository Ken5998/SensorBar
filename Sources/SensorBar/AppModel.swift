import AppKit
import Combine
import OSLog
import PRTGKit

let appLog = Logger(subsystem: "io.github.ken5998.sensorbar", category: "app")

struct SensorKey: Hashable {
    let serverID: UUID
    let sensorID: Int
}

/// Latest known state of one server.
struct ServerState {
    var sensors: [PRTGSensor] = []
    var systemStatus: PRTGSystemStatus?
    var lastUpdated: Date?
    var errorMessage: String?
    var isLoading = false
}

/// Totals across all enabled servers; drives the menu bar icon.
struct StatusSummary: Equatable {
    var down = 0
    var partial = 0
    var warning = 0
    var unusual = 0
    var acknowledged = 0
    var enabledServers = 0
    var failingServers = 0
    var hasLoaded = false

    var alarms: Int { down + partial }
}

enum SensorAction {
    case acknowledge(message: String, minutes: Int?)
    case pause(message: String, minutes: Int?)
    case resume
    case scanNow
    case autoDiscovery
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var servers: [ServerConfig]
    @Published private(set) var states: [UUID: ServerState] = [:]
    @Published private(set) var summary = StatusSummary()
    @Published private(set) var isRefreshing = false
    @Published private(set) var toast: String?

    let prefs: Preferences
    let notifier: Notifier

    private var clients: [UUID: PRTGClient] = [:]
    private var secrets: [UUID: String] = [:]
    private var trackers: [UUID: AlarmTracker] = [:]
    private var pollTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(prefs: Preferences, notifier: Notifier) {
        self.prefs = prefs
        self.notifier = notifier
        self.servers = ServerStore.load()

        prefs.$refreshInterval
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.restartPolling() }
            .store(in: &cancellables)

        // Refresh shortly after the Mac wakes up, once the network is back.
        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshAfterWake() }
            .store(in: &cancellables)
    }

    var lastRefresh: Date? {
        states.values.compactMap(\.lastUpdated).max()
    }

    var enabledServers: [ServerConfig] {
        servers.filter(\.isEnabled)
    }

    // MARK: - Polling

    func start() {
        let serverCount = servers.count
        appLog.info("Starting with \(serverCount, privacy: .public) configured server(s)")
        notifier.setUp()
        if prefs.notificationsEnabled {
            Task { await self.notifier.requestAuthorization() }
        }
        restartPolling()
    }

    func restartPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshAll()
                let seconds = max(15, self.prefs.refreshInterval)
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        }
    }

    func refreshIfStale(maxAge: TimeInterval = 20) {
        guard !isRefreshing else { return }
        if let lastRefresh, Date().timeIntervalSince(lastRefresh) < maxAge { return }
        Task { await self.refreshAll() }
    }

    private func refreshAfterWake() {
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            await self.refreshAll()
        }
    }

    func refreshAll() async {
        guard !isRefreshing else { return }
        let targets = enabledServers
        guard !targets.isEmpty else {
            recomputeSummary()
            return
        }
        isRefreshing = true
        await withTaskGroup(of: Void.self) { group in
            for server in targets {
                group.addTask { await self.refresh(server) }
            }
        }
        isRefreshing = false
        recomputeSummary()
    }

    func refresh(_ server: ServerConfig) async {
        guard let client = await client(for: server) else {
            appLog.error("Server \(server.displayName, privacy: .public): missing URL or credentials")
            updateState(server.id) { state in
                state.errorMessage = L(
                    "Missing URL or credentials. Open Settings to complete this server.",
                    "URL o credenziali mancanti: completa questo server nelle Impostazioni."
                )
                state.isLoading = false
            }
            recomputeSummary()
            return
        }

        updateState(server.id) { $0.isLoading = true }
        appLog.debug("Refreshing \(server.displayName, privacy: .public)")
        do {
            async let sensorsRequest = client.fetchSensors()
            async let statusRequest = client.fetchSystemStatus()
            let sensors = try await sensorsRequest
            let systemStatus = try? await statusRequest

            // The server may have been removed or edited while the request was running.
            guard let current = servers.first(where: { $0.id == server.id }), current == server else { return }

            let sorted = sensors.sorted(by: Self.isOrderedBefore)
            updateState(server.id) { state in
                state.sensors = sorted
                if let systemStatus {
                    state.systemStatus = systemStatus
                }
                state.lastUpdated = Date()
                state.errorMessage = nil
                state.isLoading = false
            }

            appLog.info("\(server.displayName, privacy: .public): \(sensors.count, privacy: .public) problem sensor(s)")
            var tracker = trackers[server.id] ?? AlarmTracker()
            let events = tracker.update(with: sensors)
            trackers[server.id] = tracker
            notifier.deliver(events, server: server, prefs: prefs)
        } catch is CancellationError {
            updateState(server.id) { $0.isLoading = false }
        } catch {
            appLog.error("\(server.displayName, privacy: .public): \(String(describing: error), privacy: .public)")
            updateState(server.id) { state in
                state.errorMessage = ErrorText.describe(error)
                state.isLoading = false
            }
        }
        recomputeSummary()
    }

    static func isOrderedBefore(_ lhs: PRTGSensor, _ rhs: PRTGSensor) -> Bool {
        if lhs.status.severityRank != rhs.status.severityRank {
            return lhs.status.severityRank < rhs.status.severityRank
        }
        if lhs.priority != rhs.priority {
            return lhs.priority > rhs.priority
        }
        let byDevice = lhs.device.localizedCaseInsensitiveCompare(rhs.device)
        if byDevice != .orderedSame {
            return byDevice == .orderedAscending
        }
        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
    }

    // MARK: - Actions

    @discardableResult
    func perform(_ action: SensorAction, on sensor: PRTGSensor, serverID: UUID) async -> Bool {
        await perform(action, objectIDs: [sensor.id], label: sensor.name, serverID: serverID)
    }

    /// Runs an action on one or more objects (sensors, devices, groups or probes) of a server,
    /// then reloads the server's problem sensors.
    @discardableResult
    func perform(_ action: SensorAction, objectIDs: [Int], label: String, serverID: UUID) async -> Bool {
        guard !objectIDs.isEmpty else { return false }
        guard let server = servers.first(where: { $0.id == serverID }), let client = await client(for: server) else {
            showToast(L("This server is not configured.", "Questo server non è configurato."))
            return false
        }
        do {
            for id in objectIDs {
                switch action {
                case .acknowledge(let message, let minutes):
                    try await client.acknowledgeAlarm(sensorID: id, message: message, durationMinutes: minutes)
                case .pause(let message, let minutes):
                    try await client.pause(objectID: id, message: message, durationMinutes: minutes)
                case .resume:
                    try await client.resume(objectID: id)
                case .scanNow:
                    try await client.scanNow(objectID: id)
                case .autoDiscovery:
                    try await client.runAutoDiscovery(objectID: id)
                }
            }
            let prefix: String
            switch action {
            case .acknowledge: prefix = L("Acknowledged: ", "Confermato: ")
            case .pause: prefix = L("Paused: ", "In pausa: ")
            case .resume: prefix = L("Resumed: ", "Ripreso: ")
            case .scanNow: prefix = L("Scan started: ", "Scansione avviata: ")
            case .autoDiscovery: prefix = L("Auto-discovery started: ", "Auto-discovery avviato: ")
            }
            showToast(prefix + label)
        } catch {
            showToast(L("Action failed: ", "Azione non riuscita: ") + ErrorText.describe(error))
            return false
        }
        // Give PRTG a moment to apply the change before reloading.
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        await refresh(server)
        return true
    }

    /// The API client of a server, if it is configured.
    func apiClient(serverID: UUID) async -> PRTGClient? {
        guard let server = servers.first(where: { $0.id == serverID }) else { return nil }
        return await client(for: server)
    }

    func server(_ id: UUID) -> ServerConfig? {
        servers.first(where: { $0.id == id })
    }

    func openObject(id: Int, kind: PRTGObjectKind, serverID: UUID) {
        guard let url = server(serverID)?.webURL(objectID: id, kind: kind) else { return }
        NSWorkspace.shared.open(url)
    }

    func open(sensor: PRTGSensor, serverID: UUID) {
        guard let server = servers.first(where: { $0.id == serverID }),
              let url = server.webURL(objectID: sensor.id)
        else { return }
        NSWorkspace.shared.open(url)
    }

    func openWebInterface(serverID: UUID) {
        guard let url = servers.first(where: { $0.id == serverID })?.webURL() else { return }
        NSWorkspace.shared.open(url)
    }

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: - Server management

    func addServer() -> ServerConfig {
        let server = ServerConfig(name: "", url: "")
        servers.append(server)
        persist()
        return server
    }

    func saveServer(_ config: ServerConfig, secret: String) throws {
        try Keychain.save(secret, account: config.keychainAccount)
        secrets[config.id] = secret
        if let index = servers.firstIndex(where: { $0.id == config.id }) {
            servers[index] = config
        } else {
            servers.append(config)
        }
        clients[config.id]?.invalidate()
        clients[config.id] = nil
        trackers[config.id] = nil
        states[config.id] = nil
        persist()
        recomputeSummary()
        if config.isEnabled {
            Task { await self.refresh(config) }
        }
    }

    func removeServer(id: UUID) {
        guard let server = servers.first(where: { $0.id == id }) else { return }
        Keychain.delete(account: server.keychainAccount)
        servers.removeAll { $0.id == id }
        clients[id]?.invalidate()
        clients[id] = nil
        secrets[id] = nil
        trackers[id] = nil
        states[id] = nil
        persist()
        recomputeSummary()
    }

    func storedSecret(for server: ServerConfig) async -> String {
        await secret(for: server) ?? ""
    }

    /// Adds or updates a server from the command line:
    /// `SensorBar --add-server https://prtg.example.com --api-key KEY [--name "PRTG"]`.
    /// Uses the same path as the settings window, so the key ends up in the Keychain.
    func provisionServer(url: String, apiKey: String, name: String?) {
        guard let baseURL = PRTGConnection.normalizeBaseURL(url), !apiKey.isEmpty else {
            appLog.error("--add-server: invalid URL or empty API key")
            return
        }
        var config = servers.first(where: { $0.baseURL == baseURL }) ?? ServerConfig(name: "", url: baseURL.absoluteString)
        if let name {
            config.name = name
        }
        config.url = baseURL.absoluteString
        config.authMethod = .apiToken
        config.isEnabled = true
        do {
            try saveServer(config, secret: apiKey)
            appLog.info("Provisioned server \(config.displayName, privacy: .public)")
        } catch {
            appLog.error("--add-server failed: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: - Private

    private func persist() {
        ServerStore.save(servers)
    }

    /// Reads the secret off the main thread: if macOS asks for Keychain access
    /// (for example after an update), the menu bar stays responsive meanwhile.
    private func secret(for server: ServerConfig) async -> String? {
        if let cached = secrets[server.id] {
            return cached
        }
        let account = server.keychainAccount
        let stored = await Task.detached(priority: .userInitiated) {
            Keychain.read(account: account)
        }.value
        if let stored {
            secrets[server.id] = stored
        }
        return stored
    }

    private func client(for server: ServerConfig) async -> PRTGClient? {
        guard let secret = await secret(for: server), let connection = server.connection(secret: secret) else {
            return nil
        }
        if let cached = clients[server.id], cached.connection == connection {
            return cached
        }
        clients[server.id]?.invalidate()
        let client = PRTGClient(connection: connection)
        clients[server.id] = client
        return client
    }

    private func updateState(_ id: UUID, _ change: (inout ServerState) -> Void) {
        var state = states[id] ?? ServerState()
        change(&state)
        states[id] = state
    }

    private func recomputeSummary() {
        var result = StatusSummary()
        let enabled = enabledServers
        result.enabledServers = enabled.count
        for server in enabled {
            guard let state = states[server.id] else { continue }
            if state.lastUpdated != nil { result.hasLoaded = true }
            if state.errorMessage != nil { result.failingServers += 1 }
            for sensor in state.sensors {
                switch sensor.status {
                case .down: result.down += 1
                case .downPartial: result.partial += 1
                case .warning: result.warning += 1
                case .unusual: result.unusual += 1
                case .downAcknowledged: result.acknowledged += 1
                default: break
                }
            }
        }
        if result != summary {
            summary = result
        }
    }
}
