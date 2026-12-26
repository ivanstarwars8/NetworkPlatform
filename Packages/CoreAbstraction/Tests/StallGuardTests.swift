import XCTest

final class StallGuardTests: XCTestCase {
    func testUnansweredUploadsRequireBothActivityAndTime() {
        var guardrail = StallGuard()
        XCTAssertEqual(guardrail.record(up: 0, down: 0, now: 0), .idle)
        for t in 1...10 {
            let expected: StallGuard.State = t < 4 ? .flowing : t < 8 ? .suspect : .stalled
            XCTAssertEqual(guardrail.record(up: UInt64(t) * 256, down: 0, now: Double(t)), expected)
        }
    }

    func testTwoOrThreeLongerIntervalsCanEstablishAStall() {
        for step in [3, 4, 5] {
            var guardrail = StallGuard()
            XCTAssertEqual(guardrail.record(up: 987, down: 456, now: 100), .idle)
            XCTAssertEqual(guardrail.record(up: 2000, down: 456, now: 100 + Double(step)), .flowing)
            let second = guardrail.record(up: 3000, down: 456, now: 100 + Double(2 * step))
            XCTAssertEqual(second, step == 3 ? .suspect : .stalled)
            XCTAssertEqual(guardrail.record(up: 4000, down: 456, now: 100 + Double(3 * step)), .stalled)
        }
    }

    func testAnyIncomingByteResetsEvenWhenUploadContinues() {
        var guardrail = stalled()
        XCTAssertEqual(guardrail.record(up: 8000, down: 51, now: 9), .flowing)
        XCTAssertEqual(guardrail.record(up: 9000, down: 51, now: 13), .flowing)
        XCTAssertEqual(guardrail.record(up: 9000, down: 52, now: 14), .flowing)
        XCTAssertEqual(guardrail.record(up: 9000, down: 52, now: 15), .idle)
    }

    func testKeepalivesAndIdleNeverPromoteOneLargeWrite() {
        var guardrail = StallGuard()
        XCTAssertEqual(guardrail.record(up: 0, down: 12, now: 0), .idle)
        XCTAssertEqual(guardrail.record(up: 1_000_000, down: 12, now: 5), .flowing)
        for t in 6...35 {
            let total = 1_000_000 + UInt64(t / 3) * 64
            XCTAssertEqual(guardrail.record(up: total, down: 12, now: Double(t)), .idle)
        }
        XCTAssertEqual(guardrail.record(up: 2_000_000, down: 12, now: 36), .flowing)
    }

    func testShortBurstAfterSlowPollIsNotSustainedActivity() {
        var guardrail = StallGuard()
        XCTAssertEqual(guardrail.record(up: 0, down: 0, now: 0), .idle)
        for index in 0...10 {
            let time = 6.0 + Double(index) / 10
            XCTAssertEqual(guardrail.record(up: UInt64(index + 1) * 512, down: 0, now: time), .flowing)
        }
        XCTAssertEqual(guardrail.record(up: 5632, down: 0, now: 10), .idle)
        XCTAssertEqual(guardrail.record(up: 9999, down: 0, now: 11), .flowing)
    }

    func testIdleClearsStallButBriefPauseDoesNotLoseEvidence() {
        var guardrail = stalled()
        XCTAssertEqual(guardrail.record(up: 2000, down: 50, now: 9), .idle)
        XCTAssertEqual(guardrail.record(up: 3000, down: 50, now: 10), .stalled)
        XCTAssertEqual(guardrail.record(up: 3000, down: 50, now: 13), .idle)
        XCTAssertEqual(guardrail.record(up: 4000, down: 50, now: 14), .flowing)
    }

    func testLostSampleSleepOrClockResetRebasesCounters() {
        for now in [8.0, 7.0, 14.01, 7200.0] {
            var guardrail = stalled()
            XCTAssertEqual(guardrail.record(up: 5000, down: 50, now: now), .idle)
            XCTAssertEqual(guardrail.record(up: 6000, down: 50, now: now + 4), .flowing)
        }
    }

    func testInvalidTimestampsDropBaseline() {
        for now in [Double.nan, .infinity, -.infinity] {
            var guardrail = stalled()
            XCTAssertEqual(guardrail.record(up: 3000, down: 50, now: now), .idle)
            XCTAssertEqual(guardrail.record(up: 4000, down: 50, now: 9), .idle)
            XCTAssertEqual(guardrail.record(up: 5000, down: 50, now: 10), .flowing)
        }
    }

