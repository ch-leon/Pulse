import XCTest
@testable import Pulse

/// Issue #145: leaving the summary after a failed save, with the real queue behind it.
@MainActor
final class FailedSaveExitTests: XCTestCase {
    private struct Refused: Error {}

    private lazy var remote = MockSessionWriter()
    private lazy var health = MockHealthService()
    private lazy var directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private lazy var queue = PendingSessionStore(directory: directory.appendingPathComponent("queue"))
    private lazy var recovery = FileActiveSessionStore(directory: directory.appendingPathComponent("active"))
    private lazy var writer = BufferedSessionWriter(
        wrapping: HealthExportingSessionWriter(wrapping: remote, health: health, isEnabled: { true }),
        store: queue, monitor: MockConnectivityMonitor(isOnline: true))

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func started() -> ActiveWorkoutModel {
        let model = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                       historyRepo: MockHistoryRepository(),
                                       sessionWriter: writer, store: recovery)
        writer.onSynced = { model.sessionDidSync($0) }
        model.startWorkout(ActiveWorkoutSample.workout)
        model.beginSets()
        return model
    }

    /// A finished workout whose first save failed.
    private func failed(with error: Error = Refused()) async -> ActiveWorkoutModel {
        let model = started()
        model.logSet(reps: 8, weight: 40)
        model.finishEarly()
        remote.failOnce = error
        await model.finishAndSave()
        return model
    }

    func testKeepingAFailedSaveLeavesItWaitingToSync() async {
        let model = await failed()
        XCTAssertTrue(model.canKeepAndClose)
        model.keepAndClose()
        XCTAssertFalse(model.isActive)
        XCTAssertEqual(queue.pendingCount, 1)
        XCTAssertNil(recovery.load(), "the queue holds it now, so it must not be offered again")

        await writer.flushPending()
        XCTAssertEqual(remote.saved.first?.sets.count, 1)
        XCTAssertEqual(health.savedWorkouts.count, 1)
        XCTAssertTrue(queue.isEmpty)
    }

    func testASessionThePhoneCouldNotKeepStaysOpen() async throws {
        // A file where the queue's folder should be, so nothing can be written there.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: directory.appendingPathComponent("queue"))
        let model = await failed()
        XCTAssertEqual(remote.attempts, 0)
        XCTAssertFalse(model.canKeepAndClose)
        model.keepAndClose()
        XCTAssertTrue(model.isActive)
        XCTAssertNotNil(recovery.load())
    }

    func testSyncingWhileTheSummaryIsOpenClosesItAndReachesHealthOnce() async {
        let model = await failed()
        await writer.flushPending()
        XCTAssertFalse(model.isActive)
        XCTAssertEqual(model.saveState, .saved)
        XCTAssertNil(recovery.load())
        await model.retrySave()
        XCTAssertEqual(remote.saved.count, 1)
        XCTAssertEqual(health.savedWorkouts.count, 1)
    }

    func testSyncingClosesAnOfflineSummaryToo() async {
        let model = await failed(with: URLError(.notConnectedToInternet))
        XCTAssertEqual(model.saveState, .pendingSync)
        await writer.flushPending()
        XCTAssertFalse(model.isActive)
        XCTAssertEqual(health.savedWorkouts.count, 1)
    }

    func testAnotherSessionSyncingLeavesTheSummaryOpen() async {
        let model = await failed()
        model.sessionDidSync(WorkoutSession(workoutID: UUID(), startedAt: .now, endedAt: .now, sets: []))
        XCTAssertTrue(model.isActive)
        XCTAssertTrue(model.canKeepAndClose)
    }

    func testAnEarlierSessionSyncingLeavesARunningWorkoutAlone() async {
        let earlier = await failed()
        earlier.keepAndClose()
        let model = started()
        model.logSet(reps: 5, weight: 60)
        await writer.flushPending()
        XCTAssertTrue(queue.isEmpty)
        XCTAssertTrue(model.isActive)
        XCTAssertEqual(model.loggedSets.count, 1)
    }

    func testRetryingARefusedSessionListsItOnce() async {
        let model = await failed()
        remote.failOnce = Refused()
        await writer.flushPending()
        XCTAssertEqual(queue.quarantinedCount, 1)
        XCTAssertTrue(model.canKeepAndClose)
        remote.failOnce = Refused()
        await model.retrySave()
        XCTAssertEqual([queue.pendingCount, queue.quarantinedCount], [1, 0])
        XCTAssertTrue(model.canKeepAndClose)
    }

    func testFinishingWithNoSetsSavesNothing() async {
        let model = started()
        while model.phase != .summary { model.skipSet() }
        await model.finishAndSave()
        XCTAssertFalse(model.isActive)
        XCTAssertEqual(remote.attempts, 0)
        XCTAssertTrue(queue.isEmpty)
        XCTAssertNil(recovery.load())
    }
}
