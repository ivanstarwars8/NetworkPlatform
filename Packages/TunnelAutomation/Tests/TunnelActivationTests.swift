import XCTest
@testable import TunnelAutomation

final class TunnelActivationTests: XCTestCase {
    private enum MockError: Error { case disabled, stale, denied }

    @MainActor
    private final class Preferences {
        var disk: TunnelActivation.State
        var live: TunnelActivation.State = .ready
        var events: [String] = []
        var failStart: [MockError] = []
        var failSave: MockError?
        var rejectSave = false
        init(_ disk: TunnelActivation.State) { self.disk = disk }
        func connect() async throws {
            try await TunnelActivation.run(load: {
                self.events.append("load")
                self.live = self.disk
            }, inspect: { self.live }, saveEnabled: {
                self.events.append("enable")
                if let error = self.failSave {
                    self.failSave = nil
                    throw error
                }
                self.live = .ready
                if !self.rejectSave { self.disk = .ready }
            }, launch: {
                self.events.append("launch")
                if !self.failStart.isEmpty {
                    self.disk = .disabled
                    throw self.failStart.removeFirst()
                }
            }, retryable: { error in
                guard let e = error as? MockError else { return false }
                return e == .disabled || e == .stale
            })
        }
    }

    @MainActor func testPreviouslyEnabledLocalManagerButDisabledOnDisk() async throws {
        let p = Preferences(.disabled)
        try await p.connect()
        XCTAssertEqual(p.events, ["load", "enable", "load", "launch"])
    }

    @MainActor func testCorrectProviderAlreadyEnabledNeedsNoSave() async throws {
        let p = Preferences(.ready)
        try await p.connect()
        XCTAssertEqual(p.events, ["load", "launch"])
    }

    @MainActor func testSwitchExtensionSavesAndVerifies() async throws {
        let p = Preferences(.needsUpdate)
        try await p.connect()
        XCTAssertEqual(p.events, ["load", "enable", "load", "launch"])
    }

    @MainActor func testConfigurationDisabledBetweenLoadAndStart() async throws {
        let p = Preferences(.ready)
        p.failStart = [.disabled]
        try await p.connect()
        XCTAssertEqual(p.events, ["load", "launch", "load", "enable", "load", "launch"])
    }

    @MainActor func testDisabledTwiceIsTerminal() async {
        let p = Preferences(.ready)
        p.failStart = [.disabled, .disabled]
        do { try await p.connect(); XCTFail() } catch { XCTAssertEqual(error as? MockError, .disabled) }
        XCTAssertEqual(p.events.filter { $0 == "launch" }.count, 2)
    }

    @MainActor func testConcurrentPreferenceChangeRefreshesBeforeWritingAgain() async throws {
        let p = Preferences(.disabled)
        p.failSave = .stale
        try await p.connect()
        XCTAssertEqual(p.events, ["load", "enable", "load", "enable", "load", "launch"])
    }

    @MainActor func testNoLaunchWhenSystemRefusesEnable() async {
        let p = Preferences(.disabled)
        p.rejectSave = true
        do { try await p.connect(); XCTFail() } catch {
            XCTAssertEqual(error as? TunnelActivation.Failure, .stillDisabled)
        }
        XCTAssertEqual(p.events, ["load", "enable", "load"])
    }

    @MainActor func testNoRetryOnDeniedPermission() async {
        let p = Preferences(.disabled)
        p.failSave = .denied
        do { try await p.connect(); XCTFail() } catch { XCTAssertEqual(error as? MockError, .denied) }
        XCTAssertEqual(p.events, ["load", "enable"])
    }

    @MainActor func testNoMutationOnBusyOrUnknownManager() async {
        for state in [TunnelActivation.State.busy, .unavailable] {
            let p = Preferences(state)
            do { try await p.connect(); XCTFail() } catch {
                XCTAssertEqual(error as? TunnelActivation.Failure, state == .busy ? .busy : .unavailable)
            }
            XCTAssertEqual(p.events, ["load"])
        }
    }
}
