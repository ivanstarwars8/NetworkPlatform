// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
import DomainModels
import Foundation
import ProfileLibrary
import XCTest

final class SourceMetadataTests: XCTestCase {
    let source = URL(string: "https://sub.example.org/feed")!
    let body = "trojan://demo-only@a.example.org:443?security=tls#Example"

    func testPrecedenceAndTextEncodings() throws {
        let input = "#profile-title: OLD\r\n#announce: Пример\r\n#support-url: https://help.example.org/\r\n" + body
        for contents in [input, Data(input.utf8).base64EncodedString()] {
            let encoded = Data("Имя\nОписание".utf8).base64EncodedString()
            let info = try XCTUnwrap(SourceMetadata.parse(headers: [
                "PrOfIlE-TitLE": "base64:" + encoded, "support-url": "bad",
                "smart-engine": "Mihomo", "PING-TYPE": "tcp", "banner-text": "Обновление"
            ], body: contents))
            XCTAssertEqual(info.title, "Имя")
            XCTAssertEqual(info.descriptionText, "Описание")
            XCTAssertEqual(info.announcement, "Пример")
            XCTAssertEqual(info.bannerText, "Обновление")
            XCTAssertEqual(info.testMethod, "CONNECT")
            XCTAssertEqual(info.recommendedEngine, "mihomo")
            XCTAssertNil(info.supportURL)
            XCTAssertEqual(try JSONDecoder().decode(SubscriptionSourceInfo.self, from: JSONEncoder().encode(info)), info)
        }
        let fallback = SourceMetadata.parse(headers: ["Content-Disposition": "attachment; filename=\"Demo.txt\""])
        XCTAssertEqual(fallback?.title, "Demo")
        XCTAssertNil(SourceMetadata.parse(headers: [:], body: body + "\n#profile-title: Nope"))
    }

    func testFiltersUntrustedFieldsAndActions() throws {
        let unsafe = ["https://", "http://example.org", "https://localhost/", "https://127.0.0.1/",
                      "https://[::1]/", "https://a.local/", "https://a.internal/", "https://a.example:8080/",
                      "https://example.org@bad.example/", "https://example.org/path%0a", "https://example.org/#x",
                      "https://example.org/%5Cpath", "gobullscope://import?url=https%3A%2F%2Fexample.org"]
        for url in unsafe {
            XCTAssertNil(SourceMetadata.parse(headers: ["smart-test-url": url, "homepage": url]))
        }
        let info = try XCTUnwrap(SourceMetadata.parse(headers: [
            "smart-test-url": "https://a.example.org/path?key=hidden", "banner-url": "https://example.org/account",
            "profile-title": "bad\u{202e}name", "announce": String(repeating: "a", count: 513),
            "smart-engine": "other", "profile-update-interval": "169", "new-url": "https://bad.example/"
        ]))
        XCTAssertNil(info.title)
        XCTAssertNil(info.announcement)
        XCTAssertNil(info.testURL)
        XCTAssertNil(info.recommendedEngine)
        XCTAssertNil(info.updateHours)
        XCTAssertEqual(info.bannerURL?.host, "example.org")
        XCTAssertEqual(SourceMetadata.parse(headers: ["smart-test-url":"https://a.example.org/test"])?.testURL?.path, "/test")
        let archived = Data(#"{"banner-button-url":"file:///local","upload":"-1"}"#.utf8)
        XCTAssertTrue(try JSONDecoder().decode(SubscriptionSourceInfo.self, from: archived).isEmpty)
    }

    func testNumbersAndRegions() throws {
        let info = try XCTUnwrap(SourceMetadata.parse(headers: [
            "subscription-userinfo":"upload=44; download=56; total=1000; expire=1900000000",
            "Smart-Country":"fr"
        ]))
        XCTAssertEqual(info.expiresAt?.timeIntervalSince1970, 1_900_000_000)
        XCTAssertEqual(info.usedBytes, 100)
        XCTAssertEqual(info.totalBytes, 1000)
        XCTAssertEqual(info.countryCode(for: "node"), "FR")
        XCTAssertEqual(info.countryCode(for: "🇩🇪 Berlin"), "DE")
        XCTAssertEqual(info.countryCode(for: "Local [GB]"), "GB")
        let huge = try XCTUnwrap(SourceMetadata.parse(headers: [
            "subscription-userinfo": "upload=1; download=9223372036854775807; total=-1; expire=1900000000000"
        ]))
        XCTAssertNil(huge.totalBytes)
        XCTAssertNil(huge.expiresAt)
        XCTAssertNil(huge.usedBytes)
    }

    func testIntervalsPreserveOldCoding() throws {
        for seconds in [0, 3600, 21600, 43200, 86400, 604800] {
            let data = Data(String(seconds).utf8)
            let interval = try JSONDecoder().decode(SubscriptionInterval.self, from: data)
            XCTAssertEqual(try JSONEncoder().encode(interval), data)
            XCTAssertEqual(SubscriptionInterval.options(including: interval).filter { $0 == interval }.count, 1)
        }
        XCTAssertNil(SubscriptionInterval(rawValue: 1))
        XCTAssertNil(SubscriptionInterval(rawValue: 169 * 3600))
    }

    func testRefreshKeepsConsentLocalNameAndCredentials() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let secrets = MemorySecretStore()
        let store = try ProfileStore(directory: folder, secrets: secrets)
        let fetcher = FakeFetcher()
        let manager = SubscriptionManager(profiles: store, records: SubscriptionRecordStore(directory: folder), fetcher: fetcher)
        let headers = ["profile-title": "First", "profile-update-interval": "2", "smart-engine": "xray",
                       "subscription-userinfo": "upload=10;download=15;total=60"]
        fetcher.answers = [
            .success(try SubscriptionHTTP.interpret(status: 200, headers: headers, body: Data(body.utf8))),
            .success(try SubscriptionHTTP.interpret(status: 304, headers: [
                "subscription-userinfo": "download=25", "profile-title": "Unexpected"
            ], body: Data())),
            .success(try SubscriptionHTTP.interpret(status: 200, headers: ["profile-title": "New"], body: Data(body.utf8))),
            .success(try SubscriptionHTTP.interpret(status: 200, headers: headers, body: Data(body.utf8))),
            .success(try SubscriptionHTTP.interpret(status: 200, headers: ["profile-title":"Bad"], body: Data("bad".utf8)))
        ]
        let profile = try await manager.add(url: source).profile
        XCTAssertEqual(profile.name, "First")
        XCTAssertEqual(profile.sourceInfo?.updateHours, 2)
        XCTAssertEqual(manager.record(for: profile.id)?.interval, .day)
        await manager.refresh(profile.id)
        XCTAssertEqual(store.selectedProfile?.sourceInfo?.usedBytes, 35)
        XCTAssertEqual(store.selectedProfile?.name, "First")
        XCTAssertEqual(secrets.items.count, 1)
        await manager.refresh(profile.id)
        XCTAssertEqual(store.selectedProfile?.name, "New")
        XCTAssertNil(store.selectedProfile?.sourceInfo?.usedBytes)
        try store.renameProfile(profile.id, to: "Custom")
        await manager.refresh(profile.id)
        await manager.refresh(profile.id)
        let restored = try ProfileStore(directory: folder, secrets: secrets)
        XCTAssertEqual(restored.selectedProfile?.name, "Custom")
        XCTAssertEqual(restored.selectedProfile?.sourceInfo?.title, "First")
        XCTAssertEqual(restored.selectedProfile?.sourceInfo?.recommendedEngine, "xray")
        XCTAssertEqual(manager.record(for: profile.id)?.interval, .day)
    }
}
