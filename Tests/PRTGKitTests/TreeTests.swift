import XCTest
@testable import PRTGKit

final class TreeTests: XCTestCase {
    private func sampleTree() -> PRTGTree {
        let probes = [
            PRTGObject(id: 1, kind: .probe, name: "Local Probe", parentID: 0),
            PRTGObject(id: 1000, kind: .probe, name: "Remote Probe Milano", parentID: 0),
        ]
        let groups = [
            PRTGObject(id: 0, kind: .group, name: "Root"),
            PRTGObject(id: 1, kind: .group, name: "Local Probe", parentID: 0),
            PRTGObject(id: 50, kind: .group, name: "Network", parentID: 1),
            PRTGObject(id: 51, kind: .group, name: "Servers", parentID: 1),
            PRTGObject(id: 52, kind: .group, name: "Core", parentID: 50),
            PRTGObject(id: 1001, kind: .group, name: "Branch", status: .pausedByUser, parentID: 1000),
        ]
        let devices = [
            PRTGObject(id: 2057, kind: .device, name: "core-sw-01", parentID: 52, host: "10.0.0.2"),
            PRTGObject(id: 2199, kind: .device, name: "access-sw-01", parentID: 50, host: "10.0.0.3"),
            PRTGObject(id: 3000, kind: .device, name: "srv-file-01", parentID: 51, host: "srv-file-01.lan"),
            PRTGObject(id: 1002, kind: .device, name: "fw-milano", parentID: 1001, host: "10.20.0.1"),
        ]
        let sensors = [
            PRTGSensor(id: 2058, name: "Ping", status: .down, parentID: 2057),
            PRTGSensor(id: 2059, name: "Uptime", status: .up, parentID: 2057),
            PRTGSensor(id: 2200, name: "Traffic", status: .warning, parentID: 2199),
            PRTGSensor(id: 3001, name: "Disk Free", status: .up, parentID: 3000),
            PRTGSensor(id: 3002, name: "CPU", status: .downAcknowledged, parentID: 3000),
            PRTGSensor(id: 1003, name: "Ping", status: .pausedByDependency, parentID: 1002),
        ]
        return PRTGTree(probes: probes, groups: groups, devices: devices, sensors: sensors)
    }

    func testBuildsHierarchy() {
        let tree = sampleTree()

        XCTAssertEqual(tree.roots, [1, 1000], "probes at the top, the root group left out")
        XCTAssertEqual(tree.object(1)?.kind, .probe)
        XCTAssertEqual(tree.children(of: 1).map(\.name), ["Network", "Servers"])
        XCTAssertEqual(tree.children(of: 50).map(\.name), ["Core", "access-sw-01"], "groups before devices")
        XCTAssertEqual(tree.sensors(ofDevice: 2057).map(\.name), ["Ping", "Uptime"], "most severe first")
        XCTAssertEqual(tree.path(to: 2057).map(\.name), ["Local Probe", "Network", "Core", "core-sw-01"])
        XCTAssertEqual(tree.devices(under: 1).map(\.id).sorted(), [2057, 2199, 3000])
    }

    func testRollsUpCounts() {
        let tree = sampleTree()

        let network = tree.counts(for: 50)
        XCTAssertEqual(network.down, 1)
        XCTAssertEqual(network.warning, 1)
        XCTAssertEqual(network.up, 1)
        XCTAssertEqual(network.total, 3)
        XCTAssertEqual(network.worst, .down)

        let local = tree.counts(for: 1)
        XCTAssertEqual(local.total, 5)
        XCTAssertEqual(local.acknowledged, 1)

        let remote = tree.counts(for: 1000)
        XCTAssertEqual(remote.paused, 1)
        XCTAssertNil(remote.worst)

        XCTAssertEqual(tree.totalCounts.total, 6)
    }

    func testContainersInTreeOrder() {
        let tree = sampleTree()
        let containers = tree.containers.map { "\($0.depth):\($0.object.name)" }
        XCTAssertEqual(containers, ["0:Local Probe", "1:Network", "2:Core", "1:Servers", "0:Remote Probe Milano", "1:Branch"])
    }

