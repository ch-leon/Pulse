import XCTest
@testable import Pulse

/// Issue #121: a workout the watch recorded is not saved to Apple Health a second time.
@MainActor
final class WatchRecordingsTests: XCTestCase {
    /// An hour-long workout, in minutes from its start.
    private func at(_ minute: Double) -> Date { Date(timeIntervalSince1970: 1_000_000 + minute * 60) }

    private func covered(_ recordings: WatchRecordings) -> Bool { recordings.cover(from: at(0), to: at(60)) }

    func testARecordingStillOpenCountsUntilTheWorkoutEnds() {
        var recordings = WatchRecordings()
        XCTAssertFalse(covered(recordings), "no watch")
        recordings.began(at: at(2))
        XCTAssertTrue(covered(recordings))
        recordings.saved(at: at(61))
        XCTAssertTrue(covered(recordings))
    }

    func testALateStartIsTooShortToStandInForTheWorkout() {
        var recordings = WatchRecordings()
        recordings.began(at: at(45))
        XCTAssertFalse(covered(recordings))
    }

    func testALostRecordingDoesNotCount() {
        var recordings = WatchRecordings()
        recordings.began(at: at(1))
        recordings.discardUnsaved()
        XCTAssertFalse(covered(recordings))
        recordings.began(at: at(1))
        recordings.began(at: at(50))    // the watch app stopped and was opened again
        XCTAssertFalse(covered(recordings))
        XCTAssertEqual(recordings.recordings.map(\.start), [at(50)])
    }

    func testAnotherWorkoutsRecordingDoesNotCount() {
        var recordings = WatchRecordings()
        recordings.began(at: at(-90))
        XCTAssertFalse(covered(recordings), "never closed, for example a flat battery")
        recordings.saved(at: at(-30))
        XCTAssertFalse(covered(recordings))
    }

    func testAnEarlierWorkoutIsStillKnownWhenItIsSavedLater() {
        var recordings = WatchRecordings()
        recordings.began(at: at(1))
        recordings.saved(at: at(60))
        recordings.began(at: at(600))
        XCTAssertTrue(covered(recordings))
        for day in 1...30 {
            recordings.began(at: at(Double(day) * 1_440))
            recordings.saved(at: at(Double(day) * 1_440 + 60))
        }
        XCTAssertEqual(recordings.recordings.count, 20, "the list doesn't grow forever")
    }

    func testThePhoneSkipsItsCopyOnlyWhenTheWatchHasOne() async throws {
        let session = WorkoutSession(workoutID: UUID(), startedAt: at(0), endedAt: at(60), sets: [])
        for recorded in [true, false] {
            let inner = MockSessionWriter(), health = MockHealthService()
            let writer = HealthExportingSessionWriter(wrapping: inner, health: health, isEnabled: { true },
                                                      recordedByWatch: { [self] start, end in
                XCTAssertEqual([start, end], [at(0), at(60)])
                return recorded
            })
            try await writer.save(session)
            XCTAssertEqual(inner.saved.count, 1, "the workout itself is always saved")
            XCTAssertEqual(health.savedWorkouts.count, recorded ? 0 : 1)
        }
    }

    func testTheListIsKeptOnThePhone() throws {
        let name = "WatchRecordingsTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(WatchRecordings.load(from: defaults), WatchRecordings())
        var recordings = WatchRecordings()
        recordings.began(at: at(0))
        try XCTUnwrap(WatchRecordings(context: recordings.context)).store(in: defaults)
        XCTAssertEqual(WatchRecordings.load(from: defaults), recordings)
        XCTAssertNil(WatchRecordings(context: ["state": Data()]), "not a list from the watch")
    }
}
