import XCTest
@testable import Pulse

/// Issue #119: the days saved for the widget match what Today would show on them if
/// the app isn't opened and nothing more is logged.
@MainActor
final class TodayUpcomingDaysTests: XCTestCase {
    private let calendar = SampleData.calendar
    private let store = MockStore(seeded: true)
    private let monday = SampleData.calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9))!

    private func compose(on now: Date, cycle: RollingCycle? = nil,
                         schedule: (any ScheduleRepository)? = nil,
                         workouts: (any WorkoutRepository)? = nil) async throws -> TodaySnapshot {
        let cycles = InMemoryRollingCycleRepository()
        cycles.cycle = cycle
        return try await TodaySnapshotComposer(
            programs: InMemoryProgramRepository(store: store), workouts: workouts ?? InMemoryWorkoutRepository(store: store),
            stats: InMemoryStatsRepository(store: store, rollingCycles: cycles),
            schedule: schedule ?? InMemoryScheduleRepository(store: store),
            sessions: InMemorySessionRepository(store: store), user: InMemoryUserRepository(),
            calendar: calendar, rollingCycles: cycles).compose(now: now)
    }

    /// Two workouts, on Mondays and Wednesdays, with nothing logged.
    private func plainWeek() -> [Workout] {
        var push = SampleData.pushWorkout, legs = SampleData.legsWorkout
        push.weekdays = [1]
        legs.weekdays = [3]
        store.programs[0].workouts = [push, legs]
        store.schedule = [:]
        store.sessions = []
        return [push, legs]
    }

    private func logged(_ workout: Workout, on date: Date) -> WorkoutSession {
        var session = WorkoutSession(
            workoutID: workout.id, startedAt: date, endedAt: date.addingTimeInterval(3_600),
            sets: [SessionSet(exerciseID: UUID(), order: 0, reps: 8, weight: 60, type: .working)])
        session.countsTowardRotation = true
        return session
    }

    func testEachDayMatchesWhatTodayShowsWhenItArrives() async throws {
        let workouts = plainWeek()
        let lastWeek = calendar.date(byAdding: .day, value: -5, to: monday)!   // Wednesday
        store.sessions = [logged(workouts[1], on: lastWeek)]
        let saved = try await compose(on: monday)
        XCTAssertEqual(saved.dayKey, "2026-12-21")
        XCTAssertEqual(saved.upcoming.map(\.dayKey), ["2026-12-22", "2026-12-23", "2026-12-24",
                                                      "2026-12-25", "2026-12-26", "2026-12-27"])
        XCTAssertEqual(saved.upcoming.map { $0.card?.name }, [nil, workouts[1].name, nil, nil, nil, nil])
        for (offset, day) in saved.upcoming.enumerated() {
            let then = try await compose(on: calendar.date(byAdding: .day, value: offset + 1, to: monday)!)
            XCTAssertEqual(day.card?.name, then.today?.name, day.dayKey)
            XCTAssertEqual(day.card?.dayLabel, then.today?.dayLabel, day.dayKey)
            XCTAssertEqual(day.week, then.week, day.dayKey)
            XCTAssertEqual(day.streak, then.streak, day.dayKey)
        }
        XCTAssertEqual(saved.streak, 1)
        XCTAssertEqual(saved.upcoming.first?.streak, 0, "Monday's workout was left undone")
    }

    func testTheStreakHoldsWhenTodaysWorkoutIsDone() async throws {
        let workouts = plainWeek()
        store.sessions = [logged(workouts[0], on: monday)]
        let saved = try await compose(on: monday)
        XCTAssertEqual(saved.upcoming.map(\.streak), [1, 1, 0, 0, 0, 0], "until Wednesday's is missed")
    }

    func testARollingCycleKeepsItsNextWorkoutInPlace() async throws {
        let workouts = plainWeek()
        let start = calendar.date(byAdding: .day, value: -1, to: monday)!
        store.sessions = [logged(workouts[0], on: monday)]
        let saved = try await compose(on: monday, cycle: RollingCycle(
            workoutIDs: workouts.map(\.id), restWeekdays: [3, 6], startedAt: start))
        let legs = workouts[1].name
        XCTAssertEqual(saved.upcoming.map { $0.card?.name }, [legs, nil, legs, legs, nil, legs])
    }

    func testLaterDaysUseNextWeeksPlans() async throws {
        let workouts = plainWeek()
        let nextMonday = calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: monday))!
        store.schedule[nextMonday] = .workout(workouts[1].id)
        let saved = try await compose(on: calendar.date(byAdding: .day, value: 3, to: monday)!)   // Thursday
        let day = try XCTUnwrap(saved.upcoming.first { $0.dayKey == "2026-12-28" })
        XCTAssertEqual(day.card?.name, workouts[1].name)
        XCTAssertEqual(day.week.first?.state, .today)
    }

    func testTodayStillLoadsWithoutTheLaterDays() async throws {
        _ = plainWeek()
        let saved = try await compose(on: monday, schedule: NoRangeSchedule())
        XCTAssertEqual(saved.today?.name, SampleData.pushWorkout.name)
        XCTAssertEqual(saved.upcoming, [])
    }

    func testUnreadableWorkoutsAreNotSavedAsRestDays() async throws {
        _ = plainWeek()
        let saved = try await compose(on: monday, workouts: NoWorkouts())
        XCTAssertEqual(saved.upcoming, [])
    }
}

private struct NoWorkouts: WorkoutRepository {
    func fetchWorkouts() async throws -> [Workout] { throw URLError(.timedOut) }
    func fetchWorkout(id: Workout.ID) async throws -> Workout? { nil }
    func todaysWorkout(on date: Date) async throws -> Workout? { nil }
    func saveWorkout(_ workout: Workout) async throws -> Workout { workout }
    func saveSetting(_ setting: WorkoutSetting, for id: Workout.ID) async throws { throw URLError(.notConnectedToInternet) }
    func deleteWorkout(id: Workout.ID) async throws {}
}

/// Answers for single days but fails when asked for several at once.
private struct NoRangeSchedule: ScheduleRepository {
    func plan(for date: Date) async throws -> DayPlan? { nil }
    func plans(on dates: [Date]) async throws -> [Date: DayPlan] { throw URLError(.timedOut) }
    func upcoming(from date: Date, days: Int) async throws -> [(date: Date, plan: DayPlan)] { [] }
    func setPlan(_ plan: DayPlan?, on date: Date) async throws {}
}
