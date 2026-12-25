import XCTest
@testable import Pulse

/// Issue #111: one copy of the settings, remembered on the phone and kept per account.
@MainActor
final class SettingsStoreTests: XCTestCase {
    private static let custom = UserSettings(units: .lb, defaultRestSeconds: 180,
                                             autoProgressWeight: false, soundOnRestEnd: false)
    private var directory: URL!
    private var account: UUID? = UUID()

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        account = UUID()
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    private func store(_ repo: any SettingsRepository) -> SettingsStore {
        SettingsStore(repo: repo, cache: OfflineReadCache(directory: directory) { [unowned self] in account })
    }

    // MARK: Changing settings

    func testAChangeShowsAndIsSaved() async throws {
        let repo = InMemorySettingsRepository(initial: Self.custom)
        let settings = store(repo)
        try await settings.load()
        XCTAssertEqual(settings.current, Self.custom)
        await settings.update { $0.units = .kg }
        // One change must not reset the others.
        var expected = Self.custom
        expected.units = .kg
        XCTAssertEqual(settings.current, expected)
        let saved = try await repo.load()
        XCTAssertEqual(saved, expected)
        XCTAssertNil(settings.saveError)
    }

    func testAFailedSaveKeepsTheChangeAndSaysSo() async throws {
        let settings = store(InMemorySettingsRepository(shouldFailSave: true))
        try await settings.load()
        await settings.update { $0.units = .lb }
        XCTAssertEqual(settings.current.units, .lb)
        XCTAssertNotNil(settings.saveError)
    }

    func testSettingsThatFailedToLoadCannotBeChanged() async {
        let settings = store(InMemorySettingsRepository(shouldFailLoad: true))
        do { try await settings.load(); XCTFail("expected an error") } catch { /* expected */ }
        XCTAssertFalse(settings.isLoaded)
        await settings.update { $0.units = .lb }
        XCTAssertEqual(settings.current, .default)
        XCTAssertNil(settings.saveError)
    }

    func testAChangeMadeDuringAReloadIsKept() async throws {
        let repo = SlowSettings()
        let settings = store(repo)
        try await settings.load()
        let reload = Task { try await settings.load() }
        while repo.loads < 2 { await Task.yield() }
        await settings.update { $0.autoProgressWeight = false }
        try await reload.value
        XCTAssertFalse(settings.current.autoProgressWeight)
    }

    func testAReloadWaitsForASaveInFlight() async throws {
        let settings = store(SlowSettings())
        try await settings.load()
        let change = Task { await settings.update { $0.autoProgressWeight = false } }
        while settings.current.autoProgressWeight { await Task.yield() }
        try await settings.load()
        await change.value
        XCTAssertFalse(settings.current.autoProgressWeight)
    }

    func testSavesAreSentInOrder() async throws {
        let repo = SlowSettings(slowFirstSave: true)
        let settings = store(repo)
        try await settings.load()
        let first = Task { await settings.update { $0.units = .lb } }
        while settings.current.units != .lb { await Task.yield() }
        await settings.update { $0.units = .kg }
        await first.value
        let stored = try await repo.load()
        XCTAssertEqual(stored.units, .kg, "the last change is the one that stays")
    }

    // MARK: Without signal

    func testAnOfflineLaunchKeepsTheLastKnownSettings() async throws {
        try await store(InMemorySettingsRepository(initial: Self.custom)).load()
        let relaunched = store(InMemorySettingsRepository(shouldFailLoad: true))
        XCTAssertEqual(relaunched.current, Self.custom, "before anything has loaded")
        try? await relaunched.load()
        XCTAssertEqual(relaunched.current, Self.custom)
        // The copy may be out of date, so it can't be saved over what is stored.
        await relaunched.update { $0.units = .kg }
        XCTAssertEqual(relaunched.current, Self.custom)
    }

    func testOnlyASavedChangeIsRemembered() async throws {
        let saves = store(InMemorySettingsRepository())
        try await saves.load()
        await saves.update { $0.units = .lb }
        XCTAssertEqual(store(InMemorySettingsRepository()).current.units, .lb)

        let fails = store(InMemorySettingsRepository(shouldFailSave: true, initial: saves.current))
        try await fails.load()
        await fails.update { $0.units = .kg }
        XCTAssertEqual(store(InMemorySettingsRepository()).current.units, .lb)
    }

