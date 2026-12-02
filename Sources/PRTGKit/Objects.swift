import Foundation

/// The kinds of objects in the PRTG device tree.
public enum PRTGObjectKind: String, Sendable, Hashable, CaseIterable {
    case probe
    case group
    case device
    case sensor

    /// Page of the PRTG web interface that shows this kind of object.
    public var webPage: String {
        switch self {
        case .probe: return "/probenode.htm"
        case .group: return "/group.htm"
        case .device: return "/device.htm"
        case .sensor: return "/sensor.htm"
        }
    }

    /// Probes and groups can hold devices.
    public var isContainer: Bool {
        self == .probe || self == .group
    }
}

/// A probe, group or device from `/api/table.json?content=probes|groups|devices`.
public struct PRTGObject: Identifiable, Hashable, Sendable {
    public var id: Int
    public var kind: PRTGObjectKind
    public var name: String
    /// Status of the object itself (same codes as sensors; probes, groups and devices
    /// are usually Up or Paused).
    public var status: SensorStatus
    public var message: String
    /// Id of the parent group or probe. Probes sit under the root group (id 0).
    public var parentID: Int?
    /// Address of a device (IP or DNS name); empty for groups and probes.
    public var host: String
    /// Name of the parent group as PRTG reports it (devices only).
    public var groupName: String
    /// Name of the probe the object belongs to.
    public var probeName: String
    public var priority: Int
    /// Sensor counts PRTG reports for the object and everything below it
    /// (`totalsens`, `downsens`, … columns), when the server sent them.
    public var counts: StatusCounts?
    /// Number of groups and devices below a probe or group (`groupnum` + `devicenum`),
    /// when the server sent them.
    public var childCount: Int?
    /// Position in the PRTG tree among its siblings.
    public var position: Int?

    public init(
        id: Int,
        kind: PRTGObjectKind,
        name: String,
        status: SensorStatus = .up,
        message: String = "",
        parentID: Int? = nil,
        host: String = "",
        groupName: String = "",
        probeName: String = "",
        priority: Int = 3,
        counts: StatusCounts? = nil,
        childCount: Int? = nil,
        position: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.status = status
        self.message = message
        self.parentID = parentID
        self.host = host
        self.groupName = groupName
        self.probeName = probeName
        self.priority = max(1, min(5, priority))
        self.counts = counts
        self.childCount = childCount
        self.position = position
    }

    /// False only when PRTG reported that a probe or group is empty.
    public var mayHaveChildren: Bool {
        kind.isContainer && (childCount ?? 1) > 0
    }

