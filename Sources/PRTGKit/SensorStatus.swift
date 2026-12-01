import Foundation

/// Sensor status codes as documented in the PRTG HTTP API (`status_raw`).
public enum SensorStatus: Int, Sendable, CaseIterable, Codable {
    case unspecified = 0
    case unknown = 1
    case collecting = 2
    case up = 3
    case warning = 4
    case down = 5
    case noProbe = 6
    case pausedByUser = 7
    case pausedByDependency = 8
    case pausedBySchedule = 9
    case unusual = 10
    case pausedByLicense = 11
    case pausedUntil = 12
    case downAcknowledged = 13
    case downPartial = 14

    /// The statuses SensorBar asks PRTG for: everything that needs attention.
    public static let problemStatuses: [SensorStatus] = [.down, .downPartial, .downAcknowledged, .warning, .unusual]

    /// Down or Down (Partial): an active, unacknowledged alarm.
    public var isAlarm: Bool {
        self == .down || self == .downPartial
    }

    /// Warning or Unusual.
    public var isWarning: Bool {
        self == .warning || self == .unusual
    }

    public var isPaused: Bool {
        switch self {
        case .pausedByUser, .pausedByDependency, .pausedBySchedule, .pausedByLicense, .pausedUntil:
            return true
        default:
            return false
        }
    }

    /// Lower values are more severe. Used for sorting.
    public var severityRank: Int {
        switch self {
        case .down: return 0
        case .downPartial: return 1
        case .warning: return 2
        case .unusual: return 3
        case .downAcknowledged: return 4
        case .unknown, .noProbe: return 5
        case .collecting, .unspecified: return 6
        case .pausedByUser, .pausedByDependency, .pausedBySchedule, .pausedByLicense, .pausedUntil: return 7
        case .up: return 8
        }
    }

    /// English name as shown by PRTG.
    public var defaultText: String {
        switch self {
        case .unspecified: return "None"
        case .unknown: return "Unknown"
        case .collecting: return "Collecting"
        case .up: return "Up"
        case .warning: return "Warning"
        case .down: return "Down"
        case .noProbe: return "No Probe"
        case .pausedByUser: return "Paused by User"
        case .pausedByDependency: return "Paused by Dependency"
        case .pausedBySchedule: return "Paused by Schedule"
        case .unusual: return "Unusual"
        case .pausedByLicense: return "Paused by License"
        case .pausedUntil: return "Paused Until"
        case .downAcknowledged: return "Down (Acknowledged)"
        case .downPartial: return "Down (Partial)"
        }
    }

    /// Fallback for servers that do not return `status_raw`.
    public init?(text: String) {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "down":
            self = .down
        case "down (partial)", "partial down", "downpartial":
            self = .downPartial
        case "down (acknowledged)", "downacknowledged":
            self = .downAcknowledged
        case "warning":
            self = .warning
        case "unusual":
            self = .unusual
        case "up":
            self = .up
        case "unknown":
            self = .unknown
        default:
            if normalized.hasPrefix("paused") {
                self = .pausedByUser
            } else {
                return nil
            }
        }
    }
}
