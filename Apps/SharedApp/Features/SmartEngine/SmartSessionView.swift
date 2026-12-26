#if os(iOS)
import SwiftUI
import CoreSpotlight
import LocalAuthentication
import UniformTypeIdentifiers
import DesignSystem

/// Access to the foreground UI is independent of system-managed tunnels and authenticated shortcuts.
struct SmartAccess: ViewModifier {
    @AppStorage("engine.lock") private var required = false
    @Environment(\.scenePhase) private var phase
    @State private var unlocked = false
    @State private var context: LAContext?
    @State private var delayedURL: URL?
    @State private var failure = false
    func body(content: Content) -> some View {
        Group {
            if required && !unlocked {
                ZStack {
                    Color.black.ignoresSafeArea()
                    VStack(spacing: 24) {
                        Image("BullMark").resizable().frame(width: 92, height: 92)
                        Text("Go Bull Smart Engine").font(.title2.weight(.light))
                        Button("Разблокировать") { authenticate() }
                            .buttonStyle(.borderedProminent).disabled(context != nil)
                        if failure { Text("Подтвердите личность на устройстве.").font(.footnote) }
                    }.foregroundStyle(.white)
                }
                .onOpenURL { delayedURL = $0 }
            } else {
                content
                    .environment(\.pendingEngineURL, $delayedURL)
            }
        }
        .onChange(of: required) { if required { unlocked = true } }
        .onChange(of: phase) {
            if phase == .background {
                context?.invalidate()
                context = nil
                unlocked = false
            }
        }
    }
    private func authenticate() {
        let local = LAContext()
        context = local
        Task { @MainActor in
            let ok = (try? await local.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Открыть настройки и профили"))) == true
            guard context === local, phase != .background else { return }
            context = nil
            unlocked = ok
            failure = !ok
        }
    }
}

private struct PendingEngineURL: EnvironmentKey {
    static var defaultValue: Binding<URL?> { .constant(nil) }
}
extension EnvironmentValues {
    var pendingEngineURL: Binding<URL?> {
        get { self[PendingEngineURL.self] }
        set { self[PendingEngineURL.self] = newValue }
    }
}

@MainActor
enum SmartIndex {
    static let domain = "smartengine.favorite"
    static func update(enabled: Bool) async throws {
        let index = CSSearchableIndex.default()
        try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
        guard enabled else { return }
        let items = ScopeSurfaceCoordinator.snapshot().servers.filter(\.favorite).map { server in
            let a = CSSearchableItemAttributeSet(contentType: .item)
            a.title = server.title
            a.contentDescription = "Go Bull Smart Engine · Избранное"
            a.keywords = ["Go Bull", server.country ?? ""]
            let item = CSSearchableItem(uniqueIdentifier: domain + "." + server.id, domainIdentifier: domain, attributeSet: a)
            item.expirationDate = Date().addingTimeInterval(86400 * 7)
            return item
        }
        if !items.isEmpty { try await index.indexSearchableItems(items) }
    }
}

struct SmartSessionView: View {
    @EnvironmentObject private var tunnel: TunnelController
    @AppStorage("engine.timer") private var minutes = 0
    @AppStorage("engine.tiles") private var tiles = true
    @AppStorage("engine.lock") private var lock = false
    @AppStorage("engine.index") private var indexed = false
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        Form {
            Section {
                Picker("Отключение через", selection: $minutes) {
                    Text("Без таймера").tag(0)
                    ForEach([5,15,30,60,120], id: \.self) { value in Text("\(value) мин").tag(value) }
                }
                .disabled(tunnel.automation.connectOnDemand)
                NavigationLink("Автоподключение") { AutomationScreen() }
            } header: { Text("Таймер") } footer: {
                if tunnel.automation.connectOnDemand {
                    Text("Таймер приостановлен. Подключение по требованию может сразу восстановить туннель.")
                } else {
                    Text("Действует со следующего ручного подключения. Отсчёт ведёт расширение туннеля.")
                }
            }
            Section {
                Toggle("Переворачивать плитки", isOn: $tiles)
                NavigationLink("Активность и виджеты") { ScopeWidgetView() }
                NavigationLink("Синхронизация оформления") { AppearanceSyncView() }
            } footer: {
                Text("Только на главной, раз в 14 секунд. В режиме энергосбережения, VoiceOver и при уменьшении движения плитки статичны.")
            }
            Section {
                Toggle("Защита приложения", isOn: Binding(get: { lock }, set: confirmLock))
                    .disabled(busy)
                Toggle("Избранное в Spotlight", isOn: $indexed)
                    .disabled(lock)
                    .onChange(of: indexed) { updateSearch() }
                if indexed { Button("Обновить поисковый индекс") { updateSearch() } }
                if let error { Text(LocalizedStringKey(error)) }
            } header: { Text("Приватность") } footer: {
                Text("После ухода в фон для входа потребуется Face ID, Touch ID или код iPhone. Системные виджеты и команды работают отдельно. Поиск показывает только страну и номер избранного узла, без адресов и ключей.")
            }
        }
        .modifier(ScopeSettingsBackground()).navigationTitle("Сессия и защита")
        .navigationBarTitleDisplayMode(.inline)
    }
    private func updateSearch() {
        Task {
            do { try await SmartIndex.update(enabled: indexed && !lock); error = nil }
            catch { self.error = "Не удалось обновить Spotlight." }
        }
    }
    private func confirmLock(_ value: Bool) {
        busy = true
        Task {
            defer { busy = false }
            let auth = LAContext()
            do {
                guard try await auth.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Изменить защиту приложения")) else { return }
                if value { indexed = false }
                lock = value
                error = nil
            } catch { self.error = "Настройка защиты не изменена." }
        }
    }
}
#endif
