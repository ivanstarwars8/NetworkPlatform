#if os(iOS)
import ActivityKit
import Combine
import DesignSystem
import DomainModels
import EngineSelection
import Foundation
import ProfileLibrary
import UIKit
import WidgetKit

/// App-owned data only. The widget receives neither source strings nor connection options.
@MainActor
enum ScopeSurfaceCoordinator {
    private static var tunnel: TunnelController { AppModel.tunnel }
    private static var library: ProfileLibraryModel { AppModel.library }
    private static var observers = Set<AnyCancellable>()
    private static var pending: Task<Void, Never>?
    private static var previous: ScopeSurfaceSnapshot?
    private static var lastActivity: ScopeSessionAttributes.ContentState?
    private static var activityValidUntil: Date = .distantPast
    private static var activitySync: Task<Void, Never>?
    private static var busy = false
    private static var attemptedActivity = false
    private static var settings: [Bool] {
        let defaults = UserDefaults.standard
        return [defaults.object(forKey: "scope.liveActivities") as? Bool ?? true,
                defaults.bool(forKey: "scope.liveServerName")]
    }

    static func install() {
        guard observers.isEmpty else { return }
        ScopeSurfaceBridge.handler = { action, target in try await run(action, id: target) }
        let center = NotificationCenter.default
        // Map to void first. We never buffer profiles or IPC payloads to refresh the UI.
        let sources: [AnyPublisher<Void, Never>] = [
            tunnel.$status.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            library.$profiles.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            library.$choices.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            library.$running.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            library.$selectedProfileID.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            library.$engineChoiceRevision.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            center.publisher(for: .scopeFavorites).map { _ in () }.eraseToAnyPublisher(),
            center.publisher(for: UserDefaults.didChangeNotification)
                .receive(on: DispatchQueue.main)
                .map { _ in MainActor.assumeIsolated { settings } }
                .removeDuplicates().map { _ in () }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(sources).receive(on: DispatchQueue.main).sink {
            MainActor.assumeIsolated { schedule() }
        }.store(in: &observers)
        tunnel.$traffic.compactMap { $0 }.map { _ in () }
            .throttle(for: .seconds(90), scheduler: DispatchQueue.main, latest: true)
            .sink { MainActor.assumeIsolated { schedule() } }.store(in: &observers)
        center.publisher(for: UIApplication.didBecomeActiveNotification).sink { _ in
            Task { @MainActor in
                guard !busy else { return }
                await tunnel.refresh()
                if tunnel.phase == .connected {
                    await tunnel.refreshTraffic()
                    await library.refreshEngineMeasurements(tunnel: tunnel)
                }
                schedule()
            }
        }.store(in: &observers)
    }

    private static func schedule() {
        guard pending == nil else { return }
        pending = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            pending = nil
            publish()
        }
    }

    private struct Entry {
        let profile: UUID
        let tag: String
        let server: ScopeSurfaceServer
    }

    private static func catalog() -> [Entry] {
        var entries: [Entry] = []
        for profile in library.profiles where profile.groups.isEmpty {
            for outbound in profile.outbounds {
                // A stale widget must not select a different endpoint if a subscription recycles its tags.
                let id = ScopeCountry.key(profile, outbound)
                let code = ScopeCountry.code(profile, outbound)?.uppercased()
                let safe = code.flatMap { value in
                    value.utf8.count == 2 && value.utf8.allSatisfy({ (65...90).contains($0) }) ? value : nil
                }
                let server = ScopeSurfaceServer(id: id, country: safe, number: entries.count + 1,
                                                favorite: ScopeCountry.favorite(profile, outbound))
                entries.append(Entry(profile: profile.id, tag: outbound.tag, server: server))
            }
        }
        return entries
    }

    private static var phase: ScopeSurfacePhase {
        switch tunnel.phase {
        case .notConfigured, .disconnected: return .off
        case .connecting: return .starting
        case .connected: return .connected
        case .reasserting: return .reconnecting
        case .disconnecting: return .stopping
        }
    }

