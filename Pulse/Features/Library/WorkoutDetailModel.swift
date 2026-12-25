import Foundation
import Observation

/// One exercise row on the Workout Detail screen.
struct WorkoutDetailRow: Identifiable, Equatable {
    let id: UUID            // WorkoutExercise.id
    let exerciseName: String
    let variationName: String
    let setSummary: String  // e.g. "4 sets · 12·10·8·6"
    let tempo: String?      // we.tempo?.display, e.g. "3·1·1·0"; nil when unset
}

/// Read-only detail for a saved workout, with a Start action that hands the
/// hydrated workout to the active session via `onStart`.
@MainActor
@Observable
final class WorkoutDetailModel {
    let title: String
    private(set) var loadState: LibraryLoadState = .loading
    private(set) var rows: [WorkoutDetailRow] = []
    private(set) var workout: Workout?

    let workoutID: Workout.ID
    private let workoutRepo: any WorkoutRepository
    private let onStart: (Workout) -> Void

    init(workoutID: UUID,
         title: String,
         workoutRepo: any WorkoutRepository,
         onStart: @escaping (Workout) -> Void) {
        self.workoutID = workoutID
        self.title = title
        self.workoutRepo = workoutRepo
        self.onStart = onStart
    }

    /// How often the editor was opened, and how often it had been when the copy held here
    /// was asked for. If they differ, that copy may be old.
    private var editorVisits = 0
    private var loadedVisits = 0
    /// Loads can overlap, and only the newest one counts.
    private var loads = 0
    /// Changes made in the settings sheet before the workout had loaded. The copy on its
    /// way may not have them yet.
    private var earlyChanges: [WorkoutSetting] = []

    /// Start is available only once the workout has loaded with ≥1 exercise.
    var canStart: Bool { loadedVisits == editorVisits && workout?.exercises.isEmpty == false }

    func load() async {
        loadState = .loading
        let visits = editorVisits
        loads += 1
        let load = loads
        do {
            let fetched = try await workoutRepo.fetchWorkout(id: workoutID)
            guard load == loads else { return }
            guard var w = fetched else {
                workout = nil; rows = []; loadState = .error; return
            }
            earlyChanges.forEach { w.apply($0) }
            earlyChanges = []
            loadedVisits = visits
            workout = w
            rows = w.exercises.map(Self.row)
            loadState = .loaded
        } catch {
            guard load == loads else { return }
            workout = nil; rows = []; loadState = .error
        }
    }

    /// Takes in a change made in the settings sheet, which stores it itself, so a workout
    /// started straight away uses it.
    func apply(_ setting: WorkoutSetting) {
        workout?.apply(setting)
        if loadState != .loaded { earlyChanges.append(setting) }
    }

    /// Start waits for the workout to load again after the editor has been open.
    func editorOpened() {
        editorVisits += 1
        earlyChanges = []   // the editor's own settings sheet can change them again
    }

    func start() {
        guard let workout, canStart else { return }
        onStart(workout)
    }

    /// Project a `WorkoutExercise` into a display row. Variation name resolves
    /// from the chosen variation (or the exercise default); the set summary is
    /// the rep ladder joined by "·".
    static func row(_ we: WorkoutExercise) -> WorkoutDetailRow {
        let variation = we.exercise.variations.first {
            $0.id == (we.variationID ?? we.exercise.defaultVariationID)
        }
        let reps = we.sets.map { String($0.reps) }.joined(separator: "·")
        let n = we.sets.count
        let summary = "\(n) set\(n == 1 ? "" : "s")\(reps.isEmpty ? "" : " · \(reps)")"
        return WorkoutDetailRow(
            id: we.id,
            exerciseName: we.exercise.name,
            variationName: variation?.name ?? "",
            setSummary: summary,
            tempo: we.tempo?.display)
    }
}
