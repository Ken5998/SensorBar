import AppKit
import PRTGKit
import SwiftUI

/// One sensor in the panel. Click to expand details and actions.
struct SensorRowView: View {
    let sensor: PRTGSensor
    let server: ServerConfig
    let permissions: PRTGSystemStatus?
    let isExpanded: Bool
    let onToggle: () -> Void

    @EnvironmentObject private var model: AppModel
    @State private var isHovering = false
    @State private var isAcknowledging = false
    @State private var ackMessage = ""
    @State private var ackMinutes = 0
    @State private var isBusy = false

    init(sensor: PRTGSensor, server: ServerConfig, permissions: PRTGSystemStatus?, isExpanded: Bool, onToggle: @escaping () -> Void) {
        self.sensor = sensor
        self.server = server
        self.permissions = permissions
        self.isExpanded = isExpanded
        self.onToggle = onToggle
    }

    private var canAcknowledge: Bool { sensor.status.isAlarm && (permissions?.canAcknowledge ?? true) }
    private var canModify: Bool { permissions?.canModify ?? true }

    private var location: String {
        [sensor.device, sensor.group].filter { !$0.isEmpty }.joined(separator: " › ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            summary
                .contentShape(Rectangle())
                .onTapGesture(perform: onToggle)
            if isExpanded {
                details
                    .padding(.leading, 18)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isHovering || isExpanded ? Color.primary.opacity(0.06) : Color.clear)
        .onHover { isHovering = $0 }
        .contextMenu { menuItems }
        .onChange(of: isExpanded) { _, expanded in
            if !expanded {
                isAcknowledging = false
            }
        }
    }

    private var summary: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(sensor.status.color)
                .frame(width: 10, height: 10)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(sensor.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if !sensor.downtimeSince.isEmpty {
                        Text(sensor.downtimeSince)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                if !location.isEmpty {
                    Text(location)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !sensor.message.isEmpty {
                    Text(sensor.message)
                        .font(.caption)
                        .foregroundStyle(Color.primary.opacity(0.85))
                        .lineLimit(isExpanded ? 8 : 2)
                }
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                detailRow(L("Status", "Stato"), sensor.status.label)
                if !sensor.lastValue.isEmpty {
                    detailRow(L("Last value", "Ultimo valore"), sensor.lastValue)
                }
                if !sensor.lastCheck.isEmpty {
                    detailRow(L("Last check", "Ultimo controllo"), sensor.lastCheck)
                }
                if !sensor.probe.isEmpty {
                    detailRow(L("Probe", "Sonda"), sensor.probe)
                }
                detailRow(L("Priority", "Priorità"), String(repeating: "★", count: sensor.priority))
            }
            if isAcknowledging {
                acknowledgeForm
            } else {
                actionButtons
            }
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 100, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
                .lineLimit(2)
        }
        .font(.caption)
    }

    private var actionButtons: some View {
        HStack(spacing: 6) {
            Button {
                model.open(sensor: sensor, serverID: server.id)
            } label: {
                Label(L("Open", "Apri"), systemImage: "safari")
            }
            if canAcknowledge {
                Button {
                    isAcknowledging = true
                } label: {
                    Label(L("Acknowledge…", "Conferma…"), systemImage: "checkmark.seal")
                }
            }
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
                Button {
                    run(.scanNow)
                } label: {
                    Label(L("Scan Now", "Scansiona"), systemImage: "arrow.triangle.2.circlepath")
                }
            }
            if isBusy {
                ProgressView().controlSize(.small)
            }
        }
        .controlSize(.small)
        .disabled(isBusy)
    }

    private var acknowledgeForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(L("Message (optional)", "Messaggio (facoltativo)"), text: $ackMessage)
                .textFieldStyle(.roundedBorder)
                .onSubmit(acknowledge)
            HStack(spacing: 6) {
                Picker(L("For", "Durata"), selection: $ackMinutes) {
                    Text(L("Until it recovers", "Finché non torna Up")).tag(0)
                    Text("15 min").tag(15)
                    Text("1 h").tag(60)
                    Text("3 h").tag(180)
                    Text(L("1 day", "1 giorno")).tag(1440)
                }
                .fixedSize()
                Spacer()
                if isBusy {
                    ProgressView().controlSize(.small)
                }
                Button(L("Cancel", "Annulla")) {
                    isAcknowledging = false
                }
                Button(L("Acknowledge", "Conferma"), action: acknowledge)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.small)
        .disabled(isBusy)
    }

    @ViewBuilder
    private var menuItems: some View {
        Button(L("Open in PRTG", "Apri in PRTG")) {
            model.open(sensor: sensor, serverID: server.id)
        }
        if canAcknowledge {
            Button(L("Acknowledge…", "Conferma…")) {
                if !isExpanded { onToggle() }
                isAcknowledging = true
            }
        }
        if canModify {
            Button(L("Scan Now", "Scansiona ora")) {
                run(.scanNow)
            }
        }
        Divider()
        Button(L("Copy Sensor Name", "Copia nome sensore")) {
            copy(sensor.name)
        }
        Button(L("Copy Link", "Copia link")) {
            copy(server.webURL(objectID: sensor.id)?.absoluteString ?? "")
        }
    }

    private func acknowledge() {
        let text = ackMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = text.isEmpty ? L("Acknowledged with SensorBar", "Confermato da SensorBar") : text
        run(.acknowledge(message: message, minutes: ackMinutes == 0 ? nil : ackMinutes))
    }

    private func run(_ action: SensorAction) {
        isBusy = true
        Task { @MainActor in
            let succeeded = await model.perform(action, on: sensor, serverID: server.id)
            isBusy = false
            if succeeded {
                isAcknowledging = false
                ackMessage = ""
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct PauseOption: Identifiable {
    let minutes: Int?
    let title: String

    var id: Int { minutes ?? -1 }

    static let all: [PauseOption] = [
        PauseOption(minutes: 5, title: L("For 5 minutes", "Per 5 minuti")),
        PauseOption(minutes: 15, title: L("For 15 minutes", "Per 15 minuti")),
        PauseOption(minutes: 60, title: L("For 1 hour", "Per 1 ora")),
        PauseOption(minutes: 180, title: L("For 3 hours", "Per 3 ore")),
        PauseOption(minutes: 1440, title: L("For 1 day", "Per 1 giorno")),
        PauseOption(minutes: nil, title: L("Until resumed", "Finché non la riprendo")),
    ]
}