    static func snapshot() -> ScopeSurfaceSnapshot {
        var state = ScopeSurfaceSnapshot()
        state.phase = phase
        let entries = catalog()
        state.servers = entries.map(\.server)
        let active = phase.active
        if active {
            state.start = tunnel.scopeConnectedSince
            state.engine = tunnel.selectedCoreID == "mihomo" ? "Mihomo" : tunnel.selectedCoreID == "xray" ? "Xray" : nil
            state.up = tunnel.traffic?.uplinkBytes
            state.down = tunnel.traffic?.downlinkBytes
        }
        // A restored system session has no in-memory engine selection. Do not label it with the next profile.
        let currentID = active ? library.running?.profileID : library.selectedProfileID
        guard let id = currentID, let profile = library.profile(id) else { return state }
        let choice = library.choice(of: id)
        state.automatic = AutomaticGroup.applies(to: profile) && (active ? library.running?.pinned == false : choice == .automatic)
        let tag: String?
        if profile.outbounds.count == 1 { tag = profile.outbounds.first?.tag }
        else if active { tag = library.running?.currentTag }
        else if case let .server(selected) = choice { tag = selected }
        else { tag = nil }
        if let tag { state.selectedID = entries.first { $0.profile == id && $0.tag == tag }?.server.id }
        state.subscription = library.isSubscription(profile)
        if state.subscription {
            state.expires = profile.sourceInfo?.expiresAt
            state.quota = profile.sourceInfo?.totalBytes
            state.used = profile.sourceInfo?.usedBytes
        }
        return state
    }

    private static func publish(force: Bool = false) {
        let state = snapshot()
        let old = previous
        var comparable = old
        comparable?.updated = state.updated
        if force || comparable != state || (old?.validUntil ?? .distantPast) <= Date().addingTimeInterval(60) {
            previous = state
            ScopeSurfaceCache.write(state)
            #if canImport(WatchConnectivity)
            ScopeWatchLink.send(state)
            #endif
            WidgetCenter.shared.reloadTimelines(ofKind: "ScopeShortcuts")
            if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
        }
        syncActivity(state)
    }

