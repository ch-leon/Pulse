import XCTest
@testable import Pulse

@MainActor
final class YouModelTests: XCTestCase {

    private func makeModel(
        user: any UserRepository = InMemoryUserRepository(),
        settings: any SettingsRepository = InMemorySettingsRepository()
    ) -> YouModel {
        YouModel(userRepo: user, settingsRepo: settings)
    }

    func testInitialPhaseIsLoading() {
        XCTAssertEqual(makeModel().phase, .loading)
    }

    func testLoadPopulatesSnapshotsAndMarksLoaded() async {
        let model = makeModel()
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(model.profile?.displayName, "Alex Mason")
        XCTAssertEqual(model.stats?.streakDays, 27)
        XCTAssertEqual(model.settings, .default)
    }

    func testLoadFailureEntersFailedButKeepsDefaultSettings() async {
        let model = makeModel(user: InMemoryUserRepository(shouldFail: true))
        await model.load()
        guard case .failed = model.phase else {
            return XCTFail("expected .failed, got \(model.phase)")
        }
        XCTAssertEqual(model.settings, .default) // last-known/default retained
    }

    func testEmptyUserYieldsZeroStatsWithoutCrashing() async {
        let model = makeModel(user: InMemoryUserRepository(variant: .emptyUser))
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(model.stats, .empty)
    }

    func testSetAutoProgressMutatesAndPersists() async {
        let repo = InMemorySettingsRepository()
        let model = makeModel(settings: repo)
        await model.load()
        await model.setAutoProgress(false)
        XCTAssertFalse(model.settings.autoProgressWeight)
        let persisted = try? await repo.load()
        XCTAssertEqual(persisted?.autoProgressWeight, false)
    }

    func testSetSoundOnRestMutatesAndPersists() async {
        let repo = InMemorySettingsRepository()
        let model = makeModel(settings: repo)
        await model.load()
        await model.setSoundOnRest(false)
        XCTAssertFalse(model.settings.soundOnRestEnd)
        let persisted = try? await repo.load()
        XCTAssertEqual(persisted?.soundOnRestEnd, false)
    }

    private static let custom = UserSettings(units: .lb, defaultRestSeconds: 180,
                                             autoProgressWeight: false, soundOnRestEnd: false)

    func testSettingsStillLoadWhenStatsFail() async {
        let repo = InMemorySettingsRepository(initial: Self.custom)
        let model = makeModel(user: InMemoryUserRepository(shouldFail: true), settings: repo)
        await model.load()
        guard case .failed = model.phase else { return XCTFail("expected .failed, got \(model.phase)") }
        XCTAssertTrue(model.settingsLoaded)
        XCTAssertEqual(model.settings, Self.custom)

        // One toggle must not reset the others.
        await model.setAutoProgress(true)
        var expected = Self.custom
        expected.autoProgressWeight = true
        let persisted = try? await repo.load()
        XCTAssertEqual(persisted, expected)
    }

    func testSettingsThatFailedToLoadCannotBeChanged() async {
        let model = makeModel(settings: InMemorySettingsRepository(shouldFailLoad: true))
        await model.load()
        XCTAssertFalse(model.settingsLoaded)
        XCTAssertNotNil(model.profile)   // the rest of the screen still loads
        await model.setAutoProgress(false)
        await model.setSoundOnRest(false)
        await model.setUnits(.lb)
        XCTAssertEqual(model.settings, .default)
        XCTAssertNil(model.saveError)
    }

    func testAChangeMadeDuringAReloadIsKept() async {
        let repo = SlowSettings()
        let model = makeModel(settings: repo)
        await model.load()
        let reload = Task { await model.load() }
        while repo.loads < 2 { await Task.yield() }
        await model.setAutoProgress(false)
        await reload.value
        XCTAssertFalse(model.settings.autoProgressWeight)
    }

    func testAReloadWaitsForASaveInFlight() async {
        let repo = SlowSettings()
        let model = makeModel(settings: repo)
        await model.load()
        let change = Task { await model.setAutoProgress(false) }
        while model.settings.autoProgressWeight { await Task.yield() }
        await model.load()
        await change.value
        XCTAssertFalse(model.settings.autoProgressWeight)
    }

    func testFailedSaveSurfacesErrorWithoutReverting() async {
        let repo = InMemorySettingsRepository(shouldFailSave: true)
        let model = makeModel(settings: repo)
        await model.load()
        await model.setAutoProgress(false)
        XCTAssertFalse(model.settings.autoProgressWeight) // optimistic value kept
        XCTAssertNotNil(model.saveError)
    }
}

/// Each load answers with what was saved when it began, a moment later.
@MainActor
private final class SlowSettings: SettingsRepository {
    private(set) var loads = 0
    private var saved = UserSettings.default
    func load() async throws -> UserSettings {
        let value = saved
        loads += 1
        try await Task.sleep(for: .milliseconds(50))
        return value
    }
    func save(_ settings: UserSettings) async throws {
        try await Task.sleep(for: .milliseconds(50))
        saved = settings
    }
}
