import Foundation

/// The earlier workout a suggestion is judged against.
struct ProgressionBaseline: Equatable {
    let group: HistoricSetGroup
    let daysSinceTrained: Int
    /// Says why the comparison isn't like for like. `nil` when it is, or can't be told.
    let note: String?

    /// How far back the same workout is preferred over a more recent, different one.
    static let lookbackDays = 28
    /// Sets logged before the exercise can differ by this much, about one exercise,
    /// and still count as a similar point in the workout.
    static let positionTolerance = 4

    /// Prefer the last time this same workout was done with the exercise at a similar
    /// point, so a heavy day isn't compared with a light one, or a fresh lift with a
    /// tired one. With no such workout, use the most recent time.
    ///
    /// - Parameters:
    ///   - groups: earlier workouts' sets on one setup, newest first (`WorkoutSetup.matching`).
    ///   - position: sets logged today before the exercise.
    static func choose(from groups: [HistoricSetGroup], workoutID: Workout.ID, position: Int,
                       now: Date, calendar: Calendar = .training) -> ProgressionBaseline? {
        guard let newest = groups.first else { return nil }
        func days(since date: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                    to: calendar.startOfDay(for: now)).day ?? 0
        }
        func shift(_ group: HistoricSetGroup) -> Int { (group.sets.map(\.order).min() ?? position) - position }

        let alike = groups.first {
            $0.workoutID == workoutID && days(since: $0.date) <= lookbackDays && abs(shift($0)) <= positionTolerance
        }
        let group = alike ?? newest
        let note: String?
        if alike != nil || group.workoutID == nil {
            note = nil
        } else if group.workoutID != workoutID {
            note = "From \(group.workoutName ?? "another workout")"
        } else if abs(shift(group)) > positionTolerance {
            note = shift(group) > 0 ? "Done later in the workout" : "Done earlier in the workout"
        } else {
            note = nil
        }
        return ProgressionBaseline(group: group, daysSinceTrained: days(since: newest.date), note: note)
    }
}
