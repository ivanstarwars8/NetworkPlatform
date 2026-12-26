// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
import DomainModels
import Foundation

/// A subscription is identified by its exact URL. For pasted servers the whole set
/// must match, including repetitions, so a one-line import cannot erase a list.
public struct ProfileImportPolicy: Sendable {
    public var overwrite: Bool
    public var rename: Bool

    public init(overwrite: Bool = false, rename: Bool = false) {
        self.overwrite = overwrite
        self.rename = rename
    }

    public func replacement(for profile: Profile, in profiles: [Profile]) -> Profile? {
        guard overwrite else { return nil }
        if case .subscription = profile.source {
            return profiles.first { $0.source == profile.source }
        }
        let identities = Set(ServerIdentity.identities(of: profile.outbounds))
        guard !identities.isEmpty else { return nil }
        return profiles.first { candidate in
            if case .subscription = candidate.source { return false }
            return candidate.groups.isEmpty && candidate.outbounds.count == identities.count
                && Set(ServerIdentity.identities(of: candidate.outbounds)) == identities
        }
    }

    public func applyingNames(to profile: Profile, in profiles: [Profile]) -> Profile {
        guard rename else { return profile }
        var copy = profile
        var names = Set(profiles.map { $0.name.lowercased() })
        var serials: [String: Int] = [:]
        func unique(_ base: String) -> String {
            let key = base.lowercased()
            var candidate = base
            var number = serials[key, default: 1]
            while !names.insert(candidate.lowercased()).inserted {
                number += 1
                candidate = "\(base) (\(number))"
            }
            serials[key] = number
            return candidate
        }
        copy.name = unique(profile.name)
        names.removeAll()
        serials.removeAll()
        for index in copy.outbounds.indices {
            let item = copy.outbounds[index]
            copy.outbounds[index].name = unique(item.name.isEmpty ? item.tag : item.name)
        }
        return copy
    }
}
