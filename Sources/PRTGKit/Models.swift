import Foundation

/// A sensor row from `/api/table.json?content=sensors`.
public struct PRTGSensor: Identifiable, Hashable, Sendable {
    /// PRTG object id (`objid`).
    public var id: Int
    public var name: String
    public var device: String
    public var group: String
    public var probe: String
    public var status: SensorStatus
    /// Status as text, as PRTG returned it (may be localized by the server).
    public var statusText: String
    /// Plain-text status message.
    public var message: String
    public var lastValue: String
    /// PRTG priority, 1 (lowest) to 5 (highest).
    public var priority: Int
    /// Human readable "down since" duration, as formatted by the server.
    public var downtimeSince: String
    public var lastCheck: String
    /// Id of the parent device.
    public var parentID: Int?

    public init(
        id: Int,
        name: String,
        device: String = "",
        group: String = "",
        probe: String = "",
        status: SensorStatus,
        statusText: String = "",
        message: String = "",
        lastValue: String = "",
        priority: Int = 3,
        downtimeSince: String = "",
        lastCheck: String = "",
        parentID: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.device = device
        self.group = group
        self.probe = probe
        self.status = status
        self.statusText = statusText.isEmpty ? status.defaultText : statusText
        self.message = message
        self.lastValue = lastValue
        self.priority = max(1, min(5, priority))
        self.downtimeSince = downtimeSince
        self.lastCheck = lastCheck
        self.parentID = parentID
    }

    init?(record: LenientRecord) {
        guard let id = record.int("objid") ?? record.int("objid_raw") else { return nil }

        let statusText = HTMLText.plain(record.string("status") ?? "")
        let rawStatus = record.int("status_raw") ?? Int(statusText)
        let status = rawStatus.flatMap(SensorStatus.init(rawValue:)) ?? SensorStatus(text: statusText) ?? .unknown

        let message = record.nonEmptyString("message_raw").map(HTMLText.plain)
            ?? HTMLText.plain(record.string("message") ?? "")
        let name = HTMLText.plain(record.string("sensor") ?? record.string("name") ?? "")

        self.init(
            id: id,
            name: name.isEmpty ? "Sensor \(id)" : name,
            device: HTMLText.plain(record.string("device") ?? ""),
            group: HTMLText.plain(record.string("group") ?? ""),
            probe: HTMLText.plain(record.string("probe") ?? ""),
            status: status,
            statusText: statusText,
            message: message,
            lastValue: HTMLText.plain(record.string("lastvalue") ?? ""),
            priority: record.int("priority_raw") ?? record.int("priority") ?? 3,
            downtimeSince: HTMLText.plain(record.string("downtimesince") ?? ""),
            lastCheck: HTMLText.plain(record.string("lastcheck") ?? ""),
            parentID: record.int("parentid_raw") ?? record.int("parentid")
        )
    }
}

/// System status from `/api/getstatus.htm?id=0`.
public struct PRTGSystemStatus: Equatable, Sendable {
    public var version: String?
    public var alarms: Int
    public var acknowledgedAlarms: Int
    public var partialAlarms: Int
    public var warnings: Int
    public var unusual: Int
    public var up: Int
    public var paused: Int
    public var isReadOnlyUser: Bool
    public var readOnlyAllowsAcknowledge: Bool
    public var isAdminUser: Bool
    public var serverClock: String?

    public init(
        version: String? = nil,
        alarms: Int = 0,
        acknowledgedAlarms: Int = 0,
        partialAlarms: Int = 0,
        warnings: Int = 0,
        unusual: Int = 0,
        up: Int = 0,
        paused: Int = 0,
        isReadOnlyUser: Bool = false,
        readOnlyAllowsAcknowledge: Bool = false,
        isAdminUser: Bool = false,
        serverClock: String? = nil
    ) {
        self.version = version
        self.alarms = alarms
        self.acknowledgedAlarms = acknowledgedAlarms
        self.partialAlarms = partialAlarms
        self.warnings = warnings
        self.unusual = unusual
        self.up = up
        self.paused = paused
        self.isReadOnlyUser = isReadOnlyUser
        self.readOnlyAllowsAcknowledge = readOnlyAllowsAcknowledge
        self.isAdminUser = isAdminUser
        self.serverClock = serverClock
    }

    /// Whether this account may acknowledge alarms.
    public var canAcknowledge: Bool {
        !isReadOnlyUser || readOnlyAllowsAcknowledge
    }

    /// Whether this account may pause objects or trigger scans.
    public var canModify: Bool {
        !isReadOnlyUser
    }

    init(record: LenientRecord) {
        self.init(
            version: record.nonEmptyString("Version"),
            alarms: record.int("Alarms") ?? 0,
            acknowledgedAlarms: record.int("AckAlarms") ?? 0,
            partialAlarms: record.int("PartialAlarms") ?? 0,
            warnings: record.int("WarnSens") ?? 0,
            unusual: record.int("UnusualSens") ?? 0,
            up: record.int("UpSens") ?? 0,
            paused: record.int("PausedSens") ?? 0,
            isReadOnlyUser: record.bool("ReadOnlyUser") ?? false,
            readOnlyAllowsAcknowledge: record.bool("ReadOnlyAllowAcknowledge") ?? false,
            isAdminUser: record.bool("IsAdminUser") ?? false,
            serverClock: record.nonEmptyString("Clock")
        )
    }
}

/// Converts the small HTML fragments PRTG puts in some columns to plain text.
public enum HTMLText {
    public static func plain(_ html: String) -> String {
        var text = html
        if text.contains("<") {
            text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        }
        if text.contains("&") {
            let entities: [(String, String)] = [
                ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
                ("&#39;", "'"), ("&#x27;", "'"), ("&apos;", "'"), ("&amp;", "&"),
            ]
            for (entity, replacement) in entities {
                text = text.replacingOccurrences(of: entity, with: replacement)
            }
        }
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
