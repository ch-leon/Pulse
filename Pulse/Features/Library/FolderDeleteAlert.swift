import SwiftUI

extension View {
    /// Asks before deleting a folder, naming everything that goes with it.
    @MainActor
    func folderDeleteAlert(_ model: some FolderDeleting) -> some View {
        alert("Delete folder?",
              isPresented: Binding(get: { model.pendingDelete != nil },
                                   set: { if !$0 { model.cancelDelete() } }),
              presenting: model.pendingDelete) { pending in
            Button("Cancel", role: .cancel) { model.cancelDelete() }
            Button("Delete", role: .destructive) { Task { await model.confirmDelete(pending) } }
        } message: { pending in
            Text(pending.message)
        }
    }
}
