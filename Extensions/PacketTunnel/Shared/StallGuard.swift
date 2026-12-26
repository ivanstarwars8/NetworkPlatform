// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
import Foundation

/// A passive indication of sustained one-way traffic, not proof that the route failed.
/// Feed cumulative byte counters for one tunnel at 1–5 s intervals with a monotonic
/// timestamp in seconds. Use a fresh guard after a reconnect or a network switch.
struct StallGuard: Sendable {
    enum State: String, Sendable {
        case idle, flowing, suspect, stalled
    }

    private struct Reading: Sendable {
        let up: UInt64
        let down: UInt64
        let time: TimeInterval
    }

    private struct UploadRun: Sendable {
        let start: TimeInterval
        let firstActive: TimeInterval
        var lastActive: TimeInterval
    }

    private var previous: Reading?
    private var run: UploadRun?

    // Project heuristics. Require meaningful output in separate intervals. A single
    // large write followed by silence must never become a stall just by aging.
    private static let minimumUpload: UInt64 = 256
    private static let maximumGap: TimeInterval = 6
    private static let quietReset: TimeInterval = 3
    private static let suspectAfter: TimeInterval = 4
    private static let stalledAfter: TimeInterval = 8

    mutating func record(up: UInt64, down: UInt64, now: TimeInterval) -> State {
        guard now.isFinite else {
            self = StallGuard()
            return .idle
        }
        defer { previous = Reading(up: up, down: down, time: now) }
        guard let last = previous, now > last.time, now - last.time <= Self.maximumGap,
              up >= last.up, down >= last.down else {
            run = nil
            return .idle
        }
        if down > last.down {
            run = nil
            return .flowing
        }
        guard up - last.up >= Self.minimumUpload else {
            if let active = run, now - active.lastActive >= Self.quietReset { run = nil }
            return .idle
        }
        guard let active = run else {
            run = UploadRun(start: last.time, firstActive: now, lastActive: now)
            return .flowing
        }
        run?.lastActive = now
        // At least two distinct active observations separated in time. A slow
        // initial poll followed by a near-immediate second poll is still one burst.
        let duration = now - active.start
        let spread = now - active.firstActive
        if duration >= Self.stalledAfter && spread >= 3 { return .stalled }
        if duration >= Self.suspectAfter && spread >= 2 { return .suspect }
        return .flowing
    }
}
