import Foundation
import Supabase

/// Range-scoped aggregations for the Stats tab, derived client-side from logged
/// sessions via `WorkoutAnalytics`. Mirrors `InMemoryStatsRepository`, fetching
/// the user's sessions / catalog / schedule from Supabase. No stored aggregates.
struct SupabaseStatsRepository: StatsRepository {
    let client: SupabaseClient
    private var cal: Calendar { .training }

    private func sessionsInRange(_ sessions: [WorkoutSession], _ range: StatRange) -> [WorkoutSession] {
        // Range→date math lives in WorkoutAnalytics (BAK-231).
        guard let start = WorkoutAnalytics.windowStart(range, calendar: cal) else { return sessions }
        return sessions.filter { $0.startedAt > start }
    }

    func volumeSeries(range: StatRange) async throws -> [VolumePoint] {
        WorkoutAnalytics.volumePoints(for: sessionsInRange(try await allSessions(), range),
                                      range: range, calendar: cal)
    }

    func summary(range: StatRange) async throws -> StatsSummary {
        // One shared sessions fetch feeds the range counts, the PR derivation
        // AND the streak — previously three separate full pulls of
        // sessions + session_sets, all serial (BAK-213). The catalog and schedule
        // fetches fan out alongside it.
        async let sessionsFetch = allSessions()
        async let exercisesFetch = allExercises()
        async let scheduleFetch = trainingSchedule()
        let (fetched, exercises, schedule) = try await (sessionsFetch, exercisesFetch, scheduleFetch)

        let sessions = sessionsInRange(fetched, range)
        let durations = sessions.compactMap { s -> TimeInterval? in
            s.endedAt.map { $0.timeIntervalSince(s.startedAt) }
        }
        let avg = durations.isEmpty ? 0 : durations.reduce(0, +) / Double(durations.count)
        let newPRs = SupabasePRRepository(client: client)
            .newPRs(in: range, sessions: fetched, exercises: exercises).count
        return StatsSummary(sessions: sessions.count, newPRs: newPRs,
                            averageDuration: avg,
                            streak: schedule.streak(sessions: fetched, asOf: Date(), calendar: cal))
    }

    func volumeByMuscle(range: StatRange) async throws -> [MuscleVolume] {
        let muscleByExercise = Dictionary(uniqueKeysWithValues:
            try await allExercises().map { ($0.id, $0.muscleGroup) })
        let sessions = sessionsInRange(try await allSessions(), range)
        var totals: [String: Double] = [:]
        for session in sessions {
            for set in session.sets {
                guard let muscle = muscleByExercise[set.exerciseID] else { continue }
                totals[muscle, default: 0] += WorkoutAnalytics.setVolume(set)
            }
        }
        return totals.filter { $0.value > 0 }
                     .map { MuscleVolume(muscleGroup: $0.key, volume: $0.value) }
                     .sorted { $0.volume > $1.volume }
    }

    func currentStreak(asOf now: Date) async throws -> Int {
        async let sessions = allSessions()
        async let schedule = trainingSchedule()
        return try await schedule.streak(sessions: sessions, asOf: now, calendar: cal)
    }

    /// Everything that decides which days were training days.
    private struct TrainingSchedule {
        let entries: [Date: DayPlan]
        let workouts: [Workout]
        let cycle: RollingCycle?

        func streak(sessions: [WorkoutSession], asOf now: Date, calendar: Calendar) -> Int {
            WorkoutAnalytics.streak(entries: entries, workouts: workouts, cycle: cycle,
                                    sessions: sessions, asOf: now, calendar: calendar)
        }
    }

    private func trainingSchedule() async throws -> TrainingSchedule {
        async let entries = SupabaseScheduleRepository(client: client).fullSchedule()
        async let cycle = SupabaseRollingCycleRepository(client: client).load()
        // Only the days matter here, so skip the exercises.
        async let rows: [WorkoutRow] = try await client.from("workouts").select("id,name,weekdays,order")
            .execute().value
        return try await TrainingSchedule(entries: entries, workouts: rows.map { $0.toModel() }, cycle: cycle)
    }

    func exerciseVolumeHistory(_ exerciseID: Exercise.ID, lastN: Int) async throws -> [VolumePoint] {
        let relevant = try await allSessions()
            .filter { $0.sets.contains { $0.exerciseID == exerciseID } }
            .sorted { $0.startedAt < $1.startedAt }
            .suffix(lastN)
        return relevant.map { session in
            let vol = session.sets.filter { $0.exerciseID == exerciseID }
                                  .reduce(0) { $0 + WorkoutAnalytics.setVolume($1) }
            return VolumePoint(date: session.startedAt,
                               label: WorkoutAnalytics.dayMonthLabel(for: session.startedAt, calendar: cal),
                               volume: vol)
        }
    }

    private struct SessionIDRow: Decodable { let id: UUID }

    /// Fixed-format timestamp for PostgREST `timestamptz` filters.
    private static let timestampFmt = ISO8601DateFormatter()

    func e1rmSeries(exercise exerciseID: Exercise.ID, range: StatRange) async throws -> [E1RMPoint] {
        // Both filters pushed server-side (the BAK-213 pattern shared with
        // `SupabaseSessionRepository.lastSessions`): the `!inner` embed narrows
        // to sessions containing this exercise, `gte(started_at)` applies the
        // range window — no full-history pull as logging accumulates. Then
        // hydrate just those sessions and reduce per-session best e1RM locally.
        var idQuery = client.from("sessions")
            .select("id,session_sets!inner(exercise_id)")
            .eq("session_sets.exercise_id", value: exerciseID.uuidString)
        if let start = WorkoutAnalytics.windowStart(range, calendar: cal) {
            idQuery = idQuery.gte("started_at", value: Self.timestampFmt.string(from: start))
        }
        let idRows: [SessionIDRow] = try await idQuery.execute().value
        guard !idRows.isEmpty else { return [] }
        let rows: [SessionReadRow] = try await client
            .from("sessions").select("*,session_sets(*)")
            .in("id", values: idRows.map(\.id.uuidString))
            .execute().value
        return WorkoutAnalytics.e1rmPoints(for: exerciseID,
                                           sessions: rows.map { $0.toModel() }, calendar: cal)
    }

    private func allSessions() async throws -> [WorkoutSession] {
        try await SupabaseSessionRepository(client: client).fetchSessions(limit: nil)
    }
    /// Archived rows included on purpose: every one of these uses is a *read of
    /// history* (muscle bucket for a logged set, default variation for a derived
    /// PR), and an exercise the user archived still has sets logged against it.
    /// `fetchCatalog()` here would drop that volume out of `volumeByMuscle`
    /// entirely — the same defect as resolving a name from the pick-list catalog.
    private func allExercises() async throws -> [Exercise] {
        try await SupabaseExerciseRepository(client: client).fetchAllIncludingArchived()
    }
}
