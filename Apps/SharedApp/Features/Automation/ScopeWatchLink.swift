#if os(iOS) && canImport(WatchConnectivity)
import Combine
import Foundation
@preconcurrency import WatchConnectivity

/// Only explicitly paired, live WCSession messages may change the iPhone's connection.
/// No command is enqueued for later delivery; applicationContext is display-only.
@MainActor
final class ScopeWatchLink: NSObject, WCSessionDelegate {
    private static let shared = ScopeWatchLink()
    private var observers = Set<AnyCancellable>()
    private var sawConnection = false
    private var reportDropUntil: Date?
    private var lastDrop: Date?
    private var ready = false

    static func install() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = shared
        session.activate()
        AppModel.tunnel.$status.receive(on: DispatchQueue.main).sink { status in
            MainActor.assumeIsolated {
                switch status {
                case .connected:
                    shared.sawConnection = true
                    shared.reportDropUntil = nil
                    shared.lastDrop = nil
                case .disconnected where shared.sawConnection:
                    shared.sawConnection = false
                    shared.reportDropUntil = Date().addingTimeInterval(6)
                case .connecting:
                    shared.reportDropUntil = nil
                default: break
                }
            }
        }.store(in: &shared.observers)
        AppModel.tunnel.$lastDisconnectError.receive(on: DispatchQueue.main).sink { error in
            MainActor.assumeIsolated {
                guard error != nil, let until = shared.reportDropUntil, until > Date() else { return }
                shared.reportDropUntil = nil
                shared.lastDrop = Date()
                send(ScopeSurfaceCoordinator.snapshot())
            }
        }.store(in: &shared.observers)
    }

    static func send(_ state: ScopeSurfaceSnapshot) {
        guard shared.ready else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let data = shared.payload(state) else { return }
        try? session.updateApplicationContext(["engine-v1": data])
    }

    private func payload(_ state: ScopeSurfaceSnapshot) -> Data? {
        // Keep this allowlist independent from the iPhone DTO, even when adding widget features.
        var value: [String: Any] = [
            "phase": state.phase.rawValue, "updated": state.updated.timeIntervalSince1970,
            "automatic": state.automatic, "favorites": state.servers.filter(\.favorite).prefix(50).map {
                ["id": $0.id, "title": $0.title]
            }
        ]
        if let server = state.selected {
            value["server"] = server.title
            value["selection"] = server.id
        }
        if let start = state.start { value["start"] = start.timeIntervalSince1970 }
        if let bytes = state.down { value["download"] = bytes }
        if let bytes = state.up { value["upload"] = bytes }
        if let lastDrop, state.phase == .off { value["drop"] = lastDrop.timeIntervalSince1970 }
        return try? JSONSerialization.data(withJSONObject: value)
    }

    private func reply(_ data: Data) async -> Data {
        guard data.count <= 512,
              let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let date = request["date"] as? Double, abs(Date().timeIntervalSince1970 - date) < 30,
              let raw = request["action"] as? String, let action = ScopeSurfaceCommand(rawValue: raw),
              [.connect, .disconnect, .automatic, .server, .status].contains(action)
        else { return Data() }
        let id = request["id"] as? String
        if action == .server {
            let state = ScopeSurfaceCoordinator.snapshot()
            guard state.servers.contains(where: { $0.favorite && $0.id == id }) else { return Data() }
        }
        do {
            _ = try await ScopeSurfaceCoordinator.run(action, id: id)
            return payload(ScopeSurfaceCoordinator.snapshot()) ?? Data()
        } catch { return Data() }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        Task { @MainActor in
            await AppModel.tunnel.refresh()
            self.ready = true
            Self.send(ScopeSurfaceCoordinator.snapshot())
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in Self.send(ScopeSurfaceCoordinator.snapshot()) }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) { Task { @MainActor in self.ready = false } }
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data,
                             replyHandler: @escaping (Data) -> Void) {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else {
            replyHandler(Data())
            return
        }
        Task { @MainActor in replyHandler(await self.reply(data)) }
    }
}
#endif
