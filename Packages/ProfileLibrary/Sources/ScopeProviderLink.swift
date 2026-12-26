import Foundation
import RoutingPolicy

/// A provider's external import request. Parsing is offline and does not grant consent
/// to fetch a subscription. Never include either URL in logs or in error descriptions.
public enum ScopeProviderLink {
    public enum Failure: Error, Equatable, Sendable {
        case invalidLink
        case invalidSubscription
    }

    private static let endpoint = "gobullscope://import"
    private static let parameter = "?url="
    private static let maximumBytes = 8192
    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public static func make(_ subscription: URL) throws -> URL {
        guard subscription.baseURL == nil else { throw Failure.invalidSubscription }
        let address = try validate(subscription.absoluteString)
        guard let value = address.absoluteString.addingPercentEncoding(withAllowedCharacters: unreserved),
              let link = URL(string: endpoint + parameter + value) else { throw Failure.invalidLink }
        return link
    }

    public static func parse(_ link: URL) throws -> URL {
        guard link.baseURL == nil else { throw Failure.invalidLink }
        return try parse(link.absoluteString)
    }

    /// Check the outer syntax before decoding anything. In particular "&url=" must
    /// be rejected at this level, but "%26url%3D" can belong to a signed inner URL.
    public static func parse(_ link: String) throws -> URL {
        guard link.utf8.count <= endpoint.count + parameter.count + maximumBytes * 3,
              link.utf8.allSatisfy({ $0 < 128 }),
              link.prefix(endpoint.count).lowercased() == endpoint,
              link.dropFirst(endpoint.count).hasPrefix(parameter) else { throw Failure.invalidLink }
        let value = link.dropFirst(endpoint.count + parameter.count)
        guard !value.isEmpty,
              value.unicodeScalars.allSatisfy({ $0 == "%" || unreserved.contains($0) }),
              let address = value.removingPercentEncoding else { throw Failure.invalidLink }
        return try validate(address)
    }

    private static func validate(_ address: String) throws -> URL {
        // Foundation can repair malformed strings. Only accept an already escaped, lossless URI.
        guard address.utf8.count <= maximumBytes, address.prefix(8).lowercased() == "https://",
              address.utf8.allSatisfy({ $0 > 32 && $0 < 127 }),
              !address.contains("#"), !address.contains("\\"),
              let decoded = address.removingPercentEncoding,
              decoded.rangeOfCharacter(from: .controlCharacters) == nil,
              !decoded.contains("\\") else { throw Failure.invalidSubscription }
        let authority = address.dropFirst(8).prefix { $0 != "/" && $0 != "?" }
        guard validAuthority(authority),
              case .subscriptionURL(let url)? = try? ImportInput.classify(address),
              url.absoluteString == address, url.user == nil, url.password == nil, url.fragment == nil,
              let host = url.host, !host.isEmpty else { throw Failure.invalidSubscription }
        return url
    }

    private static func validAuthority(_ authority: Substring) -> Bool {
        guard !authority.isEmpty, !authority.contains("@"), !authority.contains("%") else { return false }
        let portSuffix: Substring
        if authority.first == "[" {
            guard let end = authority.firstIndex(of: "]") else { return false }
            let literal = String(authority[..<end].dropFirst())
            guard literal.contains(":"), validIP(literal) else { return false }
            portSuffix = authority[authority.index(after: end)...]
        } else {
            let name = authority.prefix { $0 != ":" }
            guard !name.isEmpty else { return false }
            let host = String(name)
            if !validIP(host) {
                guard !host.contains("_"), HostName.ascii(host) == host.lowercased(),
                      let last = host.split(separator: ".").last,
                      last.contains(where: { $0.isLetter }),
                      !(last.lowercased().hasPrefix("0x") && last.dropFirst(2).allSatisfy({ $0.isHexDigit }))
                else { return false }
            }
            portSuffix = authority.dropFirst(name.count)
        }
        if portSuffix.isEmpty { return true }
        let digits = portSuffix.dropFirst()
        guard portSuffix.first == ":", digits.count <= 5, digits.allSatisfy({ $0.isNumber }),
              let port = UInt16(digits), port > 0 else { return false }
        return true
    }

    /// Reuse RoutingPolicy's strict bare IPv4/IPv6 parser, excluding resolver schemes.
    private static func validIP(_ value: String) -> Bool {
        guard !value.contains("://"), case .success = DNSServer.parse(value) else { return false }
        return true
    }
}
