import Foundation

enum LoadPhase: Equatable {
    case loading
    case loaded
    case failed(String)
}

/// `@Observable` model for the You tab. Loads profile + stats + settings on
/// appear, exposes a `LoadPhase`, and mutates/persists the two preference toggles.
/// Palette is NOT owned here — the swatch picker writes `Theme` directly. On a
/// repo failure, `load()` enters a non-fatal `.failed` state but keeps `settings`
/// at last-known/default so the screen still renders and the palette picker stays
/// usable. Settings load independently of the profile and stats, and can't be
/// changed until they have: a save writes every setting, so saving over defaults
/// would reset the ones that never loaded. Toggle saves are optimistic; a failed
/// save surfaces `saveError` without reverting (product decision: keep it simple,
/// surface a non-fatal error).
@MainActor
@Observable
final class YouModel {
    private(set) var profile: UserProfile?
    private(set) var stats: ProfileStats?
    private(set) var settings: UserSettings = .default
    /// True once the stored settings have loaded at least once.
    private(set) var settingsLoaded = false
    private(set) var phase: LoadPhase = .loading
    /// Non-fatal error from a failed preference save (nil when the last save succeeded).
    private(set) var saveError: String?

    private var settingsEdits = 0
    /// Saves run in order, and a reload waits for them so it can't read the value
    /// they are about to replace.
    private var lastSave: Task<Void, Never>?
    private let userRepo: any UserRepository
    private let settingsRepo: any SettingsRepository

    init(userRepo: any UserRepository, settingsRepo: any SettingsRepository) {
        self.userRepo = userRepo
        self.settingsRepo = settingsRepo
    }

    func load() async {
        phase = .loading
        let edits = settingsEdits
        async let profileTask = userRepo.currentProfile()
        async let statsTask = userRepo.profileSummary()
        await lastSave?.value
        async let settingsTask = settingsRepo.load()
        // Non-fatal: keep last-known/default values; the screen still renders.
        var failure: Error?
        do {
            let saved = try await settingsTask
            // A change made while this was loading is newer than what it read.
            if edits == settingsEdits { settings = saved }
            settingsLoaded = true
        } catch { failure = error }
        do {
            let (p, s) = try await (profileTask, statsTask)
            profile = p
            stats = s
        } catch { failure = failure ?? error }
        phase = failure.map { .failed(String(describing: $0)) } ?? .loaded
    }

    /// Switch kg↔lb (BAK-239). Optimistic like the toggles: the new unit shows
    /// immediately; a failed save surfaces `saveError` without reverting.
    func setUnits(_ units: Units) async {
        guard settingsLoaded else { return }
        settings.units = units
        await persist()
    }

    func setAutoProgress(_ on: Bool) async {
        guard settingsLoaded else { return }
        settings.autoProgressWeight = on
        await persist()
    }

    func setSoundOnRest(_ on: Bool) async {
        guard settingsLoaded else { return }
        settings.soundOnRestEnd = on
        await persist()
    }

    private func persist() async {
        settingsEdits += 1
        let previous = lastSave
        let settings = settings
        let save = Task { await previous?.value; await self.save(settings) }
        lastSave = save
        await save.value
    }

    private func save(_ settings: UserSettings) async {
        do {
            try await settingsRepo.save(settings)
            saveError = nil
        } catch {
            // Optimistic: keep the new value, surface a non-fatal error.
            saveError = String(describing: error)
        }
    }
}
