#if os(iOS)
import SwiftUI
import UIKit
import WidgetKit
import CoreSpotlight
import ProfileLibrary

final class ScopeDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        return UserDefaults.standard.bool(forKey: "scope.autorotate") ? .allButUpsideDown : .portrait
    }
    func application(_ application: UIApplication, shouldAllowExtensionPointIdentifier id: UIApplication.ExtensionPointIdentifier) -> Bool {
        id != .keyboard || UserDefaults.standard.bool(forKey: "scope.keyboard")
    }
}

struct ScopeShell: View {
    @AppStorage("scope.appearance") private var theme = "dark"
    @AppStorage("scope.accent") private var accent = "aurora"
    @AppStorage("scope.language") private var language = "ru"
    @AppStorage("scope.haptics") private var haptics = true
    @AppStorage("scope.autorotate") private var rotate = false
    @AppStorage("scope.widgetTools") private var widgetTools = true
    @Environment(\.pendingEngineURL) private var pendingURL
    @AppStorage("engine.index") private var indexEnabled = false
    @State private var tab = 0
    @State private var home: [String] = []
    @EnvironmentObject private var library: ProfileLibraryModel
    @State private var provider: ProviderRequest?
    @State private var invalidLink = false
    @State private var generation = UUID()
    #if targetEnvironment(simulator) && DEBUG
    @State private var didPreview = false
    #endif

    private var tint: Color {
        switch accent {
        case "aurora": return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: 0.26, green: 0.94, blue: 0.91, alpha: 1) : UIColor(red: 0, green: 0.40, blue: 0.46, alpha: 1)
        })
        case "honey":
            return Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 1, green: 181 / 255, blue: 116 / 255, alpha: 1)
                    : UIColor(red: 171 / 255, green: 78 / 255, blue: 36 / 255, alpha: 1)
            })
        case "graphite": return Color(uiColor: .secondaryLabel)
        case "blue": return .blue
        case "lime": return Color(red: 0.39, green: 0.72, blue: 0.10)
        case "orange": return .orange
        case "pink": return .pink
        default: return Color(red: 0, green: 0.64, blue: 0.81)
        }
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack(path: $home) {
                ConnectionScreen()
                    .navigationDestination(for: String.self) { target in
                        switch target {
                        case "profiles": ProfilesScreen()
                        case "smart": SmartConnectView()
                        case "doctor": SmartDoctorView()
                        case "session": SmartSessionView()
                        case "diagnostics": DiagnosticsView()
                        default: ToolboxScreen()
                        }
                    }
            }
            .tabItem { Label("Главная", systemImage: "square.grid.2x2") }.tag(0)
            NavigationStack {
                ScopeConfigView()
                    #if targetEnvironment(simulator) && DEBUG
                    .onAppear {
                        if ProcessInfo.processInfo.environment["SCOPE_PREVIEW_PAGE"] == "config" {
                            let ready = FileManager.default.temporaryDirectory.appendingPathComponent("config-ready")
                            try? Data("ready".utf8).write(to: ready, options: .atomic)
                        }
                    }
                    #endif
            }
                .tabItem { Label("Конфигурация", systemImage: "folder") }.tag(1)
            NavigationStack { ScopeDataView() }
                .tabItem { Label("Данные", systemImage: "waveform.path.ecg") }.tag(2)
            NavigationStack { ScopeSettingsView() }
                .tabItem { Label("Настройки", systemImage: "gearshape") }.tag(3)
        }
        .id(generation)
        .tint(tint)
        .environment(\.scopeTint, tint)
        .environment(\.locale, language == "system" ? .autoupdatingCurrent : Locale(identifier: language))
        .preferredColorScheme(theme == "system" ? nil : theme == "light" ? .light : .dark)
        .onChange(of: tab) {
            if haptics { UISelectionFeedbackGenerator().selectionChanged() }
        }
        .onChange(of: widgetTools, initial: true) {
            ScopeWidgetPreference.write(widgetTools)
            WidgetCenter.shared.reloadAllTimelines()
        }
        .onChange(of: rotate) {
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
        .sheet(item: $provider) { request in
            ScopeProviderPrompt(url: request.address) {
                provider = nil
                home = ["profiles"]
                tab = 0
            }
        }
        .alert("Неверная ссылка подписки", isPresented: $invalidLink) {
            Button("Закрыть", role: .cancel) {}
        } message: { Text("Запросите у источника новую ссылку на подписку.") }
        .onOpenURL(perform: openPage)
        .onAppear {
            if let url = pendingURL.wrappedValue {
                pendingURL.wrappedValue = nil
                openPage(url)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .scopeFavorites)) { _ in
            if indexEnabled { Task { try? await SmartIndex.update(enabled: true) } }
        }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            guard indexEnabled, let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                  id.hasPrefix(SmartIndex.domain + ".") else { return }
            home = ["smart"]
            tab = 0
        }
        #if targetEnvironment(simulator) && DEBUG
        .task {
            if !didPreview, let page = ProcessInfo.processInfo.environment["SCOPE_PREVIEW_PAGE"],
               let url = URL(string: "gobullscope://" + page) {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                didPreview = true
                openPage(url)
            }
        }
        #endif
    }

    private func openPage(_ url: URL) {
        guard provider == nil, !library.isImporting, url.scheme?.lowercased() == "gobullscope",
              let host = url.host?.lowercased() else { return }
        if host == "import" {
            guard let address = try? ScopeProviderLink.parse(url) else {
                invalidLink = true
                return
            }
            provider = ProviderRequest(address: address)
            return
        }
        guard let index = ["home":0,"smart":0,"doctor":0,"session":0,"config":1,"data":2,"settings":3,"profiles":0,"tools":0,"diagnostics":0][host]
        else { return }
        home = index == 0 && host != "home" ? [host] : []
        tab = index
        generation = UUID()
    }
}

private struct ProviderRequest: Identifiable {
    let id = UUID()
    let address: URL
}

/// Opening a link is always offline. The explicit action below is the only fetch.
private struct ScopeProviderPrompt: View {
    @EnvironmentObject private var library: ProfileLibraryModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("scope.overwrite") private var overwrite = false
    @State private var failed = false
    let url: URL
    let imported: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: url.host ?? "").font(.headline).textSelection(.enabled)
                } header: { Text("Источник подписки") } footer: {
                    Text("После подтверждения приложение загрузит и сохранит список серверов. Подключение запускается отдельно.")
                    if overwrite { Text("Существующая подписка с таким же адресом будет обновлена.") }
                }
                Section {
                    Button("Добавить подписку") {
                        failed = false
                        Task {
                            if await library.importText(url.absoluteString) { imported() }
                            else { failed = true }
                        }
                    }
                    .disabled(library.isImporting)
                    if library.isImporting { ProgressView() }
                    if failed {
                        Text("Не удалось добавить подписку. Проверьте адрес и доступность сервера.")
                    }
                }
            }
            .navigationTitle("Импорт подписки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }.disabled(library.isImporting)
                }
            }
            .interactiveDismissDisabled(library.isImporting)
        }
    }
}

private enum ScopeTintKey: EnvironmentKey { static let defaultValue = Color.cyan }
extension EnvironmentValues {
    var scopeTint: Color {
        get { self[ScopeTintKey.self] }
        set { self[ScopeTintKey.self] = newValue }
    }
}
#endif
