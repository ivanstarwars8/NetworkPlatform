// compiled on macOS CI, never run: Xcode 16.4, iOS/iPadOS, macOS, tvOS, visionOS, flavours XrayOnly,
// MihomoOnly and Dual, unsigned (CODE_SIGNING_ALLOWED=NO), GitHub Actions run 46079098963 (workflow apple.yml)
//
// Minimal Packet Tunnel host (ADR-0001 §4, ADR-0003 §2–3).
//
// What it does: takes a start reference (from the app) or its own snapshot
// (when the system starts it), applies the interface settings, drives one
// engine through `CoreLifecycle`, answers app messages, watches the engine
// and the memory pressure of the process, forwards sleep and wake.
//
// The order of operations (start, rollback, stop, their overlap) lives in
// TunnelSession.swift, which is tested on Linux; this file only supplies the
// Network Extension calls. See Documentation/Architecture/control-plane-lifecycle.md.
//
// Rules this file keeps:
// - Every wait on the engine has a deadline (`TunnelDeadlines`).
// - An engine call that never returns leaves the process unusable (one
//   engine instance per process, ADR-0001). The process then exits after
//   reporting the failure: the emergency path of ADR-0001 §4.
// - No task captures the provider strongly, and nothing non-Sendable crosses
//   a task boundary except through `ProviderReference`.
//
// Engines: this file is compiled into one extension target per engine
// (Apps/project.yml), each with exactly one engine condition. The Xray
// extension (`NP_ENGINE_XRAY`) registers `XrayCore` (Packages/EngineXray),
// the Mihomo extension (`NP_ENGINE_MIHOMO`) registers `MihomoCore`
// (Packages/EngineMihomo); both run over the C archive of their bridge
// (BridgeBinding.swift) with the packet pump on `packetFlow`. A start request
// for the other engine ends with `core_not_registered`: the app picks the
// extension by engine (TunnelEngineCatalog). Nothing of this has run on a device.
//
// What is missing, and therefore what this file cannot do yet:
// - The utun file descriptor is not located (ADR-0001 §4, risk R-08), so
//   `CoreStartOptions.tunnelFileDescriptor` is always `nil`.
// - Network path changes are not observed.

