import Foundation

/// A change worth telling the user about.
public struct AlarmEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A sensor went Down or Down (Partial).
        case alarm
        /// A sensor went Warning or Unusual.
        case warning
        /// A sensor that was Down is no longer in the problem list.
        case recovered
    }

    public var kind: Kind
    public var sensor: PRTGSensor
    public var previousStatus: SensorStatus?

    public init(kind: Kind, sensor: PRTGSensor, previousStatus: SensorStatus?) {
        self.kind = kind
        self.sensor = sensor
        self.previousStatus = previousStatus
    }
}

/// Compares consecutive snapshots of a server's problem sensors and reports what changed.
///
/// The first snapshot is only a baseline, so launching the app does not flood the
/// user with notifications for alarms that already existed.
public struct AlarmTracker: Sendable {
    private var previous: [Int: PRTGSensor]?

    public init() {}

    public var hasBaseline: Bool {
        previous != nil
    }

    public mutating func reset() {
        previous = nil
    }

    public mutating func update(with sensors: [PRTGSensor]) -> [AlarmEvent] {
        var current: [Int: PRTGSensor] = [:]
        for sensor in sensors {
            current[sensor.id] = sensor
        }

        guard let old = previous else {
            previous = current
            return []
        }

        var alarms: [AlarmEvent] = []
        var warnings: [AlarmEvent] = []
        var recovered: [AlarmEvent] = []

        for sensor in sensors {
            let before = old[sensor.id]?.status
            if sensor.status.isAlarm {
                // New alarm unless it was already Down / Down (Partial).
                if !(before?.isAlarm ?? false) {
                    alarms.append(AlarmEvent(kind: .alarm, sensor: sensor, previousStatus: before))
                }
            } else if sensor.status.isWarning {
                // Only when the sensor was fine before; Down -> Warning is an improvement.
                if before == nil {
                    warnings.append(AlarmEvent(kind: .warning, sensor: sensor, previousStatus: nil))
                }
            }
        }

        for (id, sensor) in old where current[id] == nil {
            if sensor.status.isAlarm || sensor.status == .downAcknowledged {
                recovered.append(AlarmEvent(kind: .recovered, sensor: sensor, previousStatus: sensor.status))
            }
        }
        recovered.sort { $0.sensor.id < $1.sensor.id }

        previous = current
        return alarms + warnings + recovered
    }
}
