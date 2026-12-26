import XCTest
@testable import Pulse

final class ProgressionBaselineTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let upperA = UUID(), upperB = UUID()

    private func group(daysAgo: Double, _ workout: UUID?, order: Int = 3, name: String? = nil) -> HistoricSetGroup {
        HistoricSetGroup(id: UUID(), date: now.addingTimeInterval(-daysAgo * 86_400), sets: [
            SessionSet(exerciseID: UUID(), order: order, reps: 8, weight: 60, type: .working)
        ], workoutID: workout, workoutName: name)
    }
    private func choose(_ groups: [HistoricSetGroup], position: Int = 3) -> ProgressionBaseline? {
        ProgressionBaseline.choose(from: groups, workoutID: upperA, position: position, now: now)
    }

    func testNoHistoryHasNoBaseline() {
        XCTAssertNil(choose([]))
    }

    func testTheSameWorkoutBeatsAMoreRecentOne() {
        let same = group(daysAgo: 7, upperA)
        let baseline = choose([group(daysAgo: 3, upperB, name: "Upper B"), same])
        XCTAssertEqual(baseline?.group.id, same.id)
        XCTAssertNil(baseline?.note)
        XCTAssertEqual(baseline?.daysSinceTrained, 3, "the break is since the lift was last done anywhere")
    }

    func testADayItWasDoneMuchLaterIsSkippedForASimilarOne() {
        let usual = group(daysAgo: 14, upperA, order: 5)
        XCTAssertEqual(choose([group(daysAgo: 7, upperA, order: 15), usual])?.group.id, usual.id)
    }

    func testWithoutAMatchTheMostRecentIsUsedAndExplained() {
        XCTAssertEqual(choose([group(daysAgo: 3, upperB, name: "Upper B")])?.note, "From Upper B")
        XCTAssertEqual(choose([group(daysAgo: 3, upperB)])?.note, "From another workout")
        XCTAssertEqual(choose([group(daysAgo: 7, upperA, order: 15)])?.note, "Done later in the workout")
        XCTAssertEqual(choose([group(daysAgo: 7, upperA, order: 0)], position: 9)?.note, "Done earlier in the workout")
        XCTAssertNil(choose([group(daysAgo: 7, nil)])?.note, "a deleted workout can't be compared")
    }

    func testTheSameWorkoutIsPreferredForFourWeeksOnly() {
        let recent = group(daysAgo: 3, upperB)
        let within = group(daysAgo: 28, upperA), beyond = group(daysAgo: 29, upperA)
        XCTAssertEqual(choose([recent, within])?.group.id, within.id)
        XCTAssertEqual(choose([recent, beyond])?.group.id, recent.id)
    }
}
