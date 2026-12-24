import XCTest
@testable import Pulse

/// Stats, records and Plan use the phone's own days (issue #102), checked in a
/// zone ahead of UTC and one behind it.
@MainActor
final class TrainingCalendarTests: XCTestCase {
    private let brisbane = Calendar.training(in: TimeZone(identifier: "Australia/Brisbane")!)
    private let losAngeles = Calendar.training(in: TimeZone(identifier: "America/Los_Angeles")!)

    /// Tuesday 16 June 2026 at the given hour, in the calendar's own zone.
    private func tuesday(_ cal: Calendar, hour: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 6, day: 16, hour: hour))!
    }

    func testTheTrainingCalendarFollowsThePhoneAndStartsOnMonday() {
        XCTAssertEqual(Calendar.training.timeZone, TimeZone.current)
        XCTAssertEqual(Calendar.training.firstWeekday, 2)
    }

    /// Flying west with the app open: a midnight picked before the flight is the
    /// evening before in the new zone, and an edit must still change the picked day.
    func testAPlanEditKeepsItsDayAfterTheTimeZoneChanges() async throws {
        let before = Calendar.training
        let picked = try XCTUnwrap(before.day(fromKey: "2026-06-16"))
        let zone = ProcessInfo.processInfo.environment["TZ"]
        setenv("TZ", "Pacific/Honolulu", 1)
        NSTimeZone.resetSystemTimeZone()
        defer {
            if let zone { setenv("TZ", zone, 1) } else { unsetenv("TZ") }
            NSTimeZone.resetSystemTimeZone()
        }
        XCTAssertEqual(Calendar.training, before)
        let schedule = RecordingSchedule()
        let plan = PlanModel(schedule: schedule,
                             workouts: InMemoryWorkoutRepository(store: MockStore()))
        await plan.assignRestDay(picked)
        XCTAssertEqual(schedule.saved.map { Calendar.training.dayKey(for: $0) }, ["2026-06-16"])
    }

    func testAnEarlyOrLateWorkoutChartsOnItsOwnDay() async throws {
        // Both moments fall on a different date in UTC.
        for (cal, hour) in [(brisbane, 6), (losAngeles, 20)] {
            let start = tuesday(cal, hour: hour)
            let session = WorkoutSession(workoutID: nil, startedAt: start, endedAt: start, sets: [
                SessionSet(exerciseID: UUID(), order: 0, reps: 10, weight: 50, type: .working)
            ])
            let day = try XCTUnwrap(WorkoutAnalytics.volumePoints(for: [session], range: .d7, calendar: cal).first)
            XCTAssertEqual(day.label, "Tue", cal.timeZone.identifier)
            XCTAssertEqual(cal.dayKey(for: day.date), "2026-06-16", cal.timeZone.identifier)
            XCTAssertEqual(WorkoutAnalytics.dayMonthLabel(for: start, calendar: cal), "16/6", cal.timeZone.identifier)
            let week = WorkoutAnalytics.bucketStart(for: start, range: .m3, calendar: cal)
            XCTAssertEqual(cal.dayKey(for: week), "2026-06-15", "weeks start on Monday")
        }
    }

    func testSavedScheduleDaysStayOnTheSameDay() throws {
        for cal in [brisbane, losAngeles] {
            let day = try XCTUnwrap(cal.day(fromKey: "2026-06-16"))
            XCTAssertEqual(day, tuesday(cal, hour: 0))
            XCTAssertEqual(cal.dayKey(for: day), "2026-06-16")
            XCTAssertEqual(cal.dayKey(for: tuesday(cal, hour: 6)), "2026-06-16")
            XCTAssertEqual(cal.dayKey(for: tuesday(cal, hour: 23)), "2026-06-16")
            XCTAssertEqual(ScheduleResolver.appWeekday(of: day, calendar: cal), 2)
        }
        XCTAssertNil(brisbane.day(fromKey: "not a date"))
    }

    func testStatsStreakUsesTheRollingCycle() async throws {
        let store = MockStore(seeded: false)
        let workout = Workout(name: "Upper", order: 0, exercises: [])
        store.programs = [Program(name: "Program", weeks: 12, isActive: true, workouts: [workout])]
        let start = tuesday(brisbane, hour: 6)
        store.sessions = [WorkoutSession(workoutID: workout.id, startedAt: start, endedAt: start, sets: [
            SessionSet(exerciseID: UUID(), order: 0, reps: 10, weight: 50, type: .working)
        ])]
        let cycles = InMemoryRollingCycleRepository()
        cycles.cycle = RollingCycle(workoutIDs: [workout.id], restWeekdays: [], startedAt: start)
        let stats = InMemoryStatsRepository(store: store, rollingCycles: cycles, cal: brisbane)
        let streak = try await stats.currentStreak(asOf: tuesday(brisbane, hour: 8))
        XCTAssertEqual(streak, 1)
    }
}

private final class RecordingSchedule: ScheduleRepository {
    private(set) var saved: [Date] = []
    func plan(for date: Date) async throws -> DayPlan? { nil }
    func upcoming(from date: Date, days: Int) async throws -> [(date: Date, plan: DayPlan)] { [] }
    func setPlan(_ plan: DayPlan?, on date: Date) async throws { saved.append(date) }
}
