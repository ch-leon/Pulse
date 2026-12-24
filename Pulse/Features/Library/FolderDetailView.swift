import SwiftUI

struct FolderDetailView: View {
    @State private var model: FolderDetailModel
    let refreshID: Int
    let onOpenFolder: (UUID, String) -> Void
    let onOpenWorkout: (Workout) -> Void
    let onOpenProgram: (Program) -> Void
    let onMove: (LibraryItemRef) -> Void
    let onEdit: (LibraryFolder) -> Void
    let onCreateHere: () -> Void
    @Environment(Theme.self) private var theme

    init(model: FolderDetailModel,
         refreshID: Int,
         onOpenFolder: @escaping (UUID, String) -> Void,
         onOpenWorkout: @escaping (Workout) -> Void,
         onOpenProgram: @escaping (Program) -> Void,
         onMove: @escaping (LibraryItemRef) -> Void,
         onEdit: @escaping (LibraryFolder) -> Void,
         onCreateHere: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.refreshID = refreshID
        self.onOpenFolder = onOpenFolder
        self.onOpenWorkout = onOpenWorkout
        self.onOpenProgram = onOpenProgram
        self.onMove = onMove
        self.onEdit = onEdit
        self.onCreateHere = onCreateHere
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(model.title)
                        .pulseStyle(.h2)
                        .foregroundStyle(theme.ink)
                        .accessibilityIdentifier("folderDetail.title")
                    Spacer()
                    Button { onCreateHere() } label: {
                        Image(systemName: "plus").pulseStyle(.iconMedium).foregroundStyle(theme.ink)
                            .frame(width: 34, height: 34).overlay(Circle().strokeBorder(theme.inkFaint, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("folderDetail.create")
                }
                Group {
                    switch model.loadState {
                    case .loading:
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                    case .error:
                        Text("Couldn't load this folder.")
                            .foregroundStyle(theme.inkSoft).padding(.top, 40)
                    case .loaded:
                        if case let .error(msg) = model.saveState {
                            Text(msg).foregroundStyle(theme.accent2)
                                .padding(.top, theme.spacing[4])
                                .accessibilityIdentifier("folderDetail.save-error")
                        }
                        FolderContentsSection(
                            folders: model.folders, workouts: model.workouts, programs: model.programs,
                            onOpenFolder: { id in
                                let name = model.folders.first { $0.id == id }?.name ?? "Folder"
                                onOpenFolder(id, name)
                            },
                            onOpenWorkout: onOpenWorkout, onOpenProgram: onOpenProgram,
                            onMove: onMove,
                            onEdit: onEdit,
                            onDelete: { folder in Task { await model.requestDelete(folder) } })
                            .padding(.top, theme.spacing[4])
                    }
                }
            }
            .padding(.horizontal, theme.spacing[5]).padding(.top, theme.spacing[1])
        }
        .background(theme.bg.ignoresSafeArea())
        .task { await model.load() }
        .onChange(of: refreshID) { _, _ in Task { await model.load() } }
        .folderDeleteAlert(model)
        .accessibilityIdentifier("folderDetail.\(model.folderID)")
    }
}
