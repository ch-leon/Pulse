import Foundation

/// The six fixed brand swatches a folder can take. Hex is the source value;
/// `Theme` exposes the matching `Color` so views never read hex directly. The
/// raw value is what the `folders.color_token` column stores.
enum FolderColor: String, CaseIterable, Equatable {
    case blue, orange, teal, yellow, pink, purple

    static let `default`: FolderColor = .blue

    var hex: String {
        switch self {
        case .blue:   return "#26B6F6"
        case .orange: return "#FF6A1F"
        case .teal:   return "#00D9B8"
        case .yellow: return "#FFCC33"
        case .pink:   return "#FF4D6D"
        case .purple: return "#9B6BFF"
        }
    }
}

/// A Library folder. Tree membership is the parent pointer (`parentID == nil` =
/// top level). Folders hold workouts, programs, and sub-folders.
struct Folder: Identifiable, Equatable {
    let id: UUID
    var name: String
    var color: FolderColor
    var parentID: UUID?
}

/// A folder's direct children — the three child types the Library renders.
struct FolderContents: Equatable {
    var folders: [Folder]
    var workouts: [Workout]
    var programs: [Program]

    var isEmpty: Bool { folders.isEmpty && workouts.isEmpty && programs.isEmpty }
}

/// Everything that goes when a folder is deleted, at any depth. A program takes its
/// workouts with it wherever they are filed, so some can sit outside the folder.
struct FolderDeletionCount: Equatable {
    /// Folders inside the one being deleted, not counting itself.
    let folders: Int
    let programs: Int
    let workouts: Int
    /// The part of `workouts` that is filed outside the folder.
    let workoutsElsewhere: Int

    var total: Int { folders + programs + workouts }

    init(deleting root: Folder.ID,
         folders: [(id: Folder.ID, parent: Folder.ID?)],
         programs: [(id: Program.ID, folder: Folder.ID?)],
         workouts: [(program: Program.ID, folder: Folder.ID?)]) {
        let children = Dictionary(grouping: folders, by: \.parent)
        var doomed: Set<Folder.ID> = [root]
        var frontier = [root]
        while let current = frontier.popLast() {
            for child in children[current] ?? [] where doomed.insert(child.id).inserted {
                frontier.append(child.id)
            }
        }
        func isInside(_ folder: Folder.ID?) -> Bool { folder.map(doomed.contains) ?? false }
        let doomedPrograms = Set(programs.filter { isInside($0.folder) }.map(\.id))
        let elsewhere = workouts.filter { !isInside($0.folder) && doomedPrograms.contains($0.program) }.count
        self.folders = doomed.count - 1
        self.programs = doomedPrograms.count
        self.workouts = workouts.filter { isInside($0.folder) }.count + elsewhere
        self.workoutsElsewhere = elsewhere
    }
}
