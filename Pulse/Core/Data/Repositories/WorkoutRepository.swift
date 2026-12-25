import Foundation

/// Workouts (routines). `fetchWorkout(id:)` returns the hydrated graph
/// (exercises → embedded Exercise + chosen variation → ordered SetSpecs).
protocol WorkoutRepository {
    func fetchWorkouts() async throws -> [Workout]
    func fetchWorkout(id: Workout.ID) async throws -> Workout?
    func todaysWorkout(on date: Date) async throws -> Workout?
    /// Saves a workout's name, targets and exercises. A new workout is saved whole and
    /// joins the active program. An existing one keeps its program, order, days, rest
    /// and notes; `saveSetting` changes those.
    func saveWorkout(_ workout: Workout) async throws -> Workout
    /// Saves one setting and leaves the rest of the workout alone, exercises included.
    /// Throws if the workout no longer exists.
    func saveSetting(_ setting: WorkoutSetting, for id: Workout.ID) async throws
    func deleteWorkout(id: Workout.ID) async throws
}
