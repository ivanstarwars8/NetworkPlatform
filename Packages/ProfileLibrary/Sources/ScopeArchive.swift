// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
#if canImport(CryptoKit)
import CryptoKit
import DomainModels
import Foundation

/// Only authenticated ciphertext crosses the document picker or the network.
/// The separate key is uniformly random, never derived from user input.
public enum ScopeArchive {
    public static let maximumBytes = 32 * 1024 * 1024
    private static let header = Data("GOBULL-SCOPE-1\n".utf8)

    private struct Payload: Codable {
        var profiles: [Profile]
        var choices: [String: ServerChoice]
        var selected: UUID?
        var configuration: Data?
    }

    public static func newKey() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
    }

    private static func key(_ text: String) throws -> SymmetricKey {
        guard let bytes = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              bytes.count == 32 else { throw ProfileStoreError("invalid recovery key") }
        return SymmetricKey(data: bytes)
    }

    public static func seal(store: ProfileStore, key text: String, configuration: Data?) throws -> Data {
        let key = try key(text)
        let profiles = try store.portableProfiles()
        var choices: [String: ServerChoice] = [:]
        for profile in profiles { choices[profile.id.uuidString] = store.choice(forProfile: profile.id) }
        let payload = Payload(profiles: profiles, choices: choices, selected: store.selectedProfileID, configuration: configuration)
        let data = try JSONEncoder().encode(payload)
        guard data.count + header.count + 28 <= maximumBytes,
              let sealed = try AES.GCM.seal(data, using: key, authenticating: header).combined else {
            throw ProfileStoreError("archive too large")
        }
        return header + sealed
    }

    /// Validate optional settings before any change, then commit a copy of every profile.
    public static func restore(_ data: Data, key text: String, store: ProfileStore, rename: Bool,
                               validate: (Data) throws -> Void) throws -> (profiles: [Profile], configuration: Data?) {
        guard data.count <= maximumBytes, data.starts(with: header) else {
            throw ProfileStoreError("unknown archive")
        }
        let box = try AES.GCM.SealedBox(combined: Data(data.dropFirst(header.count)))
        let plain = try AES.GCM.open(box, using: key(text), authenticating: header)
        let payload = try JSONDecoder().decode(Payload.self, from: plain)
        if let configuration = payload.configuration { try validate(configuration) }
        let copied = try store.appendPortable(payload.profiles, selected: payload.selected, choices: payload.choices, rename: rename)
        return (copied, payload.configuration)
    }
}
#endif
