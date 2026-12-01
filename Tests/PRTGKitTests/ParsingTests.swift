import XCTest
@testable import PRTGKit

final class ParsingTests: XCTestCase {
    func testParsesSensorTable() throws {
        let json = """
        {"prtg-version":"24.4.102.1351+","treesize":3,"sensors":[
          {"objid":2058,"objid_raw":2058,"sensor":"Ping","sensor_raw":"Ping","device":"core-sw-01","device_raw":"core-sw-01",
           "group":"Network","group_raw":"Network","probe":"Local Probe","probe_raw":"Local Probe","status":"Down","status_raw":5,
           "message":"<div class=\\"status\\">Timeout (code: PE018)</div><div class=\\"moreicon\\"></div>",
           "message_raw":"Timeout (code: PE018)","lastvalue":"No data","lastvalue_raw":"","priority":"****","priority_raw":4,
           "downtimesince":"12 m 5 s","downtimesince_raw":725,"lastcheck":"01/12/2026 13:58:10 [4 s ago]","lastcheck_raw":46357.582,
           "parentid":2057,"parentid_raw":2057},
          {"objid":"3001","sensor":"Disk Free","device":"srv-file","group":"Servers","probe":"Local Probe","status":"Warning",
           "message":"Disk C: &lt; 10% free &amp; falling","lastvalue":"9 %","priority":"3","downtimesince":"","lastcheck":"",
           "parentid":"3000"},
          {"objid":4001,"sensor":"HTTP","device":"web","group":"Web","probe":"Remote","status":"Down (Acknowledged)",
           "status_raw":13,"message_raw":"Acknowledged by admin","lastvalue":"","priority_raw":3}
        ]}
        """

        let sensors = try PRTGParser.sensors(from: Data(json.utf8))

        XCTAssertEqual(sensors.count, 3)

        XCTAssertEqual(sensors[0].id, 2058)
        XCTAssertEqual(sensors[0].name, "Ping")
        XCTAssertEqual(sensors[0].device, "core-sw-01")
        XCTAssertEqual(sensors[0].status, .down)
        XCTAssertEqual(sensors[0].message, "Timeout (code: PE018)")
        XCTAssertEqual(sensors[0].priority, 4)
        XCTAssertEqual(sensors[0].downtimeSince, "12 m 5 s")
        XCTAssertEqual(sensors[0].parentID, 2057)

        XCTAssertEqual(sensors[1].id, 3001)
        XCTAssertEqual(sensors[1].status, .warning, "falls back to the status text")
        XCTAssertEqual(sensors[1].message, "Disk C: < 10% free & falling")
        XCTAssertEqual(sensors[1].priority, 3)
        XCTAssertEqual(sensors[1].parentID, 3000)

        XCTAssertEqual(sensors[2].status, .downAcknowledged)
        XCTAssertEqual(sensors[2].message, "Acknowledged by admin")
    }

    func testEmptySensorTable() throws {
        let json = #"{"prtg-version":"24.4.102.1351+","treesize":0,"sensors":[]}"#
        XCTAssertEqual(try PRTGParser.sensors(from: Data(json.utf8)), [])
    }

    func testToleratesRawControlCharacters() throws {
        // A raw newline and tab inside a string are invalid JSON; PRTG has been known to send them.
        let json = "{\"sensors\":[{\"objid\":1,\"sensor\":\"A\",\"status_raw\":5,\"message_raw\":\"line1\nline2\tend\"}]}"
        let sensors = try PRTGParser.sensors(from: Data(json.utf8))
        XCTAssertEqual(sensors.first?.message, "line1 line2 end")
    }

    func testRejectsHTMLLoginPage() {
        let html = "<html><head><title>PRTG Network Monitor</title></head><body><form action=\"/public/checklogin.htm\">login</form></body></html>"
        XCTAssertThrowsError(try PRTGParser.sensors(from: Data(html.utf8))) { error in
            XCTAssertEqual(error as? PRTGError, .unauthorized(nil))
        }
    }

    func testParsesSystemStatus() throws {
        let json = """
        {"NewMessages":"0","NewAlarms":"2","Alarms":"3","AckAlarms":"","PartialAlarms":"1","UnusualSens":"",
         "UpSens":"250","WarnSens":"4","PausedSens":"12","Version":"24.4.102.1351+","ReadOnlyUser":"false",
         "ReadOnlyAllowAcknowledge":"false","IsAdminUser":"true","Clock":"01/12/2026 14:00:00"}
        """

        let status = try PRTGParser.systemStatus(from: Data(json.utf8))

        XCTAssertEqual(status.version, "24.4.102.1351+")
        XCTAssertEqual(status.alarms, 3)
        XCTAssertEqual(status.acknowledgedAlarms, 0)
        XCTAssertEqual(status.partialAlarms, 1)
        XCTAssertEqual(status.warnings, 4)
        XCTAssertEqual(status.unusual, 0)
        XCTAssertEqual(status.up, 250)
        XCTAssertEqual(status.paused, 12)
        XCTAssertFalse(status.isReadOnlyUser)
        XCTAssertTrue(status.isAdminUser)
        XCTAssertTrue(status.canAcknowledge)
        XCTAssertTrue(status.canModify)
    }

    func testReadOnlyPermissions() throws {
        let json = #"{"ReadOnlyUser":"true","ReadOnlyAllowAcknowledge":"true"}"#
        let status = try PRTGParser.systemStatus(from: Data(json.utf8))
        XCTAssertTrue(status.canAcknowledge)
        XCTAssertFalse(status.canModify)
    }

    func testExtractsXMLErrorMessage() {
        let xml = #"<?xml version="1.0" encoding="UTF-8" ?><prtg><version>24.4</version><error>Unauthorized access</error></prtg>"#
        XCTAssertEqual(PRTGParser.errorMessage(from: Data(xml.utf8)), "Unauthorized access")
    }

    func testHTMLText() {
        XCTAssertEqual(HTMLText.plain("<b>Down</b><br/>since&nbsp;2&nbsp;h"), "Down since 2 h")
        XCTAssertEqual(HTMLText.plain("  plain  text "), "plain text")
        XCTAssertEqual(HTMLText.plain("a &amp;lt; b"), "a &lt; b", "&amp; is decoded last, once")
    }

    func testStatusTextFallback() {
        XCTAssertEqual(SensorStatus(text: "Down (Partial)"), .downPartial)
        XCTAssertEqual(SensorStatus(text: "down (acknowledged)"), .downAcknowledged)
        XCTAssertEqual(SensorStatus(text: "Paused by Schedule"), .pausedByUser)
        XCTAssertNil(SensorStatus(text: "Fehler"))
    }

    func testLenientValues() throws {
        let json = #"{"a":"12","b":7.0,"c":"","d":true,"e":"yes","f":null}"#
        guard case .object(let object) = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) else {
            return XCTFail("expected an object")
        }
        let record = LenientRecord(object)
        XCTAssertEqual(record.int("A"), 12)
        XCTAssertEqual(record.int("b"), 7)
        XCTAssertEqual(record.string("b"), "7")
        XCTAssertNil(record.int("c"))
        XCTAssertNil(record.nonEmptyString("c"))
        XCTAssertEqual(record.bool("d"), true)
        XCTAssertEqual(record.bool("e"), true)
        XCTAssertNil(record.string("f"))
    }
}
