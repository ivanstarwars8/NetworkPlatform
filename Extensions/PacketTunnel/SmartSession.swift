#if NP_ENGINE_XRAY || NP_ENGINE_MIHOMO
import Foundation
import CoreAbstraction
import Network
import EngineBridge

/// Each session belongs to one extension, hence one core. No URL, IP or SSID in the history.
actor SmartSession {
    private struct Reply: Decodable { let code: Int; let data: SmartCheckResult? }
    private struct Input: Encodable {
        struct Item: Encodable { let tag: String; let delayMs: Int }
        let group: String
        let url: String
        let members: [Item]
        let recovery204: Bool
    }
    private(set) var result: SmartCheckResult?
    private var plan: SmartCheckPlan?
    private var lifecycle: CoreLifecycle?
    private var watcher: NWPathMonitor?
    private var timer: Task<Void, Never>?
    private var delayed: Task<Void, Never>?
    private var epoch = UUID()
    private var path: String?
    private var generation: UInt64 = 0
    private var signedIn = false
    private var busy = false
    private var lastRun: Date?
    private var lastChange: Date?
    private var auto = true
    private var flow = FlowWatch()
    private var sampling = false
    private var started: TimeInterval = 0
    private var release: Task<Void, Never>?
    private let store = "smart.history.1"

    func start(_ request: SmartCheckPlan, core: CoreLifecycle) async throws {
        stop()
        plan = request
        lifecycle = core
        auto = true
        watch()
        if request.recovery204 == true { return }
        let token = epoch
        if path == nil { try await Task.sleep(for: .milliseconds(35)) }
        guard token == epoch else { throw TunnelIPCError(.cancelled, "smart check stopped") }
        try await check()
    }

    private func watch() {
        let token = epoch
        let monitor = NWPathMonitor()
        watcher = monitor
        monitor.pathUpdateHandler = { [weak self] value in
            let key = Self.networkKey(value)
            Task { await self?.receive(key, owner: token) }
        }
        monitor.start(queue: DispatchQueue(label: "engine.path"))
    }

    private nonisolated static func networkKey(_ p: NWPath) -> String? {
        guard p.status == .satisfied else { return nil }
        let kind = p.usesInterfaceType(.wifi) ? "wifi" : p.usesInterfaceType(.cellular) ? "cell" :
            p.usesInterfaceType(.wiredEthernet) ? "wired" : "other"
        return kind + (p.supportsIPv4 ? "4" : "") + (p.supportsIPv6 ? "6" : "") + (p.isConstrained ? "-low" : "")
    }

    func running(core: CoreLifecycle?, manualPlan: SmartCheckPlan?, seconds: Int?, timeout: @escaping @Sendable () -> Void) {
        if let manualPlan { plan = manualPlan; auto = false }
        if watcher == nil { watch() }
        lifecycle = core
        started = ProcessInfo.processInfo.systemUptime
        signedIn = true
        guard let seconds, (60...86400).contains(seconds) else { return }
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            timeout()
        }
    }

    func stop() {
        epoch = UUID()
        watcher?.cancel(); watcher = nil
        delayed?.cancel(); delayed = nil
        timer?.cancel(); timer = nil
        if busy { CBridgeBinding.cancelCheck() }
        plan = nil; lifecycle = nil; result = nil
        path = nil; busy = false; signedIn = false
        lastRun = nil; lastChange = nil
        flow = FlowWatch()
        sampling = false
        release?.cancel(); release = nil
    }

    /// The app always gets the final say when switching manually.
    func manual(_ selection: TunnelGroupSelection) {
        guard let plan, plan.group == selection.group else { return }
        generation &+= 1
        flow.resetPath()
        release?.cancel()
        auto = selection.member == plan.automaticMember
        result = nil
        delayed?.cancel()
        if busy { CBridgeBinding.cancelCheck() }
    }

    private func receive(_ key: String?, owner: UUID) {
        guard epoch == owner, key != path else { return }
        let changed = path != nil || lastChange != nil
        path = key
        lastChange = Date()
        guard changed else { return }
        generation &+= 1
        flow.resetPath()
        release?.cancel()
        delayed?.cancel()
        result = nil
        if busy { CBridgeBinding.cancelCheck() }
        guard signedIn, auto, key != nil, let plan else { return }
        if plan.recovery204 == true || !plan.recheck {
            let version = generation
            delayed = Task { [weak self] in await self?.unpin(owner: owner, version: version) }
            return
        }
        let delay = max(1.0, 10.0 - Date().timeIntervalSince(lastRun ?? .distantPast))
        delayed = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            try? await self?.check()
        }
    }

    func flowReport() -> FlowReport {
        flow.snapshot(at: ProcessInfo.processInfo.systemUptime)
    }

    func observe(_ counters: PacketPumpCounters, now: TimeInterval) async {
        guard signedIn, !sampling, now >= started, let core = lifecycle else { return }
        let owner = epoch
        let version = generation
        sampling = true
        defer { if owner == epoch { sampling = false } }
        let traffic = try? await CoreDeadline.run(.statistics, timeout: 1) {
            try await core.statistics().traffic
        }
        guard epoch == owner, version == generation, signedIn else { return }
        let economy = plan?.economical == true || ProcessInfo.processInfo.isLowPowerModeEnabled || path?.hasSuffix("-low") == true
        let allowed = !busy && auto && plan?.recover == true && path != nil
        let shouldCheck = flow.record(sent: counters.inboundBytes, delivered: counters.outboundBytes,
                                    refused: counters.outboundWriteFailures, up: traffic?.uplinkBytes ?? 0,
                                    down: traffic?.downlinkBytes ?? 0, now: now,
                                    canRecover: allowed, economical: economy)
        guard shouldCheck else { return }
        do {
            try await check(recovering: true)
            guard version == generation, owner == epoch else { return }
            flow.finish(selected: result?.verified == true || result?.reachable == true)
        } catch {
            if version == generation && owner == epoch { flow.finish(selected: false) }
        }
    }

    private func unpin(owner: UUID, version: UInt64) async {
        guard epoch == owner, version == generation, auto, signedIn, !busy,
              let plan, let core = lifecycle else { return }
        do {
            try await CoreDeadline.run(.statistics, timeout: 1) {
                try await core.selectGroupMember(group: plan.group, member: plan.automaticMember)
            }
            if epoch == owner && generation == version { result = nil }
        } catch { }
    }

    func check(recovering: Bool = false) async throws {
        guard auto, let plan, let core = lifecycle, !busy else {
            throw TunnelIPCError(.notRunning, "automatic validation is not active")
        }
        let network = path ?? "unknown"
        let owner = epoch
        let version = generation
        busy = true
        defer { if owner == epoch { busy = false } }
        let now = Date()
        lastRun = now
        let defaults = UserDefaults.standard
        var history = defaults.data(forKey: store).flatMap {
            try? JSONDecoder().decode([String: SmartPrior].self, from: $0)
        } ?? [:]
        var ranked: [(position: Int, member: SmartCheckPlan.Member, score: Double)] = []
        for (position, member) in plan.members.enumerated() {
            let priority: Double = history[network + member.key]?.score(at: now) ?? 0
            ranked.append((position, member, priority))
        }
        ranked.sort { left, right in
            if left.score == right.score { return left.position < right.position }
            return left.score > right.score
        }
        let quick = plan.recovery204 == true
        let limited = plan.economical || network.hasSuffix("-low") || ProcessInfo.processInfo.isLowPowerModeEnabled
        let limit = (quick || recovering) ? (limited ? 2 : 3) : (limited ? 3 : 8)
        var current: String?
        if recovering {
            // Give the current exit a head start to avoid switching on a healthy upload.
            let groups = try? await CoreDeadline.run(.statistics, timeout: 0.6) {
                try await core.groupObservations()
            }
            guard owner == epoch, generation == version, auto else { throw CancellationError() }
            let group = groups?.first(where: { $0.tag == plan.group })
            current = group?.pinned ?? group?.current
            if let nested = plan.automaticMember, current == nested {
                current = groups?.first(where: { $0.tag == nested })?.current
            }
            if let index = ranked.firstIndex(where: { $0.member.tag == current }) {
                let active = ranked.remove(at: index)
                ranked.insert(active, at: 0)
            }
        }
        let frontier = ranked.prefix(limit).map { $0.member }
        let items = frontier.map { member in
            Input.Item(tag: member.tag, delayMs: recovering && current != nil && member.tag != current ? 350 : 0)
        }
        let input = Input(group: plan.group, url: plan.url, members: items, recovery204: quick)
        let payload = try JSONEncoder().encode(input)
        let raw = try await CoreDeadline.run(.statistics, timeout: 3.2) {
            CBridgeBinding.runCheck(payload)
        }
        guard epoch == owner, auto, version == generation else {
            throw TunnelIPCError(.cancelled, "network or selection changed")
        }
        let reply = try JSONDecoder().decode(Reply.self, from: Data(raw.utf8))
        guard reply.code == 0, var report = reply.data, report.members.count <= limit else {
            throw TunnelIPCError(.malformedReply, "automatic validation failed")
        }
        report.checkedAt = Date()
        report.network = network
        if !quick {
            for member in frontier {
                guard let item = report.members.first(where: { $0.tag == member.tag }),
                      item.status != "cancelled", item.status != "skipped" else { continue }
                let key = network + member.key
                var prior = history[key] ?? SmartPrior(updated: now)
                prior.record(item, at: now)
                history[key] = prior
            }
            let kept = history.sorted { $0.value.updated > $1.value.updated }.prefix(256)
            defaults.set(try? JSONEncoder().encode(Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })), forKey: store)
        }
        let winner = report.winner
        let passed = quick ? report.reachable : report.verified
        guard winner.isEmpty || (passed && frontier.contains(where: { $0.tag == winner })) else {
            throw TunnelIPCError(.malformedReply, "invalid winner")
        }
        if passed, current != winner {
            try await CoreDeadline.run(.statistics, timeout: 1) {
                try await core.selectGroupMember(group: plan.group, member: winner)
            }
            if quick && owner == epoch && version == generation {
                release?.cancel()
                release = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(180))
                    guard !Task.isCancelled else { return }
                    await self?.unpin(owner: owner, version: version)
                }
            }
        } else if !passed && signedIn && !recovering && !quick {
            // On a changed network remove a stale forced route and let the native group recover.
            try await CoreDeadline.run(.statistics, timeout: 1) {
                try await core.selectGroupMember(group: plan.group, member: plan.automaticMember)
            }
        }
        guard owner == epoch, auto, generation == version else { return }
        result = report
    }
}
#endif
