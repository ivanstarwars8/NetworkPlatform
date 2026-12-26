import Foundation

/// A .conf in Scope is a versioned routing.json. Credentials of profiles and cached module data
/// never leave the device in this file. Remote list URLs may contain private access parameters.
public enum ScopeConfiguration {
    public static let maximumBytes = 2 << 20

    public static func encode(_ settings: RoutingSettings) throws -> Data {
        var portable = settings
        portable.remoteRuleSets = settings.remoteRuleSets.map {
            RemoteRuleSet(id: $0.id, name: $0.name, url: $0.url, target: $0.target, isEnabled: $0.isEnabled)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(portable)
        guard data.count <= maximumBytes else { throw PolicyInputError("Размер .conf больше 2 МБ.") }
        return data
    }

    /// Check the same invariants the individual editors enforce. Never load a list by importing a file.
    public static func decode(_ data: Data) throws -> RoutingSettings {
        guard data.count <= maximumBytes else { throw PolicyInputError("Размер .conf больше 2 МБ.") }
        guard var text = String(data: data, encoding: .utf8) else {
            throw PolicyInputError("Нужен файл UTF-8.")
        }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        if text.first(where: { !$0.isWhitespace }) != "{" {
            let imported = try ScopeTextConfiguration.parse(text)
            _ = try encode(imported) // The normalized file must fit the native backup/export budget.
            return imported
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var settings = try? decoder.decode(RoutingSettings.self, from: data),
              settings.schemaVersion == RoutingSettings.currentSchemaVersion else {
            throw PolicyInputError("Нужен файл конфигурации GO BULL Scope (.conf или routing.json).")
        }
        guard settings.customRules.count <= RuleSetLimits.standard.maximumEntriesPerSet,
              settings.remoteRuleSets.count <= 256, settings.dns.servers.count <= 128,
              settings.dns.domainServers.count <= 2048 else {
            throw PolicyInputError("Слишком много правил, модулей или DNS-серверов.")
        }
        var ids = Set<UUID>()
        func checkID(_ id: UUID) throws {
            guard ids.insert(id).inserted else { throw PolicyInputError("В файле повторяются идентификаторы.") }
        }
        settings.customRules = try settings.customRules.map {
            try checkID($0.id)
            return try CustomRule.make(id: $0.id, kind: $0.kind, text: $0.value,
                                       target: $0.target, isEnabled: $0.isEnabled).get()
        }
        settings.remoteRuleSets = try settings.remoteRuleSets.map {
            try checkID($0.id)
            let url = try RemoteRuleSet.validateURL($0.url).get()
            guard !$0.name.isEmpty, $0.name.count < 256, $0.url.utf8.count <= 8192 else {
                throw PolicyInputError("Проверьте имя и адрес модуля.")
            }
            return RemoteRuleSet(id: $0.id, name: $0.name, url: url.absoluteString,
                                 target: $0.target, isEnabled: $0.isEnabled)
        }
        func server(_ text: String) throws -> String {
            guard text.utf8.count <= 4096, text.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw PolicyInputError("Некорректный адрес DNS.")
            }
            return try DNSServer.parse(text).get().text
        }
        settings.dns.servers = try settings.dns.servers.map(server)
        settings.dns.domainServers = try settings.dns.domainServers.map {
            try checkID($0.id)
            guard let domain = HostName.ascii($0.domain) else { throw PolicyInputError("Проверьте домен DNS.") }
            return try DomainDNSRule(id: $0.id, domain: domain, server: server($0.server))
        }
        return settings
    }
}

/// Each file owns its RoutingSettingsStore, so switching files keeps a separate compiled module cache.
/// The original routing directory is always default.conf, including after an in-place app upgrade.
public final class ScopeConfigLibrary {
    public struct File: Identifiable, Codable, Hashable {
        public let id: UUID
        public let name: String
        public let source: URL?
        public var isDefault: Bool { id == ScopeConfigLibrary.defaultFile.id }
    }
    private static let defaultFile = File(id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
                                          name: "default.conf", source: nil)
    private struct Index: Codable {
        var active: UUID
        var files: [File]
    }
    private let directory: URL
    private var index: Index
    public var files: [File] { index.files }
    public var active: UUID { index.active }
    public private(set) var store: RoutingSettingsStore

