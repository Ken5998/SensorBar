import Foundation

/// The device tree of one PRTG server: probes, groups, devices and their sensors,
/// with sensor counts rolled up to every level.
public struct PRTGTree: Sendable {
    /// Probes, groups and devices by id.
    public private(set) var objectsByID: [Int: PRTGObject] = [:]
    /// All sensors by id.
    public private(set) var sensorsByID: [Int: PRTGSensor] = [:]
    /// Ids of the top-level objects (probes), sorted.
    public private(set) var roots: [Int] = []
    /// Child groups and devices of each probe or group, sorted (groups first, then by name).
    public private(set) var childIDs: [Int: [Int]] = [:]
    /// Sensors of each device, sorted by severity and name.
    public private(set) var sensorIDsByDevice: [Int: [Int]] = [:]
    /// Sensor counts for each object, including everything below it.
    public private(set) var countsByID: [Int: StatusCounts] = [:]

    /// Id of PRTG's invisible root group.
    public static let rootID = 0

    public init() {}

    /// Builds the tree. Objects whose parent is missing (for example when the account
    /// cannot see a group) are attached to a group made from the names PRTG reports,
    /// or to the top level.
    public init(probes: [PRTGObject], groups: [PRTGObject], devices: [PRTGObject], sensors: [PRTGSensor]) {
        var objects: [Int: PRTGObject] = [:]
        for probe in probes where probe.id != Self.rootID {
            var probe = probe
            probe.kind = .probe
            objects[probe.id] = probe
        }
        for group in groups where group.id != Self.rootID {
            // Some servers list probes among the groups too; keep them as probes.
            if objects[group.id] != nil { continue }
            var group = group
            if group.parentID == Self.rootID {
                group.kind = .probe
            }
            objects[group.id] = group
        }

        // Synthetic ids (negative) for groups that only exist as names on devices.
        var syntheticByName: [String: Int] = [:]
        var nextSynthetic = -1
        func syntheticContainer(named name: String, probeName: String) -> Int? {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let key = probeName + "\u{1}" + trimmed
            if let id = syntheticByName[key] { return id }
            let id = nextSynthetic
            nextSynthetic -= 1
            syntheticByName[key] = id
            objects[id] = PRTGObject(id: id, kind: .group, name: trimmed, probeName: probeName)
            return id
        }

        for device in devices {
            var device = device
            device.kind = .device
            let parentKnown = device.parentID.map { objects[$0]?.kind.isContainer == true } ?? false
            if !parentKnown {
                device.parentID = syntheticContainer(named: device.groupName, probeName: "")
                    ?? syntheticContainer(named: device.probeName, probeName: "")
            }
            objects[device.id] = device
        }

        // Children lists.
        var children: [Int: [Int]] = [:]
        var roots: [Int] = []
        for object in objects.values {
            if let parent = object.parentID, parent != Self.rootID, objects[parent] != nil, parent != object.id {
                children[parent, default: []].append(object.id)
            } else {
                roots.append(object.id)
            }
        }

        // Sensors by device. Sensors without a known device get a device made from their names.
        var sensorMap: [Int: PRTGSensor] = [:]
        var byDevice: [Int: [Int]] = [:]
        for sensor in sensors {
            sensorMap[sensor.id] = sensor
            if let parent = sensor.parentID, objects[parent]?.kind == .device {
                byDevice[parent, default: []].append(sensor.id)
            } else {
                let key = "device\u{1}" + sensor.group + "\u{1}" + sensor.device
                let deviceID: Int
                if let existing = syntheticByName[key] {
                    deviceID = existing
                } else {
                    deviceID = nextSynthetic
                    nextSynthetic -= 1
                    syntheticByName[key] = deviceID
                    let groupID = syntheticContainer(named: sensor.group, probeName: sensor.probe)
                    objects[deviceID] = PRTGObject(
                        id: deviceID,
                        kind: .device,
                        name: sensor.device.isEmpty ? "?" : sensor.device,
                        parentID: groupID,
                        groupName: sensor.group,
                        probeName: sensor.probe
                    )
                    if let groupID {
                        children[groupID, default: []].append(deviceID)
                        if !roots.contains(groupID), objects[groupID]?.parentID == nil {
                            roots.append(groupID)
                        }
                    } else {
                        roots.append(deviceID)
                    }
                }
                byDevice[deviceID, default: []].append(sensor.id)
            }
        }

        self.objectsByID = objects
        self.sensorsByID = sensorMap
        self.childIDs = children.mapValues { ids in ids.sorted { Self.isOrderedBefore(objects[$0], objects[$1]) } }
        self.roots = Array(Set(roots)).sorted { Self.isOrderedBefore(objects[$0], objects[$1]) }
        self.sensorIDsByDevice = byDevice.mapValues { ids in
            ids.sorted { lhs, rhs in
                guard let a = sensorMap[lhs], let b = sensorMap[rhs] else { return lhs < rhs }
                if a.status.severityRank != b.status.severityRank {
                    return a.status.severityRank < b.status.severityRank
                }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
        self.countsByID = Self.rollUpCounts(objects: objects, sensors: sensorMap, children: children, sensorsByDevice: byDevice)
    }

    // MARK: - Queries

    public func object(_ id: Int) -> PRTGObject? {
        objectsByID[id]
    }

    public func children(of id: Int) -> [PRTGObject] {
        (childIDs[id] ?? []).compactMap { objectsByID[$0] }
    }

    public func sensors(ofDevice id: Int) -> [PRTGSensor] {
        (sensorIDsByDevice[id] ?? []).compactMap { sensorsByID[$0] }
    }

    public func counts(for id: Int) -> StatusCounts {
        countsByID[id] ?? StatusCounts()
    }

    /// Path from the top level down to the object, the object included.
    public func path(to id: Int) -> [PRTGObject] {
        var result: [PRTGObject] = []
        var current = objectsByID[id]
        var visited = Set<Int>()
        while let object = current, !visited.contains(object.id) {
            visited.insert(object.id)
            result.insert(object, at: 0)
            current = object.parentID.flatMap { objectsByID[$0] }
        }
        return result
    }

    /// All devices at or below an object.
    public func devices(under id: Int) -> [PRTGObject] {
        guard let object = objectsByID[id] else { return [] }
        if object.kind == .device { return [object] }
        return children(of: id).flatMap { devices(under: $0.id) }
    }

    /// All sensors at or below an object.
    public func sensors(under id: Int) -> [PRTGSensor] {
        devices(under: id).flatMap { sensors(ofDevice: $0.id) }
    }

    /// A probe or group with its depth in the tree, for pickers.
    public struct Container: Identifiable, Hashable, Sendable {
        public let object: PRTGObject
        public let depth: Int
        public var id: Int { object.id }
    }

    /// Probes and groups in tree order, with their depth. Synthetic groups (made from
    /// names only) are left out, since PRTG cannot add devices to them.
    public var containers: [Container] {
        var result: [Container] = []
        var stack: [(id: Int, depth: Int)] = roots.reversed().map { ($0, 0) }
        var visited = Set<Int>()
        while let entry = stack.popLast() {
            let id = entry.id
            let depth = entry.depth
            guard !visited.contains(id), let object = objectsByID[id], object.kind.isContainer else { continue }
            visited.insert(id)
            if object.id > 0 {
                result.append(Container(object: object, depth: depth))
            }
            for child in (childIDs[id] ?? []).reversed() {
                stack.append((child, depth + 1))
            }
        }
        return result
    }

    /// Real devices (not synthetic), sorted by name.
    public var allDevices: [PRTGObject] {
        objectsByID.values
            .filter { $0.kind == .device && $0.id > 0 }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public var allSensors: [PRTGSensor] {
        Array(sensorsByID.values)
    }

    public var totalCounts: StatusCounts {
        var total = StatusCounts()
        for id in roots {
            total.add(counts(for: id))
        }
        return total
    }

    // MARK: - Private

    private static func rollUpCounts(
        objects: [Int: PRTGObject],
        sensors: [Int: PRTGSensor],
        children: [Int: [Int]],
        sensorsByDevice: [Int: [Int]]
    ) -> [Int: StatusCounts] {
        var result: [Int: StatusCounts] = [:]
        var visiting = Set<Int>()
        func compute(_ id: Int) -> StatusCounts {
            if let known = result[id] { return known }
            guard !visiting.contains(id) else { return StatusCounts() }
            visiting.insert(id)
            var total = StatusCounts()
            for sensorID in sensorsByDevice[id] ?? [] {
                if let sensor = sensors[sensorID] {
                    total.add(sensor.status)
                }
            }
            for child in children[id] ?? [] {
                total.add(compute(child))
            }
            result[id] = total
            return total
        }
        for id in objects.keys {
            _ = compute(id)
        }
        return result
    }

    private static func isOrderedBefore(_ lhs: PRTGObject?, _ rhs: PRTGObject?) -> Bool {
        guard let lhs, let rhs else { return lhs != nil }
        let lhsRank = lhs.kind == .device ? 1 : 0
        let rhsRank = rhs.kind == .device ? 1 : 0
        if lhsRank != rhsRank { return lhsRank < rhsRank }
        let order = lhs.name.localizedStandardCompare(rhs.name)
        if order != .orderedSame { return order == .orderedAscending }
        return lhs.id < rhs.id
    }
}
