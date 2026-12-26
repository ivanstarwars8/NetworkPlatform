#if os(iOS)
import Foundation
import DomainModels
import CryptoKit

extension Notification.Name {
    static let scopeFavorites = Notification.Name("SmartEngineFavorites")
}

@MainActor
enum ScopeCountry {
    static func code(_ profile: Profile, _ outbound: Outbound) -> String? {
        SubscriptionSourceInfo.countryCode(in: outbound.name) ?? profile.sourceInfo?.countryCode
    }
    static func label(_ profile: Profile, _ outbound: Outbound) -> String {
        guard let country = code(profile, outbound) else { return "Страна не указана" }
        return Locale.current.localizedString(forRegionCode: country) ?? country
    }
    static func key(_ profile: Profile, _ outbound: Outbound) -> String {
        let value = [profile.id.uuidString, outbound.tag, outbound.server.host, String(outbound.server.port)].joined(separator: "\u{0}")
        return SHA256.hash(data: Data(value.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
    private static let storeKey = "engine.favoriteNodes"
    private static var favorites = Set(UserDefaults.standard.stringArray(forKey: storeKey) ?? [])
    static func favorite(_ profile: Profile, _ outbound: Outbound) -> Bool {
        favorites.contains(key(profile, outbound))
    }
    static func toggle(_ profile: Profile, _ outbound: Outbound) {
        let id = key(profile, outbound)
        if !favorites.insert(id).inserted { favorites.remove(id) }
        UserDefaults.standard.set(Array(favorites), forKey: storeKey)
        NotificationCenter.default.post(name: .scopeFavorites, object: nil)
    }
}
#endif
