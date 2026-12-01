import AppKit
import PRTGKit
import SwiftUI

/// A colored dot for a status.
struct StatusDot: View {
    let status: SensorStatus?
    var size: CGFloat = 9

    var body: some View {
        Circle()
            .fill(status?.color ?? Color.secondary.opacity(0.4))
            .frame(width: size, height: size)
    }
}

/// Dot plus the localized status name.
struct StatusLabel: View {
    let status: SensorStatus

    var body: some View {
        HStack(spacing: 6) {
            StatusDot(status: status)
            Text(status.label)
                .lineLimit(1)
        }
    }
}

/// A compact search field that does not depend on the window toolbar.
struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
    }
}

/// Small colored pills with the sensor counts of an object.
struct CountsView: View {
    let counts: StatusCounts
    var showUp = false

    var body: some View {
        HStack(spacing: 4) {
            CountPill(count: counts.alarms, color: SensorStatus.down.color, textColor: .white, help: "Down")
            CountPill(count: counts.warning, color: SensorStatus.warning.color, textColor: .black, help: "Warning")
            CountPill(count: counts.unusual, color: SensorStatus.unusual.color, textColor: .white, help: L("Unusual", "Insoliti"))
            CountPill(count: counts.acknowledged, color: SensorStatus.downAcknowledged.color, textColor: .white, help: L("Acknowledged", "Confermati"))
            if showUp {
                CountPill(count: counts.up, color: SensorStatus.up.color, textColor: .white, help: "Up")
                CountPill(count: counts.paused, color: SensorStatus.pausedByUser.color, textColor: .white, help: L("Paused", "In pausa"))
            }
        }
    }
}

/// The bar at the top of each section of the main window.
struct SectionHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let trailing: Trailing

    init(title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// Icon for an object kind.
extension PRTGObjectKind {
    var systemImage: String {
        switch self {
        case .probe: return "antenna.radiowaves.left.and.right"
        case .group: return "folder"
        case .device: return "desktopcomputer"
        case .sensor: return "gauge.with.dots.needle.33percent"
        }
    }

    var title: String {
        switch self {
        case .probe: return L("Probe", "Sonda")
        case .group: return L("Group", "Gruppo")
        case .device: return L("Device", "Dispositivo")
        case .sensor: return L("Sensor", "Sensore")
        }
    }
}

extension PRTGLogRange {
    var title: String {
        switch self {
        case .today: return L("Today", "Oggi")
        case .yesterday: return L("Yesterday", "Ieri")
        case .sevenDays: return L("Last 7 days", "Ultimi 7 giorni")
        case .thirtyDays: return L("Last 30 days", "Ultimi 30 giorni")
        }
    }
}

/// Footer line with the last update time or the latest action result.
struct StatusFooter: View {
    let loadedAt: Date?
    let isLoading: Bool
    let itemCount: String?

    @EnvironmentObject private var app: AppModel

    var body: some View {
        HStack(spacing: 8) {
            if let toast = app.toast {
                Text(toast)
                    .lineLimit(1)
            } else if let itemCount {
                Text(itemCount)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isLoading {
                ProgressView().controlSize(.small)
            }
            if let loadedAt {
                Text(L("Updated at ", "Aggiornato alle ") + loadedAt.formatted(date: .omitted, time: .standard))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }
}

enum Pasteboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
