import Foundation

/// Declarative .conf subset only. A single unsupported directive rejects the complete import.
/// Never interpolate content into diagnostics, since a line can contain credentials.
enum ScopeTextConfiguration {
    private enum Section { case general, rules }

    static func parse(_ text: String) throws -> RoutingSettings {
        var settings = RoutingSettings()
        var section: Section?
        var hasFinal = false
        var issue: PolicyInputError?
        var number = 0
        text.enumerateLines { raw, stop in
            number += 1
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix(";"), !line.hasPrefix("//") else { return }
            do {
                guard line.utf8.count <= 8192, !line.contains("\u{0}") else {
                    throw PolicyInputError("Строка длиннее 8 КБ или содержит нулевой байт.")
                }
                if line.hasPrefix("[") {
                    switch line.lowercased() {
                    case "[general]": section = .general
                    case "[rule]": section = .rules
                    default: throw PolicyInputError("Разрешены только разделы [General] и [Rule].")
                    }
                    return
                }
                switch section {
                case .general:
                    guard settings.dns.servers.isEmpty else { throw PolicyInputError("Повторная настройка DNS или неизвестный параметр.") }
                    settings.dns.servers = try parseDNS(line)
                case .rules:
                    guard !hasFinal else { throw PolicyInputError("После FINAL правила недопустимы.") }
                    hasFinal = try parseRule(line, settings: &settings)
                case nil:
                    throw PolicyInputError("Ожидается раздел [General] или [Rule].")
                }
            } catch {
                let reason = (error as? PolicyInputError)?.message ?? "Некорректное значение."
                issue = PolicyInputError("Строка \(number). " + reason)
                stop = true
            }
        }
        if let issue { throw issue }
        guard hasFinal || !settings.dns.servers.isEmpty || !settings.customRules.isEmpty else {
            throw PolicyInputError("В файле нет правил или DNS-серверов.")
        }
        return settings
    }

    private static func fields(_ line: String) -> [String] {
        line.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func parseDNS(_ line: String) throws -> [String] {
        let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces).lowercased() == "dns-server" else {
            throw PolicyInputError("В [General] поддерживается только dns-server.")
        }
        let servers = fields(String(pair[1]))
        guard servers.count <= 128 else { throw PolicyInputError("Не более 128 DNS-серверов.") }
        return try servers.map {
            guard $0.utf8.count <= 4096, $0.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw PolicyInputError("Некорректный адрес DNS.")
            }
            return try DNSServer.parse($0).get().text
        }
    }

    private static func target(_ name: String) throws -> RuleTarget {
        switch name.uppercased() {
        case "DIRECT": return .direct
        case "PROXY": return .tunnel
        case "REJECT": return .block
        default: throw PolicyInputError("Укажите DIRECT, PROXY или REJECT.")
        }
    }

    private static func parseRule(_ line: String, settings: inout RoutingSettings) throws -> Bool {
        let parts = fields(line)
        if parts.first?.uppercased() == "FINAL" {
            guard parts.count == 2 else { throw PolicyInputError("Формат последнего правила — FINAL,действие.") }
            switch try target(parts[1]) {
            case .direct: settings.preset = .directByDefault
            case .block: settings.preset = .blockByDefault
            case .tunnel: settings.preset = .everything
            }
            return true
        }
        let kind: RuleMatchKind
        switch parts.first?.uppercased() {
        case "DOMAIN": kind = .domain
        case "DOMAIN-SUFFIX": kind = .domainSuffix
        case "DOMAIN-KEYWORD": kind = .domainKeyword
        case "IP-CIDR", "IP-CIDR6": kind = .ipCIDR
        case "DST-PORT": kind = .port
        case "NETWORK": kind = .network
        default: throw PolicyInputError("Неизвестный тип правила. Поддерживаются DOMAIN, DOMAIN-SUFFIX, DOMAIN-KEYWORD, IP-CIDR, IP-CIDR6, DST-PORT, NETWORK и FINAL.")
        }
        guard parts.count == 3 || (kind == .ipCIDR && parts.count == 4 && parts[3].lowercased() == "no-resolve") else {
            throw PolicyInputError("Проверьте число полей и параметры правила.")
        }
        guard settings.customRules.count < RuleSetLimits.standard.maximumEntriesPerSet else {
            throw PolicyInputError("Превышено допустимое число правил.")
        }
        let rule = try CustomRule.make(kind: kind, text: parts[1], target: target(parts[2])).get()
        settings.customRules.append(rule)
        return false
    }
}