    func testGroupsDevicesByNameWithoutGroupList() {
        // When the account cannot list probes or groups, devices are grouped by name.
        let devices = [
            PRTGObject(id: 10, kind: .device, name: "a", parentID: 5, groupName: "Servers", probeName: "Local Probe"),
            PRTGObject(id: 11, kind: .device, name: "b", parentID: 5, groupName: "Servers", probeName: "Local Probe"),
        ]
        let sensors = [
            PRTGSensor(id: 100, name: "Ping", status: .down, parentID: 10),
            PRTGSensor(id: 200, name: "Orphan", device: "ghost", group: "Elsewhere", status: .warning, parentID: 99),
        ]
        let tree = PRTGTree(probes: [], groups: [], devices: devices, sensors: sensors)

        XCTAssertEqual(tree.roots.count, 2)
        let servers = tree.roots.compactMap(tree.object).first { $0.name == "Servers" }
        XCTAssertNotNil(servers)
        XCTAssertEqual(tree.children(of: servers!.id).map(\.name), ["a", "b"])
        XCTAssertEqual(tree.counts(for: servers!.id).down, 1)

        let elsewhere = tree.roots.compactMap(tree.object).first { $0.name == "Elsewhere" }
        XCTAssertEqual(elsewhere.map { tree.children(of: $0.id).map(\.name) }, ["ghost"])
        XCTAssertTrue(tree.containers.isEmpty, "synthetic groups cannot receive devices")
    }

    func testParsesObjectTables() throws {
        let json = """
        {"prtg-version":"25.1","treesize":2,"devices":[
          {"objid":2057,"objid_raw":2057,"name":"core-sw-01","host":"10.0.0.2","group":"Network","probe":"Local Probe",
           "status":"Up","status_raw":3,"message":"<div class=\\"status\\">OK</div>","priority":"***","priority_raw":3,"parentid":50,"parentid_raw":50},
          {"objid":"2199","device":"access-sw-01","host":"10.0.0.3","status":"Paused by User","parentid":"50"}
        ]}
        """
        let devices = try PRTGParser.objects(from: Data(json.utf8), kind: .device)

        XCTAssertEqual(devices.count, 2)
        XCTAssertEqual(devices[0].id, 2057)
        XCTAssertEqual(devices[0].name, "core-sw-01")
        XCTAssertEqual(devices[0].host, "10.0.0.2")
        XCTAssertEqual(devices[0].groupName, "Network")
        XCTAssertEqual(devices[0].status, .up)
        XCTAssertEqual(devices[0].message, "OK")
        XCTAssertEqual(devices[0].parentID, 50)
        XCTAssertEqual(devices[1].name, "access-sw-01", "falls back to the device column")
        XCTAssertTrue(devices[1].status.isPaused)

        let probes = #"{"probes":[{"objid":1,"name":"Local Probe","status_raw":3,"parentid":0}]}"#
        XCTAssertEqual(try PRTGParser.objects(from: Data(probes.utf8), kind: .probe).first?.kind, .probe)

        // Unknown table key: the first array is used.
        let other = #"{"prtg-version":"25.1","probenodes":[{"objid":1,"name":"Local Probe"}]}"#
        XCTAssertEqual(try PRTGParser.objects(from: Data(other.utf8), kind: .probe).first?.name, "Local Probe")
    }

    func testParsesSensorCountsAndChildren() throws {
        let json = """
        {"prtg-version":"25.1","treesize":3,"groups":[
          {"objid":50,"name":"Network","parentid":1,"position":20,"position_raw":20,"groupnum":"1","devicenum":2,
           "totalsens":"12","totalsens_raw":12,"upsens":"8","upsens_raw":8,"downsens":"2","downsens_raw":2,
           "partialdownsens":"","partialdownsens_raw":0,"downacksens":1,"warnsens":0,"pausedsens":"1","unusualsens":0,"undefinedsens":0},
          {"objid":51,"name":"Empty","parentid":1,"position":10,"groupnum":0,"devicenum":0,"totalsens":0},
          {"objid":52,"name":"Old server","parentid":1}
        ]}
        """
        let groups = try PRTGParser.objects(from: Data(json.utf8), kind: .group)

        let network = try XCTUnwrap(groups.first)
        let counts = try XCTUnwrap(network.counts)
        XCTAssertEqual(counts.total, 12)
        XCTAssertEqual(counts.up, 8)
        XCTAssertEqual(counts.down, 2)
        XCTAssertEqual(counts.acknowledged, 1)
        XCTAssertEqual(counts.paused, 1)
        XCTAssertEqual(counts.worst, .down)
        XCTAssertEqual(network.childCount, 3)
        XCTAssertEqual(network.position, 20)
        XCTAssertTrue(network.mayHaveChildren)

        XCTAssertEqual(groups[1].counts?.total, 0)
        XCTAssertFalse(groups[1].mayHaveChildren, "PRTG said it is empty")
        XCTAssertNil(groups[2].counts, "no count columns sent")
        XCTAssertTrue(groups[2].mayHaveChildren, "unknown: assume it has children")

        let ordered = PRTGObject.treeOrder(groups + [PRTGObject(id: 9, kind: .device, name: "a-device", position: 1)])
        XCTAssertEqual(ordered.map(\.id), [51, 50, 52, 9], "groups first, by position, then by name")
    }

