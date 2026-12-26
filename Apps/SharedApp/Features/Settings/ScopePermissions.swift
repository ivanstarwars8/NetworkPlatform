#if os(iOS)
import SwiftUI
import CoreLocation
import UserNotifications

/// Issue a single, generic notification, without profile names, endpoints or traffic data.
enum ScopeReminder {
    static let id = "scope.reminder.tunnel"

    static func update(enabled: Bool, connected: Bool) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard enabled && connected else { return }
        let content = UNMutableNotificationContent()
        content.title = "GO BULL Scope"
        content.body = "Прошёл час после подключения. Проверьте, нужен ли ещё туннель."
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { _ in }
    }
}

struct ScopePermissionsSection: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var tunnel: TunnelController
    @AppStorage("scope.clipboard") private var clipboard = true
    @AppStorage("scope.reminder") private var reminder = false
    @State private var notifications: UNAuthorizationStatus?
    @State private var location: CLAuthorizationStatus?
    @State private var error = false

    private var locationStatus: LocalizedStringKey {
        switch location {
        case .authorizedWhenInUse, .authorizedAlways: return "Разрешено"
        case .denied, .restricted: return "Отключено"
        default: return "Не запрашивалось"
        }
    }

    private var notificationStatus: LocalizedStringKey {
        switch notifications {
        case .authorized, .ephemeral, .provisional: return "Разрешено"
        case .denied: return "Отключено"
        case .notDetermined: return "Разрешить"
        default: return "…"
        }
    }

    var body: some View {
        Section {
            Button { openSettings() } label: {
                LabeledContent {
                    Text(locationStatus)
                } label: { Label("Местоположение", systemImage: "location") }
            }
            Button {
                if notifications == .notDetermined {
                    Task {
                        do {
                            let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                            if allowed { ScopeReminder.update(enabled: reminder, connected: tunnel.status == .connected) }
                        } catch { self.error = true }
                        await refresh()
                    }
                } else {
                    openSettings()
                }
            } label: {
                LabeledContent {
                    Text(notificationStatus)
                } label: { Label("Уведомления", systemImage: "bell") }
            }
            .disabled(notifications == nil)
            Toggle(isOn: $clipboard) { Label("Буфер обмена", systemImage: "doc.on.clipboard") }
            if error { Text("Не удалось запросить разрешение. Проверьте настройки iOS.").foregroundStyle(.secondary) }
        } header: {
            Text("Разрешения")
        } footer: {
            Text("Координаты не собираются. Уведомления нужны для напоминаний. Переключатель буфера управляет кнопками копирования и вставки в приложении. Системные ограничения iOS сохраняются.")
        }
        .task(id: phase) {
            if phase == .active { await refresh() }
        }
    }

    private func refresh() async {
        location = CLLocationManager().authorizationStatus
        notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}
#endif
