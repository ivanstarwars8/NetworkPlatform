// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
import Foundation

/// A whitelist of small, display-only fields. Decoding a backup validates exactly
/// the same fields as a fresh import. No global setting changes during parsing.
public struct SubscriptionSourceInfo: Codable, Hashable, Sendable {
    private let fields: [String: String]

    public var title: String? { fields["profile-title"] }
    public var descriptionText: String? { fields["profile-description"] }
    public var announcement: String? { fields["announce"] }
    public var bannerText: String? { fields["banner-text"] }
    public var bannerButtonText: String? { fields["banner-button-text"] }
    public var expiryBannerText: String? { fields["expiry-banner-text"] }
    public var expiryButtonText: String? { fields["expiry-banner-button-text"] }
    public var countryCode: String? { fields["scope-country"] }
    public var recommendedEngine: String? { fields["scope-engine"] }
    public var testMethod: String? { fields["scope-test-method"] }
    public var updateHours: Int? { fields["profile-update-interval"].flatMap(Int.init) }
    public var uploadBytes: Int64? { fields["upload"].flatMap(Int64.init) }
    public var downloadBytes: Int64? { fields["download"].flatMap(Int64.init) }
    public var totalBytes: Int64? { fields["total"].flatMap(Int64.init) }
    public var expiresAt: Date? {
        guard let raw = fields["expire"].flatMap(Int64.init), raw > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(raw))
    }
    public var usedBytes: Int64? {
        guard uploadBytes != nil || downloadBytes != nil else { return nil }
        let sum = (uploadBytes ?? 0).addingReportingOverflow(downloadBytes ?? 0)
        return sum.overflow ? nil : sum.partialValue
    }

    public var statusLabel: String {
        if let date = expiresAt, date <= Date() { return "Срок истёк" }
        if let total = totalBytes, total > 0, let used = usedBytes, used >= total { return "Лимит исчерпан" }
        if let date = expiresAt {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ru_RU")
            formatter.dateFormat = "dd.MM.yyyy"
            return "До " + formatter.string(from: date)
        }
        return fields["expire"] == "0" ? "Без срока" : "Срок не указан"
    }
    public var usageLabel: String {
        let amount: (Int64) -> String = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        let limit = totalBytes.map { $0 == 0 ? "∞" : amount($0) }
        guard let used = usedBytes else { return limit.map { "Лимит " + $0 } ?? "Нет данных" }
        return amount(used) + (limit.map { " / " + $0 } ?? "")
    }

    public var testURL: URL? { url("scope-test-url") }
    public var supportURL: URL? { url("support-url") }
    public var accountURL: URL? { url("profile-web-page-url") }
    public var announcementURL: URL? { url("announce-url") }
    public var bannerURL: URL? { url("banner-button-url") }
    public var expiryURL: URL? { url("expiry-banner-button-url") }
    public var configurationURL: URL? { url("scope-configuration-url") }
    private func url(_ key: String) -> URL? { fields[key].flatMap { URL(string: $0) } }

    /// The country is a source-supplied label, never a geolocation guarantee.
    public static func countryCode(in name: String) -> String? {
        let scalars = Array(name.unicodeScalars.prefix(128))
        for (a,b) in zip(scalars, scalars.dropFirst())
        where (0x1F1E6...0x1F1FF).contains(a.value) && (0x1F1E6...0x1F1FF).contains(b.value) {
            return String(decoding: [UInt8(a.value-0x1F1E6+65), UInt8(b.value-0x1F1E6+65)], as: UTF8.self)
        }
        if let open = scalars.firstIndex(of: "["), open + 3 < scalars.count, scalars[open+3] == "]" {
            return country(String(scalars[open+1]) + String(scalars[open+2]))
        }
        return nil
    }
    public func countryCode(for name: String) -> String? { Self.countryCode(in: name) ?? countryCode }

    public var isEmpty: Bool { fields.isEmpty }
    private static let counters = ["upload", "download", "total", "expire"]
    public var hasCounters: Bool { Self.counters.contains { fields[$0] != nil } }
    public var hasUnlimitedTime: Bool { fields["expire"] == "0" }
    public func updatingCounters(from latest: Self) -> Self {
        var next = fields
        for key in Self.counters where latest.fields[key] != nil { next[key] = latest.fields[key] }
        return Self(fields: next)
    }

    /// Input uses canonical, lowercase field names. Drop malformed values without
    /// reflecting their contents in the UI or in failures.
    public init(fields input: [String: String]) {
        var safe: [String: String] = [:]
        for (key, limit) in [("profile-title", 80), ("profile-description", 512), ("announce", 512),
                             ("banner-text", 256), ("banner-button-text", 60),
                             ("expiry-banner-text", 256), ("expiry-banner-button-text", 60)] {
            if let value = input[key], value.utf8.count <= 4096, value.count <= limit, !value.isEmpty,
               !value.unicodeScalars.contains(where: {
                   CharacterSet.controlCharacters.contains($0) || (0x202A...0x202E).contains($0.value) ||
                   (0x2066...0x2069).contains($0.value) || [0x2028,0x2029,0xFEFF,0x200B].contains($0.value)
               }) { safe[key] = value }
        }
        for key in ["support-url","profile-web-page-url","announce-url","banner-button-url",
                    "expiry-banner-button-url","scope-test-url","scope-configuration-url"] {
            if let text = input[key], Self.safeLink(text, probe: key == "scope-test-url") {
                safe[key] = text
            }
        }
        for key in Self.counters + ["profile-update-interval"] {
            guard let text = input[key], text.utf8.count <= 19,
                  text.utf8.allSatisfy({ (48...57).contains($0) }), let number = Int64(text) else { continue }
            if key == "expire", number > 253402300799 { continue }
            if key == "profile-update-interval", !(1...168).contains(number) { continue }
            safe[key] = String(number)
        }
        if let engine = input["scope-engine"]?.lowercased(), ["auto","xray","mihomo"].contains(engine) {
            safe["scope-engine"] = engine
        }
        if let method = input["scope-test-method"]?.uppercased(), ["CONNECT","TLS"].contains(method) {
            safe["scope-test-method"] = method
        }
        safe["scope-country"] = input["scope-country"].flatMap(Self.country)
        fields = safe
    }

    private static func country(_ code: String) -> String? {
        guard code.utf8.count == 2, code.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }) else { return nil }
        return code.uppercased()
    }

    /// No credentials, IP literals, alternate schemes, nonstandard ports,
    /// single-label or local names. A host name is not a DNS or redirect check.
    public static func safeLink(_ text: String, probe: Bool) -> Bool {
        guard text.utf8.count <= 2048, text.hasPrefix("https://"),
              text.utf8.allSatisfy({ $0 > 32 && $0 < 127 }),
              let decoded = text.removingPercentEncoding,
              !decoded.contains("\\"), decoded.rangeOfCharacter(from: .controlCharacters) == nil,
              let url = URL(string: text), url.absoluteString == text, url.scheme == "https",
              url.fragment == nil, url.user == nil, url.password == nil, let host = url.host,
              !probe || url.query == nil else { return false }
        let authority = String(text.dropFirst(8).prefix { $0 != "/" && $0 != "?" }).lowercased()
        let name = host.lowercased()
        guard authority == name || authority == name + ":443", name.utf8.count <= 253 else { return false }
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, let tld = parts.last, tld.count >= 2, tld.first?.isLetter == true,
              !(tld.hasPrefix("0x")), !["localhost","local","internal","lan","home","arpa","onion","invalid"].contains(String(tld))
        else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.count <= 63 && part.first != "-" && part.last != "-" &&
            part.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
    }

    public init(from decoder: Decoder) throws {
        self.init(fields: try decoder.singleValueContainer().decode([String:String].self))
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(fields)
    }
}