    private static func visibleName() -> String? {
        // Explicit opt-in only. Disallow URLs, hostnames, addresses, identifiers and opaque long tokens.
        guard settings[1], let running = library.running, let profile = library.profile(running.profileID) else { return nil }
        let tag = running.currentTag ?? (profile.outbounds.count == 1 ? profile.outbounds.first?.tag : nil)
        guard let tag, let outbound = profile.outbound(tagged: tag) else { return nil }
        let value = String(outbound.name.filter { character in
            !character.unicodeScalars.allSatisfy { (0x1F1E6...0x1F1FF).contains($0.value) }
        }).trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: " -()"))
        guard (1...35).contains(value.count), value.unicodeScalars.allSatisfy(allowed.contains),
              !value.localizedCaseInsensitiveContains(outbound.server.host),
              value.split(separator: " ").allSatisfy({ $0.count <= 14 }),
              value.filter(\.isNumber).count <= 4 else { return nil }
        return value
    }

    private static func syncActivity(_ state: ScopeSurfaceSnapshot) {
        let active = settings[0] && state.phase.active && ActivityAuthorizationInfo().areActivitiesEnabled
        let next = ScopeSessionAttributes.ContentState(phase: state.phase, start: state.start,
                                                       server: state.selected, displayName: visibleName(), automatic: state.automatic)
        let prior = activitySync
        activitySync = Task { @MainActor in
            await prior?.value
            let existing = Activity<ScopeSessionAttributes>.activities
            guard active else {
                lastActivity = nil
                attemptedActivity = false
                for item in existing { await item.end(nil, dismissalPolicy: .immediate) }
                return
            }
            if lastActivity == next, !existing.isEmpty,
               activityValidUntil > Date().addingTimeInterval(state.phase.validity / 3),
               existing.allSatisfy({ $0.activityState != .stale }) { return }
            let content = ActivityContent(state: next, staleDate: state.validUntil)
            if let current = existing.first {
                await current.update(content)
                for duplicate in existing.dropFirst() { await duplicate.end(nil, dismissalPolicy: .immediate) }
                attemptedActivity = true
            } else if !attemptedActivity {
                // A user-dismissed activity stays dismissed until the next session.
                do {
                    _ = try Activity.request(attributes: ScopeSessionAttributes(), content: content, pushType: nil)
                    attemptedActivity = true
                } catch { return }
            }
            activityValidUntil = state.validUntil
            lastActivity = next
        }
    }

    /// The status is always read again before acting. Stale widget state never decides whether to stop.
    static func run(_ action: ScopeSurfaceCommand, id: String? = nil) async throws -> String {
        guard !busy else { throw ScopeSurfaceError.busy }
        busy = true
        defer { busy = false; publish(force: true) }
        await tunnel.refresh()
        if action == .status {
            if tunnel.phase == .connected {
                await tunnel.refreshTraffic()
                await library.refreshEngineMeasurements(tunnel: tunnel)
            }
            return phase.title
        }
        guard tunnel.isInstalled else { throw ScopeSurfaceError.setup }
        guard tunnel.phase != .disconnecting else { throw ScopeSurfaceError.busy }
        if action == .disconnect || (action == .power && phase.active) {
            _ = try await TunnelIntentActions.disconnect()
            return phase.title
        }
        guard tunnel.phase != .connecting && tunnel.phase != .reasserting else { throw ScopeSurfaceError.busy }
        if action == .connect || action == .power {
            if tunnel.phase != .connected { try await connect() }
            return phase.title
        }
        guard !library.isImporting, library.refreshingSubscriptions.isEmpty else { throw ScopeSurfaceError.busy }
        switch action {
        case .autoEngine, .xray, .mihomo:
            guard let profile = library.selectedProfile else { throw ScopeSurfaceError.unavailableServer }
            let preference: EnginePreference = action == .xray ? .xray : action == .mihomo ? .mihomo : .automatic
            if let engine = preference.engine,
               !library.engineSupports(for: profile).contains(where: { $0.engine == engine && $0.level != .unsupported }) {
                throw ScopeSurfaceError.unsupported
            }
            guard library.enginePreference(for: profile.id) != preference else { return phase.title }
            let resume = tunnel.phase == .connected
            if resume { try await stopForSwitch() }
            library.setEnginePreference(preference, for: profile.id)
            guard library.lastError == nil else { throw ScopeSurfaceError.failed }
            if resume { try await connect() }
            return phase.title
        case .automatic:
            guard let profile = library.selectedProfile, AutomaticGroup.applies(to: profile) else { throw ScopeSurfaceError.noAuto }
            try await choose(.automatic, profile: profile.id)
        case .server, .favorite, .country:
            let entries = catalog()
            let chosen: Entry?
            if action == .server { chosen = entries.first { $0.server.id == id } }
            else if action == .favorite { chosen = entries.first { $0.server.favorite } }
            else {
                guard let id, !id.isEmpty else { throw ScopeSurfaceError.unavailableServer }
                let matches = entries.filter { $0.server.country == id }
                chosen = matches.first { $0.server.favorite } ?? matches.first { $0.profile == library.selectedProfileID } ?? matches.first
            }
            guard let chosen else {
                if action == .favorite { throw ScopeSurfaceError.emptyFavorites }
                throw ScopeSurfaceError.unavailableServer
            }
            try await choose(.server(tag: chosen.tag), profile: chosen.profile)
        default: throw ScopeSurfaceError.unavailable
        }
        return phase.title
    }

    private static func stopForSwitch() async throws {
        await tunnel.disconnect()
        await tunnel.waitUntilSettled(.disconnected, seconds: 8)
        guard tunnel.phase == .disconnected else { throw ScopeSurfaceError.busy }
    }

    private static func choose(_ choice: ServerChoice, profile id: UUID) async throws {
        let live = library.switchesLive(id, tunnel: tunnel)
        if tunnel.phase == .connected, let running = library.running, running.profileID == id,
           let profile = library.profile(id) {
            if profile.outbounds.count == 1 { return }
            if case let .server(tag) = choice, running.pinned, running.currentTag == tag { return }
            if choice == .automatic, !running.pinned { return }
        }
        if !live && tunnel.phase == .connected { try await stopForSwitch() }
        guard let profile = library.profile(id) else { throw ScopeSurfaceError.unavailableServer }
        if library.selectedProfileID != id { library.select(id) }
        guard library.selectedProfileID == id else { throw ScopeSurfaceError.failed }
        if profile.outbounds.count > 1 {
            await library.choose(choice, inProfile: id, tunnel: tunnel)
            guard library.lastError == nil, !live || library.selectionError == nil else { throw ScopeSurfaceError.failed }
        }
        if !live { try await connect() }
    }

    private static func connect() async throws {
        guard library.connectBlocker == nil else { throw ScopeSurfaceError.unavailableServer }
        await tunnel.connect(using: library)
        guard tunnel.lastError == nil, library.lastError == nil else { throw ScopeSurfaceError.failed }
        await tunnel.waitUntilSettled(.connected, seconds: 12)
        guard phase.active else { throw ScopeSurfaceError.failed }
        if phase == .connected {
            await library.refreshEngineMeasurements(tunnel: tunnel)
            await tunnel.refreshTraffic()
        }
    }
}
#endif
