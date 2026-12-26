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
        content.title = "Go Bull Smart Engine"
        let language = UserDefaults.standard.string(forKey: "scope.language") ?? "ru"
        let bundle = Bundle.main.url(forResource: language, withExtension: "lproj").flatMap { Bundle(url: $0) } ?? .main
        content.body = bundle.localizedString(forKey: "Прошёл час после подключения. Проверьте, нужен ли ещё туннель.", value: nil, table: nil)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { _ in }
    }
}

struct ScopePermissionRow: View {
    let item: ScopeSetting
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
        Group {
            switch item.id {
            case .location:
                Button { openSettings() } label: {
                    LabeledContent { Text(locationStatus) } label: { ScopeSettingLabel(item: item) }
                }
            case .notifications:
                Button {
                    if notifications == .notDetermined {
                        Task { await authorize(enablingReminder: false) }
                    } else { openSettings() }
                } label: {
                    LabeledContent { Text(notificationStatus) } label: { ScopeSettingLabel(item: item) }
                }
                .disabled(notifications == nil)
            case .reminder:
                Toggle(isOn: Binding(get: { reminder }, set: setReminder)) {
                    ScopeSettingLabel(item: item)
                }
                .disabled(working)
            case .clipboard:
                Toggle(isOn: $clipboard) { ScopeSettingLabel(item: item) }
            default:
                EmptyView()
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            if item.id == .location { location = CLLocationManager().authorizationStatus }
            if item.id == .notifications { await refresh() }
        }
        .alert("Нужны уведомления", isPresented: $error) {
            Button("Настройки iOS") { openSettings() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Разрешите уведомления в iOS и включите напоминание ещё раз.")
        }
    }

    @State private var working = false

    private func setReminder(_ enabled: Bool) {
        if enabled {
            Task { await authorize(enablingReminder: true) }
        } else {
            reminder = false
            ScopeReminder.update(enabled: false, connected: false)
        }
    }

    private func authorize(enablingReminder: Bool) async {
        guard !working else { return }
        working = true
        defer { working = false }
        do {
            let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
            await refresh()
            guard allowed else { error = true; return }
            if enablingReminder { reminder = true }
            ScopeReminder.update(enabled: reminder, connected: tunnel.status == .connected)
        } catch { self.error = true }
    }

    private func refresh() async {
        notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}
#endif
