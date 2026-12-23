import XCTest
@testable import Pulse

/// Issue #101: Log must not wait for the network.
@MainActor
final class TargetLoadingTests: XCTestCase {
    private let bench = Exercise(name: "Bench", muscleGroup: "Chest", variations: [])
    private let row = Exercise(name: "Row", muscleGroup: "Back", variations: [])

    private func model(_ history: ControlledHistory, weight: Double? = nil,
                       wait: Duration = .seconds(30)) -> ActiveWorkoutModel {
        let m = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                   historyRepo: history, sessionWriter: MockSessionWriter())
        m.targetWait = wait
        let sets = Array(repeating: SetSpec(reps: 10, rir: 1, type: .working, weight: weight), count: 3)
        m.startWorkout(Workout(name: "Upper", order: 0, exercises: [
            WorkoutExercise(exercise: bench, sets: sets), WorkoutExercise(exercise: row, sets: sets)
        ]))
        m.beginSets()
        return m
    }

    private func eventually(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    func testEverySetIsReadyAsSoonAsItAppearsOnceLoaded() async {
        let history = ControlledHistory(weights: [bench.id: 60, row.id: 45])
        let m = model(history)
        await m.prefetchTargets()
        m.jump(toExerciseIndex: 1)
        XCTAssertTrue(m.targetLoaded)
        XCTAssertEqual(m.targetHistory?.sets.first?.weight, 45)
        m.jump(toExerciseIndex: 0)
        for _ in 0..<3 {
            XCTAssertTrue(m.targetLoaded)
            XCTAssertEqual(m.targetHistory?.sets.first?.weight, 60)
            m.skipSet()
        }
        await m.prefetchTargets()
        XCTAssertEqual(history.requests, [bench.id, row.id], "each exercise is fetched once per workout")
    }

    func testAPlannedWeightCanBeLoggedBeforeHistoryArrives() {
        let m = model(ControlledHistory(stalled: true), weight: 50)
        XCTAssertFalse(m.targetLoaded)
        XCTAssertTrue(m.canLog(showing: m.seedWeight))
        XCTAssertFalse(m.canConfirmWatchTarget, "the watch still waits for the real target")
    }

    /// The plan's weight is known only once the machines are, after the set is on
    /// screen. Log must judge the weight it would record, not the one still coming.
    func testAScreenStillShowingZeroCannotLogAWeightThatJustArrived() async {
        let machines = SlowMachines()
        let m = ActiveWorkoutModel(exerciseRepo: MockSwapAlternativesRepository(),
                                   historyRepo: ControlledHistory(stalled: true),
                                   sessionWriter: MockSessionWriter(), machineRepo: machines)
        m.targetWait = .seconds(30)
        m.startWorkout(Workout(name: "Upper", order: 0, exercises: [
            WorkoutExercise(exercise: bench, sets: [SetSpec(reps: 10, rir: 1, type: .working, weight: 60)])
        ]))
        m.beginSets()
        let seeding = Task { await m.awaitSuggestion() }
        let shown = m.seedWeight
        XCTAssertEqual(shown, 0)
        await eventually { machines.isWaiting }
        machines.release()
        await eventually { m.seedWeight == 60 }
        XCTAssertFalse(m.canLog(showing: shown))
        XCTAssertTrue(m.canLog(showing: 60))
        seeding.cancel()
    }

    func testAConnectionThatHangsOnlyHoldsLogBriefly() async {
        let history = ControlledHistory(weights: [bench.id: 60], stalled: true)
        let m = model(history, wait: .milliseconds(50))
        let seeding = Task { await m.awaitSuggestion() }
        XCTAssertFalse(m.canLog(showing: m.seedWeight), "there is no weight to show yet")
        await eventually { m.canLog(showing: m.seedWeight) }
        XCTAssertTrue(m.historyUnavailable)
        XCTAssertFalse(m.canConfirmWatchTarget)

        history.release()
        await seeding.value
        XCTAssertFalse(m.historyUnavailable)
        XCTAssertEqual(m.targetHistory?.sets.first?.weight, 60)
        XCTAssertGreaterThanOrEqual(m.seedWeight, 60)
    }

    func testAFailedLoadIsRetriedForTheNextSet() async {
        let history = ControlledHistory(weights: [bench.id: 60])
        history.failing = true
        let m = model(history)
        await m.awaitSuggestion()
        XCTAssertTrue(m.historyUnavailable)
        history.failing = false
        m.skipSet()
        await m.awaitSuggestion()
        XCTAssertFalse(m.historyUnavailable)
        XCTAssertEqual(m.targetHistory?.sets.first?.weight, 60)
    }

    func testSwappingShowsTheNewExercisesHistory() async {
        let m = model(ControlledHistory(weights: [bench.id: 60, row.id: 45]))
        await m.prefetchTargets()
        m.swap(exerciseIndex: 0, to: row)
        XCTAssertEqual(m.targetHistory?.sets.first?.weight, 45)
        m.swap(exerciseIndex: 0, to: Exercise(name: "Dip", muscleGroup: "Chest", variations: []))
        XCTAssertNil(m.targetHistory)
        await m.awaitSuggestion()
        XCTAssertTrue(m.targetLoaded)
        XCTAssertNil(m.targetHistory)
    }

    func testANewWorkoutLoadsFreshHistory() async {
        let history = ControlledHistory(weights: [bench.id: 60])
        let m = model(history)
        await m.awaitSuggestion()
        history.weights[bench.id] = 65
        m.startWorkout(m.workout)
        await m.awaitSuggestion()
        XCTAssertEqual(m.targetHistory?.sets.first?.weight, 65)
    }
}

@MainActor
private final class ControlledHistory: HistoryRepository {
    var weights: [Exercise.ID: Double]
    var failing = false
    private(set) var requests: [Exercise.ID] = []
    private var stalled: Bool
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(weights: [Exercise.ID: Double] = [:], stalled: Bool = false) {
        self.weights = weights
        self.stalled = stalled
    }

    func release() {
        stalled = false
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func recentSetGroups(exerciseID: Exercise.ID) async throws -> [HistoricSetGroup] {
        requests.append(exerciseID)
        if stalled { await withCheckedContinuation { waiting.append($0) } }
        if failing { throw URLError(.notConnectedToInternet) }
        guard let weight = weights[exerciseID] else { return [] }
        return [HistoricSetGroup(id: UUID(), date: Date(timeIntervalSince1970: 1_000), sets: [
            SessionSet(exerciseID: exerciseID, order: 0, reps: 10, weight: weight, type: .working)
        ])]
    }
}

/// No machines, answered only when released.
@MainActor
private final class SlowMachines: MachineRepository {
    private var waiting: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { waiting != nil }
    func release() { waiting?.resume(); waiting = nil }
    func machines(forExercise exerciseID: Exercise.ID) async throws -> [Machine] {
        await withCheckedContinuation { waiting = $0 }
        return []
    }
    func saveMachine(_ machine: Machine) async throws -> Machine { machine }
    func prefer(_ id: Machine.ID, for exerciseID: Exercise.ID) async throws {}
    func archiveMachine(id: Machine.ID) async throws {}
}
