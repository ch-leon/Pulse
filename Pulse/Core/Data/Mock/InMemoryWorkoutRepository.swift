import Foundation

@MainActor
struct InMemoryWorkoutRepository: WorkoutRepository {
    let store: MockStore

    func fetchWorkouts() async throws -> [Workout] {
        try await store.gate(); return store.allWorkouts
    }
    func fetchWorkout(id: Workout.ID) async throws -> Workout? {
        try await store.gate(); return store.allWorkouts.first { $0.id == id }
    }
    func todaysWorkout(on date: Date) async throws -> Workout? {
        try await store.gate()
        let greg = SampleData.calendar.component(.weekday, from: date) // 1=Sun…7=Sat
        let appWeekday = ((greg + 5) % 7) + 1                          // Mon→1 … Sun→7
        return store.allWorkouts.first { $0.weekdays.contains(appWeekday) }
    }
    func saveWorkout(_ workout: Workout) async throws -> Workout {
        try await store.gate()
        if let (pi, wi) = place(of: workout.id) {
            store.programs[pi].workouts[wi] = workout
        } else {
            if store.programs.isEmpty { store.programs.append(.starter()) }
            store.programs[store.programs.firstIndex { $0.isActive } ?? 0].workouts.append(workout)
        }
        return workout
    }
    func saveSetting(_ setting: WorkoutSetting, for id: Workout.ID) async throws {
        try await store.gate()
        guard let (pi, wi) = place(of: id) else { throw RepositoryError.notFound }
        switch setting {
        case .weekdays(let days): store.programs[pi].workouts[wi].weekdays = days
        case .targets(let targets): store.programs[pi].workouts[wi].targets = targets
        case .restSeconds(let seconds): store.programs[pi].workouts[wi].restSeconds = seconds
        case .notes(let notes): store.programs[pi].workouts[wi].notes = notes
        }
    }
    private func place(of id: Workout.ID) -> (program: Int, workout: Int)? {
        for (pi, program) in store.programs.enumerated() {
            if let wi = program.workouts.firstIndex(where: { $0.id == id }) { return (pi, wi) }
        }
        return nil
    }
    func deleteWorkout(id: Workout.ID) async throws {
        try await store.gate()
        for pi in store.programs.indices {
            store.programs[pi].workouts.removeAll { $0.id == id }
        }
    }
}
