// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
import DomainModels
import Foundation
@testable import ProfileLibrary
import XCTest

final class ScopeDataTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let secrets = MemorySecretStore()

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    func testImportPolicy() throws {
        let importer = ProfileImporter()
        let first = try importer.importShareLink(ProfileFlowTests.trojan).profile
        let pair = try importer.importSubscription(text: ProfileFlowTests.vless + "\n" + ProfileFlowTests.trojan, sourceURL: nil).profile
        let policy = ProfileImportPolicy(overwrite: true, rename: true)
        XCTAssertNil(ProfileImportPolicy().replacement(for: first, in: [first]))
        XCTAssertNil(policy.replacement(for: first, in: [pair]))
        XCTAssertEqual(policy.replacement(for: first, in: [first]), first)
        XCTAssertEqual(policy.applyingNames(to: first, in: [first]).name, first.name + " (2)")
        var duplicates = pair
        duplicates.outbounds[0].name = "X"
        duplicates.outbounds[1].name = "X"
        XCTAssertEqual(policy.applyingNames(to: duplicates, in: []).outbounds.map(\.name), ["X", "X (2)"])
        var subscription = first
        subscription.source = .subscription(url: "https://example.org")
        XCTAssertNil(policy.replacement(for: first, in: [subscription]))
    }

    func testPortableLibraryAndRemoval() throws {
        let store = try ProfileStore(directory: directory, secrets: secrets)
        let imported = try ProfileImporter().importShareLink(ProfileFlowTests.trojan).profile
        let stored = try store.add(imported)
        XCTAssertThrowsError(try store.appendPortable([stored], selected: nil, choices: [:], rename: false))
        XCTAssertThrowsError(try store.appendPortable([imported, imported], selected: nil, choices: [:], rename: false))
        let portable = try store.portableProfiles()
        XCTAssertEqual(portable, [imported])
        secrets.failWrites = true
        XCTAssertThrowsError(try store.appendPortable(portable, selected: nil, choices: [:], rename: false))
        XCTAssertEqual(store.profiles, [stored])
        secrets.failWrites = false
        let copy = try XCTUnwrap(store.appendPortable(portable, selected: nil, choices: [:], rename: true).first)
        XCTAssertNotEqual(copy.id, stored.id)
        XCTAssertTrue(copy.outbounds.allSatisfy { $0.inlineSecretSlots.isEmpty })
        XCTAssertFalse(try String(contentsOf: store.fileURL, encoding: .utf8).contains("s3cret-pass-1"))
        try store.removeAll()
        XCTAssertTrue(secrets.items.isEmpty)
        let reopened = try ProfileStore(directory: directory, secrets: secrets)
        XCTAssertTrue(reopened.profiles.isEmpty)
        XCTAssertNil(reopened.selectedProfileID)
    }

    #if canImport(CryptoKit)
    func testEncryptedArchive() throws {
        let store = try ProfileStore(directory: directory, secrets: secrets)
        let profile = try ProfileImporter().importShareLink(ProfileFlowTests.trojan).profile
        try store.add(profile)
        let key = ScopeArchive.newKey()
        let settings = Data([1, 2, 3])
        let data = try ScopeArchive.seal(store: store, key: key, configuration: settings)
        XCTAssertNil(data.range(of: Data("s3cret-pass-1".utf8)))
        try store.removeAll()
        XCTAssertThrowsError(try ScopeArchive.restore(data, key: ScopeArchive.newKey(), store: store, rename: true) { _ in })
        var corrupt = data
        corrupt[corrupt.count - 1] ^= 1
        XCTAssertThrowsError(try ScopeArchive.restore(corrupt, key: key, store: store, rename: true) { _ in })
        XCTAssertThrowsError(try ScopeArchive.restore(data, key: key, store: store, rename: true) { _ in
            throw ProfileStoreError("invalid configuration")
        })
        XCTAssertTrue(store.profiles.isEmpty)
        let restored = try ScopeArchive.restore(data, key: key, store: store, rename: true) { _ in }
        XCTAssertEqual(restored.configuration, settings)
        XCTAssertEqual(try store.portableProfiles().first?.outbounds, profile.outbounds)
    }
    #endif
}
