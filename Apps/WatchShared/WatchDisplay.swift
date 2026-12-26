import Foundation
import Security

/// Display contract only. Favorites stay in the watch app's memory and are never written to the complication.
struct WatchDisplay: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable {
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
        var active: Bool { self == .connected || self == .starting || self == .reconnecting }
    }
    var phase: Phase = .unknown
    var updated: Date = .distantPast
    var start: Date?
    var server: String?
    var automatic = false
    var upload: UInt64?
    var download: UInt64?

    var validUntil: Date { updated.addingTimeInterval(phase == .off || phase == .connected ? 900 : 45) }
    func status(at date: Date) -> Phase { date < validUntil ? phase : .unknown }
}

enum WatchDisplayCache {
    private static var query: [String: Any]? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "EngineWatchGroup") as? String,
              !group.isEmpty else { return nil }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrAccessGroup as String: group,
                kSecAttrService as String: "GoBullWatch", kSecAttrAccount as String: "display-v1"]
    }

    static func read() -> WatchDisplay {
        guard var q = query else { return .init() }
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let bytes = result as? Data,
              let state = try? JSONDecoder().decode(WatchDisplay.self, from: bytes)
        else { return .init() }
        return state
    }

    static func store(_ state: WatchDisplay) {
        guard var q = query, let bytes = try? JSONEncoder().encode(state) else { return }
        let attributes = [kSecValueData as String: bytes]
        if SecItemUpdate(q as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            q.merge(attributes) { _, rhs in rhs }
            SecItemAdd(q as CFDictionary, nil)
        }
    }
}
