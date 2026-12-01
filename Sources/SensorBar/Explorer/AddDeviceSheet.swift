import AppKit
import PRTGKit
import SwiftUI

struct AddDeviceRequest: Identifiable {
    let id = UUID()
    /// Group or probe that receives the new device.
    let targetGroupID: Int
    /// Device to copy settings and sensors from.
    let sourceDeviceID: Int?
}

/// Adds a device by cloning an existing one with a new name and address. The PRTG HTTP
/// API has no call to create an empty device, so cloning is the documented way.
struct AddDeviceSheet: View {
    let server: ServerConfig
    let tree: PRTGTree

    @EnvironmentObject private var explorer: ExplorerModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var targetGroupID: Int
    @State private var sourceID: Int?
    @State private var name = ""
    @State private var host = ""
    @State private var resumeAfterAdding = true
    @State private var discoverAfterAdding = false
    @State private var isWorking = false
    @State private var errorText: String?

    init(server: ServerConfig, tree: PRTGTree, request: AddDeviceRequest) {
        self.server = server
        self.tree = tree
        let containers = tree.containers
        let target = containers.contains(where: { $0.id == request.targetGroupID })
            ? request.targetGroupID
            : (containers.first?.id ?? request.targetGroupID)
        _targetGroupID = State(initialValue: target)
        let source = request.sourceDeviceID
            ?? tree.devices(under: target).first(where: { $0.id > 0 })?.id
            ?? tree.allDevices.first?.id
        _sourceID = State(initialValue: source)
        if let sourceID = request.sourceDeviceID, let device = tree.object(sourceID) {
            _name = State(initialValue: device.name + L(" (copy)", " (copia)"))
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedHost: String { host.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canAdd: Bool { !trimmedName.isEmpty && !trimmedHost.isEmpty && sourceID != nil && targetGroupID > 0 && !isWorking }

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
                Picker(L("Group", "Gruppo"), selection: $targetGroupID) {
                    ForEach(tree.containers) { container in
                        Text(String(repeating: "   ", count: container.depth) + container.object.name)
                            .tag(container.object.id)
                    }
                }
                Picker(L("Copy from", "Copia da"), selection: $sourceID) {
                    ForEach(tree.allDevices) { device in
                        Text(device.host.isEmpty ? device.name : "\(device.name) (\(device.host))")
                            .tag(Optional(device.id))
                    }
                }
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
                    app.openObject(id: targetGroupID, kind: tree.object(targetGroupID)?.kind ?? .group, serverID: server.id)
                }
                .help(L("Opens the group in PRTG, where you can add an empty device", "Apre il gruppo in PRTG, dove puoi aggiungere un dispositivo vuoto"))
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
