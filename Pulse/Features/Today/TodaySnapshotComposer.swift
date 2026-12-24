import Foundation

/// Composes a `TodaySnapshot` from the shared repositories (BAK-24), so the Today
/// screen reads the same single mock/live world as the rest of the app instead of
/// a parallel `TodayRepository` stopgap. Pure and `now`-parameterised: all
/// date-relative output derives from the injected `now`, which keeps it testable.
@MainActor
struct TodaySnapshotComposer {
    let programs: any ProgramRepository
    let workouts: any WorkoutRepository
    let stats: any StatsRepository
    let schedule: any ScheduleRepository
    let sessions: any SessionRepository
    let user: any UserRepository

    /// The single shared Monday-first calendar, so `schedule.plan(for:)` lookups
    /// land on the same `startOfDay` keys the repositories key their data by
    /// (avoids day-boundary drift between independent calendar copies).
    var calendar: Calendar = .training
    var rollingCycles: (any RollingCycleRepository)?
    var bufferedSessions: () -> [WorkoutSession] = { [] }

    func compose(now: Date) async throws -> TodaySnapshot {
        let profile = try await user.currentProfile()
        // Pass `now` so the streak is computed against the same reference day as
        // the rest of the snapshot (consistent under the pinned mock/test clock).
        let streak = try await stats.currentStreak(asOf: now)

        // Full history (limit: nil): the Yesterday recap's PR count needs every
        // prior best — a true PR can pre-date the last 30 sessions — and the hero's
        // "day N" counter must not silently cap at a fetch limit.
        let synced = try await sessions.fetchSessions(limit: nil)
        let history = WorkoutSession.mergingBuffered(bufferedSessions(), into: synced)
        let cycle = try await rollingCycles?.load()
        let completed = history.filter { $0.endedAt != nil }
            .sorted { $0.startedAt > $1.startedAt }

        // If a cycle is active, its queue depends on the full list. A failed read
        // must not be mistaken for all the selected workouts having been deleted.
        let loaded: [Workout]?
        if cycle != nil { loaded = try await workouts.fetchWorkouts() }
        else { loaded = try? await workouts.fetchWorkouts() }
        let allWorkouts = loaded ?? []
        let workoutName = Dictionary(allWorkouts.map { ($0.id, $0.name) },
                                     uniquingKeysWith: { first, _ in first })

        let entry = try await schedule.plan(for: calendar.startOfDay(for: now))
        let plan = ScheduleResolver.plan(for: now, entry: entry, workouts: allWorkouts,
                                         calendar: calendar, cycle: cycle, sessions: history, today: now)
        let card = try await composeCard(plan: plan, profile: profile,
                                         completedCount: completed.count,
                                         allWorkouts: allWorkouts)
        var weekEntries: [Date: DayPlan] = [:]
        for day in weekDays(containing: now) { weekEntries[day] = try await schedule.plan(for: day) }
        let week = composeWeek(now: now, entries: weekEntries, workoutName: workoutName,
                               sessions: history, allWorkouts: allWorkouts, cycle: cycle)
        let yesterday = composeRecap(completed.first, all: history,
                                     workoutName: workoutName)

        return TodaySnapshot(
            dateEyebrow: eyebrow(now),
            greetingName: firstName(profile.displayName),
            streak: streak,
            today: card,
            week: week,
            yesterday: yesterday, availableWorkouts: allWorkouts, cycle: cycle,
            planExplanation: explanation(for: plan, entry: entry, cycle: cycle,
                                         workouts: allWorkouts, history: history, now: now),
            doneToday: { if case .done? = plan { return true }; return false }(),
            dayKey: calendar.dayKey(for: now),
            // Without the workouts, every later day would look like a rest day.
            upcoming: loaded == nil ? [] : await composeUpcoming(
                after: now, plan: plan, streak: streak, profile: profile,
                completedCount: completed.count, workoutName: workoutName,
                sessions: history, allWorkouts: allWorkouts, cycle: cycle))
    }

    // MARK: - The days after today

