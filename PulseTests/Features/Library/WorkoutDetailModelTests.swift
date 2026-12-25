import XCTest
@testable import Pulse

@MainActor
final class WorkoutDetailModelTests: XCTestCase {

    private func legExtension(reps: [Int]) -> WorkoutExercise {
        let v = Variation(name: "Machine", equipment: "Machine")
        let ex = Exercise(name: "Leg Extension", muscleGroup: "Legs",
                          variations: [v], defaultVariationID: v.id)
        let sets = reps.map { SetSpec(reps: $0, rir: 1, type: .working) }
        return WorkoutExercise(exercise: ex, variationID: v.id, supersetGroup: nil, sets: sets)
    }

    private func workout(_ exercises: [WorkoutExercise]) -> Workout {
        Workout(name: "Legs B", order: 0, exercises: exercises)
    }

    func testLoadBuildsRowsFromWorkout() async {
        let w = workout([legExtension(reps: [12, 10, 8, 6])])
        let repo = FakeWorkoutRepository(workouts: [w])
        let model = WorkoutDetailModel(workoutID: w.id, title: "Legs B",
                                       workoutRepo: repo,                                       onStart: { _ in })
        await model.load()
        XCTAssertEqual(model.loadState, .loaded)
        XCTAssertEqual(model.rows.count, 1)
        XCTAssertEqual(model.rows[0].exerciseName, "Leg Extension")
        XCTAssertEqual(model.rows[0].variationName, "Machine")
        XCTAssertEqual(model.rows[0].setSummary, "4 sets · 12·10·8·6")
        XCTAssertTrue(model.canStart)
    }

    func testStartInvokesCallbackWithWorkout() async {
        let w = workout([legExtension(reps: [10])])
        let repo = FakeWorkoutRepository(workouts: [w])
        var started: Workout?
        let model = WorkoutDetailModel(workoutID: w.id, title: "Legs B",
                                       workoutRepo: repo,                                       onStart: { started = $0 })
        await model.load()
        model.start()
        XCTAssertEqual(started?.id, w.id)
    }

    // Issue #110: started straight after closing the settings sheet.
    func testStartUsesASettingChangedAMomentAgo() async {
        let w = workout([legExtension(reps: [10])])
        var started: Workout?
        let model = WorkoutDetailModel(workoutID: w.id, title: "Legs B",
                                       workoutRepo: FakeWorkoutRepository(workouts: [w]),
                                       onStart: { started = $0 })
        await model.load()
        model.apply(.restSeconds(150))
        model.apply(.notes("Belt on"))
        model.start()
        XCTAssertEqual(started?.restSeconds, 150)
        XCTAssertEqual(started?.notes, "Belt on")
        XCTAssertEqual(started?.exercises, w.exercises)
    }

    private func paused(_ w: Workout, onStart: @escaping (Workout) -> Void = { _ in })
        -> (WorkoutDetailModel, PausedWorkouts) {
        let repo = PausedWorkouts(workout: w)
        return (WorkoutDetailModel(workoutID: w.id, title: "Legs B", workoutRepo: repo, onStart: onStart), repo)
    }

    // The copy that was on its way can be older than a change made in the meantime.
    func testASettingChangedWhileLoadingIsKept() async {
        var started: Workout?
        let (model, repo) = paused(workout([legExtension(reps: [10])])) { started = $0 }
        repo.isPaused = true
        let load = Task { await model.load() }
        while repo.waiting == nil { await Task.yield() }
        model.apply(.restSeconds(150))
        repo.waiting?.resume()
        await load.value
        model.start()
        XCTAssertEqual(started?.restSeconds, 150)

        repo.isPaused = false
        await model.load()   // the next load has it, or something newer
        XCTAssertNil(model.workout?.restSeconds)
    }

    // A load that began before the editor opened can still bring the old exercises.
    func testALoadFromBeforeTheEditorOpenedDoesNotCount() async {
        let (model, repo) = paused(workout([legExtension(reps: [10])]))
        repo.isPaused = true
        let early = Task { await model.load() }
        while repo.waiting == nil { await Task.yield() }
        model.editorOpened()
        repo.waiting?.resume()
        await early.value
        XCTAssertFalse(model.canStart)
        repo.isPaused = false
        await model.load()
        XCTAssertTrue(model.canStart)
    }

    // Closing the settings sheet can start a second load while the first is still running.
    func testASlowReplyDoesNotReplaceANewerOne() async {
        for editing in [false, true] {
            let (model, repo) = paused(workout([legExtension(reps: [10])]))
            repo.isPaused = true
            let slow = Task { await model.load() }
            while repo.waiting == nil { await Task.yield() }
            let oldReply = repo.waiting
            if editing { model.editorOpened() }
            repo.isPaused = false
            repo.workout.restSeconds = 150
            await model.load()
            repo.workout.restSeconds = 60   // what the slow one brings
            oldReply?.resume()
            await slow.value
            XCTAssertEqual(model.workout?.restSeconds, 150)
            XCTAssertTrue(model.canStart)
        }
    }

