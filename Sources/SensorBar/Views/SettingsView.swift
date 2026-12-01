import AppKit
import PRTGKit
import SwiftUI
import UserNotifications

struct SettingsView: View {
    static let preferredSize = CGSize(width: 740, height: 520)

    var body: some View {
        TabView {
            ServersSettingsView()
                .tabItem { Label(L("Servers", "Server"), systemImage: "server.rack") }
            GeneralSettingsView()
                .tabItem { Label(L("General", "Generale"), systemImage: "gearshape") }
            NotificationSettingsView()
                .tabItem { Label(L("Notifications", "Notifiche"), systemImage: "bell") }
            AboutView()
                .tabItem { Label(L("About", "Info"), systemImage: "info.circle") }
        }
        .padding(16)
        .frame(width: Self.preferredSize.width, height: Self.preferredSize.height)
    }
}

// MARK: - Servers

struct ServersSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selection: UUID?
    @State private var confirmRemoval = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(model.servers) { server in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(dotColor(for: server))
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(server.displayName)
                                    .lineLimit(1)
                                Text(server.baseURL?.host ?? L("not configured", "non configurato"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .tag(server.id)
                    }
                }
                Divider()
                HStack(spacing: 0) {
                    Button {
                        selection = model.addServer().id
                    } label: {
                        Image(systemName: "plus").frame(width: 26, height: 22)
                    }
                    .help(L("Add a server", "Aggiungi un server"))
                    Divider().frame(height: 16)
                    Button {
                        confirmRemoval = true
                    } label: {
                        Image(systemName: "minus").frame(width: 26, height: 22)
                    }
                    .disabled(selection == nil)
                    .help(L("Remove the selected server", "Rimuovi il server selezionato"))
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 4)
            }
            .frame(width: 210)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))

            Group {
                if let id = selection, let server = model.servers.first(where: { $0.id == id }) {
                    ServerEditorView(server: server)
                        .id(server.id)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 34))
                            .foregroundStyle(.secondary)
                        Text(L("Add a PRTG server with the + button.", "Aggiungi un server PRTG con il pulsante +."))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if selection == nil {
                selection = model.servers.first?.id
            }
        }
        .confirmationDialog(
            L("Remove this server?", "Rimuovere questo server?"),
            isPresented: $confirmRemoval
        ) {
            Button(L("Remove", "Rimuovi"), role: .destructive) {
                if let id = selection {
                    model.removeServer(id: id)
                    selection = model.servers.first?.id
                }
            }
        } message: {
            Text(L("Its credentials are deleted from the Keychain.", "Le sue credenziali vengono eliminate dal Portachiavi."))
        }
    }

    private func dotColor(for server: ServerConfig) -> Color {
        guard server.isEnabled else { return .gray }
        guard let state = model.states[server.id] else { return .gray.opacity(0.5) }
        if state.errorMessage != nil { return .orange }
        if state.sensors.contains(where: { $0.status.isAlarm }) { return .red }
        if state.sensors.contains(where: { $0.status.isWarning }) { return .yellow }
        return .green
    }
}

enum AuthChoice: String, CaseIterable, Identifiable {
    case apiToken
    case passhash
    case password

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apiToken: return "API key"
        case .passhash: return L("Username and passhash", "Utente e passhash")
        case .password: return L("Username and password", "Utente e password")
        }
    }
}

private enum EditorStatus: Equatable {
    case idle
    case working(String)
    case success(String)
    case failure(String)
}

private enum EditorError: LocalizedError {
    case invalidURL
    case missingCredentials

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return L("Enter the server address, for example https://prtg.example.com.", "Inserisci l'indirizzo del server, ad esempio https://prtg.example.com.")
        case .missingCredentials:
            return L("Enter the credentials first.", "Inserisci prima le credenziali.")
        }
    }
}

struct ServerEditorView: View {
    let server: ServerConfig

    @EnvironmentObject private var model: AppModel
    @State private var name = ""
    @State private var url = ""
    @State private var auth: AuthChoice = .apiToken
    @State private var username = ""
    @State private var secret = ""
    @State private var allowsUntrusted = false
    @State private var isEnabled = true
    @State private var status: EditorStatus = .idle
    @State private var loaded = false

    init(server: ServerConfig) {
        self.server = server
    }

    private var isWorking: Bool {
        if case .working = status { return true }
        return false
    }

