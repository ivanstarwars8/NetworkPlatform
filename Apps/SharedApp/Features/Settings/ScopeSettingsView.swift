#if os(iOS)
import SwiftUI
import DesignSystem
import ProfileLibrary
import TunnelAutomation
import ConfigurationEngine
import UserNotifications
import CoreLocation
import WidgetKit

extension TunnelStartCompiler {
    mutating func applyScopePreferences(_ defaults: UserDefaults = .standard) {
        let mtu = defaults.integer(forKey: "scope.mtu")
        if (1280...1500).contains(mtu) { addressing.mtu = mtu }
        var values = XrayTunnelOverrides()
        values.handshake = defaults.object(forKey: "scope.handshake") as? Int ?? values.handshake
        values.idle = defaults.object(forKey: "scope.idle") as? Int ?? values.idle
        values.udp = .init(rawValue: defaults.string(forKey: "scope.udp") ?? "") ?? .allow
        values.excludeZero = defaults.bool(forKey: "scope.excludeZero")
        values.excludeTailnet = defaults.bool(forKey: "scope.excludeTailnet")
        xrayOverrides = values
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
    @AppStorage("scope.reminder") private var reminder = false
    @State private var showReset = false

    var body: some View {
        List {
            Section {
                Picker(selection: $language) {
                    Text("Русский").tag("ru")
                    Text("English").tag("en")
                    Text("Системный").tag("system")
                } label: { Label("Язык", systemImage: "globe") }
            }
            Section("Дополнительно") {
                NavigationLink {
                    ScopeProbeView()
                } label: {
                    LabeledContent {
                        Text(verbatim: probe).font(.body.monospaced())
                    } label: { Label("Метод тестирования", systemImage: "stopwatch") }
                }
                link("Виджет", "square.grid.2x2") { ScopeWidgetView() }
                link("Быстрые ссылки", "link") { ScopeLinksView() }
                link("Диагностика", "waveform.path.ecg") { DiagnosticsView() }
                link("Внешний вид", "paintpalette") { ScopeAppearanceView() }
            }
            Section {
                link("По требованию", "bolt") { AutomationScreen() }
                link("Туннель", "point.3.connected.trianglepath.dotted") { ScopeTunnelView() }
                link("Прокси", "square.stack.3d.up") { ProfilesScreen() }
                if library.availableEngines.contains(.xray) {
                    link("TCP", "arrow.left.arrow.right") { ScopeTCPView() }
                    link("UDP", "arrow.up.arrow.down") { ScopeUDPView() }
                    link("Tailscale", "circle.grid.3x3") { ScopeTailnetView() }
                }
            } header: {
                Text("Туннель")
            } footer: {
                Text("Параметры транспорта и маршрутов применятся при следующем подключении из приложения.")
            }
            ScopePermissionsSection()
            Section("Обновить") {
                link("Конфигурация", "folder") { ScopeConfigUpdateView() }
                link("Модули", "curlybraces") { ScopeModulesView() }
                link("Подписки", "link") { ScopeSubscriptionsView() }
                link("База данных GeoLite2", "globe.europe.africa") { ScopeGeoView() }
            }
            Section {
                Toggle("Напоминание о туннеле", isOn: $reminder)
                    .onChange(of: reminder) { _, value in ScopeReminder.update(enabled: value, connected: tunnel.status == .connected) }
                Toggle("Повтор при сбое запуска", isOn: $retry)
                Toggle("Автоповорот", isOn: $rotation)
                Toggle("Сторонние клавиатуры", isOn: $keyboard)
                if library.availableEngines.contains(.xray) {
                    Toggle("Исключить 0.0.0.0/31", isOn: $excludeZero)
                }
                Toggle("Тактильная обратная связь", isOn: $haptics)
            } header: {
                Text("Разное")
            } footer: {
                Text("Напоминание приходит через час после подключения, если разрешены уведомления. Повтор позволяет вернуться к рабочему профилю или сменить движок. Исключённые адреса идут вне туннеля Xray.")
            }
            Section {
                Button(role: .destructive) { showReset = true } label: {
                    Label("Сбросить настройки", systemImage: "arrow.counterclockwise")
                }
                link("О программе", "info.circle") { SettingsScreen().navigationTitle("GO BULL Scope") }
            }
        }
        .navigationTitle("Настройки")
        .confirmationDialog("Вернуть исходные настройки?", isPresented: $showReset, titleVisibility: .visible) {
            Button("Сбросить", role: .destructive) { reset() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Оформление, разрешения приложения, тесты, транспорт и автоматизация вернутся к исходным параметрам. Автоподключение и блокировка трафика будут отключены. Профили, конфигурации, файлы и разрешения iOS сохранятся.")
        }
    }

    private func link<Content: View>(_ title: LocalizedStringKey, _ symbol: String,
                                     @ViewBuilder destination: @escaping () -> Content) -> some View {
        NavigationLink(destination: destination) { Label(title, systemImage: symbol) }
    }

    private func reset() {
        let keys = ["language", "probe", "timeout", "autorotate", "keyboard", "haptics", "excludeZero",
                    "excludeTailnet", "retry", "reminder", "appearance", "accent", "clipboard", "widgetTools",
                    "mtu", "handshake", "idle", "udp", "overwrite", "rename", "retention"]
        for key in keys { UserDefaults.standard.removeObject(forKey: "scope." + key) }
        tunnel.updateAutomation(AutomationSettings())
        ScopeReminder.update(enabled: false, connected: false)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

struct ScopeAppearanceView: View {
    @AppStorage("scope.appearance") private var theme = "system"
    @AppStorage("scope.accent") private var accent = "cyan"

    var body: some View {
        Form {
            Section("Тема") {
                Picker("Оформление", selection: $theme) {
                    Text("Авто").tag("system")
                    Text("Светлая").tag("light")
                    Text("Тёмная").tag("dark")
                }.pickerStyle(.segmented)
            }
            Section("Акцент") {
                swatch("Голубой", "cyan", .cyan)
                swatch("Синий", "blue", .blue)
                swatch("Лайм", "lime", Color(red: 0.55, green: 0.8, blue: 0.13))
                swatch("Оранжевый", "orange", .orange)
                swatch("Розовый", "pink", .pink)
            }
        }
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

private struct ScopeProbeView: View {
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
                Text("CONNECT измеряет установку TCP-соединения. TLS дополнительно проверяет рукопожатие и сертификат адреса сервера. Для узлов с другим именем сертификата используйте CONNECT. Проверка запускается вручную из профиля при отключённом туннеле.")
            }
        }
        .navigationTitle("Метод тестирования")
    }
}

private struct ScopeWidgetView: View {
    @AppStorage("scope.widgetTools") private var tools = true
    var body: some View {
        Form {
            Section {
                Toggle("Ссылка на инструменты", isOn: $tools)
            } footer: {
                Text("Чтобы добавить виджет, удерживайте свободное место на экране «Домой». В меню редактирования выберите виджет GO BULL Scope.")
            }
        }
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

private struct ScopeTunnelView: View {
    @AppStorage("scope.mtu") private var mtu = 1500
    var body: some View {
        Form {
            Section {
                Stepper("MTU — \(mtu)", value: $mtu, in: 1280...1500, step: 10)
                Button("По умолчанию") { mtu = 1500 }
            } footer: {
                Text("Размер пакета в байтах одинаков для интерфейса и движка. Применяется при новом подключении из приложения.")
            }
            NavigationLink("DNS") { DNSScreen() }
            NavigationLink("Правила маршрутизации") { RulesScreen() }
            NavigationLink("Автоподключение и защита трафика") { AutomationScreen() }
        }
        .navigationTitle("Туннель")
    }
}

private struct ScopeTCPView: View {
    @AppStorage("scope.handshake") private var handshake = 10
    @AppStorage("scope.idle") private var idle = 30
    var body: some View {
        Form {
            Section {
                Stepper("Рукопожатие, с — \(handshake)", value: $handshake, in: 1...60)
                Stepper("Без трафика, с — \(idle)", value: $idle, in: 10...300, step: 10)
                Button("По умолчанию") { handshake = 10; idle = 30 }
            } header: {
                Text("Xray")
            } footer: {
                Text("Таймауты применяются к соединениям уровня 0 при новом подключении. Длительное ожидание закрытия неактивных соединений повышает расход памяти.")
            }
        }.navigationTitle("TCP")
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
                Text("Xray")
            } footer: {
                Text("Ограничение применяется к входящим в туннель пакетам. Разрешение имён и транспорт самого сервера сохраняются.")
            }
        }.navigationTitle("UDP")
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
                Text("Xray")
            } footer: {
                Text("Трафик к этим сетям пойдёт вне туннеля. Диапазон IPv4 также используют операторы связи. Это исключение маршрутов не запускает клиент Tailscale и не создаёт соединение с сетью.")
            }
        }
        .navigationTitle("Tailscale")
    }
}

private struct ScopeSubscriptionsView: View {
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
                            Text(SubscriptionSummaryRow.line(library.subscriptionRecords[profile.id], refreshing: library.refreshingSubscriptions.contains(profile.id))).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel(profile.name)
                }
            }
        }.navigationTitle("Подписки")
    }
}

#endif
