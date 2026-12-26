import Foundation
import SwiftUI
import UserNotifications
@preconcurrency import WatchConnectivity
import WidgetKit

@MainActor
final class WatchCompanion: NSObject, ObservableObject, WCSessionDelegate {
    struct Favorite: Decodable, Identifiable {
        let id: String
        let title: String
    }
    private struct Extra: Decodable {
        let favorites: [Favorite]
        let selection: String?
        let drop: Date?
    }
    @Published private(set) var state = WatchDisplayCache.read()
    @Published private(set) var favorites: [Favorite] = []
    @Published private(set) var selection: String?
    @Published private(set) var reachable = false
    @Published private(set) var working = false
    @Published private(set) var message: String?
    @Published private(set) var alerts = UserDefaults.standard.bool(forKey: "dropAlerts")
    private var commandID: UUID?

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private func receive(_ data: Data) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard data.count <= 65536,
              let incoming = try? decoder.decode(WatchDisplay.self, from: data),
              let extra = try? decoder.decode(Extra.self, from: data),
              incoming.updated >= state.updated || state.updated > Date().addingTimeInterval(60)
        else { return }
        favorites = extra.favorites
        selection = extra.selection
        if state != incoming {
            state = incoming
            WatchDisplayCache.store(state)
            WidgetCenter.shared.reloadAllTimelines()
        }
        if let dropped = extra.drop, incoming.phase == .off {
            notifyDrop(at: dropped)
        }
    }

    func setAlerts(_ value: Bool) {
        guard value else {
            alerts = false
            UserDefaults.standard.set(false, forKey: "dropAlerts")
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["tunnelDrop"])
            return
        }
        Task {
            let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
            alerts = allowed
            UserDefaults.standard.set(allowed, forKey: "dropAlerts")
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastDrop")
            if !allowed { message = "Разрешите уведомления в настройках часов." }
        }
    }

    private func notifyDrop(at date: Date) {
        guard alerts, date.timeIntervalSince1970 > UserDefaults.standard.double(forKey: "lastDrop"),
              abs(date.timeIntervalSinceNow) < 120 else { return }
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: "lastDrop")
        let content = UNMutableNotificationContent()
        content.title = "Go Bull Smart Engine"
        content.body = "Соединение на iPhone прервалось."
        content.sound = .default
        message = content.body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "tunnelDrop", content: content, trigger: nil)) { _ in }
    }

    func refresh() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        reachable = WCSession.default.isReachable
        if let data = WCSession.default.receivedApplicationContext["engine-v1"] as? Data { receive(data) }
        if reachable && (Date().timeIntervalSince(state.updated) > 30 || state.status(at: Date()) == .unknown) {
            request("status")
        }
    }

    func request(_ action: String, id: String? = nil) {
        guard !working else { return }
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            message = "Откройте приложение на iPhone."
            reachable = false
            return
        }
        var body: [String: Any] = ["action": action, "date": Date().timeIntervalSince1970]
        body["id"] = id
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        let ticket = UUID()
        working = true
        message = nil
        commandID = ticket
        WCSession.default.sendMessageData(data) { response in
            Task { @MainActor in
                guard ticket == self.commandID else { return }
                self.working = false
                self.commandID = nil
                if response.isEmpty { self.message = "Проверьте профиль и разрешение на iPhone." }
                else { self.receive(response) }
            }
        } errorHandler: { _ in
            Task { @MainActor in self.timeout(ticket) }
        }
        Task {
            try? await Task.sleep(for: .seconds(25))
            timeout(ticket)
        }
    }

    private func timeout(_ ticket: UUID) {
        guard ticket == commandID else { return }
        working = false
        commandID = nil
        message = "Нет подтверждения от iPhone. Обновите статус."
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.refresh() }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let value = session.isReachable
        Task { @MainActor in self.reachable = value }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let data = context["engine-v1"] as? Data else { return }
        Task { @MainActor in self.receive(data) }
    }
}