import CoreAbstraction
#if NP_ENGINE_XRAY || NP_ENGINE_MIHOMO
import EngineBridge
#endif
#if NP_ENGINE_XRAY
import EngineXray
#elseif NP_ENGINE_MIHOMO
import EngineMihomo
#endif
import Foundation
import NetworkExtension
import os

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "NetworkPlatform.PacketTunnel", category: "tunnel")

    /// The engines linked into this extension. One engine per tunnel process
    /// (ADR-0001 §3, rule 1). Filled by `registerEngines()` on the first start.
    private let registry = CoreRegistry()

    private let session = TunnelSession()
    private let smart = SmartSession()
    private let memoryMonitor = MemoryPressureMonitor()

    private let deadlines = TunnelDeadlines.standard

    #if NP_ENGINE_XRAY || NP_ENGINE_MIHOMO
    /// Error-level engine log records for the diagnostics request (bounded; filled off the packet path).
    private let recentErrors = RecentEngineErrors()
    #endif

    // MARK: Start and stop

    override func startTunnel(options: [String: NSObject]?) async throws {
        #if NP_ENGINE_XRAY || NP_ENGINE_MIHOMO
        let abi = BridgeInfo.abiVersion
        log.info("\(BridgeInfo.engine, privacy: .public) bridge linked, abi \(abi), \(BridgeInfo.versionJSON(), privacy: .public)")
        if abi != BridgeInfo.expectedABIVersion {
            log.error("\(BridgeInfo.engine, privacy: .public) bridge abi \(abi) differs from the expected \(BridgeInfo.expectedABIVersion)")
        }
        #endif
        registerEngines()
        do {
            // Decoded here, synchronously: the options dictionary is not
            // Sendable and must not travel further.
            let reference = try TunnelStartReference.from(startOptions: options)
            // Not fatal when unavailable: a start with a fresh request does
            // not need the snapshot, it only cannot save one.
            let snapshots = try? ConfigurationSnapshotStore.inOwnContainer()
            let registry = self.registry

            let request = try await TunnelRunner.start(session: session, deadlines: deadlines, hooks: makeHooks()) {
                let request: TunnelStartRequest
                if let reference = reference {
                    #if os(iOS) && NP_ENGINE_MIHOMO
                    request = try ScopeHandoff.consume(reference)
                    #else
                    let handoff = ConfigurationHandoff(directory: try ConfigurationHandoff.sharedDirectory())
                    // ADR-0008: both sides remove leftovers older than `staleAfter`.
                    defer { handoff.removeStale() }
                    request = try handoff.consume(reference)
                    #endif
                } else if let saved = try snapshots?.load() {
                    // Started by the system: the last successful request is reused.
                    request = saved
                } else {
                    throw TunnelIPCError(.noConfiguration, "no start reference and no saved snapshot")
                }
                // Fails before the interface is touched when the engine is
                // not in this build.
                return (request, try registry.makeCore(CoreIdentifier(request.coreID)))
            }

            let provider = ProviderReference(self)
            await smart.running(core: await session.lifecycle, manualPlan: request.groupSelection == nil ? nil : request.smartCheck,
                                seconds: reference == nil ? nil : request.timerSeconds) {
                provider.cancelTunnel(with: NSError(domain: "SmartEngine.Timer", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Время сессии истекло."]))
            }
            startMemoryMonitor()
            if !(await session.isActive) {
                // A stop won the race right after the start completed.
                memoryMonitor.stop()
            }
            if reference != nil, let snapshots = snapshots {
                do {
                    try snapshots.save(request)
                } catch {
                    // The tunnel works; only system-initiated starts are affected.
                    log.error("snapshot was not saved: \(TunnelRunner.describe(error), privacy: .public)")
                }
            }
        } catch {
            await smart.stop()
            // The description never contains the configuration: `CoreError`
            // and `TunnelIPCError` carry codes and bounded messages only.
            log.error("start failed: \(TunnelRunner.describe(error), privacy: .public)")
            throw PacketTunnelProvider.bridged(error)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason) async {
        await smart.stop()
        log.info("stop requested, reason \(reason.rawValue)")
        memoryMonitor.stop()
        await TunnelRunner.stop(session: session, deadlines: deadlines, hooks: makeHooks())
    }

    /// The platform calls the session logic needs. The closures are used
    /// only by the call they are passed to and do not outlive it.
    private func makeHooks() -> TunnelHostHooks {
        let log = self.log
        let exitGrace = deadlines.exitGrace
        let verifier = smart
        return TunnelHostHooks(
            applySettings: { [unowned self] plan in
                try await self.setTunnelNetworkSettings(TunnelNetworkSettingsBuilder.makeSettings(for: plan))
            },
            clearSettings: { [unowned self] in
                try await self.setTunnelNetworkSettings(nil)
            },
            makeWatchdog: { [unowned self] lifecycle in
                self.makeWatchdog(for: lifecycle)
            },
            engineWedged: {
                log.fault("engine did not stop in time, the tunnel process will exit")
                DispatchQueue.global().asyncAfter(deadline: .now() + exitGrace) {
                    exit(EXIT_FAILURE)
                }
            },
            log: { message in
                log.error("\(message, privacy: .public)")
            },
            verify: { plan, core in try await verifier.start(plan, core: core) }
        )
    }

    /// Registers the engine of this extension once per process. The factory
    /// runs when a start request names the engine.
    private func registerEngines() {
        #if NP_ENGINE_XRAY || NP_ENGINE_MIHOMO
        let bridge = CBridgeBinding()
        let io = PacketTunnelFlowIO(flow: packetFlow)
        let events = makeEngineEvents()
        #if NP_ENGINE_XRAY
        guard registry.descriptor(for: XrayCore.identifier) == nil else { return }
        let descriptor = XrayCore.makeDescriptor(bridge: bridge)
        // The bridge's `mobile` memory profile; its values live in the bridge
        // (Documentation/Performance/memory-budget.md). Measured on Linux only,
        // not on a device (E-4).
        let fixedSettings = BridgeCoreSettings.packetTunnel
        let factory: @Sendable () -> any NetworkCore = {
            XrayCore(bridge: bridge, packetIO: io, descriptor: descriptor, settings: fixedSettings, events: events)
        }
        #else
        guard registry.descriptor(for: MihomoCore.identifier) == nil else { return }
        let descriptor = MihomoCore.makeDescriptor(bridge: bridge)
        // `mobile` profile as for Xray (memory-budget.md §10); the core's home
        // (cache.db, provider caches) in the extension's own caches directory.
        var fixedSettings = MihomoCoreSettings.packetTunnel
        fixedSettings.homeDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("mihomo", isDirectory: true).path
        let settings = fixedSettings
        let factory: @Sendable () -> any NetworkCore = {
            MihomoCore(bridge: bridge, packetIO: io, descriptor: descriptor, settings: settings, events: events)
        }
        #endif
        do {
            try registry.register(descriptor, factory: factory)
            log.info("engine registered: \(descriptor.id.rawValue, privacy: .public) \(descriptor.version, privacy: .public)")
        } catch {
            log.error("engine registration failed: \(TunnelRunner.describe(error), privacy: .public)")
        }
        #endif
    }

    #if NP_ENGINE_XRAY || NP_ENGINE_MIHOMO
    /// Callbacks of the adapter: an engine that stops by itself goes to the
    /// lifecycle (watchdog); log records go to the unified log.
    private func makeEngineEvents() -> BridgeCoreEvents {
        let session = self.session
        let log = self.log
        let engine = BridgeInfo.engine
        let recentErrors = self.recentErrors
        var events = BridgeCoreEvents(
            unexpectedExit: { message in
                log.error("\(message, privacy: .public)")
                Task {
                    if let lifecycle = await session.lifecycle {
                        await lifecycle.reportUnexpectedExit(message)
                    }
                }
            },
            log: { record in
                recentErrors.note(record)
                // Core messages may name destinations: private (ADR-0003 §4).
                log.log(
                    level: PacketTunnelProvider.logType(record.level),
                    "\(engine, privacy: .public) \(record.kind, privacy: .public): \(record.message, privacy: .private)"
                )
            }
        )
        let monitor = smart
        events.sample = { [weak monitor] counters, now in
            Task { await monitor?.observe(counters, now: now) }
        }
        return events
    }
    #endif

    private static func logType(_ level: String?) -> OSLogType {
        switch level {
        case "debug": return .debug
        case "info": return .info
        case "error": return .error
        default: return .default
        }
    }

    private func startMemoryMonitor() {
        let session = self.session
        let timeout = deadlines.systemEvent
        memoryMonitor.start { [log] level, footprint in
            log.warning("memory pressure \(level.rawValue, privacy: .public), footprint \(footprint ?? 0) bytes")
            let mapped: CoreMemoryPressureLevel = level == .critical ? .critical : .warning
            Task { await session.forwardMemoryPressure(mapped, timeout: timeout) }
        }
    }

    /// Watchdog (ADR-0001 §4): an engine that stops by itself must take the
    /// tunnel down, otherwise the interface keeps capturing traffic that
    /// nothing forwards.
    private func makeWatchdog(for lifecycle: CoreLifecycle) -> Task<Void, Never> {
        let provider = ProviderReference(self)
        let log = self.log
        return Task {
            for await state in await lifecycle.stateUpdates() {
                if Task.isCancelled { return }
                if state == .failed {
                    let failure: Error = await lifecycle.lastError ?? CoreError.unexpectedExit(message: "engine failed")
                    if Task.isCancelled { return }
                    log.error("engine failed, cancelling tunnel: \(TunnelRunner.describe(failure), privacy: .public)")
                    provider.cancelTunnel(with: PacketTunnelProvider.bridged(failure))
                    return
                }
                if state == .idle { return }
            }
        }
    }

    // MARK: Sleep and wake

    override func sleep() async {
        // Bounded: the system waits for this before the device sleeps.
        guard let lifecycle = await session.lifecycle else { return }
        let delivered = await lifecycle.deliver(.willSleep, timeout: deadlines.systemEvent)
        log.info("sleep, engine notified: \(delivered)")
    }

    override func wake() {
        let session = self.session
        let log = self.log
        let timeout = deadlines.systemEvent
        Task {
            guard let lifecycle = await session.lifecycle else { return }
            let delivered = await lifecycle.deliver(.didWake, timeout: timeout)
            log.info("wake, engine notified: \(delivered)")
        }
    }

    // MARK: App messages

    override func handleAppMessage(_ messageData: Data) async -> Data? {
        let response = await respond(to: messageData)
        return TunnelExchange.encode(response)
    }

    private func respond(to messageData: Data) async -> TunnelResponse {
        let request: TunnelRequest
        switch TunnelExchange.decodeRequest(messageData) {
        case let .rejection(response):
            return response
        case let .request(decoded):
            request = decoded
        }

        switch request.body {
        case .status:
            return TunnelResponse(version: TunnelIPC.protocolVersion, id: request.id, outcome: .status(await statusReport()))
        case .statistics:
            guard let lifecycle = await session.lifecycle else {
                return TunnelExchange.failure(id: request.id, .notRunning, "no engine is running")
            }
            do {
                // Bounded: an engine that does not answer must not keep the
                // app's request, and this task, alive.
                let statistics = try await CoreDeadline.run(.statistics, timeout: deadlines.statistics) {
                    try await lifecycle.statistics()
                }
                let outbounds = statistics.outbounds
                    .sorted { $0.key < $1.key }
                    .prefix(TunnelTrafficReport.maximumOutbounds)
                    .map { TunnelTrafficReport.Outbound(tag: $0.key, uplinkBytes: $0.value.uplinkBytes, downlinkBytes: $0.value.downlinkBytes) }
                let report = TunnelTrafficReport(
                    flow: await smart.flowReport(),
                    uplinkBytes: statistics.traffic.uplinkBytes,
                    downlinkBytes: statistics.traffic.downlinkBytes,
                    outbounds: outbounds.isEmpty ? nil : Array(outbounds),
                    activeConnections: statistics.activeConnections,
                    uptimeSeconds: statistics.uptime
                )
                return TunnelResponse(version: TunnelIPC.protocolVersion, id: request.id, outcome: .statistics(report))
            } catch {
                return engineFailure(error, id: request.id)
            }
        case .groups:
            guard let lifecycle = await session.lifecycle else {
                return TunnelExchange.failure(id: request.id, .notRunning, "no engine is running")
            }
            do {
                // In-process state of the engine only; bounded like statistics.
                let groups = try await CoreDeadline.run(.statistics, timeout: deadlines.statistics) {
                    try await lifecycle.groupObservations()
                }
                var report = TunnelGroupReport(groups: groups.map { group in
                    TunnelGroupReport.Group(
                        tag: group.tag, kind: group.kind, current: group.current, pinned: group.pinned,
                        members: group.members.map {
                            TunnelGroupReport.Member(
                                tag: $0.tag, alive: $0.alive, delayMilliseconds: $0.delayMilliseconds,
                                lastTry: $0.lastTry, lastSeen: $0.lastSeen
                            )
                        }
                    )
                })
                report.smartResult = await smart.result
                return TunnelResponse(version: TunnelIPC.protocolVersion, id: request.id, outcome: .groups(report))
            } catch {
                return engineFailure(error, id: request.id)
            }
        case .smartCheck:
            do {
                try await smart.check()
                return TunnelResponse(version: TunnelIPC.protocolVersion, id: request.id, outcome: .done)
            } catch {
                return TunnelExchange.failure(id: request.id, .notRunning, "smart check unavailable")
            }
        case .selectMember:
            guard let lifecycle = await session.lifecycle else {
                return TunnelExchange.failure(id: request.id, .notRunning, "no engine is running")
            }
            guard let selection = request.selection else {
                return TunnelExchange.failure(id: request.id, .malformedRequest, "selectMember without a selection")
            }
            await smart.manual(selection)
            do {
                try await CoreDeadline.run(.statistics, timeout: deadlines.statistics) {
                    try await lifecycle.selectGroupMember(group: selection.group, member: selection.member)
                }
                // Tags are engine names (`proxy-NNNN`), not addresses: safe to log.
                log.info("group \(selection.group, privacy: .public) member \(selection.member ?? "auto", privacy: .public)")
                return TunnelResponse(version: TunnelIPC.protocolVersion, id: request.id, outcome: .done)
            } catch {
                return engineFailure(error, id: request.id)
            }
        case .connections:
            guard let lifecycle = await session.lifecycle else {
                return TunnelExchange.failure(id: request.id, .notRunning, "no engine is running")
            }
            do {
                // Read only when the app asks (the analyser, at most once per second while visible); bounded
                // like statistics. Destinations are not logged.
                let snapshot = try await CoreDeadline.run(.statistics, timeout: deadlines.statistics) {
                    try await lifecycle.connections(limit: TunnelConnectionReport.maximumItems)
                }
                let items = snapshot.items.prefix(TunnelConnectionReport.maximumItems).map { item in
                    TunnelConnectionReport.Item(
                        id: TunnelConnectionReport.bounded(item.id, limit: TunnelConnectionReport.maximumTagBytes),
                        network: TunnelConnectionReport.bounded(item.network, limit: TunnelConnectionReport.maximumTagBytes),
                        destination: TunnelConnectionReport.bounded(item.destination),
                        rule: item.rule.map { TunnelConnectionReport.bounded($0) },
                        chain: item.chain.prefix(TunnelConnectionReport.maximumChainLength).map {
                            TunnelConnectionReport.bounded($0, limit: TunnelConnectionReport.maximumTagBytes)
                        },
                        uploadBytes: item.uploadBytes,
                        downloadBytes: item.downloadBytes,
                        startedAt: item.startedAt
                    )
                }
                let report = TunnelConnectionReport(total: snapshot.total, items: Array(items))
                return TunnelResponse(version: TunnelIPC.protocolVersion, id: request.id, outcome: .connections(report))
            } catch {
                let normalised = CoreError.normalise(error, during: .statistics)
                return TunnelExchange.failure(
                    id: request.id,
                    TunnelIPCError.Code(rawValue: normalised.code),
                    normalised.description
                )
            }
        case .diagnostics:
            return TunnelResponse(version: TunnelIPC.protocolVersion, id: request.id, outcome: .diagnostics(await diagnostics()))
        }
    }

    private func engineFailure(_ error: Error, id: UInt64) -> TunnelResponse {
        let normalised = CoreError.normalise(error, during: .statistics)
        return TunnelExchange.failure(id: id, TunnelIPCError.Code(rawValue: normalised.code), normalised.description)
    }

    /// Engine diagnostics for the Профи screen. The bridge calls (`npb_version`, `npb_health`, `npb_memory`)
    /// are valid in every state and cheap (runtime/metrics, no stop-the-world); they run off the cooperative
    /// pool with the statistics deadline so that a stuck bridge cannot hold the app's request.
    private func diagnostics() async -> TunnelEngineDiagnostics {
        let status = await statusReport()
        var report = TunnelEngineDiagnostics(
            coreID: status.coreID,
            coreVersion: nil,
            goVersion: nil,
            bridgeABI: nil,
            coreState: status.coreState,
            uptimeSeconds: nil,
            goHeapLiveBytes: nil,
            goHeapObjectsBytes: nil,
            goMappedBytes: nil,
            goStacksBytes: nil,
            goroutines: nil,
            gcCycles: nil,
            goMemoryLimitBytes: nil,
            physicalFootprintBytes: status.physicalFootprintBytes,
            memoryPressureWarnings: status.memoryPressureWarnings,
            memoryPressureCriticals: status.memoryPressureCriticals,
            lifecycleError: status.lastError,
            bridgeError: nil,
            recentErrors: [],
            logRecordsDropped: nil
        )
        #if NP_ENGINE_XRAY || NP_ENGINE_MIHOMO
        report.coreID = report.coreID ?? BridgeInfo.engine
        let snapshot = try? await CoreDeadline.run(.health, timeout: deadlines.statistics) {
            await withCheckedContinuation { (continuation: CheckedContinuation<BridgeRuntimeSnapshot, Never>) in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: BridgeRuntimeSnapshot.read(from: CBridgeBinding()))
                }
            }
        }
        if let snapshot = snapshot {
            report.coreVersion = snapshot.coreVersion
            report.goVersion = snapshot.goVersion
            report.bridgeABI = snapshot.abi
            report.uptimeSeconds = snapshot.uptimeSeconds
            report.goHeapLiveBytes = snapshot.goHeapLiveBytes
            report.goHeapObjectsBytes = snapshot.goHeapObjectsBytes
            report.goMappedBytes = snapshot.goMappedBytes
            report.goStacksBytes = snapshot.goStacksBytes
            report.goroutines = snapshot.goroutines
            report.gcCycles = snapshot.gcCycles
            report.goMemoryLimitBytes = snapshot.goMemoryLimitBytes
            report.logRecordsDropped = snapshot.logDropped
            if let code = snapshot.lastErrorCode {
                report.bridgeError = "\(BridgeCode(rawValue: code)): \(snapshot.lastError ?? "")"
            }
        }
        report.recentErrors = recentErrors.snapshot.map {
            TunnelEngineDiagnostics.ErrorRecord(timeUnixMilliseconds: $0.timeUnixMilliseconds, kind: $0.kind, message: $0.message)
        }
        #endif
        return report.bounded()
    }

    /// Never waits for the engine: the lifecycle actor answers while the
    /// engine works.
    private func statusReport() async -> TunnelStatusReport {
        let counts = memoryMonitor.counts
        var report = TunnelStatusReport(
            coreID: await session.coreID,
            coreState: "absent",
            lastError: nil,
            physicalFootprintBytes: MemoryPressureMonitor.physicalFootprintBytes(),
            memoryPressureWarnings: counts.warnings,
            memoryPressureCriticals: counts.criticals
        )
        if let lifecycle = await session.lifecycle {
            report.coreState = await lifecycle.state.rawValue
            report.lastError = await lifecycle.lastError?.description
        }
        return report
    }

    // MARK: Errors

    /// The system reports tunnel errors as `NSError`; a bare Swift enum would
    /// lose its text on the way.
    private static func bridged(_ error: Error) -> NSError {
        NSError(
            domain: "NetworkPlatform.Tunnel",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: TunnelRunner.describe(error)]
        )
    }
}

/// Lets a task reach the provider without keeping it alive and without
/// claiming that the provider is Sendable. `cancelTunnelWithError` is the
/// only call made through it; Network Extension allows it from any thread.
private final class ProviderReference: @unchecked Sendable {
    private weak var provider: NEPacketTunnelProvider?

    init(_ provider: NEPacketTunnelProvider) {
        self.provider = provider
    }

    func cancelTunnel(with error: NSError) {
        provider?.cancelTunnelWithError(error)
    }
}
