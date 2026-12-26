import Foundation
import RoutingPolicy
import XCTest

final class ScopeConfigurationTests: XCTestCase {
    func testPortableFormatChecksInputAndDropsUntrustedCacheMetadata() throws {
        var list = RemoteRuleSet(name: "One", url: "https://example.com/list", target: .block)
        list.updatedAt = Date()
        list.domainCount = 100
        var policy = RoutingSettings(preset: .blockedOnly, remoteRuleSets: [list])
        policy.dns.servers = ["1.1.1.1"]
        let copy = try ScopeConfiguration.decode(ScopeConfiguration.encode(policy))
        XCTAssertEqual(copy.preset, .blockedOnly)
        XCTAssertEqual(copy.dns, policy.dns)
        XCTAssertEqual(copy.remoteRuleSets.first?.domainCount, 0)
        XCTAssertNil(copy.remoteRuleSets.first?.updatedAt)
        policy.remoteRuleSets.append(list)
        XCTAssertThrowsError(try ScopeConfiguration.decode(ScopeConfiguration.encode(policy)))
        policy.remoteRuleSets = []
        policy.dns.servers = ["bad"]
        XCTAssertThrowsError(try ScopeConfiguration.decode(ScopeConfiguration.encode(policy)))
        policy.dns.servers = []
        policy.customRules = [.init(kind: .network, value: "invalid", target: .block)]
        XCTAssertThrowsError(try ScopeConfiguration.decode(ScopeConfiguration.encode(policy)))
        XCTAssertThrowsError(try ScopeConfiguration.decode(Data(count: ScopeConfiguration.maximumBytes + 1)))
    }

    func testSwitchUpgradeRelaunchAndReset() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let legacy = try RoutingSettingsStore(directory: directory)
        try legacy.save(RoutingSettings(preset: .russiaDirect))
        let library = try ScopeConfigLibrary(directory: directory)
        let initial = library.active
        XCTAssertEqual(library.store.settings.preset, .russiaDirect)
        let data = try ScopeConfiguration.encode(RoutingSettings(preset: .blockedOnly))
        let first = try library.add(data, name: "../../default")
        let second = try library.add(data, name: "default")
        XCTAssertFalse(first.name.contains("/"))
        XCTAssertNotEqual(first.name, second.name)
        XCTAssertEqual(library.active, initial)
        try library.activate(first.id)
        XCTAssertThrowsError(try library.delete(initial))
        XCTAssertThrowsError(try library.delete(first.id))
        let restored = try ScopeConfigLibrary(directory: directory)
        XCTAssertEqual(restored.active, first.id)
        XCTAssertEqual(restored.store.settings.preset, .blockedOnly)
        try restored.activate(initial)
        XCTAssertEqual(restored.store.settings.preset, .russiaDirect)
        try restored.restoreDefault()
        XCTAssertEqual(restored.store.settings, RoutingSettings())
        try restored.delete(first.id)
        XCTAssertThrowsError(try restored.activate(first.id))
    }
}

extension ScopeConfigurationTests {
    func testImportTextNormalizesAndPreservesOrderedRulesInNativeFile() throws {
        let config = """
        # test
        [General]
        dns-server = 1.1.1.1, https://resolver.example/dns-query

        [Rule]
        DOMAIN,Example.COM,PROXY
        DOMAIN-SUFFIX,example.org,DIRECT
        IP-CIDR,192.0.2.0/24,REJECT,no-resolve
        IP-CIDR6,2001:db8::/32,DIRECT
        FINAL,REJECT
        """
        let data = Data(("\u{FEFF}" + config.replacingOccurrences(of: "\n", with: "\r\n")).utf8)
        let policy = try ScopeConfiguration.decode(data)
        XCTAssertEqual(policy.dns.servers, ["1.1.1.1", "https://resolver.example/dns-query"])
        XCTAssertEqual(policy.customRules.map(\.kind), [.domain, .domainSuffix, .ipCIDR, .ipCIDR])
        XCTAssertEqual(policy.customRules.map(\.target), [.tunnel, .direct, .block, .direct])
        XCTAssertEqual(policy.customRules.first?.value, "example.com")
        XCTAssertEqual(policy.preset.finalTarget, .block)
        XCTAssertEqual(try ScopeConfiguration.decode(ScopeConfiguration.encode(policy)), policy)
    }

    func testTextFinalHasNoImplicitPresetRules() throws {
        let actions: [String: RuleTarget] = ["DIRECT": .direct, "proxy": .tunnel, "REJECT": .block]
        for (text, action) in actions {
            let config = try ScopeConfiguration.decode(Data("[rule]\nfinal, \(text)".utf8))
            XCTAssertEqual(config.preset.finalTarget, action)
            XCTAssertTrue(PresetLists.groups(of: config.preset).isEmpty)
        }
    }

    func testTextRejectsUnsupportedSyntaxWithLineButNoSecrets() throws {
        for line in ["[Script]", "DOMAIN-SUFFIX,example.org,secret", "DOMAIN,,PROXY", "IP-CIDR,bad,REJECT",
                     "DOMAIN,example.org,DIRECT,more", "FINAL,PROXY\nFINAL,DIRECT", "UNSUPPORTED,x,y",
                     "DOMAIN,example.org,DIRECT\n[General]\nunknown=secret"] {
            let data = Data(("[Rule]\nDOMAIN,example.org,PROXY\n" + line).utf8)
            XCTAssertThrowsError(try ScopeConfiguration.decode(data)) { error in
                let message = (error as? PolicyInputError)?.message ?? ""
                XCTAssertTrue(message.hasPrefix("Строка "), message)
                XCTAssertFalse(message.contains("secret"))
            }
        }
        XCTAssertThrowsError(try ScopeConfiguration.decode(Data("[General]\ndns-server = system".utf8)))
        XCTAssertThrowsError(try ScopeConfiguration.decode(Data("[General]\n[Rule]".utf8)))
    }
}
