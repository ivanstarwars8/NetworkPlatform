#if os(iOS)
import SwiftUI
import UIKit
import WidgetKit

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
    @AppStorage("scope.appearance") private var theme = "system"
    @AppStorage("scope.accent") private var accent = "cyan"
    @AppStorage("scope.language") private var language = "ru"
    @AppStorage("scope.haptics") private var haptics = true
    @AppStorage("scope.autorotate") private var rotate = false
    @AppStorage("scope.widgetTools") private var widgetTools = true
    @State private var tab = 0
    @State private var home: [String] = []
    @State private var generation = UUID()
    #if targetEnvironment(simulator) && DEBUG
    @State private var didPreview = false
    #endif

    private var tint: Color {
        switch accent {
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
        .onOpenURL(perform: openPage)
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
        guard url.scheme == "gobullscope", let host = url.host,
              let index = ["home":0,"config":1,"data":2,"settings":3,"profiles":0,"tools":0,"diagnostics":0][host]
        else { return }
        home = index == 0 && host != "home" ? [host] : []
        tab = index
        generation = UUID()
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
