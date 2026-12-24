import XCTest
@testable import Pulse

/// The streak follows the same schedule rule as Today (issue #103).
final class StreakTests: XCTestCase {
    private let cal = Calendar.training(in: TimeZone(secondsFromGMT: 10 * 3600)!)
    /// Friday 19 June 2026.
    private func june(_ day: Int, hour: Int = 18) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour))!
    }
    private func session(_ day: Int, hour: Int = 18, workout: UUID? = nil) -> WorkoutSession {
        WorkoutSession(workoutID: workout, startedAt: june(day, hour: hour),
                       endedAt: june(day, hour: hour).addingTimeInterval(3_600),
                       sets: [SessionSet(exerciseID: UUID(), order: 0, reps: 8, weight: 60, type: .working)])
    }
    private func entries(_ plans: [Int: DayPlan]) -> [Date: DayPlan] {
        Dictionary(uniqueKeysWithValues: plans.map { (cal.startOfDay(for: june($0.key)), $0.value) })
    }
    private func streak(_ plans: [Int: DayPlan] = [:], workouts: [Workout] = [], cycle: RollingCycle? = nil,
                        sessions: [WorkoutSession], asOf: Date) -> Int {
        WorkoutAnalytics.streak(entries: entries(plans), workouts: workouts, cycle: cycle,
                                sessions: sessions, asOf: asOf, calendar: cal)
    }

    // MARK: Rolling cycle

    private let upper = Workout(name: "Upper", order: 0, exercises: [])
    private let lower = Workout(name: "Lower", order: 1, exercises: [])
    /// Rests Wednesday (3) and Saturday (6).
    private func cycle(from day: Int = 1) -> RollingCycle {
        RollingCycle(workoutIDs: [upper.id, lower.id], restWeekdays: [3, 6], startedAt: june(day, hour: 0))
    }

    func testRollingCycleCountsTrainingDaysAndPassesOverRestDays() {
        // Sun 14, Mon 15, Tue 16, (rest Wed 17), Thu 18, Fri 19.
        let sessions = [14, 15, 16, 18, 19].map { session($0) }
        XCTAssertEqual(streak(workouts: [upper, lower], cycle: cycle(), sessions: sessions, asOf: june(19, hour: 20)), 5)
    }

    func testRollingCycleBreaksOnAMissedTrainingDay() {
        let sessions = [14, 15, 18].map { session($0) }     // Tuesday missed
        XCTAssertEqual(streak(workouts: [upper, lower], cycle: cycle(), sessions: sessions, asOf: june(18, hour: 20)), 1)
    }

    func testDaysBeforeTheCycleStartedFollowTheWeekdayPlan() {
        var push = upper
        push.weekdays = [1, 2]
        let sessions = [15, 16, 18].map { session($0) }     // Mon and Tue by weekday, Thu in the cycle
        XCTAssertEqual(streak(workouts: [push, lower], cycle: cycle(from: 18), sessions: sessions,
                              asOf: june(18, hour: 20)), 3)
        XCTAssertEqual(streak(workouts: [push, lower], cycle: cycle(from: 18), sessions: [session(15), session(18)],
                              asOf: june(18, hour: 20)), 1, "Tuesday was missed")
    }

    func testTodayCannotBreakTheStreakUntilItIsOver() {
        let sessions = [14, 15, 16, 18].map { session($0) }
        XCTAssertEqual(streak(workouts: [upper, lower], cycle: cycle(), sessions: sessions, asOf: june(19, hour: 7)), 4)
        XCTAssertEqual(streak(workouts: [upper, lower], cycle: cycle(), sessions: sessions, asOf: june(21, hour: 7)), 0,
                       "Friday is over and was missed")
    }

    func testStreakIsTheSameBeforeAndAfterTenInTheMorning() {
        // 10am at UTC+10 is midnight UTC, where the old calendar changed day.
        let sessions = [session(15, hour: 6), session(16, hour: 6), session(18, hour: 6)]
        for hour in [7, 9, 11, 23] {
            XCTAssertEqual(streak(workouts: [upper, lower], cycle: cycle(from: 15), sessions: sessions,
                                  asOf: june(18, hour: hour)), 3, "at \(hour):00")
        }
    }

    // MARK: Weekdays

    func testWeekdayPlanPassesOverUnplannedDays() {
        var push = upper
        push.weekdays = [1, 3, 5]
        let sessions = [12, 15, 17].map { session($0) }     // Fri, Mon, Wed
        XCTAssertEqual(streak(workouts: [push], sessions: sessions, asOf: june(19, hour: 7)), 3)
        XCTAssertEqual(streak(workouts: [push], sessions: [session(12), session(17)], asOf: june(18)), 1,
                       "Monday was missed")
    }

    // MARK: Dated entries

    func testDatedEntriesCountHonouredDaysAndIgnoreRest() {
        let plans: [Int: DayPlan] = [19: .workout(UUID()), 18: .workout(UUID()), 17: .rest, 16: .workout(UUID())]
        XCTAssertEqual(streak(plans, sessions: [16, 18, 19].map { session($0) }, asOf: june(19, hour: 20)), 3)
        XCTAssertEqual(streak(plans, sessions: [session(16), session(19)], asOf: june(19, hour: 20)), 1)
    }

    func testDoneEntriesCountWithoutTheirSession() {
        XCTAssertEqual(streak([19: .done(UUID()), 18: .done(UUID())], sessions: [], asOf: june(19)), 2)
    }

    func testNothingLoggedIsZero() {
        XCTAssertEqual(streak(workouts: [upper], cycle: cycle(), sessions: [], asOf: june(19)), 0)
        XCTAssertEqual(streak(sessions: [], asOf: june(19)), 0)
    }
}