    private var canSubmit: Bool {
        !url.trimmingCharacters(in: .whitespaces).isEmpty
            && !secret.isEmpty
            && (auth == .apiToken || !username.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private var secretLabel: String {
        switch auth {
        case .apiToken: return "API key"
        case .passhash: return "Passhash"
        case .password: return "Password"
        }
    }

    private var authHint: String {
        switch auth {
        case .apiToken:
            return L(
                "Create it in PRTG under Setup › Account Settings › API Keys. Choose “Acknowledge access” or higher to acknowledge alarms from SensorBar.",
                "Creala in PRTG da Setup › Impostazioni account › API Keys. Scegli “Acknowledge access” o superiore per confermare gli allarmi da SensorBar."
            )
        case .passhash:
            return L(
                "Shown in PRTG under Setup › Account Settings › My Account. Also used by PRTG Hosted Monitor.",
                "Lo trovi in PRTG da Setup › Impostazioni account › Il mio account. Si usa anche con PRTG Hosted Monitor."
            )
        case .password:
            return L(
                "The password is only used once to fetch your passhash. It is never stored.",
                "La password serve solo una volta per ottenere il passhash e non viene mai salvata."
            )
        }
    }

    var body: some View {
        Form {
            Section {
                TextField(L("Name", "Nome"), text: $name, prompt: Text(L("e.g. PRTG Office", "es. PRTG Ufficio")))
                TextField(L("Server URL", "URL del server"), text: $url, prompt: Text(verbatim: "https://prtg.example.com"))
                Toggle(L("Enabled", "Attivo"), isOn: $isEnabled)
            }

            Section(L("Authentication", "Autenticazione")) {
                Picker(L("Method", "Metodo"), selection: authSelection) {
                    ForEach(AuthChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                if auth != .apiToken {
                    TextField(L("Username", "Utente"), text: $username)
                }
                SecureField(secretLabel, text: $secret)
                Text(authHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section(L("Security", "Sicurezza")) {
                Toggle(L("Accept self-signed certificates", "Accetta certificati self-signed"), isOn: $allowsUntrusted)
                Text(L(
                    "Only enable this for servers on your own network whose certificate you know.",
                    "Attivalo solo per server della tua rete di cui conosci il certificato."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section {
                HStack(alignment: .center, spacing: 8) {
                    statusView
                    Spacer()
                    Button(L("Test Connection", "Prova connessione")) {
                        Task { await testConnection() }
                    }
                    .disabled(isWorking || !canSubmit)
                    Button(L("Save", "Salva")) {
                        Task { await save() }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isWorking || !canSubmit)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: load)
    }

    /// Changing the method by hand clears the secret, which belongs to the previous method.
    private var authSelection: Binding<AuthChoice> {
        Binding(
            get: { auth },
            set: { newValue in
                if newValue != auth {
                    secret = ""
                    status = .idle
                }
                auth = newValue
            }
        )
    }

    @ViewBuilder
    private var statusView: some View {
        switch status {
        case .idle:
            EmptyView()
        case .working(let text):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(text).font(.caption)
            }
        case .success(let text):
            Label(text, systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
                .lineLimit(3)
        case .failure(let text):
            Label(text, systemImage: "xmark.octagon.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(4)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        name = server.name
        url = server.url
        username = server.username
        allowsUntrusted = server.allowsUntrustedCertificates
        isEnabled = server.isEnabled
        auth = server.authMethod == .apiToken ? .apiToken : .passhash
        Task {
            let stored = await model.storedSecret(for: server)
            if secret.isEmpty {
                secret = stored
            }
        }
    }

    /// Builds the configuration from the form. For "username and password" this fetches the passhash.
    private func resolve() async throws -> (config: ServerConfig, secret: String) {
        guard let baseURL = PRTGConnection.normalizeBaseURL(url) else { throw EditorError.invalidURL }
        var config = server
        config.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        config.url = baseURL.absoluteString
        config.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        config.allowsUntrustedCertificates = allowsUntrusted
        config.isEnabled = isEnabled

        switch auth {
        case .apiToken:
            config.authMethod = .apiToken
            return (config, secret.trimmingCharacters(in: .whitespacesAndNewlines))
        case .passhash:
            config.authMethod = .passhash
            return (config, secret.trimmingCharacters(in: .whitespacesAndNewlines))
        case .password:
            status = .working(L("Fetching passhash…", "Recupero del passhash…"))
            let passhash = try await PRTGClient.fetchPasshash(
                baseURL: baseURL,
                username: config.username,
                password: secret,
                allowsUntrustedCertificates: allowsUntrusted
            )
            config.authMethod = .passhash
            // Switch the form to the passhash so the password does not linger.
            auth = .passhash
            secret = passhash
            return (config, passhash)
        }
    }

    private func testConnection() async {
        status = .working(L("Connecting…", "Connessione in corso…"))
        do {
            let resolved = try await resolve()
            guard let connection = resolved.config.connection(secret: resolved.secret) else {
                throw EditorError.missingCredentials
            }
            let client = PRTGClient(connection: connection)
            defer { client.invalidate() }
            let sensors = try await client.fetchSensors()
            let info = try? await client.fetchSystemStatus()

            let alarms = sensors.filter { $0.status.isAlarm }.count
            let warnings = sensors.filter { $0.status.isWarning }.count
            var text = L("Connected", "Connesso")
            if let version = info?.version {
                text += " · PRTG \(version)"
            }
            text += " · \(alarms) down, \(warnings) warning"
            if info?.isReadOnlyUser == true {
                text += " · " + L("read-only user", "utente in sola lettura")
            }
            status = .success(text)
        } catch {
            status = .failure(ErrorText.describe(error))
        }
    }

    private func save() async {
        status = .working(L("Saving…", "Salvataggio…"))
        do {
            let resolved = try await resolve()
            guard resolved.config.connection(secret: resolved.secret) != nil else {
                throw EditorError.missingCredentials
            }
            try model.saveServer(resolved.config, secret: resolved.secret)
            status = .success(L("Saved", "Salvato"))
        } catch {
            status = .failure(ErrorText.describe(error))
        }
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @EnvironmentObject private var prefs: Preferences
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Picker(L("Refresh every", "Aggiorna ogni"), selection: $prefs.refreshInterval) {
                    Text("30 s").tag(30.0)
                    Text("1 min").tag(60.0)
                    Text("2 min").tag(120.0)
                    Text("5 min").tag(300.0)
                    Text("10 min").tag(600.0)
                }
                Toggle(L("Launch at login", "Avvia al login"), isOn: $launchAtLogin)
                if let loginError {
                    Text(loginError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            Section(L("Menu bar", "Barra dei menu")) {
                Toggle(L("Show the number of warnings", "Mostra il numero di warning"), isOn: $prefs.showWarningsInMenuBar)
                Toggle(L("Show the number of unusual sensors", "Mostra il numero di sensori insoliti"), isOn: $prefs.showUnusualInMenuBar)
                Text(L("Down sensors are always counted, in red.", "I sensori down sono sempre contati, in rosso."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section(L("List", "Elenco")) {
                Toggle(L("Show acknowledged alarms under “All”", "Mostra gli allarmi confermati in “Tutti”"), isOn: $prefs.showAcknowledged)
            }
        }
        .formStyle(.grouped)
        .onChange(of: launchAtLogin) { _, enabled in
            guard enabled != LoginItem.isEnabled else { return }
            do {
                try LoginItem.setEnabled(enabled)
                loginError = nil
            } catch {
                loginError = error.localizedDescription
                launchAtLogin = LoginItem.isEnabled
            }
        }
    }
}

// MARK: - Notifications

struct NotificationSettingsView: View {
    @EnvironmentObject private var prefs: Preferences
    @EnvironmentObject private var model: AppModel
    @State private var authorization: UNAuthorizationStatus?

    var body: some View {
        Form {
            Section {
                Toggle(L("Notify when a sensor goes down", "Notifica quando un sensore va down"), isOn: $prefs.notificationsEnabled)
                Toggle(L("Also notify warnings and unusual sensors", "Notifica anche warning e sensori insoliti"), isOn: $prefs.notifyWarnings)
                    .disabled(!prefs.notificationsEnabled)
                Toggle(L("Notify when an alarm clears", "Notifica quando un allarme rientra"), isOn: $prefs.notifyRecoveries)
                    .disabled(!prefs.notificationsEnabled)
                Toggle(L("Play a sound", "Riproduci un suono"), isOn: $prefs.notificationSound)
                    .disabled(!prefs.notificationsEnabled)
                Picker(L("Minimum priority", "Priorità minima"), selection: $prefs.minimumPriority) {
                    ForEach(1...5, id: \.self) { priority in
                        Text(String(repeating: "★", count: priority)).tag(priority)
                    }
                }
                .disabled(!prefs.notificationsEnabled)
            }
            Section {
                HStack {
                    Text(authorizationText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Send Test Notification", "Invia notifica di prova")) {
                        Task {
                            await model.notifier.sendTest()
                            await refreshAuthorization()
                        }
                    }
                }
                if authorization == .denied {
                    Button(L("Open Notification Settings…", "Apri le impostazioni Notifiche…")) {
                        let link = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(AppInfo.bundleIdentifier)"
                        if let url = URL(string: link) {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task { await refreshAuthorization() }
        .onChange(of: prefs.notificationsEnabled) { _, enabled in
            guard enabled else { return }
            Task {
                await model.notifier.requestAuthorization()
                await refreshAuthorization()
            }
        }
    }

    private var authorizationText: String {
        switch authorization {
        case .some(.authorized), .some(.provisional):
            return L("Notifications are allowed.", "Le notifiche sono consentite.")
        case .some(.denied):
            return L("Notifications are turned off for SensorBar in System Settings.", "Le notifiche di SensorBar sono disattivate nelle Impostazioni di Sistema.")
        case .some(.notDetermined):
            return L("macOS will ask for permission.", "macOS chiederà il permesso.")
        default:
            return ""
        }
    }

    private func refreshAuthorization() async {
        authorization = await model.notifier.authorizationStatus()
    }
}

// MARK: - About

struct AboutView: View {
    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("SensorBar")
                .font(.title.bold())
            Text(L("Version", "Versione") + " " + AppInfo.version)
                .foregroundStyle(.secondary)
            Text(L(
                "A lightweight menu bar client for PRTG Network Monitor.",
                "Un client leggero per PRTG Network Monitor nella barra dei menu."
            ))
            .multilineTextAlignment(.center)
            Link("github.com/Ken5998/SensorBar", destination: AppInfo.repositoryURL)
            Spacer()
            Text(L(
                "SensorBar is an independent project and is not affiliated with Paessler. PRTG is a trademark of Paessler.",
                "SensorBar è un progetto indipendente, non affiliato a Paessler. PRTG è un marchio di Paessler."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
