import Foundation
import Observation

@MainActor
@Observable
final class FolderDetailModel: FolderDeleting {
    let folderID: UUID
    let title: String
    private(set) var loadState: LibraryLoadState = .loading
    private(set) var folders: [LibraryFolder] = []
    private(set) var workouts: [Workout] = []
    private(set) var programs: [Program] = []
    let deletion: FolderDeletion

    private let folderRepo: any FolderRepository

    init(folderID: UUID, title: String, folders: any FolderRepository) {
        self.folderID = folderID
        self.title = title
        self.folderRepo = folders
        self.deletion = FolderDeletion(folders: folders)
    }

    func load() async {
        loadState = .loading
        do {
            let c = try await folderRepo.contents(of: folderID)
            folders = c.folders.map(LibraryModel.project)
            workouts = c.workouts
            programs = c.programs
            loadState = .loaded
        } catch {
            folders = []; workouts = []; programs = []
            loadState = .error
        }
    }
}
