import AppKit
import NatureAtlasCore

private struct PhotoAssociationUndo: Sendable {
    let libraryRoot: URL
    let tokens: [PhotoEditToken]
    let removal: PhotoEdit
    let feedback: String
}

@MainActor private struct PhotoSelectionSnapshot {
    let root: URL?
    let filter: PhotoBrowseFilter
    let personID: UUID?
    let importPaths: Set<String>?
    let loadedCount: Int
    let selectedIDs: Set<UUID>
    let primaryID: UUID?
    let anchorID: UUID?
    let scrollAnchorID: UUID?

    init(_ model: AppModel) {
        root = model.snapshot?.root; filter = model.photoFilter; personID = model.selectedPersonID
        importPaths = model.photoImportPaths; loadedCount = model.photoLibrary.count
        selectedIDs = model.selectedPhotoIDs; primaryID = model.selectedPhotoID; anchorID = model.photoSelectionAnchorID
        scrollAnchorID = model.photoScrollAnchorID
    }
}

extension AppModel {
    func associateSelectedPhotos(taxonID: UUID, status: AssociationStatus, undoManager: UndoManager?, ids: Set<UUID>? = nil) async throws {
        let selectedPhotoIDs = ids ?? activeSelectedPhotoIDs
        guard !isBusy, !activePhotoSelectionIsUpdating, let root = snapshot?.root, !selectedPhotoIDs.isEmpty, selectedPhotoIDs.count <= 500 else {
            throw PhotoEditingError.invalid("每批请选择 1–500 张照片。")
        }
        let browsing = PhotoSelectionSnapshot(self)
        isEditingArchive = true
        do {
            let store = try await workspace.library()
            var targets: [PhotoEditToken] = []
            for id in selectedPhotoIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
                let detail = try await store.photoDetail(id: id)
                if !detail.taxa.contains(where: { $0.taxon.id == taxonID }) { targets.append(detail.editToken) }
            }
            guard !targets.isEmpty else {
                photoFeedback = "所选照片已关联此物种。"; isEditingArchive = false; return
            }
            var edit = PhotoEdit(); edit.taxa = [.identify(taxonID, status)]
            try await store.editPhotos(targets, edit: edit)
            var updated: [PhotoEditToken] = []
            for token in targets { updated.append(try await store.photoDetail(id: token.photoID).editToken) }
            var removal = PhotoEdit(); removal.taxa = [.remove(taxonID)]
            let undo = PhotoAssociationUndo(libraryRoot: root, tokens: updated, removal: removal, feedback: "已撤销物种关联。")
            undoManager?.registerUndo(withTarget: self) { target in
                Task { @MainActor in await target.undoAssociation(undo) }
            }
            undoManager?.setActionName("关联物种")
            photoAssociationCanUndo = undoManager != nil
            photoFeedback = "已关联 \(targets.count) 张照片" + (status == .confirmed ? " · 已确认" : " · 候选")
            isEditingArchive = false
            await refreshPhotos(preserving: browsing)
        } catch { isEditingArchive = false; throw error }
    }

    func associateSelectedPhotos(observationID: UUID, undoManager: UndoManager?, ids: Set<UUID>? = nil) async throws {
        let selectedPhotoIDs = ids ?? activeSelectedPhotoIDs
        guard !isBusy, !activePhotoSelectionIsUpdating, let root = snapshot?.root, !selectedPhotoIDs.isEmpty, selectedPhotoIDs.count <= 500 else {
            throw PhotoEditingError.invalid("每批请选择 1–500 张照片。")
        }
        let browsing = PhotoSelectionSnapshot(self)
        isEditingArchive = true
        do {
            let store = try await workspace.library()
            var targets: [PhotoEditToken] = []
            for id in selectedPhotoIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
                let detail = try await store.photoDetail(id: id)
                guard detail.photo.fields.mediaRole == .personal else {
                    throw PhotoEditingError.invalid("外部参考图片不能成为观察证据。请选择自己的成片。")
                }
                if !detail.observations.contains(where: { $0.observation.id == observationID }) { targets.append(detail.editToken) }
            }
            guard !targets.isEmpty else {
                photoFeedback = "所选照片已关联此观察。"; isEditingArchive = false; return
            }
            var edit = PhotoEdit(); edit.addObservations = [observationID]
            try await store.editPhotos(targets, edit: edit)
            var updated: [PhotoEditToken] = []
            for token in targets { updated.append(try await store.photoDetail(id: token.photoID).editToken) }
            var removal = PhotoEdit(); removal.removeObservations = [observationID]
            let undo = PhotoAssociationUndo(libraryRoot: root, tokens: updated, removal: removal, feedback: "已撤销观察关联。")
            undoManager?.registerUndo(withTarget: self) { target in Task { @MainActor in await target.undoAssociation(undo) } }
            undoManager?.setActionName("关联观察")
            photoAssociationCanUndo = undoManager != nil
            photoFeedback = "已将 \(targets.count) 张照片关联至观察记录。"; photoError = nil
            isEditingArchive = false
            await refreshPhotos(preserving: browsing)
        } catch { isEditingArchive = false; throw error }
    }

    private func undoAssociation(_ undo: PhotoAssociationUndo) async {
        guard !isBusy, snapshot?.root == undo.libraryRoot else { return }
        let browsing = PhotoSelectionSnapshot(self)
        isEditingArchive = true
        do {
            // Existing edit tokens make the whole undo fail safely if any selection changed.
            try await workspace.library().editPhotos(undo.tokens, edit: undo.removal)
            photoFeedback = undo.feedback; photoError = nil
        } catch { photoError = describe(error) }
        photoAssociationCanUndo = false; isEditingArchive = false
        await refreshPhotos(preserving: browsing)
    }

    func quickPhotoEdit(_ edit: PhotoEdit, ids: Set<UUID>) async {
        guard !isBusy, !ids.isEmpty, ids.count <= 500 else { return }
        let browsing = PhotoSelectionSnapshot(self)
        isEditingArchive = true
        do {
            let store = try await workspace.library()
            var tokens: [PhotoEditToken] = []
            for id in ids { tokens.append(try await store.photoDetail(id: id).editToken) }
            try await store.editPhotos(tokens, edit: edit)
            photoError = nil
        } catch { photoError = describe(error) }
        photoAssociationCanUndo = false; isEditingArchive = false
        await refreshPhotos(preserving: browsing)
    }

    /// Marks works as not birds (or takes the mark back): they leave the works to identify. Only the library's record
    /// changes. Undo puts them back.
    func markPhotosNonBird(_ ids: Set<UUID>, _ value: Bool = true, undoManager: UndoManager?) async {
        var edit = PhotoEdit(); edit.nonBird = .set(value)
        await quickPhotoEdit(edit, ids: ids)
        guard photoError == nil else { return }
        undoManager?.registerUndo(withTarget: self) { target in
            Task { @MainActor in await target.markPhotosNonBird(ids, !value, undoManager: undoManager) }
        }
        undoManager?.setActionName(value ? "标为非鸟类" : "取消非鸟类")
        photoAssociationCanUndo = undoManager != nil
        photoFeedback = value ? "已将 \(ids.count) 张标为非鸟类" : "已取消 \(ids.count) 张的非鸟类标记"
    }

    private func refreshPhotos(preserving browsing: PhotoSelectionSnapshot) async {
        await refresh()
        guard snapshot?.root == browsing.root, photoFilter == browsing.filter,
              selectedPersonID == browsing.personID, photoImportPaths == browsing.importPaths else { return }
        // Editing should not discard loaded pages or a selection that still matches the filter.
        while hasMorePhotos, photoLibrary.count < browsing.loadedCount {
            let previousCount = photoLibrary.count
            await reloadPhotoLibrary(loadMore: true)
            if photoLibrary.count <= previousCount { break }
        }
        let visible = Set(photoLibrary.map(\.id))
        var filter = photoFilter; filter.personID = selectedPersonID
        let matching = (try? await workspace.library().photoIDs(matching: filter, relativePaths: photoImportPaths)).map(Set.init) ?? visible
        guard snapshot?.root == browsing.root, photoFilter == browsing.filter,
              selectedPersonID == browsing.personID, photoImportPaths == browsing.importPaths else { return }
        selectedPhotoIDs = browsing.selectedIDs.intersection(matching)
        selectedPhotoID = browsing.primaryID.flatMap { selectedPhotoIDs.contains($0) ? $0 : nil }
            ?? photoLibrary.first(where: { selectedPhotoIDs.contains($0.id) })?.id
        photoSelectionAnchorID = browsing.anchorID.flatMap { matching.contains($0) ? $0 : nil }
        photoScrollAnchorID = browsing.scrollAnchorID.flatMap { visible.contains($0) ? $0 : nil }
    }
}
