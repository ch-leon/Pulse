import XCTest
@testable import Pulse

/// Issue #121: a workout recorded by both the phone and the watch ends up in Apple
/// Health once, and never zero times.
@MainActor
final class WatchRecordingsTests: XCTestCase {
    private let suite = "WatchRecordingsTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    /// Minutes from the start of an hour-long workout.
    private func at(_ minute: Double) -> Date { Date(timeIntervalSince1970: 1_000_000 + minute * 60) }

    private func list(_ spans: (Double, Double)...) -> WatchRecordings {
        spans.reduce(into: WatchRecordings()) { $0.saved(from: at($1.0), to: at($1.1)) }
    }

    private var workout: WorkoutSession {
        WorkoutSession(workoutID: UUID(), startedAt: at(0), endedAt: at(60), sets: [])
    }

    private func exporter(_ health: MockHealthService,
                          inner: MockSessionWriter = MockSessionWriter()) -> HealthExportingSessionWriter {
        HealthExportingSessionWriter(wrapping: inner, health: health, isEnabled: { true }, defaults: defaults)
    }

    // MARK: - Which recordings can stand in for the workout

    func testWhenTheWatchsCopyIsGoodEnough() {
        func covered(_ list: WatchRecordings) -> Bool { list.cover(from: at(0), to: at(60)) }
        XCTAssertFalse(covered(list()), "no watch")
        XCTAssertTrue(covered(list((1, 61))))
        XCTAssertTrue(covered(list((25, 61))), "joined before half-way")
        XCTAssertFalse(covered(list((35, 61))), "joined after half-way")
        XCTAssertTrue(covered(list((0, 20), (40, 60))), "stopped and started again")
        XCTAssertFalse(covered(list((-90, -30))), "an earlier workout")
        XCTAssertTrue(covered(list((1, 85))), "finished a little after the last set")
        XCTAssertFalse(covered(list((1, 240))), "left running for hours")
        XCTAssertFalse(covered(list((-120, 61))), "still running from an earlier workout")
    }

    func testTheListDoesNotGrowForever() {
        var recordings = WatchRecordings()
        for day in 1...30 { recordings.saved(from: at(Double(day) * 1_440), to: at(Double(day) * 1_440 + 60)) }
        XCTAssertEqual(recordings.recordings.count, 20)
        XCTAssertEqual(recordings.recordings.last?.start, at(30 * 1_440), "the newest are kept")
    }

    func testTheListSurvivesSendingAndStoring() throws {
        XCTAssertEqual(WatchRecordings.load(from: defaults), WatchRecordings())
        let recordings = list((0, 60))
        try XCTUnwrap(WatchRecordings(context: recordings.context)).store(in: defaults)
        XCTAssertEqual(WatchRecordings.load(from: defaults), recordings)
        XCTAssertNil(WatchRecordings(context: ["state": Data()]), "not a list from the watch")
    }

    // MARK: - What ends up in Health

    func testThePhoneKeepsItsCopyUntilTheWatchHasSaved() async throws {
        let health = MockHealthService(), inner = MockSessionWriter()
        let writer = exporter(health, inner: inner)
        try await writer.save(workout)
        await writer.removeCopiesTheWatchHas()
        XCTAssertEqual(health.savedWorkouts.count, 1, "the watch never reported one, for example a flat battery")

        list((1, 61)).store(in: defaults)
        await writer.removeCopiesTheWatchHas()
        XCTAssertTrue(health.savedWorkouts.isEmpty, "the watch has it now")
        XCTAssertEqual(inner.saved.count, 1, "the workout itself is untouched")
    }

    func testACopyIsRemovedAfterPulseIsReopened() async throws {
        let health = MockHealthService()
        try await exporter(health).save(workout)
        list((1, 61)).store(in: defaults)
        await exporter(health).removeCopiesTheWatchHas()
        XCTAssertTrue(health.savedWorkouts.isEmpty)
    }

    func testNoCopyIsMadeWhenTheWatchSavedFirst() async throws {
        list((1, 61)).store(in: defaults)
        let health = MockHealthService()
        health.deleteError = URLError(.unknown)     // a copy that was made would stay
        try await exporter(health).save(workout)
        XCTAssertTrue(health.savedWorkouts.isEmpty)
    }

    func testTheWatchReportingDuringThePhonesSaveLeavesOneCopy() async throws {
        let health = MockHealthService()
        health.onSave = { [self] in list((1, 61)).store(in: defaults) }
        try await exporter(health).save(workout)
        XCTAssertTrue(health.savedWorkouts.isEmpty)
    }

    func testOnlyTheWorkoutTheWatchHasIsRemoved() async throws {
        let health = MockHealthService(), phone = exporter(health)
        try await phone.save(workout)
        try await phone.save(WorkoutSession(workoutID: UUID(), startedAt: at(1_440), endedAt: at(1_500), sets: []))
        list((1, 61)).store(in: defaults)
        await phone.removeCopiesTheWatchHas()
        XCTAssertEqual(health.savedWorkouts.map(\.start), [at(1_440)])
    }

    func testAFailedRemovalIsTriedAgain() async throws {
        let health = MockHealthService(), writer = exporter(health)
        try await writer.save(workout)
        list((1, 61)).store(in: defaults)
        health.deleteError = URLError(.unknown)
        await writer.removeCopiesTheWatchHas()
        XCTAssertEqual(health.savedWorkouts.count, 1)
        health.deleteError = nil
        await writer.removeCopiesTheWatchHas()
        XCTAssertTrue(health.savedWorkouts.isEmpty)
    }
}
