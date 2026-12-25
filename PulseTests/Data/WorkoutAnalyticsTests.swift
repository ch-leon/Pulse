import XCTest
@testable import Pulse

final class WorkoutAnalyticsTests: XCTestCase {
    let ex = UUID()

    private func set(_ reps: Int, _ weight: Double, _ type: SetType,
                     _ convention: LoadConvention? = nil) -> SessionSet {
        SessionSet(exerciseID: ex, order: 0, reps: reps, weight: weight, type: type, loadConvention: convention)
    }

    func testSetVolumeExcludesWarmups() {
        XCTAssertEqual(WorkoutAnalytics.setVolume(set(10, 50, .working)), 500)
        XCTAssertEqual(WorkoutAnalytics.setVolume(set(10, 50, .amrap)), 500)
        XCTAssertEqual(WorkoutAnalytics.setVolume(set(10, 50, .warmup)), 0)
        XCTAssertEqual(WorkoutAnalytics.setVolume(set(10, 50, .dropset)), 0)
    }

    func testFailureSetsCountOnceTheyHaveReps() {
        XCTAssertEqual(WorkoutAnalytics.setVolume(set(10, 50, .failure)), 500)
        XCTAssertEqual(WorkoutAnalytics.bestSet(in: [set(8, 50, .working), set(10, 50, .failure)])?.reps, 10)
        // A missed attempt isn't a one-rep max.
        XCTAssertNil(WorkoutAnalytics.bestSet(in: [set(0, 140, .failure), set(0, 140, .working)]))
    }

    func testPerSideSetsScoreTheSameAsTheirTotal() {
        let total = set(10, 60, .working)
        for side in [set(10, 30, .working, .perHand), set(10, 30, .working, .perLeg)] {
            XCTAssertEqual(WorkoutAnalytics.setVolume(side), WorkoutAnalytics.setVolume(total))
            XCTAssertEqual(WorkoutAnalytics.estimatedOneRepMax(side), WorkoutAnalytics.estimatedOneRepMax(total))
        }
        XCTAssertEqual(WorkoutAnalytics.setVolume(set(10, 60, .working, .total)), 600)
        // Weights are still shown as logged.
        XCTAssertEqual(WorkoutAnalytics.topWorkingWeight(in: [set(10, 30, .working, .perHand)]), 30)
    }

    func testSessionVolumeSumsCountingSetsOnly() {
        let session = WorkoutSession(
            workoutID: UUID(), startedAt: Date(), endedAt: nil,
            sets: [set(5, 100, .warmup), set(5, 100, .working), set(8, 80, .working)])
        XCTAssertEqual(WorkoutAnalytics.sessionVolume(session), 100 * 5 + 80 * 8)
    }

    func testEpleyOneRepMax() {
        // 100 × (1 + 5/30) = 116.666…
        XCTAssertEqual(WorkoutAnalytics.estimatedOneRepMax(weight: 100, reps: 5),
                       116.6667, accuracy: 0.001)
        // a single rep returns the bar weight
        XCTAssertEqual(WorkoutAnalytics.estimatedOneRepMax(weight: 140, reps: 1), 140)
    }

    func testBestSetByEstimated1RMIgnoresWarmups() {
        let sets = [set(1, 150, .warmup),   // would win on raw weight but is a warmup
                    set(5, 100, .working),  // 1RM ≈ 116.67
                    set(3, 110, .working)]  // 1RM = 121.0  ← best
        let best = WorkoutAnalytics.bestSet(in: sets)
        XCTAssertEqual(best?.weight, 110)
        XCTAssertEqual(best?.reps, 3)
    }

    func testVolumeAndOneRepMaxEdgeCases() {
        // Zero reps and zero weight both yield zero volume.
        XCTAssertEqual(WorkoutAnalytics.setVolume(set(0, 50, .working)), 0)
        XCTAssertEqual(WorkoutAnalytics.setVolume(set(10, 0, .working)), 0)
        // 1RM: zero reps falls through the `reps > 1` guard and returns the weight;
        // bodyweight (zero weight) returns zero.
        XCTAssertEqual(WorkoutAnalytics.estimatedOneRepMax(weight: 100, reps: 0), 100)
        XCTAssertEqual(WorkoutAnalytics.estimatedOneRepMax(weight: 0, reps: 8), 0)
    }

    func testBestSetReturnsNilWhenNoCountingSets() {
        XCTAssertNil(WorkoutAnalytics.bestSet(in: []))
        XCTAssertNil(WorkoutAnalytics.bestSet(in: [set(5, 100, .warmup),
                                                   set(3, 110, .warmup)]))
    }

    func testBucketLabelIsFixedLocale() {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        // 2026-01-05 is a Monday.
        let monday = DateComponents(calendar: cal, year: 2026, month: 1, day: 5).date!
        XCTAssertEqual(WorkoutAnalytics.bucketLabel(for: monday, range: .d7, calendar: cal), "Mon")
        XCTAssertEqual(WorkoutAnalytics.bucketLabel(for: monday, range: .year, calendar: cal), "Jan")
        XCTAssertTrue(WorkoutAnalytics.bucketLabel(for: monday, range: .m3, calendar: cal).hasPrefix("W"))
    }

    // BAK-231: the shared range→date window math (previously duplicated across
    // the Stats and PR repositories).
    func testWindowStartPerRange() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = DateComponents(calendar: cal, year: 2026, month: 7, day: 15).date!
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
            DateComponents(calendar: cal, year: y, month: m, day: d).date!
        }
        XCTAssertEqual(WorkoutAnalytics.windowStart(.d7, now: now, calendar: cal), day(2026, 7, 8))
        XCTAssertEqual(WorkoutAnalytics.windowStart(.d30, now: now, calendar: cal), day(2026, 6, 15))
        XCTAssertEqual(WorkoutAnalytics.windowStart(.m3, now: now, calendar: cal), day(2026, 4, 15))
        XCTAssertEqual(WorkoutAnalytics.windowStart(.year, now: now, calendar: cal), day(2025, 7, 15))
        XCTAssertNil(WorkoutAnalytics.windowStart(.all, now: now, calendar: cal))
    }

    // BAK-23: the 3M axis numbers weeks relative to the range start (W1, W2, …)
    // and keeps counting across a year boundary instead of resetting on the
    // absolute calendar week-of-year (…W52, W1).
    func testBucketLabelM3NumbersWeeksRelativeToRangeStart() {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2 // Monday
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
            DateComponents(calendar: cal, year: y, month: m, day: d).date!
        }
        let start = day(2025, 12, 8) // a Monday in December
        XCTAssertEqual(WorkoutAnalytics.bucketLabel(for: start, range: .m3,
                                                    rangeStart: start, calendar: cal), "W1")
        XCTAssertEqual(WorkoutAnalytics.bucketLabel(for: day(2025, 12, 15), range: .m3,
                                                    rangeStart: start, calendar: cal), "W2")
        // Across the year boundary it stays W5, not a reset to W1/W2.
        XCTAssertEqual(WorkoutAnalytics.bucketLabel(for: day(2026, 1, 5), range: .m3,
                                                    rangeStart: start, calendar: cal), "W5")
    }
}
