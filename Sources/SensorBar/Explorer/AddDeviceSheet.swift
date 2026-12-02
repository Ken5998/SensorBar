import AppKit
import PRTGKit
import SwiftUI

struct AddDeviceRequest: Identifiable {
    let id = UUID()
    /// Probe or group that receives the new device, if known.
    let target: PRTGObject?
    /// Device to copy settings and sensors from.
    let source: PRTGObject?
}

/// Adds a device by cloning an existing one with a new name and address. The PRTG HTTP
/// API has no call to create an empty device, so cloning is the documented way.
///
/// Only the list of probes and groups and the devices of the chosen group are loaded,
/// never every device of the server.
struct AddDeviceSheet: View {
    let server: ServerConfig
    let request: AddDeviceRequest

    @EnvironmentObject private var explorer: ExplorerModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var containers: [PRTGTree.Container]?
    @State private var targetGroupID: Int
    @State private var sourceID: Int?
    @State private var name = ""
    @State private var host = ""
    @State private var resumeAfterAdding = true
    @State private var discoverAfterAdding = false
    @State private var isWorking = false
    @State private var errorText: String?

    init(server: ServerConfig, request: AddDeviceRequest) {
        self.server = server
        self.request = request
        _targetGroupID = State(initialValue: request.target?.id ?? request.source?.parentID ?? 0)
        _sourceID = State(initialValue: request.source?.id)
        if let source = request.source {
            _name = State(initialValue: source.name + L(" (copy)", " (copia)"))
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedHost: String { host.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canAdd: Bool { !trimmedName.isEmpty && !trimmedHost.isEmpty && sourceID != nil && targetGroupID > 0 && !isWorking }

    private var targetObject: PRTGObject? {
        containers?.first(where: { $0.id == targetGroupID })?.object
            ?? explorer.trees[server.id]?.objects[targetGroupID]
            ?? request.target
    }

    /// Devices that can be copied: those in the chosen group, plus the device the sheet was opened from.
    private var candidates: [PRTGObject] {
        var devices = (explorer.trees[server.id]?.childObjects(of: targetGroupID) ?? []).filter { $0.kind == .device }
        if let source = request.source, !devices.contains(where: { $0.id == source.id }) {
            devices.insert(source, at: 0)
        }
        return devices
    }

    private var isLoadingCandidates: Bool {
        explorer.trees[server.id]?.loading.contains(targetGroupID) == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Add Device", "Aggiungi dispositivo"))
                    .font(.headline)
                Text(L(
                    "PRTG's API creates devices by copying an existing one: the new device gets the settings and sensors of the device you pick, with its own name and address.",
                    "L'API di PRTG crea i dispositivi copiandone uno esistente: il nuovo dispositivo prende impostazioni e sensori di quello che scegli, con nome e indirizzo propri."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Form {
                TextField(L("Name", "Nome"), text: $name, prompt: Text("srv-web-02"))
                TextField(L("IP address or DNS name", "Indirizzo IP o nome DNS"), text: $host, prompt: Text("10.0.0.20"))
                groupPicker
                sourcePicker
                Toggle(L("Start monitoring right away (copies are added paused)", "Avvia subito il monitoraggio (le copie partono in pausa)"), isOn: $resumeAfterAdding)
                Toggle(L("Run auto-discovery afterwards", "Esegui poi l'auto-discovery"), isOn: $discoverAfterAdding)
            }
            .formStyle(.grouped)

            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button(L("Add in the Web Interface…", "Aggiungi dal web…")) {
                    app.openObject(id: targetGroupID, kind: targetObject?.kind ?? .group, serverID: server.id)
                }
                .help(L("Opens the group in PRTG, where you can add an empty device", "Apre il gruppo in PRTG, dove puoi aggiungere un dispositivo vuoto"))
                .disabled(targetGroupID <= 0)
                Spacer()
                if isWorking {
                    ProgressView().controlSize(.small)
                }
                Button(L("Cancel", "Annulla")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(L("Add", "Aggiungi"), action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canAdd)
            }
        }
        .padding(20)
        .frame(width: 560)
        .task {
            await loadContainers()
        }
        .task(id: targetGroupID) {
            guard targetGroupID > 0 else { return }
            await explorer.loadChildren(serverID: server.id, parentID: targetGroupID)
            if let sourceID, candidates.contains(where: { $0.id == sourceID }) { return }
            sourceID = candidates.first?.id
        }
    }

    @ViewBuilder
    private var groupPicker: some View {
        if let containers, !containers.isEmpty {
            Picker(L("Group", "Gruppo"), selection: $targetGroupID) {
                if !containers.contains(where: { $0.id == targetGroupID }) {
                    Text(targetObject?.name ?? "—").tag(targetGroupID)
                }
                ForEach(containers) { container in
                    Text(String(repeating: "   ", count: container.depth) + container.object.name)
                        .tag(container.object.id)
                }
            }
        } else {
            LabeledContent(L("Group", "Gruppo")) {
                HStack(spacing: 6) {
                    Text(targetObject?.name ?? "—")
                    if containers == nil {
                        ProgressView().controlSize(.mini)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var sourcePicker: some View {
        let devices = candidates
        if devices.isEmpty {
            LabeledContent(L("Copy from", "Copia da")) {
                if isLoadingCandidates {
                    ProgressView().controlSize(.mini)
                } else {
                    Text(L(
                        "No device in this group. Pick another group, or use Clone… on the device to copy.",
                        "Nessun dispositivo in questo gruppo. Scegli un altro gruppo, oppure usa Clona… sul dispositivo da copiare."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            Picker(L("Copy from", "Copia da"), selection: $sourceID) {
                ForEach(devices) { device in
                    Text(device.host.isEmpty ? device.name : "\(device.name) (\(device.host))")
                        .tag(Optional(device.id))
                }
            }
        }
    }

    private func loadContainers() async {
        do {
            let tree = try await explorer.containers(serverID: server.id)
            containers = tree.containers
            if targetGroupID <= 0 {
                targetGroupID = tree.containers.first?.id ?? 0
            }
        } catch is CancellationError {
            return
        } catch {
            // The picker falls back to the group the sheet was opened from.
            containers = []
            if targetGroupID <= 0 {
                errorText = ErrorText.describe(error)
            }
        }
    }

    private func add() {
        guard canAdd, let sourceID else { return }
        isWorking = true
        errorText = nil
        let name = trimmedName
        let host = trimmedHost
        let target = targetGroupID
        let resume = resumeAfterAdding
        let discover = discoverAfterAdding
        Task { @MainActor in
            do {
                _ = try await explorer.addDevice(
                    serverID: server.id,
                    sourceID: sourceID,
                    name: name,
                    host: host,
                    targetGroupID: target,
                    resume: resume,
                    discover: discover
                )
                isWorking = false
                dismiss()
            } catch {
                isWorking = false
                errorText = ErrorText.describe(error)
            }
        }
    }
}
