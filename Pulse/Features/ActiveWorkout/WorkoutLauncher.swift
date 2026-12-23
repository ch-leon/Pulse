import Foundation
import Observation

/// The one way to start a workout. Starting replaces both the running session
/// and its recovery copy on disk, so every entry point (Today, Library, Plan,
/// Repeat, the widget link) goes through here and can't lose logged sets.
@MainActor
@Observable
final class WorkoutLauncher {
    /// A start waiting for the lifter to decide about an unfinished workout.
    struct PendingStart {
        let workout: Workout
        let unfinished: ActiveSessionSnapshot
    }

    private(set) var pendingStart: PendingStart?

    private let session: ActiveWorkoutModel
    private let store: ActiveSessionPersisting

    init(session: ActiveWorkoutModel, store: ActiveSessionPersisting) {
        self.session = session
        self.store = store
    }

    func start(_ workout: Workout) {
        // The shell already shows a running workout, so there is nothing to do.
        guard !(session.isActive && session.belongsToCurrentAccount) else { return }
        if let unfinished = store.load(), needsDecision(unfinished) {
            pendingStart = PendingStart(workout: workout, unfinished: unfinished)
        } else {
            session.startWorkout(workout)
        }
    }

    func resumeUnfinished(_ pending: PendingStart) {
        pendingStart = nil
        session.restore(from: pending.unfinished)
    }

    func discardUnfinished(_ pending: PendingStart) {
        pendingStart = nil
        session.startWorkout(pending.workout)
    }

    func cancel() { pendingStart = nil }

    /// Only logged work is worth a question. An unverified legacy receipt is
    /// exempt: the store sets it aside by itself when a new session is saved,
    /// and resuming it could record the workout twice.
    private func needsDecision(_ saved: ActiveSessionSnapshot) -> Bool {
        guard store.owns(saved), saved.legacyReceiptAnchor == nil else { return false }
        return !saved.loggedSets.isEmpty || saved.finishingSession != nil
    }
}
