import Foundation
import XCTest

final class SmartCheckTests: XCTestCase {
    func testAddressAndLimit() throws {
        for rejected in ["http://check.example", "https://foo.local/", "https://127.0.0.1", "https://host",
                         "https://u@check.example/", "https://check.example:8080/", "https://check.example/?secret=1",
                         "https://check.example/#token", "https://[::1]/"] {
            XCTAssertFalse(SmartCheckPlan.allowed(rejected))
        }
        let m = SmartCheckPlan.Member(tag: "p1", key: String(repeating: "a", count: 32))
        var request = SmartCheckPlan(group: "auto", url: "https://check.example/64k",
                                     members: [m], recheck: true, economical: false)
        try request.validate()
        request.members.append(m)
        XCTAssertThrowsError(try request.validate())
    }

    func testOnlyVerifiedFullPayloadCounts() throws {
        let wire = #"{"winner":"a","elapsedMs":500,"members":[{"tag":"a","status":"ready","failure":"","reason":"","ttfbMs":98,"elapsedMs":499,"bytes":65536,"ms16":112,"ms32":146,"ms64":499}]}"#
        var report = try JSONDecoder().decode(SmartCheckResult.self, from: Data(wire.utf8))
        XCTAssertTrue(report.verified)
        report.members[0].bytes = 16384
        XCTAssertFalse(report.verified)
        report.members[0].bytes = 65536
        report.elapsedMs = 3001
        XCTAssertFalse(report.verified)
    }

    func testPriorAndHysteresis() {
        let now = Date()
        var history = SmartPrior(updated: now)
        var sample = SmartCheckResult.Sample(tag: "x", status: "ready", failure: "", reason: "", ttfbMs: 120,
            elapsedMs: 260, bytes: 65536, ms16: 190, ms32: 224, ms64: 260)
        history.record(sample, at: now)
        let baseline = history.score(at: now)
        sample.status = "cancelled"
        history.record(sample, at: now)
        XCTAssertEqual(history.score(at: now), baseline)
        sample.status = "degraded"
        sample.failure = "soft"
        history.record(sample, at: now)
        XCTAssertLessThan(history.score(at: now), 0)
        XCTAssertEqual(history.cooldown, now.addingTimeInterval(5))
        XCTAssertEqual(history.lastSuccess, now)
        history.record(sample, at: now)
        XCTAssertEqual(history.cooldown, now.addingTimeInterval(10))
        XCTAssertEqual(history.score(at: now.addingTimeInterval(86401)), 0)
    }
}
