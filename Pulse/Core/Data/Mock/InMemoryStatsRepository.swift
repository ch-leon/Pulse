import Foundation

@MainActor
struct InMemoryStatsRepository: StatsRepository {
    let store: MockStore
    var rollingCycles: (any RollingCycleRepository)? = nil
    var cal: Calendar = SampleData.calendar

    private func sessionsInRange(_ range: StatRange) -> [WorkoutSession] {
        // Range→date math lives in WorkoutAnalytics (BAK-231).
        guard let start = WorkoutAnalytics.windowStart(range, calendar: cal) else { return store.sessions }
        return store.sessions.filter { $0.startedAt > start }
    }

    func volumeSeries(range: StatRange) async throws -> [VolumePoint] {
        try await store.gate()
        // Anchor 3M week labels to the window start so they read "W1, W2, …".
        return WorkoutAnalytics.volumePoints(for: sessionsInRange(range), range: range,
                                             rangeStart: WorkoutAnalytics.windowStart(range, calendar: cal),
                                             calendar: cal)
    }

    func summary(range: StatRange) async throws -> StatsSummary {
        try await store.gate()
        let sessions = sessionsInRange(range)
        let durations = sessions.compactMap { s -> TimeInterval? in
            s.endedAt.map { $0.timeIntervalSince(s.startedAt) }
        }
        let avg = durations.isEmpty ? 0 : durations.reduce(0, +) / Double(durations.count)
        let prRepo = InMemoryPRRepository(store: store)
        let newPRs = try await prRepo.newPRs(in: range).count
        let streak = try await currentStreak()
        return StatsSummary(sessions: sessions.count, newPRs: newPRs,
                            averageDuration: avg, streak: streak)
    }

    func volumeByMuscle(range: StatRange) async throws -> [MuscleVolume] {
        try await store.gate()
        let muscleByExercise = Dictionary(uniqueKeysWithValues:
            store.exercises.map { ($0.id, $0.muscleGroup) })
        var totals: [String: Double] = [:]
        for session in sessionsInRange(range) {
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
        try await store.gate()
        return WorkoutAnalytics.streak(entries: store.schedule,
                                       workouts: store.allWorkouts,
                                       cycle: try await rollingCycles?.load(),
                                       sessions: store.sessions, asOf: now, calendar: cal)
    }

    func exerciseVolumeHistory(_ exerciseID: Exercise.ID, lastN: Int) async throws -> [VolumePoint] {
        try await store.gate()
        let relevant = store.sessions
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

    func e1rmSeries(exercise exerciseID: Exercise.ID, range: StatRange) async throws -> [E1RMPoint] {
        try await store.gate()
        return WorkoutAnalytics.e1rmPoints(for: exerciseID,
                                           sessions: sessionsInRange(range), calendar: cal)
    }
}
