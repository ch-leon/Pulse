import Foundation

/// Everything the (pure) progression rule needs. No I/O: `last` is the comparison
/// workout the caller already picked (`ProgressionBaseline`).
struct ProgressionInput {
    /// The exercise's planned working sets, in order.
    let targets: [SetSpec]
    /// Which of `targets` the suggestion is for.
    let slot: Int
    /// The comparison workout's working sets for this setup, in the order performed.
    let last: [SessionSet]
    let autoProgress: Bool
    /// Working sets already logged today on this setup, by position in `targets`.
    var today: [Int: SessionSet] = [:]
    /// Days since the exercise was last trained on this setup. `nil` = unknown.
    var daysSince: Int? = nil
    /// Decides the next selectable weight when it has a saved stack.
    var machine: Machine? = nil
    /// Sets the size of a step (2.5 kg or 5 lb). Weights stay canonical kg.
    var unit: Units = .kg
}

/// A suggested load to pre-seed the steppers, with a short human rationale.
struct ProgressionSuggestion: Equatable {
    let weight: Double
    let reps: Int
    let rationale: String
}

/// Suggest a weight and reps for one working set, judging the exercise's sets together:
/// - The weight goes up one step only when every set reached its reps, without being
///   2 or more reps in reserve harder than planned.
/// - Otherwise it holds, aiming for one more rep than last time on each set.
/// - Sets skipped last time don't count against the lifter once two were done.
/// - After a long break the last weight is repeated.
/// - A weight the lifter changes today carries on to the sets that follow.
///
/// Effort is optional: a set logged without it is judged on reps alone.
func suggestProgression(_ input: ProgressionInput) -> ProgressionSuggestion? {
    ProgressionRule(input: input).suggestion
}

private struct ProgressionRule {
    static let longBreakDays = 21
    /// Lifters misjudge reps in reserve by about one, so one harder than planned is fine.
    static let effortTolerance = 1
    static let tolerance = 0.01

    let input: ProgressionInput

    var suggestion: ProgressionSuggestion? {
        guard input.targets.indices.contains(input.slot), !input.last.isEmpty else { return nil }
        guard input.autoProgress else {
            let set = input.last.indices.contains(input.slot) ? input.last[input.slot] : heaviest(input.last)
            return ProgressionSuggestion(weight: selectable(set.weight), reps: set.reps,
                                         rationale: "Repeat last session")
        }
        guard let planned = fromLastTime(slot: input.slot) else { return nil }
        return followingToday(planned) ?? planned
    }

    // MARK: last time

    /// `nil` when nothing like this set was done, such as a skipped back-off set.
    private func fromLastTime(slot: Int) -> ProgressionSuggestion? {
        let goal = input.targets[slot].reps
        guard let base = workingWeight(slot: slot) else { return nil }
        let previous = input.last.indices.contains(slot) ? input.last[slot] : nil

        func hold(reps: Int, _ rationale: String) -> ProgressionSuggestion {
            ProgressionSuggestion(weight: selectable(base), reps: reps, rationale: rationale)
        }
        /// One more rep than last time, up to the goal. A set done lighter than the
        /// working weight has to match its reps at that weight first.
        let nextRep = previous.map { min(goal, isLight(slot: slot) ? $0.reps : $0.reps + 1) } ?? goal

        if let days = input.daysSince, days >= Self.longBreakDays {
            return hold(reps: previous.map { min(goal, $0.reps) } ?? goal,
                        "\(days / 7) weeks since last time → same weight")
        }
        if base == 0, input.machine?.stack.isEmpty ?? true {
            return tooHard ? hold(reps: previous?.reps ?? goal, "Harder than planned last time → same reps")
                : hold(reps: previous.map { $0.reps + 1 } ?? goal, "Bodyweight → one more rep")
        }
        if judged.count < min(2, input.targets.count) {
            return hold(reps: nextRep, "Only \(judged.count) set last time → same weight")
        }
        let short = judged.filter { input.last[$0].reps < input.targets[$0].reps || isLight(slot: $0) }.count
        if short > 0 {
            return hold(reps: nextRep, "\(short) \(short == 1 ? "set" : "sets") short last time → same weight")
        }
        if tooHard { return hold(reps: goal, "Harder than planned last time → same weight") }

        let step = input.unit.stepKg
        let next = input.machine?.adjacent(to: base, increasing: true, fallback: step) ?? base + step
        guard next > base + Self.tolerance else {
            return hold(reps: previous.map { $0.reps + 1 } ?? goal, "Heaviest setting → one more rep")
        }
        let change = input.machine?.stack.isEmpty == false ? "next setting"
            : "+\(WeightFormat.weight(step, unit: input.unit))"
        return ProgressionSuggestion(weight: next, reps: goal, rationale: "Hit all reps last time → \(change)")
    }

    /// Planned sets that were done last time.
    private var judged: Range<Int> { 0..<min(input.targets.count, input.last.count) }

    private var tooHard: Bool {
        judged.contains { slot in
            input.last[slot].rir.map { $0 < input.targets[slot].rir - Self.effortTolerance } ?? false
        }
    }

    /// Planned alike: the same reps and the same planned weight, if any.
    private func isAlike(_ a: Int, _ b: Int) -> Bool {
        input.targets[a].reps == input.targets[b].reps && input.targets[a].weight == input.targets[b].weight
    }

    /// The weight a set is held to. Sets planned alike share the heaviest weight used so
    /// far, so dropping the weight part-way isn't a hit, while working up (50, 60, 70), a
    /// pyramid or planned back-off sets keep each set's own weight.
    private func workingWeight(slot: Int) -> Double? {
        let alike = judged.filter { isAlike($0, slot) }
        let earlier = input.last.indices.contains(slot) ? alike.filter { $0 <= slot } : alike
        return earlier.map { input.last[$0].weight }.max()
    }

    private func isLight(slot: Int) -> Bool {
        workingWeight(slot: slot).map { input.last[slot].weight < $0 - Self.tolerance } ?? false
    }

    private func heaviest(_ sets: [SessionSet]) -> SessionSet {
        sets.max { $0.weight < $1.weight } ?? sets[0]
    }

    private func selectable(_ weight: Double) -> Double { input.machine?.selectable(weight) ?? weight }

    // MARK: today

    /// The lifter chose another weight for the previous set, so carry it on. When this
    /// set was due to step up anyway (50, then 60), only a change bigger than that step
    /// counts, so starting a little lighter doesn't stop the lifter working up.
    private func followingToday(_ planned: ProgressionSuggestion) -> ProgressionSuggestion? {
        let goal = input.targets[input.slot].reps
        guard let previous = input.today.keys.filter({ $0 < input.slot }).max(),
              let set = input.today[previous], set.reps > 0, isAlike(previous, input.slot),
              let expected = fromLastTime(slot: previous)?.weight else { return nil }
        guard abs(set.weight - expected) > abs(planned.weight - expected) + Self.tolerance else { return nil }
        return ProgressionSuggestion(weight: selectable(set.weight), reps: min(goal, set.reps),
                                     rationale: "Same weight as your last set")
    }
}
