#if os(iOS)
import SwiftUI
import DesignSystem
import ProfileLibrary
import TunnelAutomation
import ConfigurationEngine
import WidgetKit

extension TunnelStartCompiler {
    mutating func applyScopePreferences(_ defaults: UserDefaults = .standard) {
        let mtu = defaults.integer(forKey: "scope.mtu")
        if (1280...1500).contains(mtu) { addressing.mtu = mtu }
        var values = TunnelTransportOverrides()
        values.handshake = defaults.object(forKey: "scope.handshake") as? Int ?? values.handshake
        values.idle = defaults.object(forKey: "scope.idle") as? Int ?? values.idle
        values.udp = .init(rawValue: defaults.string(forKey: "scope.udp") ?? "") ?? .allow
        values.excludeZero = defaults.bool(forKey: "scope.excludeZero")
        values.excludeTailnet = defaults.bool(forKey: "scope.excludeTailnet")
        transportOverrides = values
    }
}

struct ScopeSettingsBackground: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(scheme == .dark ? .hidden : .automatic)
            .background(scheme == .dark ? Color.black : Color.clear)
    }
}

struct ScopeSettingsView: View {
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var library: ProfileLibraryModel
    @AppStorage("scope.language") private var language = "ru"
    @AppStorage("scope.probe") private var probe = "CONNECT"
    @AppStorage("scope.autorotate") private var rotation = false
    @AppStorage("scope.keyboard") private var keyboard = false
    @AppStorage("scope.haptics") private var haptics = true
    @AppStorage("scope.excludeZero") private var excludeZero = false
    @AppStorage("scope.retry") private var retry = true
    @State private var showReset = false

    @State private var query = ""
    @AppStorage("scope.mtu") private var packetSize = 1500
    @AppStorage("scope.retention") private var retention = 0
    @AppStorage("scope.overwrite") private var overwrite = false
    @AppStorage("scope.rename") private var rename = false

