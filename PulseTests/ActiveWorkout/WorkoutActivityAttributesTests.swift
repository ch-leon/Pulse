import XCTest
@testable import Pulse

final class WorkoutActivityAttributesTests: XCTestCase {
    private func sampleState() -> WorkoutActivityAttributes.ContentState {
        WorkoutActivityAttributes.ContentState(
            phase: .rest,
            exerciseName: "Bench Press",
            setIndex: 2, totalSets: 4,
            setTypeLabel: "WORKING", isFilledChip: true,
            targetReps: 8, targetWeight: 80,
            ssLabel: nil, isMidPair: false,
            restEndsAt: Date(timeIntervalSince1970: 1_000_090),
            totalRest: 90,
            nextExerciseName: "Bench Press", nextReps: 8, nextWeight: 80, nextSsLabel: nil,
            completedSets: 1, totalStepCount: 12,
            palette: .coastal)
    }

    func testContentStateCodableRoundTrip() throws {
        let original = sampleState()
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(
            WorkoutActivityAttributes.ContentState.self, from: data)
        XCTAssertEqual(decoded, original)
    }

    func testContentStateHashableDistinguishesValues() {
        let same = sampleState()
        var different = sampleState()
        different.setIndex = 99
        // Equal values collapse in a Set; a differing field stays distinct.
        XCTAssertEqual(Set([same, same]).count, 1)
        XCTAssertEqual(Set([same, different]).count, 2)
    }

    func testRestIntervalCoversTheWholeRest() {
        let end = Date(timeIntervalSince1970: 1_000_090)
        XCTAssertEqual(sampleState().restInterval(now: end.addingTimeInterval(-45)), end.addingTimeInterval(-90)...end)
    }

    func testRestIntervalIsNilOnceOverOrWithoutARest() {
        var state = sampleState()
        XCTAssertNil(state.restInterval(now: Date(timeIntervalSince1970: 1_000_090)))
        state.totalRest = 0
        XCTAssertNil(state.restInterval(now: Date(timeIntervalSince1970: 1_000_000)))
        state = sampleState() // active-phase shape: no rest end
        state.restEndsAt = nil
        XCTAssertNil(state.restInterval(now: Date(timeIntervalSince1970: 1_000_000)))
    }

    // Issue #118: an activity the app no longer updates stops claiming to be current.
    func testItGoesStaleHalfAnHourAfterTheRestOrTheLastChange() {
        var state = sampleState()
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(state.staleDate(now: now), Date(timeIntervalSince1970: 1_000_090 + 1_800))
        XCTAssertEqual(state.staleDate(now: now.addingTimeInterval(500)), now.addingTimeInterval(500 + 1_800))
        state.restEndsAt = nil
        XCTAssertEqual(state.staleDate(now: now), now.addingTimeInterval(1_800))
    }
}
