import Foundation

/// Workouts (routines). `fetchWorkout(id:)` returns the hydrated graph
/// (exercises → embedded Exercise + chosen variation → ordered SetSpecs).
protocol WorkoutRepository {
    func fetchWorkouts() async throws -> [Workout]
    func fetchWorkout(id: Workout.ID) async throws -> Workout?
    func todaysWorkout(on date: Date) async throws -> Workout?
    /// Saves the whole workout. A new one joins the active program; an existing one
    /// stays in the program it is already in.
    func saveWorkout(_ workout: Workout) async throws -> Workout
    /// Saves one setting and leaves the rest of the workout alone, exercises included.
    /// Throws if the workout no longer exists.
    func saveSetting(_ setting: WorkoutSetting, for id: Workout.ID) async throws
    func deleteWorkout(id: Workout.ID) async throws
}