    func testCountsFromSensors() {
        let sensors = [
            PRTGSensor(id: 1, name: "Ping", device: "d", group: "g", probe: "p", status: .down),
            PRTGSensor(id: 2, name: "CPU", device: "d", group: "g", probe: "p", status: .warning),
            PRTGSensor(id: 3, name: "Disk", device: "d", group: "g", probe: "p", status: .up),
        ]
        let counts = StatusCounts(sensors: sensors)
        XCTAssertEqual(counts.total, 3)
        XCTAssertEqual(counts.down, 1)
        XCTAssertEqual(counts.warning, 1)
    }

    func testParsesLog() throws {
        let json = """
        {"prtg-version":"25.1","treesize":2,"messages":[
          {"objid":2058,"datetime":"01/12/2026 14:02:11","datetime_raw":46357.5848,"parent":"core-sw-01","type":"Ping",
           "name":"Ping","status":"Down","status_raw":607,"message":"<div>Timeout (code: PE018)</div>","message_raw":"Timeout (code: PE018)"},
          {"objid":3002,"datetime":"01/12/2026 13:40:00","datetime_raw":46357.5694,"parent":"srv-sql-01","type":"WMI CPU Load",
           "name":"CPU Load","status":"Warning","message_raw":"CPU load 91 %"}
        ]}
        """
        let entries = try PRTGParser.logEntries(from: Data(json.utf8))

        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].id, 0)
        XCTAssertEqual(entries[0].objectID, 2058)
        XCTAssertEqual(entries[0].parent, "core-sw-01")
        XCTAssertEqual(entries[0].event, "Down")
        XCTAssertEqual(entries[0].eventStatus, .down)
        XCTAssertEqual(entries[0].message, "Timeout (code: PE018)")
        XCTAssertEqual(entries[1].eventStatus, .warning)

        let date = try XCTUnwrap(entries[0].date)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute], [2026, 12, 1, 14, 2])
    }

    func testOLEDate() {
        let date = OLEDate.date(from: 25569)
        XCTAssertEqual(date.timeIntervalSince1970, 0, accuracy: 0.001)
        XCTAssertEqual(OLEDate.date(from: 25569.5).timeIntervalSince1970, 43_200, accuracy: 0.001)
    }

    func testObjectIDFromRedirect() {
        XCTAssertEqual(PRTGParser.objectID(fromRedirect: "/device.htm?id=10372"), 10372)
        XCTAssertEqual(PRTGParser.objectID(fromRedirect: "https://prtg.lan/device.htm?id=42&tabid=1"), 42)
        XCTAssertEqual(
            PRTGParser.objectID(fromRedirect: "/public/login.htm?loginurl=%2Fdevice.htm%3Fid%3D10372&errormsg="),
            10372
        )
        XCTAssertNil(PRTGParser.objectID(fromRedirect: "/welcome.htm"))
        XCTAssertNil(PRTGParser.objectID(fromRedirect: "/device.htm?objid=5"))
    }

    func testWebURLDependsOnKind() {
        let base = URL(string: "https://prtg.example.com")!
        XCTAssertEqual(PRTGRequestBuilder.webURL(base: base, objectID: 5, kind: .device)?.absoluteString, "https://prtg.example.com/device.htm?id=5")
        XCTAssertEqual(PRTGRequestBuilder.webURL(base: base, objectID: 1, kind: .probe)?.absoluteString, "https://prtg.example.com/probenode.htm?id=1")
        XCTAssertEqual(PRTGRequestBuilder.webURL(base: base, objectID: 9)?.absoluteString, "https://prtg.example.com/sensor.htm?id=9")
    }

    func testStatusCounts() {
        var counts = StatusCounts()
        [.down, .downPartial, .warning, .up, .up, .pausedUntil, .unknown].forEach { counts.add($0) }
        XCTAssertEqual(counts.alarms, 2)
        XCTAssertEqual(counts.up, 2)
        XCTAssertEqual(counts.paused, 1)
        XCTAssertEqual(counts.other, 1)
        XCTAssertEqual(counts.total, 7)
        XCTAssertEqual(counts.worst, .down)
    }
}
