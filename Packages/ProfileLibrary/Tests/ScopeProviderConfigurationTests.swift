import Foundation
import ProfileLibrary
import RoutingPolicy
import XCTest

final class ScopeProviderConfigurationTests: XCTestCase {
    func testDocumentedRulesAndModule() throws {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Documentation/Providers")
        let data = try Data(contentsOf: directory.appendingPathComponent("example.conf"))
        var policy = try ScopeConfiguration.decode(data)
        let module = try String(contentsOf: directory.appendingPathComponent("module.txt"), encoding: .utf8)
        let list = try RuleSetParser.parse(module).get()
        XCTAssertEqual(list.skipped, 0)
        XCTAssertEqual(list.content.entryCount, 4)
        let profile = try ProfileImporter().importShareLink(
            "trojan://demo@203.0.113.1:443?security=tls&sni=sample.example.org"
        ).profile
        let source = RemoteRuleSet(name: "Example", url: "https://sub.example.org/module.txt", target: .block)
        policy.remoteRuleSets.append(source)
        let compiler = RoutingPolicyCompiler(settings: policy, ruleSets: [source.id: list.content])
        let simulator = try RouteExplainer(policy: compiler.compile(for: profile).get())
        XCTAssertEqual(try simulator.explain(RouteQuery(domain: "login.example.org")).get().target, .direct)
        XCTAssertEqual(try simulator.explain(RouteQuery(domain: "api.example.org")).get().target, .tunnel)
        XCTAssertEqual(try simulator.explain(RouteQuery(address: "192.0.2.42")).get().target, .block)
        XCTAssertEqual(try simulator.explain(RouteQuery(domain: "cdn.ads.example.net")).get().target, .block)
        XCTAssertEqual(try simulator.explain(RouteQuery(domain: "www.example.com")).get().target, .tunnel)
    }
}
