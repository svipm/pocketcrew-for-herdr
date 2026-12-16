import Foundation

actor HostProfileStore {
    private let defaults: UserDefaults
    private let storageKey: String
    private let activeProfileStorageKey: String
    private var cachedProfiles: [HostProfile]?

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = "pocketcrew.hostProfiles",
        activeProfileStorageKey: String = "pocketcrew.activeHostProfileID"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.activeProfileStorageKey = activeProfileStorageKey
    }

    func profiles() throws -> [HostProfile] {
        if let cachedProfiles { return cachedProfiles }
        guard let data = defaults.data(forKey: storageKey) else {
            cachedProfiles = []
            return []
        }
        let decoded = try JSONDecoder().decode([HostProfile].self, from: data)
        cachedProfiles = decoded
        return decoded
    }

    func profile(id: UUID) throws -> HostProfile? {
        try profiles().first(where: { $0.id == id })
    }

    func save(_ profile: HostProfile) throws {
        try profile.validate()
        var current = try profiles()
        if let index = current.firstIndex(where: { $0.id == profile.id }) {
            current[index] = profile
        } else {
            current.append(profile)
        }
        try persist(current)
    }

    func remove(id: UUID) throws {
        try persist(try profiles().filter { $0.id != id })
        if activeProfileID() == id {
            setActiveProfileID(nil)
        }
    }

    func activeProfileID() -> UUID? {
        guard let raw = defaults.string(forKey: activeProfileStorageKey) else { return nil }
        return UUID(uuidString: raw)
    }

    func setActiveProfileID(_ id: UUID?) {
        if let id {
            defaults.set(id.uuidString, forKey: activeProfileStorageKey)
        } else {
            defaults.removeObject(forKey: activeProfileStorageKey)
        }
    }

    /// Checks the presented key without silently changing the saved trust decision.
    func evaluateHostKey(_ fingerprint: String, for profileID: UUID) throws -> HostKeyTrustDecision {
        guard let profile = try profiles().first(where: { $0.id == profileID }) else {
            throw HostProfileError.invalidFields
        }
        guard let trusted = profile.trustedHostKeyFingerprint else {
            return .needsApproval(fingerprint: fingerprint)
        }
        guard trusted == fingerprint else {
            throw HostProfileError.hostKeyChanged(expected: trusted, received: fingerprint)
        }
        return .trusted
    }

    /// Call only after the user has explicitly reviewed the displayed fingerprint.
    func approveHostKey(_ fingerprint: String, for profileID: UUID) throws {
        guard !fingerprint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw HostProfileError.invalidFields
        }
        var current = try profiles()
        guard let index = current.firstIndex(where: { $0.id == profileID }) else {
            throw HostProfileError.invalidFields
        }
        current[index].trustedHostKeyFingerprint = fingerprint
        try persist(current)
    }

    /// Clears a saved host key fingerprint so the next connection requires fresh approval.
    func resetHostKey(for profileID: UUID) throws {
        var current = try profiles()
        guard let index = current.firstIndex(where: { $0.id == profileID }) else {
            throw HostProfileError.invalidFields
        }
        current[index].trustedHostKeyFingerprint = nil
        try persist(current)
    }

    private func persist(_ profiles: [HostProfile]) throws {
        let data = try JSONEncoder().encode(profiles)
        defaults.set(data, forKey: storageKey)
        cachedProfiles = profiles
    }
}