    /// The next six days, each as Today would show it if nothing more is logged: a
    /// rolling cycle keeps its next workout in place, and a planned workout left
    /// undone ends the streak. Only the widget needs these, so failing to load the
    /// plans leaves them out instead of failing Today.
    private func composeUpcoming(after now: Date, plan: DayPlan?, streak: Int, profile: UserProfile,
                                 completedCount: Int, workoutName: [UUID: String],
                                 sessions: [WorkoutSession], allWorkouts: [Workout],
                                 cycle: RollingCycle?) async -> [UpcomingDay] {
        let days = (1...6).map { day($0, after: now) }
        guard let last = days.last else { return [] }
        // Later days can fall in next week, whose strip needs its own plans.
        let needed = Array(Set(weekDays(containing: now) + weekDays(containing: last))).sorted()
        guard let entries = try? await schedule.plans(on: needed) else { return [] }
        let trainedToday = sessions.contains {
            $0.endedAt != nil && !$0.sets.isEmpty && calendar.isDate($0.startedAt, inSameDayAs: now)
        }
        var streak = streak
        var previous = trainedToday ? nil : plan
        return days.map { day in
            if case .workout? = previous { streak = 0 }
            let plan = ScheduleResolver.plan(for: day, entry: entries[day], workouts: allWorkouts,
                                             calendar: calendar, cycle: cycle, sessions: sessions, today: day)
            previous = plan
            var card: TodayWorkoutCard?
            if case let .workout(id)? = plan, let workout = allWorkouts.first(where: { $0.id == id }) {
                // The widget shows the day number but not the week, which needs the program.
                card = self.card(for: workout, profile: profile, completedCount: completedCount, perWeek: 1)
            }
            return UpcomingDay(
                dayKey: calendar.dayKey(for: day), card: card,
                week: composeWeek(now: day, entries: entries, workoutName: workoutName, sessions: sessions,
                                  allWorkouts: allWorkouts, cycle: cycle),
                streak: streak)
        }
    }

    // MARK: - Hero card

    private func explanation(for plan: DayPlan?, entry: DayPlan?, cycle: RollingCycle?,
                             workouts: [Workout], history: [WorkoutSession], now: Date) -> String? {
        guard let cycle else { return nil }
        let nextID = cycle.next(workouts: workouts, sessions: history, through: now)
        let nextName = workouts.first { $0.id == nextID }?.name
        switch (entry, plan) {
        case (_, .done?): return nextName.map { $0 + " is next in your cycle." }
        case (.some, _): return "Your dated plan takes priority today."
        case (nil, .workout?): return "Next in your rolling cycle. Missed days keep this workout in place."
        case (nil, .rest?): return nextName.map { "Preferred rest day. " + $0 + " is next in your cycle." }
        case (nil, nil): return "Select an available workout in your cycle settings."
        }
    }

    private func composeCard(plan: DayPlan?, profile: UserProfile,
                             completedCount: Int,
                             allWorkouts: [Workout]) async throws -> TodayWorkoutCard? {
        guard case let .workout(id)? = plan else { return nil }
        // Prefer the already-loaded list; fall back to a single fetch (rare: a workout
        // was created after fetchWorkouts ran in compose).
        let workout: Workout
        if let found = allWorkouts.first(where: { $0.id == id }) {
            workout = found
        } else if let fetched = try await workouts.fetchWorkout(id: id) {
            workout = fetched
        } else { return nil }
        // Week/day are derived from how many sessions are already logged: the next
        // workout is "day N+1", and weeks advance every `workouts-per-week`.
        // Shared with SessionDetailModel's receipt line (BAK-218).
        let perWeek = max(1, (try await programs.activeProgram())?.workouts.count ?? 1)
        return card(for: workout, profile: profile, completedCount: completedCount, perWeek: perWeek)
    }

