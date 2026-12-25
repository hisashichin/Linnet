import AppKit
import NatureAtlasCore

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
    /// Gives the photos a species, in place of the one they have; `keepingOthers` puts it beside, for a photo with more
    /// than one bird in it.
    func associateSelectedPhotos(taxonID: UUID, status: AssociationStatus, keepingOthers: Bool = false, undoManager: UndoManager?, ids: Set<UUID>? = nil) async throws {
        let selectedPhotoIDs = ids ?? activeSelectedPhotoIDs
        guard !isBusy, !activePhotoSelectionIsUpdating, let root = snapshot?.root, !selectedPhotoIDs.isEmpty, selectedPhotoIDs.count <= 500 else {
            throw PhotoEditingError.invalid(L("每批请选择 1–500 张照片。"))
        }
        let browsing = PhotoSelectionSnapshot(self)
        isEditingArchive = true
        do {
            let store = try await workspace.library()
            var targets: [PhotoEditToken] = []
            for id in selectedPhotoIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
                let detail = try await store.photoDetail(id: id)
                let has = detail.taxa.contains { $0.taxon.id == taxonID && ($0.link.fields.status == status || $0.link.fields.status == .confirmed) }
                if !has || (!keepingOthers && detail.taxa.count > 1) { targets.append(detail.editToken) }
            }
            guard !targets.isEmpty else {
                photoFeedback = L("所选照片已指定为此物种。"); isEditingArchive = false; return
            }
            let done = try await store.identifyPhotos(targets, as: taxonID, status: status, keepingOthers: keepingOthers)
            undoManager?.registerUndo(withTarget: self) { target in
                Task { @MainActor in await target.undo(in: root, saying: L("已撤销物种指定。")) {
                    try await $0.undoIdentification(done)
                } }
            }
            undoManager?.setActionName(keepingOthers ? L("添加物种") : L("指定物种"))
            photoAssociationCanUndo = undoManager != nil
            photoFeedback = L("已指定 \(targets.count) 张照片")
            isEditingArchive = false
            await refreshPhotos(preserving: browsing)
        } catch { isEditingArchive = false; throw error }
    }

    func associateSelectedPhotos(observationID: UUID, undoManager: UndoManager?, ids: Set<UUID>? = nil) async throws {
        let selectedPhotoIDs = ids ?? activeSelectedPhotoIDs
        guard !isBusy, !activePhotoSelectionIsUpdating, let root = snapshot?.root, !selectedPhotoIDs.isEmpty, selectedPhotoIDs.count <= 500 else {
            throw PhotoEditingError.invalid(L("每批请选择 1–500 张照片。"))
        }
        let browsing = PhotoSelectionSnapshot(self)
        isEditingArchive = true
        do {
            let store = try await workspace.library()
            var targets: [PhotoEditToken] = []
            for id in selectedPhotoIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
                let detail = try await store.photoDetail(id: id)
                guard detail.photo.fields.mediaRole == .personal else {
                    throw PhotoEditingError.invalid(L("外部参考图片不能关联观察记录。"))
                }
                if !detail.observations.contains(where: { $0.observation.id == observationID }) { targets.append(detail.editToken) }
            }
            guard !targets.isEmpty else {
                photoFeedback = L("所选照片已关联此观察记录。"); isEditingArchive = false; return
            }
            var edit = PhotoEdit(); edit.addObservations = [observationID]
            try await store.editPhotos(targets, edit: edit)
            var updated: [PhotoEditToken] = []
            for token in targets { updated.append(try await store.photoDetail(id: token.photoID).editToken) }
            var removal = PhotoEdit(); removal.removeObservations = [observationID]
            let tokens = updated, taken = removal
            undoManager?.registerUndo(withTarget: self) { target in
                // Existing edit tokens make the whole undo fail safely if any selection changed.
                Task { @MainActor in await target.undo(in: root, saying: L("已撤销观察记录的关联。")) { try await $0.editPhotos(tokens, edit: taken) } }
            }
            undoManager?.setActionName(L("关联观察记录"))
            photoAssociationCanUndo = undoManager != nil
            photoFeedback = L("已将 \(targets.count) 张照片关联至观察记录"); photoError = nil
            isEditingArchive = false
            await refreshPhotos(preserving: browsing)
        } catch { isEditingArchive = false; throw error }
    }

    /// `operation` says it otherwise when there is more to say.
    private func undo(in root: URL, saying feedback: String, _ operation: (LibraryStore) async throws -> Void) async {
        guard !isBusy, snapshot?.root == root else { return }
        let browsing = PhotoSelectionSnapshot(self)
        isEditingArchive = true
        do {
            try await operation(workspace.library()); photoFeedback = feedback; photoError = nil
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
        undoManager?.setActionName(value ? L("标为非鸟类") : L("取消非鸟类"))
        photoAssociationCanUndo = undoManager != nil
        photoFeedback = value ? L("已将 \(ids.count) 张标为非鸟类") : L("已取消 \(ids.count) 张的非鸟类标记")
    }

    /// The viewer keeps the photos it was opened with: read again, or its inspector would go on saying what they were before.
    func refreshViewer() async {
        guard let context = photoBrowserContext, let store = try? await workspace.library(), let fresh = try? await store.photos(ids: Set(context.photoIDs)), photoBrowserContext == context else { return }
        photoBrowserContext = PhotoBrowserContext(photoIDs: context.photoIDs, backTitle: context.backTitle, photos: fresh)
    }
    private func refreshPhotos(preserving browsing: PhotoSelectionSnapshot) async {
        await refreshViewer()
        await refresh()
        guard snapshot?.root == browsing.root, photoFilter == browsing.filter,
              selectedPersonID == browsing.personID, photoImportPaths == browsing.importPaths else { return }
        // Editing should not discard loaded pages or a selection that still matches the filter.
        _ = await readPhotoWall(to: browsing.loadedCount)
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