    // Opening the editor cancels a load that is still running, and the editor has its own
    // settings sheet.
    func testASettingChangedAgainInTheEditorWins() async {
        let (model, repo) = paused(workout([legExtension(reps: [10])]))
        repo.isPaused = true
        let early = Task { await model.load() }
        while repo.waiting == nil { await Task.yield() }
        model.apply(.restSeconds(60))
        model.editorOpened()
        repo.waiting?.resume(throwing: URLError(.cancelled))
        await early.value

        repo.isPaused = false
        repo.workout.restSeconds = 150
        await model.load()
        XCTAssertEqual(model.workout?.restSeconds, 150)
    }

    // After an edit the copy held here is the old one. Coming back from another tab isn't
    // an edit, so a slow connection doesn't hold Start up then.
    func testStartWaitsForAFreshCopyOnlyAfterEditing() async {
        var started = 0
        let (model, repo) = paused(workout([legExtension(reps: [10])])) { _ in started += 1 }
        await model.load()
        repo.isPaused = true
        for edited in [false, true] {
            if edited { model.editorOpened() }
            repo.waiting = nil
            let reload = Task { await model.load() }
            while repo.waiting == nil { await Task.yield() }
            XCTAssertEqual(model.canStart, !edited)
            model.start()
            XCTAssertEqual(started, 1, "only the first time")
            repo.waiting?.resume()
            await reload.value
            XCTAssertTrue(model.canStart)
        }
    }

    func testEmptyWorkoutDisablesStart() async {
        let w = workout([])
        let repo = FakeWorkoutRepository(workouts: [w])
        var started: Workout?
        let model = WorkoutDetailModel(workoutID: w.id, title: "Empty",
                                       workoutRepo: repo,                                       onStart: { started = $0 })
        await model.load()
        XCTAssertFalse(model.canStart)
        model.start()
        XCTAssertNil(started, "start() must be a no-op when there are no exercises")
    }

    func testMissingWorkoutIsError() async {
        let repo = FakeWorkoutRepository(workouts: [])
        let model = WorkoutDetailModel(workoutID: UUID(), title: "Gone",
                                       workoutRepo: repo,                                       onStart: { _ in })
        await model.load()
        XCTAssertEqual(model.loadState, .error)
        XCTAssertFalse(model.canStart)
    }

    func testRowExposesTempoWhenSet() {
        let v = Variation(name: "Barbell", equipment: nil)
        let ex = Exercise(name: "Bench Press", muscleGroup: "Chest",
                          variations: [v], defaultVariationID: v.id)
        let we = WorkoutExercise(exercise: ex, variationID: v.id, supersetGroup: nil,
                                 tempo: Tempo(eccentric: 3, pauseBottom: 1, concentric: 1, pauseTop: 0),
                                 sets: [SetSpec(reps: 8, rir: 2, type: .working)])
        XCTAssertEqual(WorkoutDetailModel.row(we).tempo, "3·1·1·0")
    }

    func testRowTempoNilWhenUnset() {
        XCTAssertNil(WorkoutDetailModel.row(legExtension(reps: [10])).tempo)
    }

    func testVariationNameFallsBackToDefaultWhenUnset() async {
        let v = Variation(name: "Hammer Strength", equipment: "Machine")
        let ex = Exercise(name: "Flat Chest Press", muscleGroup: "Chest",
                          variations: [v], defaultVariationID: v.id)
        // variationID nil → row should resolve the name via defaultVariationID.
        let we = WorkoutExercise(exercise: ex, variationID: nil, supersetGroup: nil,
                                 sets: [SetSpec(reps: 8, rir: 1, type: .working)])
        let w = workout([we])
        let repo = FakeWorkoutRepository(workouts: [w])
        let model = WorkoutDetailModel(workoutID: w.id, title: "Push",
                                       workoutRepo: repo,                                       onStart: { _ in })
        await model.load()
        XCTAssertEqual(model.rows.first?.variationName, "Hammer Strength")
    }
}

/// Holds a fetch until the test lets it go.
@MainActor
final class PausedWorkouts: WorkoutRepository {
    var workout: Workout
    var isPaused = false
    var waiting: CheckedContinuation<Void, any Error>?
    init(workout: Workout) { self.workout = workout }

    func fetchWorkout(id: Workout.ID) async throws -> Workout? {
        if isPaused { try await withCheckedThrowingContinuation { waiting = $0 } }
        return workout
    }
    func fetchWorkouts() async throws -> [Workout] { [workout] }
    func todaysWorkout(on date: Date) async throws -> Workout? { nil }
    func saveWorkout(_ workout: Workout) async throws -> Workout { workout }
    func saveSetting(_ setting: WorkoutSetting, for id: Workout.ID) async throws {}
    func deleteWorkout(id: Workout.ID) async throws {}
}
