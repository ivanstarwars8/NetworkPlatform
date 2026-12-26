// compiled on macOS CI, never run: Xcode 16.4, iOS/iPadOS, macOS, tvOS, visionOS, flavours XrayOnly,
// MihomoOnly and Dual, unsigned (CODE_SIGNING_ALLOWED=NO), GitHub Actions run 46079098963 (workflow apple.yml)
// (User-facing messages translated to Russian; otherwise as compiled on macOS CI in GitHub Actions run 46055850203.)
//
// Control-plane side of the tunnel (ADR-0003 §3.1): owns the
// `NETunnelProviderManager`, mirrors `NEVPNStatus` (the source of truth about
// the tunnel) and talks to the extension over `sendProviderMessage`.
//
// Every request to the extension goes through `send(_:)`: it has a deadline,
// honours cancellation and throws only `TunnelIPCError`. The rules of the
// exchange (`TunnelExchange`, `TunnelPendingReply`) and of the configuration
// hand-off (`ConfigurationHandoff`) are in Extensions/PacketTunnel/Shared and
// are tested on Linux; this file adds only the Network Extension calls.
//
// Engines: one extension per engine (ADR-0001 §3). The build's engines and
// their extensions come from `TunnelEngineCatalog` (Shared/). There is one VPN
// configuration; `connect(with:)` points its `providerBundleIdentifier` at the
// extension of the request's engine before starting (ADR-0001 rule 5; whether
// the system accepts that rewrite is check E-3 on a device).
//
// The start request is compiled by `ProfileLibraryModel` (selected profile) and
// passed to `connect(with:)`. System-initiated starts use the extension snapshot.
//
// Diagnostics: `lastDisconnectError` is the system's record of why the tunnel
// last stopped (the extension's start error, `fetchLastDisconnectError`), and
// `traffic` the bridge's byte counters (`.statistics` message). Texts shown are
// passed through `ConfigValueRedactor` (UUIDs and IP literals removed).
//
// Servers: `queryGroups()` reads the engine's own measurements of the automatic group (`.groups`), and
// `selectMember` switches the server inside the running engine (`.selectMember`), without a restart.
// The analyser (Features/Analyzer) also asks for per-outbound counters (part of `.statistics`) and for the
// engine's connection list (`.connections`), only while its screen is visible.
//
// Automation (Documentation/Architecture/automation.md): the user's `AutomationSettings` are mapped onto the
// one VPN configuration — on-demand rules (`OnDemandPlanner`) and `isOnDemandEnabled` (`OnDemandState`), and
// `includeAllNetworks`/`excludeLocalNetworks` of the protocol. Protocol options are saved only while the tunnel
// is down (a saved protocol change may restart a running tunnel); on-demand changes are saved at once. A manual
// disconnect switches on-demand off before stopping the tunnel, otherwise the system would start it again.
// Apple TV: no on-demand and no traffic lock (not offered; the code is compiled out).

import ConfigurationEngine
import EngineSelection
import Foundation
import TunnelAutomation
// NetworkExtension has no Sendable annotations: `loadAllFromPreferences()`
// returns non-Sendable managers to the main actor, where they stay.
@preconcurrency import NetworkExtension

@MainActor
final class TunnelController: ObservableObject {
    @Published private(set) var status: NEVPNStatus = .invalid
    @Published private(set) var isInstalled = false
    @Published private(set) var engineReport: TunnelStatusReport?
    @Published private(set) var lastError: String?
    /// The engine whose extension the VPN configuration points at.
    @Published private(set) var selectedCoreID: String?
    /// Why the tunnel last stopped, as the system recorded it; redacted.
    @Published private(set) var lastDisconnectError: String?
    /// Byte counters of the running engine, from the last `refreshTraffic()`.
    @Published private(set) var traffic: TunnelTrafficReport?
    @Published private(set) var trafficError: String?
    /// Engine diagnostics (Профи screen), from the last `refreshDiagnostics()`.
    @Published private(set) var diagnostics: TunnelEngineDiagnostics?
    @Published private(set) var diagnosticsError: String?
    /// What the start supervisor did automatically (rollback, engine fallback, giving up), for the user.
    @Published private(set) var supervisorNotice: String?
    /// The start in progress or running, as the app requested it.
    @Published private(set) var currentStart: PreparedStart?

