import XCTest
@testable import Pulse

final class ProgressionSuggestionTests: XCTestCase {

    /// Planned working sets, all leaving 2 reps in reserve.
    private func plan(_ reps: Int...) -> [SetSpec] {
        reps.map { SetSpec(reps: $0, rir: 2, type: .working) }
    }
    private func did(_ weight: Double, _ reps: Int, rir: Int? = nil) -> SessionSet {
        SessionSet(exerciseID: UUID(), order: 0, reps: reps, weight: weight, type: .working, rir: rir)
    }
    /// The suggestion for every planned set.
    private func suggest(_ targets: [SetSpec], after last: [SessionSet], autoProgress: Bool = true,
                         today: [Int: SessionSet] = [:], daysSince: Int? = 4,
                         stack: [Double]? = nil, unit: Units = .kg) -> [ProgressionSuggestion] {
        let machine = stack.map { Machine(exerciseID: UUID(), name: "Machine", loadsKg: $0) }
        return targets.indices.compactMap {
            suggestProgression(ProgressionInput(targets: targets, slot: $0, last: last, autoProgress: autoProgress,
                                                today: today, daysSince: daysSince, machine: machine, unit: unit))
        }
    }
    private func check(_ suggestions: [ProgressionSuggestion], _ weights: [Double], _ reps: [Int],
                       _ rationale: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(suggestions.count, weights.count, file: file, line: line)
        for (suggestion, weight) in zip(suggestions, weights) {
            XCTAssertEqual(suggestion.weight, weight, accuracy: 0.001, file: file, line: line)
        }
        XCTAssertEqual(suggestions.map(\.reps), reps, file: file, line: line)
        XCTAssertEqual(suggestions.last?.rationale, rationale, file: file, line: line)
    }

    func testNoHistoryReturnsNil() {
        XCTAssertTrue(suggest(plan(8, 8), after: []).isEmpty)
    }

    // MARK: going up

    func testEverySetOnTargetAddsOneStepToEverySet() {
        check(suggest(plan(12, 12), after: [did(60, 12), did(60, 13)]),
              [62.5, 62.5], [12, 12], "Hit all reps last time → +2.5 kg")
    }

    func testPoundsStepByAWholePlateJump() {
        let last = 135 * Units.kilogramsPerPound, next = 140 * Units.kilogramsPerPound
        check(suggest(plan(8), after: [did(last, 8)], unit: .lb), [next], [8], "Hit all reps last time → +5 lb")
    }

    func testAMachineUsesItsNextSetting() {
        check(suggest(plan(15, 15), after: [did(45, 15), did(45, 15)], stack: [38, 45, 49, 56]),
              [49, 49], [15, 15], "Hit all reps last time → next setting")
    }

    func testTheHeaviestSettingAddsRepsInstead() {
        check(suggest(plan(15, 15), after: [did(56, 15), did(56, 16)], stack: [49, 56]),
              [56, 56], [16, 17], "Heaviest setting → one more rep")
    }

    func testAPyramidMovesEachSetUpFromItsOwnWeight() {
        check(suggest(plan(12, 10, 8), after: [did(60, 12), did(70, 10), did(80, 8)]),
              [62.5, 72.5, 82.5], [12, 10, 8], "Hit all reps last time → +2.5 kg")
    }

    func testWorkingUpToATopSetKeepsEachSetsOwnWeight() {
        check(suggest(plan(8, 8, 8), after: [did(50, 8), did(60, 8), did(70, 8)]),
              [52.5, 62.5, 72.5], [8, 8, 8], "Hit all reps last time → +2.5 kg")
    }

    func testPlannedBackOffSetsMoveUpFromTheirOwnWeights() {
        let targets = [100.0, 90, 80].map { SetSpec(reps: 8, rir: 2, type: .working, weight: $0) }
        check(suggest(targets, after: [did(100, 8), did(90, 8), did(80, 8)]),
              [102.5, 92.5, 82.5], [8, 8, 8], "Hit all reps last time → +2.5 kg")
    }

    func testASetWithNothingLikeItLastTimeGetsNoSuggestion() {
        check(suggest(plan(5, 5, 12), after: [did(100, 5), did(100, 5)]),
              [102.5, 102.5], [5, 5], "Hit all reps last time → +2.5 kg")
    }

    // MARK: holding

    func testOneShortSetHoldsEverySetAndAimsForOneMoreRep() {
        check(suggest(plan(12, 12), after: [did(60, 12), did(60, 10)]),
              [60, 60], [12, 11], "1 set short last time → same weight")
    }