    // MARK: Accounts

    func testSomeoneElseSigningInDoesNotSeeThePreviousSettings() async throws {
        let first = account
        let settings = store(FailsAfterFirstLoad(Self.custom))
        try await settings.load()
        account = UUID()
        try? await settings.load()
        XCTAssertEqual(settings.current, .default)
        XCTAssertFalse(settings.isLoaded)
        account = first
        try? await settings.load()
        XCTAssertEqual(settings.current, Self.custom, "their own copy is still there")
    }

    func testAnAnswerForThePreviousAccountIsDropped() async throws {
        let repo = SlowSettings(Self.custom)
        let settings = store(repo)
        let load = Task { try await settings.load() }
        while repo.loads < 1 { await Task.yield() }
        account = UUID()
        do { try await load.value; XCTFail("expected an error") } catch { /* expected */ }
        XCTAssertEqual(settings.current, .default)
        XCTAssertEqual(store(InMemorySettingsRepository()).current, .default, "nothing kept for the new account")
    }

    func testAChangeAfterSomeoneElseSignsInIsIgnoredUntilTheirsLoad() async throws {
        let repo = SlowSettings()
        let settings = store(repo)
        try await settings.load()
        account = UUID()
        await settings.update { $0.units = .lb }
        XCTAssertEqual(settings.current, .default)
        XCTAssertEqual(repo.saves, 0)
    }

    func testASaveThatFinishesForSomeoneElseIsNotKeptForThem() async throws {
        let repo = SlowSettings()
        let settings = store(repo)
        try await settings.load()
        let change = Task { await settings.update { $0.units = .lb } }
        while repo.saves < 1 { await Task.yield() }
        account = UUID()
        await change.value
        XCTAssertEqual(store(InMemorySettingsRepository()).current, .default)
    }

    func testSigningBackInDuringALoadDoesNotUnlockTheDefaults() async throws {
        let first = account
        let repo = SlowSettings(Self.custom)
        let settings = store(repo)
        let load = Task { try? await settings.load() }
        while repo.loads < 1 { await Task.yield() }
        account = UUID()
        let other = Task { try? await settings.load() }
        while repo.loads < 2 { await Task.yield() }
        account = first
        await load.value
        XCTAssertFalse(settings.isLoaded && settings.current != Self.custom)
        await other.value
        try await settings.load()
        XCTAssertEqual(settings.current, Self.custom)
    }

    func testAWaitingSaveIsNotSentForSomeoneElse() async throws {
        let repo = SlowSettings()
        let settings = store(repo)
        try await settings.load()
        let first = Task { await settings.update { $0.units = .lb } }
        while repo.saves < 1 { await Task.yield() }
        let second = Task { await settings.update { $0.soundOnRestEnd = false } }
        while settings.current.soundOnRestEnd { await Task.yield() }
        account = UUID()
        await first.value
        await second.value
        XCTAssertEqual(repo.saves, 1)
    }
}

@MainActor
private final class FailsAfterFirstLoad: SettingsRepository {
    private var stored: UserSettings?
    init(_ settings: UserSettings) { stored = settings }
    func load() async throws -> UserSettings {
        guard let settings = stored else { throw URLError(.notConnectedToInternet) }
        stored = nil
        return settings
    }
    func save(_ settings: UserSettings) async throws {}
}

/// Each load answers with what was saved when it began, a moment later.
@MainActor
private final class SlowSettings: SettingsRepository {
    private(set) var loads = 0
    private(set) var saves = 0
    private var saved: UserSettings
    private let slowFirstSave: Bool
    init(_ settings: UserSettings = .default, slowFirstSave: Bool = false) {
        saved = settings
        self.slowFirstSave = slowFirstSave
    }
    func load() async throws -> UserSettings {
        let value = saved
        loads += 1
        try await Task.sleep(for: .milliseconds(50))
        return value
    }
    func save(_ settings: UserSettings) async throws {
        saves += 1
        try await Task.sleep(for: .milliseconds(slowFirstSave && saves == 1 ? 150 : 50))
        saved = settings
    }
}
