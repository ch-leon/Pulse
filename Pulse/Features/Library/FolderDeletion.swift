import Foundation
import Observation

/// A folder waiting for the user to confirm its deletion.
struct PendingFolderDelete: Equatable {
    let folder: LibraryFolder
    /// What goes with it, or nil when that couldn't be counted.
    let contents: FolderDeletionCount?

    /// The warning, naming everything the delete removes.
    var message: String {
        guard let contents else {
            return "Couldn't check what's inside \"\(folder.name)\". Deleting it also deletes any folders, "
                + "programs and workouts in it. This can't be undone."
        }
        func count(_ n: Int, _ noun: String) -> String? { n == 0 ? nil : "\(n) \(noun)\(n == 1 ? "" : "s")" }
        let parts = [count(contents.folders, "folder"), count(contents.programs, "program"),
                     count(contents.workouts, "workout")].compactMap { $0 }
        let list = parts.count > 1
            ? parts.dropLast().joined(separator: ", ") + " and " + (parts.last ?? "")
            : parts.first ?? ""
        let elsewhere = contents.workoutsElsewhere
        let outside = elsewhere == 0 ? "" : ", including \(elsewhere) from its programs kept outside this folder"
        return "This deletes \"\(folder.name)\" with \(list)\(outside). This can't be undone."
    }
}

/// The state of a folder delete, from asking to done.
@MainActor
@Observable
final class FolderDeletion {
    fileprivate(set) var pending: PendingFolderDelete?
    /// Builders' save lifecycle: a failed folder delete surfaces a one-line
    /// error instead of silently doing nothing (BAK-228).
    fileprivate(set) var saveState: SaveState = .idle
    fileprivate let folderRepo: any FolderRepository

    init(folders: any FolderRepository) { folderRepo = folders }
}

/// A screen that lists folders and can delete them. Both Library screens share this
/// so they count, warn and report a failure the same way.
@MainActor
protocol FolderDeleting: AnyObject {
    var deletion: FolderDeletion { get }
    func load() async
}

extension FolderDeleting {
    var pendingDelete: PendingFolderDelete? { deletion.pending }
    var saveState: SaveState { deletion.saveState }

    /// An empty folder goes straight away. Anything else asks first, including a
    /// folder whose contents couldn't be counted.
    func requestDelete(_ folder: LibraryFolder) async {
        let contents = try? await deletion.folderRepo.deletionCount(for: folder.id)
        if contents?.total == 0 {
            await performDelete(folder.id)
        } else {
            deletion.pending = PendingFolderDelete(folder: folder, contents: contents)
        }
    }

    /// Takes the folder the alert showed, because closing the alert clears `pendingDelete`.
    func confirmDelete(_ pending: PendingFolderDelete) async {
        deletion.pending = nil
        await performDelete(pending.folder.id)
    }

    func cancelDelete() { deletion.pending = nil }

    /// Deletes and reloads; a failure (network blip, FK-restricted subtree with
    /// logged history) surfaces as `saveState.error` instead of silence (BAK-228).
    private func performDelete(_ id: Folder.ID) async {
        deletion.saveState = .saving
        do {
            try await deletion.folderRepo.deleteFolder(id: id)
            deletion.saveState = .saved
            await load()
        } catch {
            deletion.saveState = .error("Couldn't delete the folder. Try again.")
        }
    }
}
