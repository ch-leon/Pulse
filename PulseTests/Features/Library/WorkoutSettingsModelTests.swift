import XCTest
@testable import Pulse

@MainActor
final class WorkoutSettingsModelTests: XCTestCase {
    /// Seeds a "Push" workout (Mon, Chest, sample exercises) into the active program.
    private func seedWorkout(_ store: MockStore) async throws -> Workout {
        let repo = InMemoryWorkoutRepository(store: store)
        let w = Workout(name: "Push", weekdays: [1], order: 0,
                        exercises: BuilderSampleData.defaultWorkoutItems.map {
                            WorkoutExercise(exercise: $0.exercise, variationID: $0.variationID,
                                            supersetGroup: $0.supersetGroup, sets: $0.sets) },
                        targets: [.chest])
        _ = try await repo.saveWorkout(w)
        return w
    }

    private func model(_ store: MockStore, _ id: Workout.ID) -> WorkoutSettingsModel {
        WorkoutSettingsModel(workoutID: id,
                             workoutRepo: InMemoryWorkoutRepository(store: store),
                             scheduleRepo: InMemoryScheduleRepository(store: store),
                             folderRepo: InMemoryFolderRepository(store: store))
    }

    func testLoadHydratesAllSettings() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let m = model(store, w.id)
        await m.load()
        XCTAssertEqual(m.loadState, .loaded)
        XCTAssertEqual(m.weekdays, [1])
        XCTAssertEqual(m.targets, [.chest])
        XCTAssertNil(m.restSeconds)
        XCTAssertEqual(m.notes, "")
    }

    func testSettingRestNotesPersistsAndKeepsExercises() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        await m.setRestSeconds(120)
        await m.setNotes("Belt on top sets")
        let saved = try await repo.fetchWorkout(id: w.id)
        XCTAssertEqual(saved?.restSeconds, 120)
        XCTAssertEqual(saved?.notes, "Belt on top sets")
        XCTAssertEqual(saved?.exercises.count, BuilderSampleData.defaultWorkoutItems.count)  // exercises preserved
        XCTAssertEqual(saved?.weekdays, [1])                                                 // schedule preserved
    }

    // Issue #110: the screen behind the sheet hears about each change, and only changes.
    func testEachChangeIsPassedOnEvenIfItCannotBeSaved() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let m = model(store, w.id)
        var heard: [WorkoutSetting] = []
        m.onChange = { heard.append($0) }
        await m.toggleWeekday(5)     // not loaded yet, so nothing changes
        await m.load()
        await m.setNotes("")         // unchanged
        XCTAssertEqual(heard, [])
        await m.toggleWeekday(5)
        await m.toggleTarget(.back)
        await m.useDefaultRest()
        store.forceError = true
        await m.setNotes("Belt on")
        XCTAssertEqual(heard, [.weekdays([1, 5]), .targets([.chest, .back]), .restSeconds(nil), .notes("Belt on")])
    }

    func testToggleWeekdayAndTargetPersist() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        await m.toggleWeekday(5)         // add Friday
        await m.toggleTarget(.back)
        let saved = try await repo.fetchWorkout(id: w.id)
        XCTAssertEqual(saved?.weekdays, [1, 5])
        XCTAssertEqual(Set(saved?.targets ?? []), [.chest, .back])
    }

    func testUseDefaultRestClearsOverride() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        await m.setRestSeconds(120)
        await m.useDefaultRest()
        let saved = try await repo.fetchWorkout(id: w.id)
        XCTAssertNil(saved?.restSeconds)
    }

    func testRestClampsToBounds() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        await m.setRestSeconds(5)          // below 15 → clamps to 15
        let low = try await repo.fetchWorkout(id: w.id)
        XCTAssertEqual(low?.restSeconds, 15)
        await m.setRestSeconds(9999)       // above 600 → clamps to 600
        let high = try await repo.fetchWorkout(id: w.id)
        XCTAssertEqual(high?.restSeconds, 600)
    }

    func testDeleteRemovesWorkout() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        await m.delete()
        let fetched = try await repo.fetchWorkout(id: w.id)
        XCTAssertNil(fetched)
        XCTAssertTrue(m.deleted)
    }

    /// The sheet commits its notes whenever it closes, including after a delete.
    func testClosingTheSheetAfterDeleteDoesNotBringTheWorkoutBack() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        m.notes = "Typed before deleting"
        await m.delete()
        await m.setNotes(m.notes)
        let fetched = try await repo.fetchWorkout(id: w.id)
        XCTAssertNil(fetched)
    }

    /// Issue #107: a setting is saved by itself, so it can't put back an old copy of
    /// the exercises or move the workout.
    func testASettingLeavesTheRestOfTheWorkoutAlone() async throws {
        let store = MockStore(seeded: false)
        var w = Workout(name: "Push", weekdays: [1], order: 0, exercises: [], notes: "Old")
        store.programs = [Program(name: "Other", weeks: 6, workouts: [w]),
                          Program(name: "Current", weeks: 6, isActive: true, workouts: [])]
        let m = model(store, w.id)
        await m.load()
        // Changed elsewhere while the sheet is open.
        w.name = "Push day"
        w.exercises = BuilderSampleData.defaultWorkoutItems.map {
            WorkoutExercise(exercise: $0.exercise, variationID: $0.variationID, sets: $0.sets)
        }
        store.programs[0].workouts = [w]

        await m.toggleWeekday(4)
        await m.toggleTarget(.chest)
        await m.setRestSeconds(120)
        await m.setNotes("New")
        w.weekdays = [1, 4]
        w.targets = [.chest]
        w.restSeconds = 120
        w.notes = "New"
        XCTAssertEqual(store.programs.map(\.workouts), [[w], []])
        XCTAssertEqual(m.saveState, .saved)
    }

    /// The controls work as soon as the workout is there, before the folder list is.
    func testAChangeMadeWhileFoldersLoadIsSaved() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let folderStore = MockStore(seeded: false)
        folderStore.latency = .milliseconds(200)
        let m = WorkoutSettingsModel(workoutID: w.id,
                                     workoutRepo: InMemoryWorkoutRepository(store: store),
                                     scheduleRepo: InMemoryScheduleRepository(store: store),
                                     folderRepo: InMemoryFolderRepository(store: folderStore))
        let loading = Task { await m.load() }
        while m.weekdays.isEmpty { await Task.yield() }
        XCTAssertEqual(m.loadState, .loading)
        await m.setRestSeconds(120)
        let saved = try await InMemoryWorkoutRepository(store: store).fetchWorkout(id: w.id)
        XCTAssertEqual(saved?.restSeconds, 120)
        await loading.value
    }

    func testNothingCanBeChangedUntilTheWorkoutHasLoaded() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let m = model(store, w.id)
        store.forceError = true
        await m.load()
        XCTAssertEqual(m.loadState, .error)
        XCTAssertFalse(m.canEdit)
        store.forceError = false
        await m.toggleWeekday(4)
        let untouched = try await InMemoryWorkoutRepository(store: store).fetchWorkout(id: w.id)
        XCTAssertEqual(untouched?.weekdays, [1])
        await m.load()
        XCTAssertTrue(m.canEdit)
        XCTAssertEqual(m.weekdays, [1])
    }

    func testClosingTheSheetWithUnchangedNotesWritesNothing() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let m = model(store, w.id)
        await m.load()
        store.forceError = true   // any write would surface an error
        await m.setNotes(m.notes)
        XCTAssertEqual(m.saveState, .idle)
    }

    func testAFailedDeleteKeepsTheWorkoutEditable() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        store.forceError = true
        await m.delete()
        XCTAssertFalse(m.deleted)
        store.forceError = false
        await m.setNotes("Still here")
        let saved = try await repo.fetchWorkout(id: w.id)
        XCTAssertEqual(saved?.notes, "Still here")
    }

    func testScheduleOnDateWritesPlanEntry() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let schedule = InMemoryScheduleRepository(store: store)
        let m = WorkoutSettingsModel(workoutID: w.id,
                                     workoutRepo: InMemoryWorkoutRepository(store: store),
                                     scheduleRepo: schedule,
                                     folderRepo: InMemoryFolderRepository(store: store))
        await m.load()
        let date = SampleData.calendar.date(from: DateComponents(year: 2026, month: 6, day: 16))!
        await m.scheduleOnDate(date)
        let entry = try await schedule.plan(for: date)
        XCTAssertEqual(entry, .workout(w.id))
    }

    // MARK: - Failed writes surface instead of being swallowed (BAK-228)

    func testFailedPersistSurfacesErrorState() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let m = model(store, w.id)
        await m.load()
        store.forceError = true
        await m.setRestSeconds(120)
        guard case .error = m.saveState else {
            return XCTFail("Expected saveState.error after a failed persist, got \(m.saveState)")
        }
        // Recovery: the next successful write clears the error.
        store.forceError = false
        await m.setRestSeconds(120)
        XCTAssertEqual(m.saveState, .saved)
    }

    func testFailedDeleteDoesNotMarkDeletedAndSurfacesError() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let repo = InMemoryWorkoutRepository(store: store)
        let m = model(store, w.id)
        await m.load()
        store.forceError = true
        await m.delete()
        XCTAssertFalse(m.deleted, "a failed delete must not read as success")
        guard case .error = m.saveState else {
            return XCTFail("Expected saveState.error after a failed delete, got \(m.saveState)")
        }
        store.forceError = false
        let fetched = try await repo.fetchWorkout(id: w.id)
        XCTAssertNotNil(fetched, "workout must still exist after the failed delete")
    }

    func testDeleteWaitsForASaveInFlight() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let slow = SlowSaves(InMemoryWorkoutRepository(store: store))
        let m = WorkoutSettingsModel(workoutID: w.id, workoutRepo: slow,
                                     scheduleRepo: InMemoryScheduleRepository(store: store),
                                     folderRepo: InMemoryFolderRepository(store: store))
        await m.load()
        let toggle = Task { await m.toggleWeekday(5) }
        await Task.yield()
        await m.delete()
        await toggle.value
        await m.setNotes("Typed before closing")
        let left = try await slow.fetchWorkout(id: w.id)
        XCTAssertNil(left, "a late save must not bring the deleted workout back")
        XCTAssertTrue(m.deleted)
    }

    func testQuickChangesDoNotUndoEachOther() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let slow = SlowSaves(InMemoryWorkoutRepository(store: store))
        let m = WorkoutSettingsModel(workoutID: w.id, workoutRepo: slow,
                                     scheduleRepo: InMemoryScheduleRepository(store: store),
                                     folderRepo: InMemoryFolderRepository(store: store))
        await m.load()
        async let weekday: Void = m.toggleWeekday(5)
        async let rest: Void = m.setRestSeconds(120)
        _ = await (weekday, rest)
        let saved = try await slow.fetchWorkout(id: w.id)
        XCTAssertEqual(saved?.weekdays, [1, 5])
        XCTAssertEqual(saved?.restSeconds, 120)
    }

    func testFailedMoveRevertsFolderSelection() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let folders = InMemoryFolderRepository(store: store)
        let folder = try await folders.createFolder(name: "Push days", color: .default, parentID: nil)
        let m = model(store, w.id)
        await m.load()
        XCTAssertNil(m.folderID)
        store.forceError = true
        await m.setFolder(folder.id)
        XCTAssertNil(m.folderID, "UI must not claim a move that didn't happen")
        guard case .error = m.saveState else {
            return XCTFail("Expected saveState.error after a failed move, got \(m.saveState)")
        }
    }

    func testLoadHydratesCurrentFolder() async throws {
        let store = MockStore(seeded: true)
        let w = try await seedWorkout(store)
        let folders = InMemoryFolderRepository(store: store)
        let folder = try await folders.createFolder(name: "Push days", color: .default, parentID: nil)
        try await folders.moveWorkout(id: w.id, toFolder: folder.id)
        let m = WorkoutSettingsModel(workoutID: w.id,
                                     workoutRepo: InMemoryWorkoutRepository(store: store),
                                     scheduleRepo: InMemoryScheduleRepository(store: store),
                                     folderRepo: folders)
        await m.load()
        XCTAssertEqual(m.folderID, folder.id)
    }
}

/// Saves take a moment to land, as over a slow connection.
@MainActor
private struct SlowSaves: WorkoutRepository {
    let inner: InMemoryWorkoutRepository
    init(_ inner: InMemoryWorkoutRepository) { self.inner = inner }
    func fetchWorkouts() async throws -> [Workout] { try await inner.fetchWorkouts() }
    func fetchWorkout(id: Workout.ID) async throws -> Workout? { try await inner.fetchWorkout(id: id) }
    func todaysWorkout(on date: Date) async throws -> Workout? { try await inner.todaysWorkout(on: date) }
    func saveWorkout(_ workout: Workout) async throws -> Workout {
        try await Task.sleep(for: .milliseconds(50))
        return try await inner.saveWorkout(workout)
    }
    func saveSetting(_ setting: WorkoutSetting, for id: Workout.ID) async throws {
        try await Task.sleep(for: .milliseconds(50))
        try await inner.saveSetting(setting, for: id)
    }
    func deleteWorkout(id: Workout.ID) async throws { try await inner.deleteWorkout(id: id) }
}
