import Foundation
import Observation

/// The signed-in person's training settings: one copy, shared by every screen.
///
/// The last copy known to be stored is kept on the phone, so a launch without signal
/// still uses the right units and rest time. Settings can't be changed until they have
/// been read from the server: a save writes all of them, so saving over an old copy
/// would undo changes made on another device. A failed save keeps the new value and
/// sets `saveError` (product decision).
@MainActor
@Observable
final class SettingsStore {
    private(set) var current: UserSettings
    /// True once this account's stored settings have been read at least once.
    private(set) var isLoaded = false
    /// Non-fatal error from the last save (nil when it succeeded).
    private(set) var saveError: String?

    private static let cacheKey = "user-settings"
    private let repo: any SettingsRepository
    private let cache: OfflineReadCache?
    /// Whose settings these are.
    private var owner: URL?
    private var edits = 0
    /// Saves run in order, and a reload waits for them so it can't read the value
    /// they are about to replace.
    private var lastSave: Task<Void, Never>?

    init(repo: any SettingsRepository, cache: OfflineReadCache? = nil) {
        self.repo = repo
        self.cache = cache
        owner = cache?.scope
        current = cache?.load(UserSettings.self, key: Self.cacheKey) ?? .default
    }

    func load() async throws {
        useCurrentAccount()
        let owner = owner, edits = edits
        await lastSave?.value
        let stored = try await repo.load()
        guard cache?.scope == owner else { throw RepositoryError.notFound }
        // A change made while this was loading is newer than what it read.
        if edits == self.edits {
            current = stored
            cache?.save(stored, key: Self.cacheKey)
            isLoaded = true
        }
    }

    /// Changes settings straight away, then saves them.
    func update(_ change: (inout UserSettings) -> Void) async {
        guard isLoaded, cache?.scope == owner else { return }
        change(&current)
        edits += 1
        let previous = lastSave, settings = current, owner = owner
        let save = Task { await previous?.value; await self.save(settings, for: owner) }
        lastSave = save
        await save.value
    }

    private func save(_ settings: UserSettings, for owner: URL?) async {
        guard cache?.scope == owner else { return }
        do {
            try await repo.save(settings)
            guard cache?.scope == owner else { return }
            cache?.save(settings, key: Self.cacheKey)
            saveError = nil
        } catch {
            guard cache?.scope == owner else { return }
            saveError = String(describing: error)
        }
    }

    /// After a change of account, start from that person's last known settings.
    private func useCurrentAccount() {
        guard cache?.scope != owner else { return }
        owner = cache?.scope
        current = cache?.load(UserSettings.self, key: Self.cacheKey) ?? .default
        edits += 1
        isLoaded = false
        saveError = nil
    }
}