    /// Sorts siblings the way the PRTG tree does: groups before devices, then by
    /// position, then by name.
    public static func treeOrder(_ objects: [PRTGObject]) -> [PRTGObject] {
        objects.sorted { lhs, rhs in
            if lhs.kind.isContainer != rhs.kind.isContainer {
                return lhs.kind.isContainer
            }
            if let left = lhs.position, let right = rhs.position, left != right {
                return left < right
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    init?(record: LenientRecord, kind: PRTGObjectKind) {
        guard let id = record.int("objid") ?? record.int("objid_raw") else { return nil }
        let statusText = HTMLText.plain(record.string("status") ?? "")
        let rawStatus = record.int("status_raw") ?? Int(statusText)
        let status = rawStatus.flatMap(SensorStatus.init(rawValue:)) ?? SensorStatus(text: statusText) ?? .unknown
        let message = record.nonEmptyString("message_raw").map(HTMLText.plain)
            ?? HTMLText.plain(record.string("message") ?? "")
        var name = HTMLText.plain(record.string("name") ?? "")
        if name.isEmpty, kind == .device {
            name = HTMLText.plain(record.string("device") ?? "")
        }
        if name.isEmpty, kind == .group || kind == .probe {
            name = HTMLText.plain(record.string(kind.rawValue) ?? "")
        }

        self.init(
            id: id,
            kind: kind,
            name: name.isEmpty ? "\(kind.rawValue.capitalized) \(id)" : name,
            status: status,
            message: message,
            parentID: record.int("parentid_raw") ?? record.int("parentid"),
            host: HTMLText.plain(record.string("host") ?? ""),
            groupName: kind == .device ? HTMLText.plain(record.string("group") ?? "") : "",
            probeName: HTMLText.plain(record.string("probe") ?? ""),
            priority: record.int("priority_raw") ?? record.int("priority") ?? 3,
            counts: StatusCounts(record: record),
            childCount: Self.childCount(record),
            position: record.int("position_raw") ?? record.int("position")
        )
    }

    private static func childCount(_ record: LenientRecord) -> Int? {
        let groups = record.int("groupnum_raw") ?? record.int("groupnum")
        let devices = record.int("devicenum_raw") ?? record.int("devicenum")
        if groups == nil, devices == nil { return nil }
        return (groups ?? 0) + (devices ?? 0)
    }
}

/// A match of a search in the device tree.
public struct PRTGSearchResult: Identifiable, Hashable, Sendable {
    /// A probe, group or device.
    public var object: PRTGObject
    /// Sensors of the device whose names matched, when the device was found through them.
    public var matchingSensors: [String]

    public var id: Int { object.id }

    public init(object: PRTGObject, matchingSensors: [String] = []) {
        self.object = object
        self.matchingSensors = matchingSensors
    }
}

/// Sensor counts by status, for one object and everything below it.
public struct StatusCounts: Hashable, Sendable {
    public var down = 0
    public var partial = 0
    public var acknowledged = 0
    public var warning = 0
    public var unusual = 0
    public var up = 0
    public var paused = 0
    public var other = 0

    public init() {}

    /// Reads the sensor count columns of a probe, group or device row.
    init?(record: LenientRecord) {
        func value(_ key: String) -> Int? {
            record.int(key + "_raw") ?? record.int(key)
        }
        let keys = ["downsens", "partialdownsens", "downacksens", "warnsens", "unusualsens", "upsens", "pausedsens", "undefinedsens", "totalsens"]
        guard keys.contains(where: { value($0) != nil }) else { return nil }
        down = value("downsens") ?? 0
        partial = value("partialdownsens") ?? 0
        acknowledged = value("downacksens") ?? 0
        warning = value("warnsens") ?? 0
        unusual = value("unusualsens") ?? 0
        up = value("upsens") ?? 0
        paused = value("pausedsens") ?? 0
        other = value("undefinedsens") ?? 0
        if let total = value("totalsens"), total > self.total {
            other += total - self.total
        }
    }

    /// Counts for a list of sensors.
    public init<S: Sequence>(sensors: S) where S.Element == PRTGSensor {
        for sensor in sensors {
            add(sensor.status)
        }
    }

    public var total: Int {
        down + partial + acknowledged + warning + unusual + up + paused + other
    }

    public var alarms: Int { down + partial }

    /// The most severe status present, if any sensor needs attention.
    public var worst: SensorStatus? {
        if down > 0 { return .down }
        if partial > 0 { return .downPartial }
        if warning > 0 { return .warning }
        if unusual > 0 { return .unusual }
        if acknowledged > 0 { return .downAcknowledged }
        return nil
    }

    public mutating func add(_ status: SensorStatus) {
        switch status {
        case .down: down += 1
        case .downPartial: partial += 1
        case .downAcknowledged: acknowledged += 1
        case .warning: warning += 1
        case .unusual: unusual += 1
        case .up: up += 1
        default:
            if status.isPaused {
                paused += 1
            } else {
                other += 1
            }
        }
    }

    public mutating func add(_ other: StatusCounts) {
        down += other.down
        partial += other.partial
        acknowledged += other.acknowledged
        warning += other.warning
        unusual += other.unusual
        up += other.up
        paused += other.paused
        self.other += other.other
    }
}

/// A log entry from `/api/table.json?content=messages`.
public struct PRTGLogEntry: Identifiable, Hashable, Sendable {
    /// Position in the response; log entries have no id of their own.
    public var id: Int
    /// Id of the object the entry is about.
    public var objectID: Int?
    /// Date as the server formatted it (server time zone and locale).
    public var dateText: String
    /// Parsed from `datetime_raw` (an OLE automation date), when present.
    public var date: Date?
    /// Object name.
    public var name: String
    /// Parent object (usually the device).
    public var parent: String
    /// Object type ("Sensor", "Device", …).
    public var type: String
    /// Event, such as "Down", "Up", "Warning" or "Paused".
    public var event: String
    public var message: String

    public init(
        id: Int,
        objectID: Int? = nil,
        dateText: String = "",
        date: Date? = nil,
        name: String = "",
        parent: String = "",
        type: String = "",
        event: String = "",
        message: String = ""
    ) {
        self.id = id
        self.objectID = objectID
        self.dateText = dateText
        self.date = date
        self.name = name
        self.parent = parent
        self.type = type
        self.event = event
        self.message = message
    }

    /// Sensor status that best matches the event, for coloring.
    public var eventStatus: SensorStatus? {
        let text = event.lowercased()
        if text.contains("acknowledged") { return .downAcknowledged }
        if text.contains("partial") { return .downPartial }
        if text.hasPrefix("down") || text.contains("error") { return .down }
        if text.hasPrefix("warning") { return .warning }
        if text.hasPrefix("unusual") { return .unusual }
        if text.hasPrefix("up") { return .up }
        if text.hasPrefix("paused") || text.hasPrefix("pause") { return .pausedByUser }
        return SensorStatus(text: event)
    }

    init(index: Int, record: LenientRecord) {
        let rawDate = record.value("datetime_raw")?.doubleValue
        self.init(
            id: index,
            objectID: record.int("objid_raw") ?? record.int("objid"),
            dateText: HTMLText.plain(record.string("datetime") ?? ""),
            date: rawDate.map(OLEDate.date(from:)),
            name: HTMLText.plain(record.string("name") ?? ""),
            parent: HTMLText.plain(record.string("parent") ?? ""),
            type: HTMLText.plain(record.string("type") ?? ""),
            event: HTMLText.plain(record.string("status") ?? ""),
            message: record.nonEmptyString("message_raw").map(HTMLText.plain)
                ?? HTMLText.plain(record.string("message") ?? "")
        )
    }
}

/// How far back to read the log (`filter_drel`).
public enum PRTGLogRange: String, Sendable, CaseIterable, Identifiable {
    case today
    case yesterday
    case sevenDays = "7days"
    case thirtyDays = "30days"

    public var id: String { rawValue }
}

/// OLE automation dates, used by PRTG's `*_raw` date columns: days since 1899-12-30.
public enum OLEDate {
    /// Days between 1899-12-30 and 1970-01-01.
    static let unixEpochOffset = 25569.0

    public static func date(from value: Double) -> Date {
        Date(timeIntervalSince1970: (value - unixEpochOffset) * 86_400)
    }
}
