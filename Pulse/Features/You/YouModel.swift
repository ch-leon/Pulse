import Foundation

enum LoadPhase: Equatable {
    case loading
    case loaded
    case failed(String)
}

/// `@Observable` model for the You tab: loads the profile and stats, and refreshes the
/// shared settings. Each loads independently, so one failing (a non-fatal `.failed`)
/// doesn't stop the others from showing. The palette picker writes `Theme` directly,
/// and the preference rows write `SettingsStore`.
@MainActor
@Observable
final class YouModel {
    private(set) var profile: UserProfile?
    private(set) var stats: ProfileStats?
    private(set) var phase: LoadPhase = .loading

    private let userRepo: any UserRepository
    private let settings: SettingsStore

    init(userRepo: any UserRepository, settings: SettingsStore) {
        self.userRepo = userRepo
        self.settings = settings
    }

    func load() async {
        phase = .loading
        async let profileTask = userRepo.currentProfile()
        async let statsTask = userRepo.profileSummary()
        var failure: Error?
        do { try await settings.load() } catch { failure = error }
        do {
            let (p, s) = try await (profileTask, statsTask)
            profile = p
            stats = s
        } catch { failure = failure ?? error }
        phase = failure.map { .failed(String(describing: $0)) } ?? .loaded
    }
}