    func testEitherCounterResetAndOverflowBoundaryAreSafe() {
        for (up, down) in [(0, 50), (3000, 0), (0, 0)] {
            var guardrail = stalled()
            XCTAssertEqual(guardrail.record(up: UInt64(up), down: UInt64(down), now: 9), .idle)
            XCTAssertEqual(guardrail.record(up: .max, down: UInt64(down), now: 12), .flowing)
            XCTAssertEqual(guardrail.record(up: 0, down: UInt64(down), now: 15), .idle)
        }
    }

    private func stalled() -> StallGuard {
        var guardrail = StallGuard()
        XCTAssertEqual(guardrail.record(up: 0, down: 50, now: 0), .idle)
        XCTAssertEqual(guardrail.record(up: 1000, down: 50, now: 4), .flowing)
        XCTAssertEqual(guardrail.record(up: 2000, down: 50, now: 8), .stalled)
        return guardrail
    }
}

final class FlowWatchTests: XCTestCase {
    @discardableResult
    private func tick(_ watch: inout FlowWatch, _ t: Int, down: UInt64 = 0, delivered: UInt64? = nil,
                      refused: UInt64 = 0, auto: Bool = true, economy: Bool = false) -> Bool {
        let bytes = UInt64(t + 1) * 1024
        return watch.record(sent: bytes, delivered: delivered ?? down, refused: refused, up: bytes,
                            down: down, now: Double(t), canRecover: auto, economical: economy)
    }

    func testRealResponseVersusLocalACKsAndManualPin() {
        var watch = FlowWatch()
        for t in stride(from: 0, through: 10, by: 2) {
            XCTAssertFalse(tick(&watch, t, delivered: UInt64(t * 40), auto: false))
        }
        XCTAssertEqual(watch.report.phase, .stalled)
        XCTAssertEqual(watch.report.checks, 0)
        XCTAssertTrue(tick(&watch, 12, delivered: 480))
        XCTAssertEqual(watch.report.phase, .testing)
        watch.finish(selected: true)
        XCTAssertEqual(watch.report.selections, 1)
        XCTAssertFalse(tick(&watch, 14, down: 8192))
        XCTAssertEqual(watch.report.phase, .observing)
    }

    func testNoChecksForRefusedLocalWrites() {
        var watch = FlowWatch()
        for t in stride(from: 0, through: 30, by: 2) {
            XCTAssertFalse(tick(&watch, t, refused: UInt64(t + 1)))
        }
        XCTAssertEqual(watch.report.phase, .writeError)
        XCTAssertEqual(watch.report.toDevice, 0)
        XCTAssertEqual(watch.snapshot(at: 60).phase, .observing)
    }

    func testLimitIncludesPathChangesAndFailedAttempts() {
        var watch = FlowWatch()
        var attempts: [Int] = []
        for t in stride(from: 0, through: 598, by: 2) {
            if tick(&watch, t) {
                attempts.append(t)
                watch.finish(selected: false)
                XCTAssertEqual(watch.report.phase, .noReply)
                watch.resetPath()
            }
        }
        XCTAssertEqual(attempts, [8,54,100])
        XCTAssertEqual(watch.report.checks, 3)
        XCTAssertEqual(watch.report.selections, 0)
    }

    func testConstrainedPathCooldown() {
        var watch = FlowWatch()
        var attempts: [Int] = []
        for t in stride(from: 0, through: 140, by: 2) {
            if tick(&watch, t, economy: true) {
                attempts.append(t)
                watch.finish(selected: true)
            }
        }
        XCTAssertEqual(attempts, [8,128])
    }

    func testRecoveryDoesNotCountAsFullPayloadAndCannotChangeTheTarget() throws {
        let wire = #"{"winner":"a","elapsedMs":500,"members":[{"tag":"a","status":"reachable","failure":"","reason":"","ttfbMs":98,"elapsedMs":499,"bytes":0,"ms16":0,"ms32":0,"ms64":0}]}"#
        let report = try JSONDecoder().decode(SmartCheckResult.self, from: Data(wire.utf8))
        XCTAssertFalse(report.verified)
        XCTAssertTrue(report.reachable)
        let m = SmartCheckPlan.Member(tag: "p1", key: String(repeating: "a", count: 32))
        var request = SmartCheckPlan(group: "auto", url: SmartCheckPlan.recoveryURL, members: [m],
                                     recheck: false, economical: false, recovery204: true, recover: true)
        try request.validate()
        request.url = "https://check.example/other"
        XCTAssertThrowsError(try request.validate())
    }
}
