#if os(iOS)
import ActivityKit
import AppIntents
import Foundation
import Security

enum ScopeSurfacePhase: String, Codable, Hashable, Sendable {
    case unknown, off, starting, connected, reconnecting, stopping

    var title: String {
        switch self {
        case .unknown: return "Проверить"
        case .off: return "Отключено"
        case .starting: return "Подключение"
        case .connected: return "Подключено"
        case .reconnecting: return "Переподключение"
        case .stopping: return "Отключение"
        }
    }

    var active: Bool { self == .starting || self == .connected || self == .reconnecting }
    var validity: TimeInterval { self == .starting || self == .stopping || self == .reconnecting ? 45 : 900 }
}

/// The identifier is a one-way, per-profile pseudonym. Titles are generated locally:
/// there is deliberately no field for a profile name, free text, hostname, URL or key.
struct ScopeSurfaceServer: Codable, Hashable, Sendable, Identifiable {
    let id: String
    let country: String?
    let number: Int
    let favorite: Bool

    static func region(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }
    var title: String { (country.map(Self.region) ?? "Сервер") + " · " + String(number) }
}

struct ScopeSurfaceSnapshot: Codable, Equatable, Sendable {
    var phase: ScopeSurfacePhase = .unknown
    var start: Date?
    var servers: [ScopeSurfaceServer] = []
    var selectedID: String?
    var automatic = false
    var updated = Date()
    var up: UInt64?
    var down: UInt64?
    var expires: Date?
    var quota: Int64?
    var used: Int64?
    var subscription = false
    var engine: String?
    var selected: ScopeSurfaceServer? { servers.first { $0.id == selectedID } }
    var validUntil: Date { updated.addingTimeInterval(phase.validity) }
    var freshPhase: ScopeSurfacePhase { Date() < validUntil ? phase : .unknown }
}

/// Only the app writes. WidgetKit can continue to show a dated snapshot while the app sleeps.
enum ScopeSurfaceCache {
    private static var query: [String: Any]? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "ScopeWidgetGroup") as? String,
              !group.isEmpty else { return nil }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrAccessGroup as String: group,
                kSecAttrService as String: "ScopeWidget", kSecAttrAccount as String: "snapshot-v1"]
    }

    static func read() -> ScopeSurfaceSnapshot {
        guard var q = query else { return .init() }
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let state = try? JSONDecoder().decode(ScopeSurfaceSnapshot.self, from: data)
        else { return .init() }
        return state
    }

    static func write(_ value: ScopeSurfaceSnapshot) {
        guard var q = query, let data = try? JSONEncoder().encode(value) else { return }
        let attrs = [kSecValueData as String: data]
        if SecItemUpdate(q as CFDictionary, attrs as CFDictionary) == errSecItemNotFound {
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            q.merge(attrs) { _, rhs in rhs }
            SecItemAdd(q as CFDictionary, nil)
        }
    }
}

struct ScopeSessionAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        let phase: ScopeSurfacePhase
        let start: Date?
        let server: ScopeSurfaceServer?
        let displayName: String?
        let automatic: Bool
    }
}

enum ScopeSurfaceCommand: String, AppEnum, Sendable {
    case power, connect, disconnect, automatic, server, country, favorite, xray, mihomo, autoEngine, status
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Действие подключения"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .power: "Переключить", .connect: "Подключить", .disconnect: "Отключить", .automatic: "Автовыбор сервера",
        .server: "Сервер", .country: "Страна", .favorite: "Избранное", .xray: "Xray", .mihomo: "Mihomo",
        .autoEngine: "Автовыбор движка", .status: "Статус"
    ]
}

enum ScopeSurfaceError: Error, CustomLocalizedStringResourceConvertible {
    case unavailable, unavailableServer, setup, busy, failed, emptyFavorites, noAuto, unsupported
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .unavailable: return "Откройте Go Bull Smart Engine для обновления данных."
        case .unavailableServer: return "Сервер недоступен. Выберите его заново."
        case .setup: return "Сначала подключитесь один раз в Go Bull Smart Engine и подтвердите системное разрешение."
        case .busy: return "Идёт другое действие. Повторите после его завершения."
        case .failed: return "Проверьте состояние подключения в приложении."
        case .emptyFavorites: return "Сначала добавьте сервер в избранное."
        case .noAuto: return "Для автовыбора нужен профиль с несколькими серверами."
        case .unsupported: return "Этот движок не поддерживает выбранный профиль."
        }
    }
}