    var body: some View {
        let sections = ScopeSetting.sections(matching: query, xray: library.availableEngines.contains(.xray))
        List {
            ForEach(sections, id: \.group) { section in
                Section {
                    ForEach(section.rows) { item in
                        row(item)
                    }
                } header: {
                    Text(LocalizedStringKey(section.group.rawValue))
                        .font(.subheadline.weight(.semibold))
                        .textCase(nil)
                } footer: {
                    if section.group == .transport {
                        Text("Изменения вступят в силу при следующем подключении из приложения. Они работают с Xray и Mihomo, кроме таймаутов TCP для Xray.")
                    }
                }
            }
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("Настройки")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Поиск по приложению")
        .autocorrectionDisabled()
        .scrollDismissesKeyboard(.immediately)
        .overlay {
            if sections.isEmpty {
                ContentUnavailableView {
                    Label("Ничего не найдено", systemImage: "magnifyingglass")
                } description: {
                    Text("Попробуйте «цвет», «подписки» или «DNS».")
                } actions: {
                    Button("Очистить поиск") { query = "" }
                }
            }
        }
        .confirmationDialog("Вернуть исходные настройки?", isPresented: $showReset, titleVisibility: .visible) {
            Button("Сбросить", role: .destructive) { reset() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Оформление, тесты, транспорт и автоматизация вернутся к исходным параметрам. Автоподключение и блокировка трафика будут отключены. Профили, конфигурации, файлы и разрешения iOS сохранятся.")
        }
    }

    @ViewBuilder private func row(_ item: ScopeSetting) -> some View {
        switch item.id {
        case .language:
            Picker(selection: $language) {
                Text("Русский").tag("ru")
                Text("English").tag("en")
                Text("Системный").tag("system")
            } label: { ScopeSettingLabel(item: item) }
        case .location, .clipboard, .notifications, .reminder:
            ScopePermissionRow(item: item)
        case .retry: toggle(item, $retry)
        case .rotation: toggle(item, $rotation)
        case .keyboard: toggle(item, $keyboard)
        case .zero: toggle(item, $excludeZero)
        case .haptics: toggle(item, $haptics)
        case .overwrite: toggle(item, $overwrite)
        case .rename: toggle(item, $rename)
        case .retention:
            Picker(selection: $retention) {
                Text("Выключено").tag(0)
                Text("Через 5 минут").tag(300)
                Text("Через час").tag(3600)
                Text("Через сутки").tag(86400)
            } label: { ScopeSettingLabel(item: item) }
            .onChange(of: retention) { ScopeJournal.shared.prune() }
        case .provider:
            Link(destination: ScopeSetting.providerGuide) {
                HStack {
                    ScopeSettingLabel(item: item)
                    Spacer()
                    Image(systemName: "arrow.up.right").accessibilityHidden(true)
                }
            }
        case .reset:
            Button(role: .destructive) { showReset = true } label: {
                ScopeSettingLabel(item: item)
            }
        default:
            NavigationLink {
                destination(item.id)
            } label: {
                ScopeSettingLabel(item: item, value: currentValue(item.id))
            }
            .disabled(item.id == .exportServers && library.profiles.isEmpty)
        }
    }

    private func toggle(_ item: ScopeSetting, _ selection: Binding<Bool>) -> some View {
        Toggle(isOn: selection) { ScopeSettingLabel(item: item) }
    }

    private func currentValue(_ id: ScopeSetting.ID) -> String? {
        switch id {
        case .probe: return probe
        case .mtu: return String(packetSize)
        case .profiles: return library.profiles.isEmpty ? nil : String(library.profiles.count)
        case .subscriptions: return library.subscriptionRecords.isEmpty ? nil : String(library.subscriptionRecords.count)
        default: return nil
        }
    }

    @ViewBuilder private func destination(_ id: ScopeSetting.ID) -> some View {
        switch id {
        case .profiles: ProfilesScreen()
        case .smart: SmartConnectView()
        case .doctor: SmartDoctorView()
        case .session: SmartSessionView()
        case .sync: AppearanceSyncView()
        case .subscriptions: ScopeSubscriptionsView()
        case .automation: AutomationScreen()
        case .appearance: ScopeAppearanceView()
        case .engine: ScopeEngineView()
        case .dns: DNSScreen()
        case .routes: RulesScreen()
        case .diagnostics: DiagnosticsView()
        case .probe: ScopeProbeView()
        case .geo: ScopeGeoView()
        case .mtu: ScopeTunnelView()
        case .tcp: ScopeTCPView()
        case .udp: ScopeUDPView()
        case .tailnet: ScopeTailnetView()
        case .widget: ScopeWidgetView()
        case .links: ScopeLinksView()
        case .config: ScopeConfigUpdateView()
        case .modules: ScopeModulesView()
        case .about: SettingsScreen().navigationTitle("Go Bull Smart Engine")
        case .files: ScopeConfigView()
        case .shareFile: ScopeConfigSharing()
        case .simulator: RouteSimulatorScreen()
        case .backup: ScopeArchiveView(backup: true)
        case .transfer: ScopeTransferView()
        case .proxyLog: ScopeLogView(kind: .proxy)
        case .dnsLog: ScopeLogView(kind: .dns)
        case .importServers: ScopeServerImportView()
        case .exportServers: ScopeArchiveView(backup: false)
        case .deleteServers: ScopeDataView()
        case .statistics: AnalyzerScreen()
        case .ping: TCPPingTool()
        case .port: PortCheckTool()
        case .lookup: DNSLookupTool()
        case .leak: DNSLeakTool()
        case .addresses: AddressesTool()
        case .timing: HTTPSTimingTool()
        case .certificate: CertificateTool()
        case .retry, .zero, .language, .rotation, .haptics, .keyboard, .reminder, .location, .notifications,
             .clipboard, .provider, .reset, .retention, .overwrite, .rename: EmptyView() // Inline controls.
        }
    }

    private func reset() {
        AppearanceSync.shared.unlink()
        for key in ["engine.timer", "engine.tiles", "engine.lock", "engine.index", "engine.pathCheck", "engine.recovery", "engine.economy", "engine.lastLeak", "engine.lastLeakAt"] { UserDefaults.standard.removeObject(forKey: key) }
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("engine.check.") {
            UserDefaults.standard.removeObject(forKey: key)
        }
        Task { try? await SmartIndex.update(enabled: false) }
        let keys = ["language", "probe", "timeout", "autorotate", "keyboard", "haptics", "excludeZero",
                    "excludeTailnet", "retry", "reminder", "appearance", "photoTiles", "accent", "clipboard", "widgetTools",
                    "mtu", "handshake", "idle", "udp", "overwrite", "rename", "retention"]
        for key in keys { UserDefaults.standard.removeObject(forKey: "scope." + key) }
        ScopeJournal.shared.prune()
        tunnel.updateAutomation(AutomationSettings())
        ScopeReminder.update(enabled: false, connected: false)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

struct ScopeSettingLabel: View {
    let item: ScopeSetting
    var value: String? = nil
    @ScaledMetric(relativeTo: .body) private var iconSize = 35
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: item.icon)
                    .font(.body.weight(.medium))
                    .foregroundStyle(item.id == .reset ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                    .frame(width: iconSize, height: iconSize)
                    .background {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(item.id == .reset ? AnyShapeStyle(.red) : AnyShapeStyle(.tint)).opacity(0.11)
                    }
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(item.title))
                    .font(.body.weight(.medium))
                    .foregroundStyle(item.id == .reset ? Color.red : Color.primary)
                if !item.detail.isEmpty {
                    Text(LocalizedStringKey(item.detail))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if typeSize.isAccessibilitySize, let value { Text(verbatim: value).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
            if let value, !typeSize.isAccessibilitySize {
                Spacer(minLength: 0)
                Text(verbatim: value).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Show the same live compatibility and lock state as the selected profile, without hunting through its servers.
struct ScopeEngineView: View {
    @EnvironmentObject private var library: ProfileLibraryModel
    @EnvironmentObject private var tunnel: TunnelController

    var body: some View {
        List {
            if let profile = library.selectedProfile {
                Section {
                    NavigationLink { ProfileDetailView(profileID: profile.id) } label: {
                        LabeledContent("Профиль", value: profile.name)
                    }
                }
                EngineChoiceSection(profile: profile, isLocked: tunnel.phase.action != .connect)
            } else {
                ContentUnavailableView("Выберите профиль", systemImage: "server.rack",
                                       description: Text("Движок задаётся отдельно для каждого профиля."))
            }
            NavigationLink("Серверы и профили") { ProfilesScreen() }
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("Движок профиля")
    }
}

struct ScopeAppearanceView: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("scope.appearance") private var theme = "dark"
    @AppStorage("scope.photoTiles") private var photoTiles = true
    @AppStorage("scope.accent") private var accent = "aurora"

    var body: some View {
        Form {
            Section("Тема") {
                Picker("Оформление", selection: $theme) {
                    Text("Авто").tag("system")
                    Text("Светлая").tag("light")
                    Text("Тёмная").tag("dark")
                }.pickerStyle(.segmented)
            }
            Section {
                Toggle("Фотографии на плитках", isOn: $photoTiles)
            } footer: {
                Text("Если выключить фотографии, на главном экране останутся стеклянные плитки. Чтобы выбрать своё фото, удерживайте плитку на главной.")
            }
            Section("Акцент") {
                swatch("Сияние", "aurora", Color(red: 0.26, green: 0.94, blue: 0.91))
                swatch("Мёд", "honey", colorScheme == .dark
                       ? Color(red: 1, green: 181 / 255, blue: 116 / 255)
                       : Color(red: 171 / 255, green: 78 / 255, blue: 36 / 255))
                swatch("Голубой", "cyan", .cyan)
                swatch("Графит", "graphite", Color(white: 0.64))
                swatch("Синий", "blue", .blue)
                swatch("Лайм", "lime", Color(red: 0.55, green: 0.8, blue: 0.13))
                swatch("Оранжевый", "orange", .orange)
                swatch("Розовый", "pink", .pink)
            }
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("Внешний вид")
    }

    private func swatch(_ title: LocalizedStringKey, _ value: String, _ color: Color) -> some View {
        Button {
            accent = value
        } label: {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 34, height: 34)
                Text(title).foregroundStyle(.primary)
                Spacer()
                if accent == value { Image(systemName: "checkmark") }
            }.contentShape(Rectangle())
        }
        .accessibilityAddTraits(accent == value ? .isSelected : [])
    }
}

struct ScopeProbeView: View {
    @AppStorage("scope.probe") private var method = "CONNECT"
    @AppStorage("scope.timeout") private var timeout = 3

    var body: some View {
        Form {
            Picker("Проверка серверов", selection: $method) {
                Text("CONNECT").tag("CONNECT")
                Text("TLS").tag("TLS")
            }.pickerStyle(.inline)
            Section {
                Stepper("Таймаут, с — \(timeout)", value: $timeout, in: 1...10)
            } footer: {
                Text("CONNECT измеряет время установки соединения. TLS дополнительно проверяет сертификат. Если имя в сертификате отличается от адреса сервера, выберите CONNECT.")
            }
            Section {
                NavigationLink("Выбрать профиль для проверки") { ProfilesScreen() }
            } footer: {
                Text("Отключите туннель, откройте нужный профиль и нажмите «Проверить».")
            }
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("Проверка серверов")
    }
}

struct ScopeWidgetView: View {
    @AppStorage("scope.liveActivities") private var live = true
    @AppStorage("scope.liveServerName") private var serverName = false
    @AppStorage("scope.widgetTools") private var tools = true
    var body: some View {
        Form {
            Section {
                Toggle("Активность подключения", isOn: $live)
                Toggle("Показывать имя сервера", isOn: $serverName).disabled(!live)
                Toggle("Ссылка на инструменты", isOn: $tools)
            } footer: {
                Text("Чтобы добавить виджет, удерживайте свободное место на экране «Домой». В меню редактирования выберите виджет Go Bull Smart Engine.")
            }
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("Виджет")
    }
}

private struct ScopeLinksView: View {
    @AppStorage("scope.clipboard") private var clipboard = true
    @State private var copied = ""
    var body: some View {
        List {
            Section {
                row("Главная", "home")
                row("Конфигурация", "config")
                row("Данные", "data")
                row("Настройки", "settings")
                row("Профили", "profiles")
                row("Инструменты", "tools")
                row("Диагностика", "diagnostics")
            } footer: {
                Text("Используйте ссылки для перехода в раздел из «Команд». Они не запускают подключение.")
            }
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("Быстрые ссылки")
    }

    private func row(_ title: LocalizedStringKey, _ path: String) -> some View {
        let address = "gobullscope://" + path
        return HStack {
            VStack(alignment: .leading) {
                Text(title)
                Text(verbatim: address).font(.footnote.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
            if clipboard {
                Button {
                    UIPasteboard.general.string = address
                    copied = path
                } label: { Image(systemName: copied == path ? "checkmark" : "doc.on.doc") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Скопировать")
            }
            ShareLink(item: address).labelStyle(.iconOnly).buttonStyle(.borderless)
        }
    }
}

struct ScopeTunnelView: View {
    @AppStorage("scope.mtu") private var mtu = 1500
    var body: some View {
        Form {
            Section {
                Stepper("MTU — \(mtu)", value: $mtu, in: 1280...1500, step: 10)
                Button("По умолчанию") { mtu = 1500 }
            } footer: {
                Text("Если соединение есть, но большие страницы не загружаются, попробуйте уменьшить MTU. После изменения подключитесь заново. По умолчанию используется 1500 байт.")
            }
            NavigationLink("DNS") { DNSScreen() }
            NavigationLink("Правила маршрутизации") { RulesScreen() }
            NavigationLink("Автоподключение и защита трафика") { AutomationScreen() }
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("Туннель")
    }
}

private struct ScopeTCPView: View {
    @AppStorage("scope.handshake") private var handshake = 10
    @AppStorage("scope.idle") private var idle = 30
    var body: some View {
        Form {
            Section {
                Stepper("Установка связи, с — \(handshake)", value: $handshake, in: 1...60)
                Stepper("Простой, с — \(idle)", value: $idle, in: 10...300, step: 10)
                Button("По умолчанию") { handshake = 10; idle = 30 }
            } header: {
                Text("Xray")
            } footer: {
                Text("Установка связи ограничивает время на начало обмена данными. Простой задаёт, сколько секунд держать открытым неактивное соединение. Чем дольше, тем выше расход памяти. Эти значения используются только в Xray.")
            }
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("TCP")
    }
}

private struct ScopeUDPView: View {
    @AppStorage("scope.udp") private var udp = "allow"
    var body: some View {
        Form {
            Section {
                Picker("Режим", selection: $udp) {
                    Text("По правилам профиля").tag("allow")
                    Text("Блокировать UDP/443").tag("block443")
                    Text("Блокировать UDP кроме DNS").tag("block")
                }.pickerStyle(.inline)
            } header: {
                Text("Транспорт")
            } footer: {
                Text("Блокировка порта 443 ограничит QUIC. При полной блокировке UDP могут перестать работать звонки и игры. Запросы DNS и связь самого движка с сервером сохранятся.")
            }
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("UDP")
    }
}

private struct ScopeTailnetView: View {
    @AppStorage("scope.excludeTailnet") private var excluded = false
    var body: some View {
        Form {
            Section {
                Toggle("Исключить адреса Tailnet", isOn: $excluded)
                Text(verbatim: "100.64.0.0/10\nfd7a:115c:a1e0::/48").font(.body.monospaced())
            } header: {
                Text("Транспорт")
            } footer: {
                Text("Трафик к этим сетям пойдёт вне туннеля. Диапазон IPv4 также используют операторы связи. Это исключение маршрутов не запускает клиент Tailscale и не создаёт соединение с сетью.")
            }
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("Tailscale")
    }
}

struct ScopeSubscriptionsView: View {
    @EnvironmentObject private var library: ProfileLibraryModel
    @State private var updating = false
    var body: some View {
        List {
            let subscriptions = library.profiles.filter { library.isSubscription($0) }
            if subscriptions.isEmpty {
                ContentUnavailableView("Нет подписок", systemImage: "link", description: Text("Добавьте ссылку в профилях."))
                NavigationLink("Профили") { ProfilesScreen() }
            } else {
                Button(updating ? "Обновление…" : "Обновить все") {
                    updating = true
                    Task {
                        defer { updating = false }
                        for profile in subscriptions { await library.refreshSubscription(profile.id) }
                    }
                }.disabled(updating || !library.refreshingSubscriptions.isEmpty)
                ForEach(subscriptions, id: \.id) { profile in
                    NavigationLink {
                        SubscriptionSettingsView(profileID: profile.id)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(verbatim: profile.name)
                            if library.refreshingSubscriptions.contains(profile.id) {
                                Text("Обновление…").font(.caption).foregroundStyle(.secondary)
                            } else if case .failed? = library.subscriptionRecords[profile.id]?.lastOutcome {
                                Text("Не удалось обновить").font(.caption).foregroundStyle(.red)
                            } else if let date = library.subscriptionRecords[profile.id]?.lastSuccess {
                                Text(date, style: .relative).font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("Ещё не обновлялась").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("Подписки")
    }
}

#endif