    private func card(for workout: Workout, profile: UserProfile,
                      completedCount: Int, perWeek: Int) -> TodayWorkoutCard {
        let (week, day) = ProgramWeekDay.weekAndDay(sessionOrdinal: completedCount + 1,
                                                    perWeek: perWeek)
        return TodayWorkoutCard(
            workoutID: workout.id,
            programLabel: profile.programLabel,
            week: week, day: day,
            name: workout.name,
            exerciseCount: workout.exercises.count,
            // No stored duration on the model yet; a simple per-exercise heuristic.
            estimatedMinutes: max(1, workout.exercises.count) * 9)
    }

    // MARK: - Week strip (always exactly 7 cells, Mon–Sun)

    /// The start of each day in the week holding `date`, Monday first.
    private func weekDays(containing date: Date) -> [Date] {
        let weekday = calendar.component(.weekday, from: date)    // 1=Sun…7=Sat
        let offsetFromMonday = (weekday + 5) % 7                  // Mon→0 … Sun→6
        return (0..<7).map { day($0 - offsetFromMonday, after: date) }
    }

    private func day(_ offset: Int, after date: Date) -> Date {
        let start = calendar.startOfDay(for: date)
        return calendar.startOfDay(for: calendar.date(byAdding: .day, value: offset, to: start)!)
    }

    private func composeWeek(now: Date, entries: [Date: DayPlan], workoutName: [UUID: String],
                             sessions: [WorkoutSession],
                             allWorkouts: [Workout], cycle: RollingCycle?) -> [WeekDayCell] {
        let letters = ["M", "T", "W", "T", "F", "S", "S"]
        let sessionByID = Dictionary(sessions.map { ($0.id, $0) },
                                     uniquingKeysWith: { first, _ in first })

        var cells: [WeekDayCell] = []
        for (i, day) in weekDays(containing: now).enumerated() {
            let state: WeekDayCell.State
            let label: String
            // Resolve through ScheduleResolver so recurring weekdays fill the strip
            // even when no explicit plan_entry exists in the schedule store.
            switch ScheduleResolver.plan(for: day,
                                         entry: entries[day],
                                         workouts: allWorkouts, calendar: calendar,
                                         cycle: cycle, sessions: sessions, today: now) {
            case .done(let sessionID)?:
                state = .done
                label = sessionByID[sessionID]
                    .flatMap { Self.displayName(of: $0, workoutName: workoutName) } ?? "Done"
            case .workout(let id)?:
                state = calendar.isDate(day, inSameDayAs: now) ? .today : .plan
                label = workoutName[id] ?? "Workout"
            case .rest?:
                state = .rest
                label = "Rest"
            case nil:
                state = .rest
                label = cycle == nil ? "Rest" : "Open"
            }
            cells.append(WeekDayCell(index: i, dayLetter: letters[i],
                                     label: label, state: state))
        }
        return cells
    }

    // MARK: - Yesterday recap

    private func composeRecap(_ session: WorkoutSession?, all: [WorkoutSession],
                              workoutName: [UUID: String]) -> SessionRecap? {
        guard let session else { return nil }
        let minutes = session.endedAt.map {
            max(0, Int(($0.timeIntervalSince(session.startedAt) / 60).rounded()))
        } ?? 0
        return SessionRecap(
            sessionID: session.id,
            name: Self.displayName(of: session, workoutName: workoutName) ?? "Workout",
            minutes: minutes,
            volumeKg: WorkoutAnalytics.sessionVolume(session),
            prCount: SessionPRs.count(in: session, allSessions: all))
    }

    /// The session's display name: the stored `workoutName` snapshot wins (it
    /// survives template deletion/rename — BAK-211), then a live template
    /// lookup; `nil` when neither resolves so callers pick their own fallback.
    private static func displayName(of session: WorkoutSession,
                                    workoutName: [UUID: String]) -> String? {
        session.workoutName ?? session.workoutID.flatMap { workoutName[$0] }
    }

    // MARK: - Formatting

    /// "WED · MAY 28" — fixed `en_US_POSIX` locale so eyebrows read identically
    /// regardless of device language (they are stylistic tokens, not prose).
    private func eyebrow(_ now: Date) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone   // the same day as the plan below it
        f.dateFormat = "EEE · MMM d"
        return f.string(from: now).uppercased()
    }

    private func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }
}
