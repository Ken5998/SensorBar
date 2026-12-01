import XCTest
@testable import PRTGKit

final class AlarmTrackerTests: XCTestCase {
    private func sensor(_ id: Int, _ status: SensorStatus) -> PRTGSensor {
        PRTGSensor(id: id, name: "S\(id)", status: status)
    }

    private func kinds(_ events: [AlarmEvent]) -> [String] {
        events.map { "\($0.kind)#\($0.sensor.id)" }
    }

    func testFirstSnapshotIsOnlyABaseline() {
        var tracker = AlarmTracker()
        XCTAssertFalse(tracker.hasBaseline)
        XCTAssertTrue(tracker.update(with: [sensor(1, .down), sensor(2, .warning)]).isEmpty)
        XCTAssertTrue(tracker.hasBaseline)
    }

    func testReportsNewAlarmsBeforeWarnings() {
        var tracker = AlarmTracker()
        _ = tracker.update(with: [])
        let events = tracker.update(with: [sensor(2, .warning), sensor(1, .down), sensor(3, .downAcknowledged)])
        XCTAssertEqual(kinds(events), ["alarm#1", "warning#2"])
    }

    func testDoesNotRepeatPersistentAlarms() {
        var tracker = AlarmTracker()
        _ = tracker.update(with: [sensor(1, .down)])
        XCTAssertTrue(tracker.update(with: [sensor(1, .down)]).isEmpty)
        XCTAssertTrue(tracker.update(with: [sensor(1, .downPartial)]).isEmpty)
    }

    func testWarningThatEscalatesIsAnAlarm() {
        var tracker = AlarmTracker()
        _ = tracker.update(with: [sensor(1, .warning)])
        XCTAssertEqual(kinds(tracker.update(with: [sensor(1, .down)])), ["alarm#1"])
    }

    func testDownThatImprovesToWarningIsQuiet() {
        var tracker = AlarmTracker()
        _ = tracker.update(with: [sensor(1, .down)])
        XCTAssertTrue(tracker.update(with: [sensor(1, .warning)]).isEmpty)
    }

    func testExpiredAcknowledgementAlarmsAgain() {
        var tracker = AlarmTracker()
        _ = tracker.update(with: [sensor(1, .downAcknowledged)])
        XCTAssertEqual(kinds(tracker.update(with: [sensor(1, .down)])), ["alarm#1"])
    }

    func testRecoveries() {
        var tracker = AlarmTracker()
        _ = tracker.update(with: [sensor(1, .down), sensor(2, .warning), sensor(3, .downAcknowledged)])
        XCTAssertEqual(kinds(tracker.update(with: [])), ["recovered#1", "recovered#3"])
    }

    func testResetStartsANewBaseline() {
        var tracker = AlarmTracker()
        _ = tracker.update(with: [])
        tracker.reset()
        XCTAssertTrue(tracker.update(with: [sensor(1, .down)]).isEmpty)
    }
}