@MainActor
enum ScopeSurfaceBridge {
    // LiveActivityIntent runs in the containing application. The extension has no access to the profile store.
    static var handler: (@MainActor (ScopeSurfaceCommand, String?) async throws -> String)?
    static func send(_ action: ScopeSurfaceCommand, _ id: String? = nil) async throws {
        guard let handler else { throw ScopeSurfaceError.unavailable }
        _ = try await handler(action, id)
    }
}

struct ScopeSurfaceIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Управление подключением"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Действие") var action: ScopeSurfaceCommand
    @Parameter(title: "Выбор") var target: String?

    init() {}
    init(_ action: ScopeSurfaceCommand, id: String? = nil) {
        self.action = action
        self.target = id
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await ScopeSurfaceBridge.send(action, target)
        return .result()
    }
}

struct ScopeServerEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Сервер"
    static let defaultQuery = ScopeServerQuery()
    let id: String
    let label: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(label)") }
}

struct ScopeServerQuery: EntityStringQuery {
    private func catalog() -> [ScopeServerEntity] {
        let servers = ScopeSurfaceCache.read().servers
        return (servers.filter(\.favorite) + servers.filter { !$0.favorite }).map {
            ScopeServerEntity(id: $0.id, label: ($0.favorite ? "★ " : "") + $0.title)
        }
    }
    func entities(for identifiers: [String]) async throws -> [ScopeServerEntity] {
        // A missing entity would turn a pinned widget into an unpinned power button after a
        // subscription update. Preserve the old pseudonym and let the app reject the request.
        let current = Dictionary(catalog().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return identifiers.compactMap { id in
            guard id.utf8.count == 32, id.allSatisfy(\.isHexDigit) else { return nil }
            return current[id] ?? ScopeServerEntity(id: id, label: "Выберите сервер заново")
        }
    }
    func entities(matching string: String) async throws -> [ScopeServerEntity] {
        catalog().filter { $0.label.localizedCaseInsensitiveContains(string) }
    }
    func suggestedEntities() async throws -> [ScopeServerEntity] { catalog() }
}

struct ScopeCountryEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Страна"
    static let defaultQuery = ScopeCountryQuery()
    let id: String
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(ScopeSurfaceServer.region(id))")
    }
}

struct ScopeCountryQuery: EntityStringQuery {
    private func catalog() -> [ScopeCountryEntity] {
        let servers = ScopeSurfaceCache.read().servers
        let favorites = Set(servers.filter(\.favorite).compactMap(\.country))
        let all = Set(servers.compactMap(\.country))
        return (favorites.sorted() + all.subtracting(favorites).sorted()).map { ScopeCountryEntity(id: $0) }
    }
    func entities(for identifiers: [String]) async throws -> [ScopeCountryEntity] {
        // Returning nil for a removed country would implicitly select the first favorite.
        identifiers.compactMap { id in
            guard id.utf8.count == 2, id.utf8.allSatisfy({ (65...90).contains($0) }) else { return nil }
            return ScopeCountryEntity(id: id)
        }
    }
    func entities(matching string: String) async throws -> [ScopeCountryEntity] {
        catalog().filter { item in
            item.id.localizedCaseInsensitiveContains(string)
                || ScopeSurfaceServer.region(item.id).localizedCaseInsensitiveContains(string)
        }
    }
    func suggestedEntities() async throws -> [ScopeCountryEntity] { catalog() }
}

@available(iOS 18.0, *)
struct ScopeSetPowerIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Переключатель подключения"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Подключено") var value: Bool
    @MainActor func perform() async throws -> some IntentResult {
        try await ScopeSurfaceBridge.send(value ? .connect : .disconnect)
        return .result()
    }
}
#endif
