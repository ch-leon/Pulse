import XCTest
@testable import Pulse

/// Starting a workout must never silently replace logged sets, whether they are
/// in the running session or in the recovery copy on disk.
@MainActor
final class WorkoutLauncherTests: XCTestCase {
    private final class Store: ActiveSessionPersisting {
        var saved: ActiveSessionSnapshot?
        func save(_ snapshot: ActiveSessionSnapshot) { saved = snapshot }
        func load() -> ActiveSessionSnapshot? { saved }
        func clear() { saved = nil }
    }

    private func session(_ store: ActiveSessionPersisting) -> ActiveWorkoutModel {
        ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                           historyRepo: MockHistoryRepository(),
                           sessionWriter: MockSessionWriter(), store: store)
    }

    private var otherWorkout: Workout {
        var workout = ActiveWorkoutSample.workout
        workout.id = UUID()
        workout.name = "Another workout"
        return workout
    }

    /// A store holding what a terminated app would leave behind.
    private func storeWithUnfinished(sets: Int) -> Store {
        let store = Store()
        let earlier = session(store)
        earlier.startWorkout(ActiveWorkoutSample.workout)
        earlier.beginSets()
        for _ in 0..<sets {
            earlier.logSet(reps: 8, weight: 60)
            if earlier.phase == .rest { earlier.afterRest() }
        }
        return store
    }

    func testLoggedSetsNeverExpire() throws {
        let nextWeek = Date.now.addingTimeInterval(7 * 86_400)
        let logged = try XCTUnwrap(storeWithUnfinished(sets: 1).saved)
        XCTAssertFalse(logged.isAbandoned(now: nextWeek))
        let empty = try XCTUnwrap(storeWithUnfinished(sets: 0).saved)
        XCTAssertFalse(empty.isAbandoned())
        XCTAssertTrue(empty.isAbandoned(now: nextWeek))
    }

    func testStartWithNothingSavedStarts() {
        let store = Store(), session = session(store)
        let launcher = WorkoutLauncher(session: session, store: store)
        let workout = otherWorkout
        launcher.start(workout)
        XCTAssertTrue(session.isActive)
        XCTAssertEqual(session.workout.id, workout.id)
        XCTAssertNil(launcher.pendingStart)
    }

    func testStartDuringAWorkoutKeepsItsLoggedSets() {
        let store = Store(), session = session(store)
        let launcher = WorkoutLauncher(session: session, store: store)
        launcher.start(ActiveWorkoutSample.workout)
        session.beginSets()
        session.logSet(reps: 8, weight: 60)
        let logged = session.loggedSets

        launcher.start(otherWorkout)   // the widget link tapped mid-workout

        XCTAssertEqual(session.workout.id, ActiveWorkoutSample.workout.id)
        XCTAssertEqual(session.loggedSets, logged)
        XCTAssertEqual(store.saved?.loggedSets, logged)
        XCTAssertNil(launcher.pendingStart)
    }

    func testStartAsksBeforeReplacingAnUnfinishedWorkout() throws {
        let store = storeWithUnfinished(sets: 2)
        let before = try XCTUnwrap(store.saved)
        let session = session(store)
        let launcher = WorkoutLauncher(session: session, store: store)

        launcher.start(otherWorkout)

        XCTAssertFalse(session.isActive)
        XCTAssertEqual(launcher.pendingStart?.unfinished, before)
        XCTAssertEqual(store.saved, before)

        launcher.cancel()
        XCTAssertNil(launcher.pendingStart)
        XCTAssertEqual(store.saved, before)
    }

    func testResumeRestoresTheUnfinishedWorkout() throws {
        let store = storeWithUnfinished(sets: 2)
        let session = session(store)
        let launcher = WorkoutLauncher(session: session, store: store)
        launcher.start(otherWorkout)

        launcher.resumeUnfinished(try XCTUnwrap(launcher.pendingStart))

        XCTAssertTrue(session.isActive)
        XCTAssertEqual(session.workout.id, ActiveWorkoutSample.workout.id)
        XCTAssertEqual(session.loggedSets.count, 2)
        XCTAssertNil(launcher.pendingStart)
    }

    func testDiscardStartsTheNewWorkout() throws {
        let store = storeWithUnfinished(sets: 1)
        let session = session(store)
        let launcher = WorkoutLauncher(session: session, store: store)
        let workout = otherWorkout
        launcher.start(workout)

        launcher.discardUnfinished(try XCTUnwrap(launcher.pendingStart))

        XCTAssertTrue(session.isActive)
        XCTAssertEqual(session.workout.id, workout.id)
        XCTAssertTrue(session.loggedSets.isEmpty)
        XCTAssertEqual(store.saved?.workout.id, workout.id)
    }

    func testAnUnfinishedWorkoutWithNoSetsIsReplacedWithoutAsking() {
        let store = storeWithUnfinished(sets: 0)
        XCTAssertNotNil(store.saved)
        let session = session(store)
        let launcher = WorkoutLauncher(session: session, store: store)
        launcher.start(otherWorkout)
        XCTAssertTrue(session.isActive)
        XCTAssertNil(launcher.pendingStart)
    }

    /// The store keeps an unverified old receipt by itself, and resuming one
    /// could record the workout twice.
    func testAnUnverifiedLegacyReceiptDoesNotBlockStarting() throws {
        let store = storeWithUnfinished(sets: 1)
        var legacy = try XCTUnwrap(store.saved)
        legacy.sessionID = nil
        legacy.phase = .summary
        store.saved = legacy
        let session = session(store)
        let launcher = WorkoutLauncher(session: session, store: store)
        launcher.start(otherWorkout)
        XCTAssertTrue(session.isActive)
        XCTAssertNil(launcher.pendingStart)
    }
}
