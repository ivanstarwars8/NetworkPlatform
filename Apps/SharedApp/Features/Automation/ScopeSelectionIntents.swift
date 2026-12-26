#if os(iOS)
import AppIntents

struct ScopeAutomaticIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Подключить автоматически"
    static let description = IntentDescription("Включает автовыбор сервера в текущем профиле и подключается.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: try await ScopeSurfaceCoordinator.run(.automatic)))
    }
}

struct ScopeServerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Подключить сервер"
    static let description = IntentDescription("Подключает конкретный сервер, при необходимости меняет профиль.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Сервер") var server: ScopeServerEntity
    static var parameterSummary: some ParameterSummary { Summary("Подключить сервер \(\.$server)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: try await ScopeSurfaceCoordinator.run(.server, id: server.id)))
    }
}

struct ScopeCountryIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Подключиться по стране"
    static let description = IntentDescription("Выбирает сервер страны, отдавая приоритет избранному и текущему профилю.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Страна") var country: ScopeCountryEntity
    static var parameterSummary: some ParameterSummary { Summary("Подключиться через \(\.$country)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: try await ScopeSurfaceCoordinator.run(.country, id: country.id)))
    }
}

struct ScopeFavoriteIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Подключить избранный сервер"
    static let description = IntentDescription("Подключает первый сервер, отмеченный звездой.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: try await ScopeSurfaceCoordinator.run(.favorite)))
    }
}
#endif
