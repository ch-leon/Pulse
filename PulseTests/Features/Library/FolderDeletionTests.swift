import XCTest
@testable import Pulse

/// Issue #109: the warning names everything a folder delete removes.
@MainActor
final class FolderDeletionTests: XCTestCase {
    private func folder(_ repo: InMemoryFolderRepository, _ name: String, in parent: Folder.ID? = nil) async throws -> Folder {
        try await repo.createFolder(name: name, color: .blue, parentID: parent)
    }

    private func workout(_ name: String) -> Workout { Workout(name: name, order: 0, exercises: []) }

    func testTheCountMatchesWhatADeleteRemoves() async throws {
        let store = MockStore(seeded: false)
        let repo = InMemoryFolderRepository(store: store)
        let push = workout("Push"), pull = workout("Pull"), legs = workout("Legs"), other = workout("Other")
        let block = Program(name: "Block", weeks: 6, workouts: [push, pull])
        let main = Program(name: "Main", weeks: 6, workouts: [legs, other])
        store.programs = [block, main]
        let top = try await folder(repo, "Top"), nested = try await folder(repo, "Nested", in: top.id)
        let deep = try await folder(repo, "Deep", in: nested.id), beside = try await folder(repo, "Beside")
        try await repo.moveProgram(id: block.id, toFolder: nested.id)
        try await repo.moveWorkout(id: push.id, toFolder: beside.id)   // goes with its program
        try await repo.moveWorkout(id: pull.id, toFolder: deep.id)     // counted once, not twice
        try await repo.moveWorkout(id: legs.id, toFolder: deep.id)
        try await repo.moveWorkout(id: other.id, toFolder: beside.id)

        let count = try await repo.deletionCount(for: top.id)
        let before = (store.folders.count, store.programs.count, store.allWorkouts.count)
        try await repo.deleteFolder(id: top.id)
        XCTAssertEqual(count.folders, before.0 - store.folders.count - 1, "not counting the folder itself")
        XCTAssertEqual(count.programs, before.1 - store.programs.count)
        XCTAssertEqual(count.workouts, before.2 - store.allWorkouts.count)
        XCTAssertEqual([count.folders, count.programs, count.workouts, count.workoutsElsewhere], [2, 1, 3, 1])
        XCTAssertEqual(store.allWorkouts.map(\.name), ["Other"])
    }

    func testTheWarningNamesEachKind() throws {
        let top = Folder(id: UUID(), name: "Top", color: .blue, parentID: nil)
        let program = UUID(), inside = UUID()
        func message(folders: [(id: UUID, parent: UUID?)] = [], programs: [(id: UUID, folder: UUID?)] = [],
                     workouts: [(program: UUID, folder: UUID?)] = []) -> String {
            PendingFolderDelete(folder: LibraryModel.project(top), contents: FolderDeletionCount(
                deleting: top.id, folders: folders, programs: programs, workouts: workouts)).message
        }
        XCTAssertEqual(message(folders: [(inside, top.id)]),
                       "This deletes \"Top\" with 1 folder. This can't be undone.")
        XCTAssertEqual(message(folders: [(inside, top.id)], workouts: [(program, inside), (program, top.id)]),
                       "This deletes \"Top\" with 1 folder and 2 workouts. This can't be undone.")
        XCTAssertEqual(message(folders: [(inside, top.id)], programs: [(program, inside)],
                               workouts: [(program, nil), (program, inside)]),
                       "This deletes \"Top\" with 1 folder, 1 program and 2 workouts, "
                       + "including 1 from its programs kept outside this folder. This can't be undone.")
    }

    func testAFailedCountSaysSo() {
        let top = Folder(id: UUID(), name: "Top", color: .blue, parentID: nil)
        let message = PendingFolderDelete(folder: LibraryModel.project(top), contents: nil).message
        XCTAssertEqual(message, "Couldn't check what's inside \"Top\". Deleting it also deletes any folders, "
                       + "programs and workouts in it. This can't be undone.")
    }

    func testClosingTheAlertDoesNotLoseTheConfirmedDelete() async throws {
        let store = MockStore(seeded: false)
        let repo = InMemoryFolderRepository(store: store)
        let top = try await folder(repo, "Top")
        _ = try await folder(repo, "Nested", in: top.id)
        let model = FolderDetailModel(folderID: UUID(), title: "Library", folders: repo)
        await model.requestDelete(LibraryModel.project(top))
        let shown = try XCTUnwrap(model.pendingDelete)
        model.cancelDelete()    // the alert closes before its button's work runs
        await model.confirmDelete(shown)
        XCTAssertTrue(store.folders.isEmpty)
    }
}
