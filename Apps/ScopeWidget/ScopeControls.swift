import AppIntents
import SwiftUI
import WidgetKit

@available(iOS 18.0, *)
struct ScopePowerControl: ControlWidget {
    struct Provider: ControlValueProvider {
        let previewValue: ScopeSurfacePhase = .off
        func currentValue() async throws -> ScopeSurfacePhase { ScopeSurfaceCache.read().freshPhase }
    }

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "GoBullPower", provider: Provider()) { phase in
            ControlWidgetToggle("Go Bull", isOn: phase.active, action: ScopeSetPowerIntent()) { _ in
                Label(phase.title, systemImage: phase.active ? "power.circle.fill" : "power")
            }.tint(.orange)
        }
        .displayName("Подключение")
        .description("Включить или отключить. Устаревший статус помечен «Проверить».")
    }
}

@available(iOS 18.0, *)
struct ScopeControlCountry: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Выбрать страну"
    @Parameter(title: "Страна") var country: ScopeCountryEntity?
}

@available(iOS 18.0, *)
struct ScopeCountryControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "GoBullCountry", intent: ScopeControlCountry.self) { config in
            let code = config.country?.id
            ControlWidgetButton(action: ScopeSurfaceIntent(code == nil ? .favorite : .country, id: code)) {
                Label(code.map(ScopeSurfaceServer.region) ?? "Избранное", systemImage: "star.fill")
            }
        }
        .displayName("Любимая страна")
        .description("Подключить выбранную страну. Без выбора используется первый избранный сервер.")
    }
}

@available(iOS 18.0, *)
struct ScopeAutomaticControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "GoBullAuto") {
            ControlWidgetButton(action: ScopeSurfaceIntent(.automatic)) {
                Label("Автовыбор", systemImage: "wand.and.stars")
            }
        }
        .displayName("Автовыбор сервера")
        .description("Подключиться через автоматический выбор в активном профиле.")
    }
}

@available(iOS 18.0, *)
enum ScopeControlMode: String, AppEnum {
    case automatic, xray, mihomo
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Движок"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .automatic: "Авто", .xray: "Xray", .mihomo: "Mihomo"
    ]
    var command: ScopeSurfaceCommand { self == .xray ? .xray : self == .mihomo ? .mihomo : .autoEngine }
    var name: String { self == .xray ? "Xray" : self == .mihomo ? "Mihomo" : "Авто" }
}

@available(iOS 18.0, *)
struct ScopeControlConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Режим подключения"
    @Parameter(title: "Движок", default: .automatic) var mode: ScopeControlMode
}

@available(iOS 18.0, *)
struct ScopeModeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "GoBullMode", intent: ScopeControlConfiguration.self) { config in
            ControlWidgetButton(action: ScopeSurfaceIntent(config.mode.command)) {
                Label(config.mode.name, systemImage: "cpu")
            }
        }
        .displayName("Режим движка")
        .description("Применить режим для профиля. При смене движка активный туннель переподключится.")
    }
}

@available(iOS 18.0, *)
struct ScopeControlServer: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Выбрать сервер"
    @Parameter(title: "Сервер") var server: ScopeServerEntity?
}

@available(iOS 18.0, *)
struct ScopeManualControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "GoBullManual", intent: ScopeControlServer.self) { config in
            ControlWidgetButton(action: ScopeSurfaceIntent(.server, id: config.server?.id)) {
                Label(config.server?.label ?? "Выберите сервер", systemImage: "server.rack")
            }
        }
        .displayName("Сервер вручную")
        .description("Выберите конкретный сервер при настройке этой кнопки.")
    }
}