    /// Rollback and engine fallback after failed starts (EngineSelection, AdaptiveBalancer limits).
    private var supervisor = StartSupervisor.standard
    private weak var supervisedLibrary: ProfileLibraryModel?
    /// One-shot wake-up at the end of the probation window; not a polling loop.
    private var probationTask: Task<Void, Never>?
    /// What the user chose for automatic connection and traffic lock (persisted in UserDefaults).
    @Published private(set) var automation: AutomationSettings
    /// Whether on-demand may be on in the system (first connection seen, not suspended by the user).
    @Published private(set) var onDemandState: OnDemandState

    /// The engines of this build (flavour conditions).
    let catalog = TunnelEngineCatalog.thisBuild

    private var manager: NETunnelProviderManager?
    var scopeConnectedSince: Date? { manager?.connection.connectedDate }
    private var statusObserver: NotificationObservation?
    private var nextRequestID: UInt64 = 1
    private var queryInFlight = false
    private var syncTask: Task<Void, Never>?
    private var activating = false
    private var syncAfterActivation = false

    let platform = AutomationPlatform.current
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let record = AutomationRecord.decode(defaults.data(forKey: AutomationRecord.storageKey))
        automation = record.settings
        onDemandState = record.state
    }

    private var appBundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? ""
    }

    /// The bundle identifier of the extension that runs `coreID` in this
    /// build (Apps/project.yml), `nil` when the build has no such engine.
    func providerBundleIdentifier(for coreID: String) -> String? {
        catalog.providerBundleIdentifier(for: coreID, appBundleIdentifier: appBundleIdentifier)
    }

    /// Finds the VPN configuration that belongs to one of our extensions, if any.
    func refresh() async {
        guard !activating else { return }
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            guard !activating else { return }
            let catalog = self.catalog
            let app = appBundleIdentifier
            let known = managers.filter { candidate in
                guard let proto = candidate.protocolConfiguration as? NETunnelProviderProtocol,
                      let identifier = proto.providerBundleIdentifier else { return false }
                return catalog.coreID(forProviderBundleIdentifier: identifier, appBundleIdentifier: app) != nil
            }
            // Older installs can have several configurations. Prefer the active one.
            let ours = known.first { $0.connection.status != .disconnected && $0.connection.status != .invalid }
                ?? known.first { $0.isEnabled } ?? known.first
            adopt(ours)
            if let ours = ours {
                #if !os(tvOS)
                onDemandState.reconcile(systemEnabled: ours.isOnDemandEnabled, settings: automation, on: platform)
                persistAutomation()
                #endif
                scheduleSync()
            }
        } catch {
            lastError = "Не удалось прочитать настройки туннеля: \(error.localizedDescription). Перезапустите приложение."
        }
    }

    /// Creates and saves the VPN configuration, pointed at the extension of
    /// this build's first engine. The system asks the user for permission.
    func install() async {
        guard let coreID = catalog.defaultEntry?.coreID, let provider = providerBundleIdentifier(for: coreID) else {
            lastError = "В этой сборке нет расширения с движком — подключение невозможно."
            return
        }
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = provider
        // Required by the system and shown in Settings; not used for routing.
        proto.serverAddress = "Go Bull Smart Engine"

        let newManager = NETunnelProviderManager()
        newManager.protocolConfiguration = proto
        newManager.localizedDescription = "Go Bull Smart Engine"
        newManager.isEnabled = true
        // One permission prompt for everything: options and rules go into the first save. On-demand stays off
        // until the first manual connection succeeds (the extension has no snapshot to start from before that).
        onDemandState.configurationCreated()
        persistAutomation()
        TunnelController.applyTrafficLock(automation, to: proto)
        #if !os(tvOS)
        newManager.onDemandRules = TunnelController.onDemandRules(for: automation, on: platform)
        newManager.isOnDemandEnabled = false
        #endif
        do {
            try await newManager.saveToPreferences()
            // A freshly saved manager must be reloaded before it can start.
            try await newManager.loadFromPreferences()
            adopt(newManager)
            lastError = nil
        } catch {
            lastError = "Не удалось добавить конфигурацию туннеля: \(error.localizedDescription). Разрешите подключение, когда система спросит, и подключитесь снова."
        }
    }

    /// Re-read iOS preferences on every explicit start. A different configuration
    /// may have been enabled since this app was last in the foreground.
    private func connect(with request: TunnelStartRequest) async -> Bool {
        guard let manager, let provider = providerBundleIdentifier(for: request.coreID) else {
            lastError = "Конфигурация недоступна. Откройте приложение и подключитесь снова."
            return false
        }
        activating = true
        defer {
            activating = false
            if syncAfterActivation {
                syncAfterActivation = false
                scheduleSync()
            }
        }
        await syncTask?.value
        let name = "Go Bull Smart Engine"
        do {
            try await TunnelActivation.run(load: {
                try await manager.loadFromPreferences()
            }, inspect: {
                guard self.manager === manager,
                      let proto = manager.protocolConfiguration as? NETunnelProviderProtocol,
                      let identifier = proto.providerBundleIdentifier,
                      self.catalog.coreID(forProviderBundleIdentifier: identifier,
                                          appBundleIdentifier: self.appBundleIdentifier) != nil
                else { return .unavailable }
                let state = manager.connection.status
                guard state == .disconnected || state == .invalid else { return .busy }
                guard manager.isEnabled else { return .disabled }
                guard identifier == provider, manager.localizedDescription == name,
                      Self.trafficLockMatches(self.automation, proto) else { return .needsUpdate }
                return .ready
            }, saveEnabled: {
                guard let proto = manager.protocolConfiguration as? NETunnelProviderProtocol else {
                    throw TunnelActivation.Failure.unavailable
                }
                proto.providerBundleIdentifier = provider
                proto.serverAddress = name
                Self.applyTrafficLock(self.automation, to: proto)
                manager.protocolConfiguration = proto
                manager.localizedDescription = name
                manager.isEnabled = true
                try await manager.saveToPreferences()
            }, launch: {
                self.selectedCoreID = request.coreID
                try self.launch(request, manager: manager)
            }, retryable: { error in
                let ns = error as NSError
                return ns.domain == NEVPNErrorDomain &&
                    (ns.code == NEVPNError.configurationDisabled.rawValue ||
                     ns.code == NEVPNError.configurationStale.rawValue)
            })
            onDemandState.userConnected()
            persistAutomation()
            lastError = nil
            return true
        } catch {
            lastError = Self.activationMessage(error)
            return false
        }
    }

    private static func activationMessage(_ error: Error) -> String {
        let ns = error as NSError
        if let ipc = error as? TunnelIPCError {
            return "Не удалось передать профиль расширению: \(ipc.summary). Попробуйте подключиться ещё раз."
        }
        let failure = error as? TunnelActivation.Failure
        if failure == .stillDisabled ||
            (ns.domain == NEVPNErrorDomain && ns.code == NEVPNError.configurationDisabled.rawValue) {
            #if os(iOS)
            return String(localized: "iOS отключила конфигурацию. Откройте Настройки → Основные → VPN и управление устройством → VPN, выберите Go Bull Smart Engine и повторите подключение.")
            #else
            return "Включите конфигурацию Go Bull Smart Engine в настройках системы и повторите подключение."
            #endif
        }
        if failure == .busy { return "Состояние туннеля изменилось. Дождитесь окончания переключения." }
        if failure != nil || (ns.domain == NEVPNErrorDomain && ns.code == NEVPNError.configurationStale.rawValue) {
            return "Не удалось применить настройки туннеля. Откройте приложение и подключитесь снова."
        }
        return "Туннель не запустился: \(error.localizedDescription)."
    }

    /// Build a fresh one-use handoff for each launch. A synchronous refusal
    /// means the extension never took ownership of that handoff.
    private func launch(_ prepared: TunnelStartRequest, manager: NETunnelProviderManager) throws {
        var request = prepared
        let minutes = defaults.integer(forKey: "engine.timer")
        if !automation.connectOnDemand, [5, 15, 30, 60, 120].contains(minutes) {
            request.timerSeconds = minutes * 60
        }
        #if os(iOS)
        if request.coreID == "mihomo" {
            let reference = try ScopeHandoff.write(request)
            do { try manager.connection.startVPNTunnel(options: reference.startOptions()) }
            catch {
                ScopeHandoff.discard(reference)
                throw error
            }
            return
        }
        #endif
        let handoff = ConfigurationHandoff(directory: try ConfigurationHandoff.sharedDirectory())
        let reference = try handoff.write(request)
        do { try manager.connection.startVPNTunnel(options: reference.startOptions()) }
        catch {
            handoff.discard(reference)
            throw error
        }
    }

    /// Starts a prepared start under supervision: a failed start may be followed by one automatic retry
    /// (rollback to the last known good configuration, or in Авто the other engine).
    func start(_ prepared: PreparedStart, library: ProfileLibraryModel) async {
        guard !activating else { return }
        supervisedLibrary = library
        if prepared.attempt.origin == .user { supervisorNotice = nil }
        guard await connect(with: prepared.request) else {
            supervisor.userStopped()
            currentStart = nil
            return
        }
        currentStart = prepared
        supervisor.began(prepared.attempt, at: ProcessInfo.processInfo.systemUptime)
    }

    /// Stops the tunnel at the user's request. On-demand is switched off first and stays suspended until the
    /// next manual connect; otherwise the system would start the tunnel again at once.
    func disconnect() async {
        supervisor.userStopped()
        probationTask?.cancel()
        currentStart = nil
        guard let manager = manager else { return }
        onDemandState.userDisconnected()
        persistAutomation()
        #if !os(tvOS)
        if manager.isOnDemandEnabled {
            manager.isOnDemandEnabled = false
            do {
                try await manager.saveToPreferences()
            } catch {
                lastError = "Не удалось выключить автоподключение: \(error.localizedDescription). Система может подключить туннель снова — выключите автоподключение в настройках."
            }
        }
        #endif
        manager.connection.stopVPNTunnel()
    }

    // MARK: Supervision

    private func superviseStatus() {
        let observed: ObservedTunnelState?
        switch status {
        case .connecting: observed = .connecting
        case .connected: observed = .connected
        case .reasserting: observed = .reasserting
        case .disconnecting: observed = .disconnecting
        case .disconnected, .invalid: observed = .disconnected
        @unknown default: observed = nil
        }
        guard let observed = observed else { return }
        let library = supervisedLibrary
        // Read before `observe`: the closure must not touch `supervisor` while it is being mutated.
        let pending = supervisor.attempt
        let action = supervisor.observe(observed, at: ProcessInfo.processInfo.systemUptime) {
            guard let library = library, let attempt = pending else {
                return FailureContext(lastKnownGood: nil, preference: .automatic, completeAlternative: nil)
            }
            return library.failureContext(for: attempt)
        }
        probationTask?.cancel()
        if observed == .connected, supervisor.attempt != nil {
            let window = supervisor.probationWindow
            probationTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(window + 0.5))
                guard !Task.isCancelled else { return }
                self?.probationElapsed()
            }
        }
        handle(action)
    }

    /// Called by the one-shot timer and when the app becomes active.
    func probationElapsed() {
        handle(supervisor.tick(at: ProcessInfo.processInfo.systemUptime))
    }

    private func handle(_ action: SupervisorAction) {
        if let notice = action.russianNotice { supervisorNotice = notice }
        switch action {
        case .none:
            return
        case .confirmed:
            if let start = currentStart { supervisedLibrary?.recordGood(start) }
        case let .retry(retry, after: failed):
            #if os(iOS)
            if defaults.object(forKey: "scope.retry") as? Bool == false {
                supervisor.userStopped()
                currentStart = nil
                supervisorNotice = "Запуск не удался. Автоматический повтор выключен."
                return
            }
            #endif
            guard let library = supervisedLibrary else { return }
            let next: PreparedStart?
            switch retry {
            case let .rollback(good): next = library.prepareRollback(to: good)
            case let .switchEngine(to: engine): next = library.prepareFallback(to: engine, profileID: failed.profileID)
            }
            guard let next = next else {
                currentStart = nil
                return
            }
            Task { await self.start(next, library: library) }
        case .gaveUp:
            currentStart = nil
        }
    }

    // MARK: Diagnostics

    /// Engine diagnostics of the running extension (Профи screen); texts redacted again here.
    func refreshDiagnostics() async {
        guard status == .connected else {
            diagnostics = nil
            diagnosticsError = nil
            return
        }
        let request = makeRequest(.diagnostics)
        do {
            var report = try TunnelExchange.diagnostics(of: try await send(request), for: request)
            report.lifecycleError = report.lifecycleError.map(TunnelController.redacted)
            report.bridgeError = report.bridgeError.map(TunnelController.redacted)
            report.recentErrors = report.recentErrors.map {
                TunnelEngineDiagnostics.ErrorRecord(timeUnixMilliseconds: $0.timeUnixMilliseconds, kind: $0.kind, message: TunnelController.redacted($0.message))
            }
            diagnostics = status == .connected ? report : nil
            diagnosticsError = nil
        } catch let error as TunnelIPCError {
            diagnosticsError = error.code == .malformedRequest
                ? "Расширение этой версии не отдаёт диагностику. Переустановите приложение."
                : "Расширение не ответило: \(TunnelController.redacted(error.summary))."
        } catch {
            diagnosticsError = "Расширение не ответило."
        }
    }

    /// Asks the running extension for the engine state.
    func queryEngine() async {
        // One query at a time: replies to overlapping queries would race for
        // the same published property.
        guard !queryInFlight else { return }
        queryInFlight = true
        defer { queryInFlight = false }

        let request = makeRequest(.status)
        do {
            var report = try TunnelExchange.statusReport(of: try await send(request), for: request)
            // The tunnel may have gone down while the reply was on its way.
            guard status == .connected else {
                engineReport = nil
                return
            }
            if let error = report.lastError {
                report.lastError = TunnelController.redacted(error)
            }
            engineReport = report
            lastError = nil
        } catch let error as TunnelIPCError {
            engineReport = nil
            lastError = "Расширение не ответило: \(TunnelController.redacted(error.summary))."
        } catch {
            engineReport = nil
            lastError = "Расширение не ответило."
        }
    }

    /// Traffic counters of the running engine.
    func queryTraffic() async throws -> TunnelTrafficReport {
        let request = makeRequest(.statistics)
        return try TunnelExchange.trafficReport(of: try await send(request), for: request)
    }

    /// The newest connections the engine tracks (analyser, Профи). Throws `unsupported_feature` for an
    /// engine that keeps no list (Xray) and `not_connected` while the tunnel is down.
    func queryConnections() async throws -> TunnelConnectionReport {
        let request = makeRequest(.connections)
        return try TunnelExchange.connectionReport(of: try await send(request), for: request)
    }

    /// Updates `traffic`; only while connected (nobody answers otherwise).
    func refreshTraffic() async {
        guard status == .connected else {
            traffic = nil
            trafficError = nil
            return
        }
        do {
            traffic = try await queryTraffic()
            trafficError = nil
        } catch let error as TunnelIPCError {
            trafficError = TunnelController.redacted(error.summary)
        } catch {
            trafficError = "\(type(of: error))"
        }
    }

    /// The engine's groups with its own health measurements. Only while connected.
    func recheckSmart() async throws {
        let request = makeRequest(.smartCheck)
        try TunnelExchange.confirmation(of: try await send(request, timeout: 5), for: request)
    }

    func queryGroups() async throws -> TunnelGroupReport {
        let request = makeRequest(.groups)
        return try TunnelExchange.groupReport(of: try await send(request), for: request)
    }

    /// Pins a member of an engine group (or gives the choice back to the group) inside the running engine,
    /// without restarting the tunnel. Only while connected.
    func selectMember(group: String, member: String?) async throws {
        var request = makeRequest(.selectMember)
        request.selection = TunnelGroupSelection(group: group, member: member)
        try TunnelExchange.confirmation(of: try await send(request), for: request)
    }

    /// Removes configuration-shaped values (UUIDs, IP literals) from a text before it is shown. The
    /// extension's errors carry no configuration by construction (ADR-0003 §4); this is a second guard.
    nonisolated static func redacted(_ text: String) -> String {
        ConfigValueRedactor().redact(text)
    }

    /// Asks the system why the tunnel last stopped (the error the extension threw from `startTunnel` or
    /// passed to `cancelTunnelWithError`).
    private func fetchLastDisconnectError() {
        guard let connection = manager?.connection else { return }
        connection.fetchLastDisconnectError { [weak self] error in
            // Reduced to text here: the error is not Sendable.
            let text = error.map { TunnelController.describeDisconnect($0) }
            Task { @MainActor in
                self?.lastDisconnectError = text
            }
        }
    }

    nonisolated private static func describeDisconnect(_ error: Error) -> String {
        let nsError = error as NSError
        let text = "\(nsError.localizedDescription) (\(nsError.domain) \(nsError.code))"
        return ConfigValueRedactor().redact(text)
    }

    // MARK: Channel

    private func makeRequest(_ body: TunnelRequest.Body) -> TunnelRequest {
        let request = TunnelRequest(version: TunnelIPC.protocolVersion, id: nextRequestID, body: body)
        nextRequestID &+= 1
        return request
    }

    /// The single path to the extension. Returns the raw reply, or throws a
    /// `TunnelIPCError`: `.notConnected`, `.sendFailed`, `.timedOut`,
    /// `.cancelled`, `.messageTooLarge`.
    ///
    /// A message to an extension that is not running may never be answered,
    /// so nothing is sent unless the tunnel is connected, and the wait is
    /// bounded in any case.
    private func send(
        _ request: TunnelRequest,
        timeout: TimeInterval = TunnelIPC.defaultRequestTimeout
    ) async throws -> Data? {
        guard status == .connected, let session = manager?.connection as? NETunnelProviderSession else {
            throw TunnelIPCError(.notConnected, "the tunnel is not connected")
        }
        let message = try TunnelExchange.encode(request)
        let pending = TunnelPendingReply()
        do {
            // Called here, on the main actor: the session is not Sendable and
            // never leaves it. Only `pending` (Sendable) enters the handler.
            try session.sendProviderMessage(message) { reply in
                pending.fulfil(reply)
            }
        } catch {
            throw TunnelIPCError(.sendFailed, "the system refused the message: \(type(of: error))")
        }
        return try await pending.wait(timeout: timeout)
    }

    // MARK: Status

    private func adopt(_ newManager: NETunnelProviderManager?) {
        // Dropping the previous observation unregisters it.
        statusObserver = nil
        manager = newManager
        isInstalled = newManager != nil
        if let identifier = (newManager?.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier {
            selectedCoreID = catalog.coreID(forProviderBundleIdentifier: identifier, appBundleIdentifier: appBundleIdentifier)
        } else {
            selectedCoreID = nil
        }
        status = newManager?.connection.status ?? .invalid
        if status != .connected {
            engineReport = nil
            traffic = nil
        }
        if status == .disconnected {
            fetchLastDisconnectError()
        }
        guard let connection = newManager?.connection else { return }
        statusObserver = NotificationObservation(
            NotificationCenter.default.addObserver(
                forName: .NEVPNStatusDidChange,
                object: connection,
                queue: .main
            ) { [weak self] _ in
                // Delivered on the main queue (requested above), so this is
                // the main actor; the status is read from the manager the
                // controller holds instead of capturing the connection.
                MainActor.assumeIsolated {
                    self?.statusDidChange()
                }
            }
        )
    }

    private func statusDidChange() {
        let previous = status
        status = manager?.connection.status ?? .invalid
        #if os(iOS)
        if previous != status, status == .connected || status == .disconnected || status == .invalid {
            ScopeReminder.update(enabled: defaults.bool(forKey: "scope.reminder"), connected: status == .connected)
        }
        #endif
        if status != .connected {
            engineReport = nil
            traffic = nil
            diagnostics = nil
        }
        superviseStatus()
        if status == .disconnected {
            fetchLastDisconnectError()
        }
        if status == .connected, !onDemandState.hasConnectedOnce {
            onDemandState.tunnelConnected()
            persistAutomation()
        }
        if status == .connected || status == .disconnected {
            // Turns on-demand on after the first (or a resumed) connection; saves traffic-lock options that
            // waited for the tunnel to stop.
            scheduleSync()
        }
    }

    // MARK: Automation

    /// What the automation screen and the menu bar show.
    var onDemandStatus: OnDemandStatus {
        onDemandState.status(for: automation, on: platform)
    }

    /// The traffic-lock options differ from the saved configuration and wait for the tunnel to stop.
    var trafficLockPending: Bool {
        guard let proto = manager?.protocolConfiguration else { return false }
        return !TunnelController.trafficLockMatches(automation, proto)
    }

    /// Saves new settings and applies them to the VPN configuration (if one exists; otherwise at install).
    func updateAutomation(_ settings: AutomationSettings) {
        guard settings != automation else { return }
        automation = settings
        persistAutomation()
        scheduleSync()
    }

    /// Runs `syncAutomation` after any sync already under way, so two saves never overlap.
    private func scheduleSync() {
        guard !activating else { syncAfterActivation = true; return }
        let previous = syncTask
        syncTask = Task { [weak self] in
            await previous?.value
            await self?.syncAutomation()
        }
    }

    private func persistAutomation() {
        defaults.set(AutomationRecord(settings: automation, state: onDemandState).encoded(), forKey: AutomationRecord.storageKey)
    }

    /// Brings the configuration in line with `automation` and `onDemandState`; saves only when something differs.
    private func syncAutomation() async {
        guard let manager = manager, let proto = manager.protocolConfiguration else { return }
        var changed = false
        #if !os(tvOS)
        let wanted = OnDemandPlanner.rules(for: automation, on: platform)
        let current = (manager.onDemandRules ?? []).compactMap(TunnelController.plannedRule(from:))
        if current != wanted.filter({ TunnelController.interfaceType(for: $0.interface) != nil }) {
            manager.onDemandRules = TunnelController.onDemandRules(for: automation, on: platform)
            changed = true
        }
        let enable = onDemandState.systemEnabled(for: automation, on: platform)
        if manager.isOnDemandEnabled != enable {
            manager.isOnDemandEnabled = enable
            changed = true
        }
        #endif
        if isIdle, !TunnelController.trafficLockMatches(automation, proto) {
            TunnelController.applyTrafficLock(automation, to: proto)
            manager.protocolConfiguration = proto
            changed = true
        }
        guard changed else { return }
        await save(manager, failure: "Не удалось сохранить настройки автоподключения")
    }

    private var isIdle: Bool { status == .disconnected || status == .invalid }

    private func save(_ manager: NETunnelProviderManager, failure: String) async {
        do {
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
            objectWillChange.send()
        } catch {
            lastError = "\(failure): \(error.localizedDescription). Попробуйте ещё раз."
        }
    }

    /// excludeLocalNetworks matters only together with includeAllNetworks; it is cleared otherwise so that turning
    /// the lock off restores the system default exactly.
    private static func applyTrafficLock(_ settings: AutomationSettings, to proto: NEVPNProtocol) {
        #if !os(tvOS)
        proto.includeAllNetworks = settings.includeAllNetworks
        proto.excludeLocalNetworks = settings.includeAllNetworks && settings.excludeLocalNetworks
        #endif
    }

    private static func trafficLockMatches(_ settings: AutomationSettings, _ proto: NEVPNProtocol) -> Bool {
        #if os(tvOS)
        return true
        #else
        return proto.includeAllNetworks == settings.includeAllNetworks
            && proto.excludeLocalNetworks == (settings.includeAllNetworks && settings.excludeLocalNetworks)
        #endif
    }

    #if !os(tvOS)
    /// The planned rules as Network Extension objects, one to one; a rule for an interface type this platform
    /// lacks is dropped (the planner does not produce one).
    private static func onDemandRules(for settings: AutomationSettings, on platform: AutomationPlatform) -> [NEOnDemandRule] {
        OnDemandPlanner.rules(for: settings, on: platform).compactMap { planned in
            guard let interface = interfaceType(for: planned.interface) else { return nil }
            let rule: NEOnDemandRule
            switch planned.action {
            case .connect: rule = NEOnDemandRuleConnect()
            case .disconnect: rule = NEOnDemandRuleDisconnect()
            case .ignore: rule = NEOnDemandRuleIgnore()
            }
            rule.interfaceTypeMatch = interface
            if !planned.ssids.isEmpty {
                rule.ssidMatch = planned.ssids
            }
            return rule
        }
    }

    private static func interfaceType(for kind: NetworkKind?) -> NEOnDemandRuleInterfaceType? {
        switch kind {
        case nil: return .any
        case .wifi?: return .wiFi
        case .cellular?:
            #if os(iOS)
            return .cellular
            #else
            return nil
            #endif
        case .wired?:
            #if os(macOS)
            return .ethernet
            #else
            return nil
            #endif
        }
    }

    /// Reads a saved rule back, to tell whether the saved rules already match the settings.
    private static func plannedRule(from rule: NEOnDemandRule) -> PlannedRule? {
        let action: PlannedAction
        switch rule {
        case is NEOnDemandRuleConnect: action = .connect
        case is NEOnDemandRuleDisconnect: action = .disconnect
        case is NEOnDemandRuleIgnore: action = .ignore
        default: return nil
        }
        let kind: NetworkKind?
        switch rule.interfaceTypeMatch {
        case .any: kind = nil
        case .wiFi: kind = .wifi
        #if os(iOS)
        case .cellular: kind = .cellular
        #endif
        #if os(macOS)
        case .ethernet: kind = .wired
        #endif
        default: return nil
        }
        return PlannedRule(action, interface: kind, ssids: rule.ssidMatch ?? [])
    }
    #endif

    /// Waits, without polling, until a connect or disconnect request has finished (or `seconds` passed); for
    /// shortcuts, which report the outcome.
    func waitUntilSettled(_ goal: TunnelSettle.Goal, seconds: Double) async {
        let waiter = Task { @MainActor [weak self] in
            guard let self = self else { return }
            var sawTransition = false
            for await value in self.$status.values {
                if TunnelSettle.isTransition(statusRawValue: value.rawValue) { sawTransition = true }
                if TunnelSettle.isSettled(statusRawValue: value.rawValue, goal: goal, sawTransition: sawTransition) { return }
            }
        }
        let timer = Task {
            try? await Task.sleep(for: .seconds(seconds))
            waiter.cancel()
        }
        await withTaskCancellationHandler {
            await waiter.value
        } onCancel: {
            waiter.cancel()
        }
        timer.cancel()
    }
}

/// Owns one `NotificationCenter` registration and removes it when released,
/// so the controller needs no `deinit` and cannot leak the observer.
private final class NotificationObservation {
    private let token: NSObjectProtocol

    init(_ token: NSObjectProtocol) {
        self.token = token
    }

    deinit {
        NotificationCenter.default.removeObserver(token)
    }
}
