// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
import DomainModels
import Foundation

/// Extract only documented fields. Header names are case insensitive. Ignore all
/// unrecognized commands, including URL migrations and requests for identifiers.
public enum SourceMetadata {
    private static let supported: Set<String> = [
        "profile-title", "subscription-name", "content-disposition", "profile-description",
        "profile-update-interval", "subscription-userinfo", "support-url", "profile-web-page-url",
        "homepage", "announce", "announce-url", "banner-text", "banner-button-text", "banner-button-url",
        "banner-url", "expiry-banner-text", "expiry-banner-button-text", "expiry-banner-button-url",
        "expiry-banner-url", "scope-country", "scope-engine", "scope-test-method", "scope-test-url",
        "scope-configuration-url", "ping-type"
    ]

    public static func parse(headers: [String: String], body: String = "") -> SubscriptionSourceInfo? {
        var http: [String: String] = [:]
        for (key, value) in headers where key.utf8.count <= 64 && supported.contains(key.lowercased()) {
            let name = key.lowercased()
            // Reject ambiguous case variants rather than trusting dictionary order.
            http[name] = http[name] == nil && value.utf8.count <= 8192
                ? value.trimmingCharacters(in: .whitespaces) : ""
        }
        let comments = bodyComments(body)
        func first(_ names: String...) -> String? {
            for source in [http,comments] {
                for key in names {
                    if let value = source[key] { return value }
                }
            }
            return nil
        }
        var values: [String:String] = [:]
        let rawTitle = first("profile-title", "subscription-name") ?? http["content-disposition"].flatMap(filename)
        if let title = text(rawTitle) {
            let lines = title.split(maxSplits: 1, whereSeparator: { $0.isNewline })
            if let firstLine = lines.first { values["profile-title"] = String(firstLine) }
            if lines.count > 1 { values["profile-description"] = singleLine(String(lines[1])) }
        }
        if let detail = text(first("profile-description")) { values["profile-description"] = singleLine(detail) }
        values["announce"] = text(first("announce")).map(singleLine)
        values["banner-text"] = text(http["banner-text"]).map(singleLine)
        values["banner-button-text"] = text(http["banner-button-text"])
        values["expiry-banner-text"] = text(http["expiry-banner-text"]).map(singleLine)
        values["expiry-banner-button-text"] = text(http["expiry-banner-button-text"])
        values["banner-button-url"] = http["banner-button-url"] ?? http["banner-url"]
        values["expiry-banner-button-url"] = http["expiry-banner-button-url"] ?? http["expiry-banner-url"]
        values["profile-web-page-url"] = first("profile-web-page-url","homepage")
        values["support-url"] = first("support-url")
        values["announce-url"] = first("announce-url")
        values["scope-test-url"] = first("scope-test-url")
        values["scope-configuration-url"] = first("scope-configuration-url")
        values["scope-engine"] = first("scope-engine")
        values["scope-country"] = first("scope-country")
        values["scope-test-method"] = first("scope-test-method") ?? (first("ping-type")?.lowercased() == "tcp" ? "CONNECT" : nil)
        values["profile-update-interval"] = first("profile-update-interval")
        if let usage = first("subscription-userinfo") {
            for component in usage.split(separator: ";") {
                let pair = component.split(separator: "=", maxSplits: 1)
                guard pair.count == 2 else { continue }
                let key = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
                if ["upload","download","total","expire"].contains(key) {
                    values[key] = pair[1].trimmingCharacters(in: .whitespaces)
                }
            }
        }
        let info = SubscriptionSourceInfo(fields: values)
        return info.isEmpty ? nil : info
    }

    private static func filename(_ disposition: String) -> String? {
        for component in disposition.split(separator: ";") {
            let pair = component.split(separator: "=", maxSplits: 1)
            guard pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces).lowercased() == "filename" else { continue }
            var name = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            guard !name.contains("/"), !name.contains("\\") else { return nil }
            for suffix in [".txt",".yml",".yaml"] where name.lowercased().hasSuffix(suffix) {
                name.removeLast(suffix.count)
                break
            }
            return name
        }
        return nil
    }

    private static func text(_ raw: String?) -> String? {
        guard let raw else { return nil }
        guard raw.prefix(7).lowercased() == "base64:" else { return raw }
        return base64(String(raw.dropFirst(7)))
    }

    private static func base64(_ raw: String) -> String? {
        var normalized = raw.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        normalized += String(repeating: "=", count: (4 - normalized.utf8.count % 4) % 4)
        return Data(base64Encoded: normalized).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
    }

    private static func bodyComments(_ text: String) -> [String:String] {
        guard !text.isEmpty, text.utf8.count <= SubscriptionHTTP.maximumBodyBytes else { return [:] }
        let body = text.hasPrefix("\u{feff}") ? String(text.dropFirst()) : text
        let decoded = body.contains("://") ? body : (base64(body) ?? "")
        var comments: [String:String] = [:]
        // Read a bounded preamble, never the unbounded rest of a line at the limit.
        var remaining = 65_536
        decoded.enumerateLines { line, stop in
            remaining -= line.utf8.count + 1
            if remaining < 0 { stop = true; return }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("//") else { return }
            guard trimmed.hasPrefix("#") else { stop = true; return }
            guard trimmed.utf8.count <= 8192, let colon = trimmed.firstIndex(of: ":") else { return }
            let key = trimmed[..<colon].dropFirst().trimmingCharacters(in: .whitespaces).lowercased()
            guard supported.contains(key), comments[key] == nil else { return }
            comments[key] = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return comments
    }
}
