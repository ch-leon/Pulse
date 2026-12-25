import Foundation
import Observation

@MainActor
@Observable
final class WorkoutSettingsModel {
    private(set) var loadState: LibraryLoadState = .loading
    var weekdays: Set<Int> = []
    var targets: Set<MuscleGroup> = []
    var restSeconds: Int?
    var notes: String = ""
    var folderID: Folder.ID?
    var folderOptions: [FolderOption] = []
    private(set) var deleted = false
    /// Builders' save lifecycle: failed writes surface a one-line error instead
    /// of being silently swallowed (BAK-228).
    private(set) var saveState: SaveState = .idle

    let workoutID: Workout.ID
    /// Tells the screen behind the sheet about each change as it is made, before it is stored.
    @ObservationIgnored var onChange: (WorkoutSetting) -> Void = { _ in }
    /// The notes last known to be stored, or nil until the workout has been fetched.
    private var savedNotes: String?
    /// Whether changes can be made: once the workout has been fetched, even while the
    /// folder list is still loading. Before that, a change would start from nothing.
    var canEdit: Bool { savedNotes != nil && !deleted }
    /// Workout writes run one at a time, so the last change made is the one kept
    /// and none can land after a delete.
    private var lastWrite: Task<Void, Never>?
    private let workoutRepo: any WorkoutRepository
    private let scheduleRepo: any ScheduleRepository
    private let folderRepo: any FolderRepository

    init(workoutID: Workout.ID,
         workoutRepo: any WorkoutRepository,
         scheduleRepo: any ScheduleRepository,
         folderRepo: any FolderRepository) {
        self.workoutID = workoutID
        self.workoutRepo = workoutRepo
        self.scheduleRepo = scheduleRepo
        self.folderRepo = folderRepo
    }

    func load() async {
        loadState = .loading
        guard let w = try? await workoutRepo.fetchWorkout(id: workoutID) else {
            loadState = .error; return
        }
        savedNotes = w.notes
        weekdays = Set(w.weekdays)
        targets = Set(w.targets)
        restSeconds = w.restSeconds
        notes = w.notes
        folderOptions = await FolderOptions.load(from: folderRepo)
        // Hydrate the workout's current folder by membership (no direct repo API);
        // stays nil (= Library root) when it isn't inside any folder.
        folderID = nil
        for opt in folderOptions where opt.id != nil {
            if let c = try? await folderRepo.contents(of: opt.id),
               c.workouts.contains(where: { $0.id == workoutID }) {
                folderID = opt.id; break
            }
        }
        loadState = .loaded
    }

    private func enqueue(_ write: @escaping () async -> Void) async {
        let previous = lastWrite
        let next = Task { await previous?.value; await write() }
        lastWrite = next
        await next.value
    }

    private func persist(_ setting: WorkoutSetting) async {
        guard canEdit else { return }
        onChange(setting)
        await enqueue { await self.save(setting) }
    }

    private func save(_ setting: WorkoutSetting) async {
        guard canEdit else { return }
        saveState = .saving
        do {
            try await workoutRepo.saveSetting(setting, for: workoutID)
            if case .notes(let notes) = setting { savedNotes = notes }
            saveState = .saved
        } catch {
            saveState = .error("Couldn't save changes. Try again.")
        }
    }

    func toggleWeekday(_ day: Int) async {
        if weekdays.contains(day) { weekdays.remove(day) } else { weekdays.insert(day) }
        let canonical = [1, 2, 3, 4, 5, 6, 7].filter { weekdays.contains($0) }
        await persist(.weekdays(canonical))
    }

    func scheduleOnDate(_ date: Date) async {
        saveState = .saving
        do {
            try await scheduleRepo.setPlan(.workout(workoutID), on: date)
            saveState = .saved
        } catch {
            saveState = .error("Couldn't schedule that date. Try again.")
        }
    }

    func toggleTarget(_ m: MuscleGroup) async {
        if targets.contains(m) { targets.remove(m) } else { targets.insert(m) }
        let canonical = MuscleGroup.allCases.filter { targets.contains($0) }
        await persist(.targets(canonical))
    }

    func setRestSeconds(_ seconds: Int) async {
        let clamped = min(600, max(15, seconds))
        restSeconds = clamped
        await persist(.restSeconds(clamped))
    }

    func useDefaultRest() async {
        restSeconds = nil
        await persist(.restSeconds(nil))
    }

    func setNotes(_ text: String) async {
        // The sheet commits notes whenever it closes, so an unchanged value isn't
        // worth a write.
        guard let savedNotes, savedNotes != text else { return }
        notes = text
        await persist(.notes(text))
    }

    func setFolder(_ id: Folder.ID?) async {
        let previous = folderID
        folderID = id
        saveState = .saving
        do {
            try await folderRepo.moveWorkout(id: workoutID, toFolder: id)
            saveState = .saved
        } catch {
            folderID = previous   // the move didn't happen — don't lie in the UI
            saveState = .error("Couldn't move to that folder. Try again.")
        }
    }

    func delete() async { await enqueue { await self.remove() } }

    private func remove() async {
        saveState = .saving
        do {
            try await workoutRepo.deleteWorkout(id: workoutID)
            deleted = true
            saveState = .saved
        } catch {
            saveState = .error("Couldn't delete this workout. Try again.")
        }
    }
}