    public init(directory: URL) throws {
        self.directory = directory
        let url = directory.appendingPathComponent("configurations.json")
        var saved = Index(active: Self.defaultFile.id, files: [Self.defaultFile])
        if FileManager.default.fileExists(atPath: url.path) {
            saved = try JSONDecoder().decode(Index.self, from: Data(contentsOf: url))
            guard saved.files.first == Self.defaultFile, saved.files.contains(where: { $0.id == saved.active }),
                  Set(saved.files.map(\.id)).count == saved.files.count else {
                throw PolicyInputError("Повреждён перечень конфигураций.")
            }
        }
        index = saved
        let folder = Self.folder(saved.active, in: directory)
        if saved.active != Self.defaultFile.id {
            try Self.requireSettings(in: folder)
        }
        store = try RoutingSettingsStore(directory: folder)
    }

    private static func folder(_ id: UUID, in directory: URL) -> URL {
        id == defaultFile.id ? directory : directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private static func requireSettings(in directory: URL) throws {
        guard FileManager.default.isReadableFile(atPath: directory.appendingPathComponent("routing.json").path) else {
            throw PolicyInputError("Файл конфигурации недоступен.")
        }
    }

    public func attributes(_ id: UUID) -> (Date?, Int) {
        let url = Self.folder(id, in: directory).appendingPathComponent("routing.json")
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return (values?.contentModificationDate, values?.fileSize ?? 0)
    }

    private func persist(_ next: Index) throws {
        let url = directory.appendingPathComponent("configurations.json")
        try JSONEncoder().encode(next).write(to: url, options: .atomic)
        index = next
    }

    @discardableResult
    public func add(_ data: Data, name: String, source: URL? = nil) throws -> File {
        let settings = try ScopeConfiguration.decode(data)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        let safe = name.unicodeScalars.filter { allowed.contains($0) }
        let base = String(String(safe).prefix(48)).trimmingCharacters(in: .whitespaces)
        let stem = base.isEmpty ? "scope" : base
        var display = stem
        var n = 1
        while files.contains(where: { $0.name.lowercased() == display.lowercased() + ".conf" }) {
            n += 1
            display = stem + "-" + String(n)
        }
        let file = File(id: UUID(), name: display + ".conf", source: source)
        let folder = Self.folder(file.id, in: directory)
        do {
            try RoutingSettingsStore(directory: folder).save(settings)
            try persist(Index(active: active, files: files + [file]))
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return file
    }

    public func preview(_ id: UUID) throws -> RoutingSettings {
        if id == active { return store.settings }
        return try open(id).settings
    }

    private func open(_ id: UUID) throws -> RoutingSettingsStore {
        guard files.contains(where: { $0.id == id }) else { throw PolicyInputError("Файл не найден.") }
        let folder = Self.folder(id, in: directory)
        if id != Self.defaultFile.id { try Self.requireSettings(in: folder) }
        return try RoutingSettingsStore(directory: folder)
    }

    public func activate(_ id: UUID) throws {
        let selected = try open(id)
        try persist(Index(active: id, files: files))
        store = selected
    }

    public func restoreDefault() throws {
        try activate(Self.defaultFile.id)
        try store.save(RoutingSettings())
    }

    public func delete(_ id: UUID) throws {
        guard id != active, id != Self.defaultFile.id, files.contains(where: { $0.id == id }) else {
            throw PolicyInputError("Активную и стандартную конфигурации нельзя удалить.")
        }
        let original = index
        try persist(Index(active: active, files: files.filter { $0.id != id }))
        do {
            try FileManager.default.removeItem(at: Self.folder(id, in: directory))
        } catch {
            try persist(original)
            throw error
        }
    }
}