    func testASetDoneLighterCountsAsShort() {
        check(suggest(plan(12, 12), after: [did(60, 12), did(55, 12)]),
              [60, 60], [12, 12], "1 set short last time → same weight")
    }

    func testEffortTwoOrMoreHarderThanPlannedHolds() {
        check(suggest(plan(12, 12), after: [did(60, 12, rir: 1), did(60, 12, rir: 0)]),
              [60, 60], [12, 12], "Harder than planned last time → same weight")
    }

    func testEffortOneHarderThanPlannedStillGoesUp() {
        check(suggest(plan(12, 12), after: [did(60, 12, rir: 2), did(60, 12, rir: 1)]),
              [62.5, 62.5], [12, 12], "Hit all reps last time → +2.5 kg")
    }

    func testEasyRepsShortOfTheTargetDoNotGoUp() {
        check(suggest(plan(12, 12), after: [did(60, 10, rir: 4), did(60, 10, rir: 4)]),
              [60, 60], [11, 11], "2 sets short last time → same weight")
    }

    // MARK: skipped sets

    func testASkippedThirdSetIsNotAMiss() {
        check(suggest(plan(12, 12, 12), after: [did(60, 12), did(60, 12)]),
              [62.5, 62.5, 62.5], [12, 12, 12], "Hit all reps last time → +2.5 kg")
    }

    func testOneSetOutOfSeveralIsNotEnoughToGoUp() {
        check(suggest(plan(12, 12), after: [did(60, 12)]),
              [60, 60], [12, 12], "Only 1 set last time → same weight")
    }

    // MARK: bodyweight, breaks and the setting

    func testBodyweightAddsRepsAndNeverWeight() {
        check(suggest(plan(8, 8), after: [did(0, 8), did(0, 7)]),
              [0, 0], [9, 8], "Bodyweight → one more rep")
    }

    func testALongBreakRepeatsTheLastWeight() {
        check(suggest(plan(12, 12), after: [did(60, 12), did(60, 12)], daysSince: 21),
              [60, 60], [12, 12], "3 weeks since last time → same weight")
        check(suggest(plan(12, 12), after: [did(60, 12), did(60, 12)], daysSince: 20),
              [62.5, 62.5], [12, 12], "Hit all reps last time → +2.5 kg")
    }

    func testAutoProgressOffRepeatsEachSet() {
        check(suggest(plan(8, 8), after: [did(60, 6), did(55, 9)], autoProgress: false),
              [60, 55], [6, 9], "Repeat last session")
    }

    // MARK: following today

    func testLaterSetsFollowAWeightChangedToday() {
        let last = [did(60, 12), did(60, 12), did(60, 12)]
        let changed = suggest(plan(12, 12, 12), after: last, today: [0: did(60, 11)])
        check(changed, [62.5, 60, 60], [12, 11, 11], "Same weight as your last set")
        // Back on the suggested weight, the plan applies again.
        let back = suggest(plan(12, 12, 12), after: last, today: [0: did(60, 12), 1: did(62.5, 9)])
        XCTAssertEqual(back[2].weight, 62.5, accuracy: 0.001)
    }

    func testABigChangeIsFollowedWhenWorkingUp() {
        let last = [did(50, 8), did(60, 8), did(70, 6)]
        let light = suggest(plan(8, 8, 8), after: last, today: [0: did(30, 8)])
        XCTAssertEqual(light[1].weight, 30, accuracy: 0.001)
        let heavy = suggest(plan(8, 8, 8), after: last, today: [0: did(65, 8)])
        XCTAssertEqual(heavy[1].weight, 65, accuracy: 0.001)
        // Starting a little lighter still works up to last time's next weight.
        let near = suggest(plan(8, 8, 8), after: last, today: [0: did(47.5, 8)])
        XCTAssertEqual(near[1].weight, 60, accuracy: 0.001)
    }

    func testAFailedAttemptIsNotFollowed() {
        let result = suggest(plan(8, 8), after: [did(60, 8), did(60, 8)], today: [0: did(80, 0)])
        XCTAssertEqual(result[1].weight, 62.5, accuracy: 0.001)
        XCTAssertEqual(result[1].reps, 8)
    }

    func testAPyramidDoesNotFollowADifferentSetsWeight() {
        let result = suggest(plan(12, 8), after: [did(60, 12), did(80, 8)], today: [0: did(50, 12)])
        XCTAssertEqual(result[1].weight, 82.5, accuracy: 0.001)
    }
}
