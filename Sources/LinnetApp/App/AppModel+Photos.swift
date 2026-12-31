import AppKit
import LinnetCore
import UniformTypeIdentifiers

extension AppModel {
    var defaultPhotographerID: UUID? {
        let active = snapshot?.people.filter(\.isActive) ?? []
        return active.first { $0.id == selectedPersonID }?.id ?? active.first?.id
    }

    func recoverPhotos() async {
        guard !isBusy else { return }
        isImportingPhotos = true; photoError = nil
        do {
            let count = try await workspace.library().recoverPhotoImports()
            photoMessage = L("检查完成，补全 \(count) 张照片。")
        } catch { PhotoCopyStatus.shared.show(describe(error)) }
        isImportingPhotos = false
        await refresh()
    }

    /// What the works wall shows, as the library is asked for it.
    func photoWallFilter() -> PhotoBrowseFilter {
        var filter = photoFilter; filter.personID = selectedPersonID
        // The works wall is a timeline grouped by day, so it always reads by capture date: newest first, or oldest first
        // when its order pill says so.
        filter.sort = .captured; filter.direction = photoWallOldestFirst ? .ascending : .descending
        // Each word may be a bird's name in any language the atlas knows it by (the library's own taxa often carry only
        // the scientific and English names), a place (the days of its outings), a date, or plain text.
        if let only = photoOnlySpecies {
            // A species page's link: that one species, whatever else its name is contained in. The library may not know it by the name shown.
            filter.taxonID = only; filter.search = ""
        } else if !filter.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            filter.searchWords = PhotoSearch.words(filter.search, birds: personalLifeDex.taxonIDs(matchingName:), outings: outingsModel.outings)
        }
        return filter
    }

    /// Reads the wall on until it holds this many photos, for a jump to a year not read yet. False when it could not.
    func readPhotoWall(to count: Int) async -> Bool {
        guard photoImportPaths == nil, photoLibrary.count < count, hasMorePhotos else { return true }
        let request = UUID(); photoBrowseRequestID = request
        let libraryID = snapshot?.manifest.libraryID, filter = photoWallFilter()
        isBrowsingPhotos = true
        defer { if request == photoBrowseRequestID { isBrowsingPhotos = false } }
        do {
            let store = try await workspace.library()
            var more: [Photo] = [], total = photoTotal
            while photoLibrary.count + more.count < count {
                let read = photoLibrary.count + more.count, page = try await store.browsePhotos(filter, limit: min(10_000, max(500, count - read)), offset: read)
                guard request == photoBrowseRequestID, libraryID == snapshot?.manifest.libraryID else { return false }
                total = page.total
                guard !page.photos.isEmpty else { break }
                more += page.photos
            }
            // Fewer than there were when the wall was first read: that is the end, or the viewer over it would ask for the rest for ever.
            photoLibrary += more; settle(\.photoTotal, total); hasMorePhotos = photoLibrary.count < total
            return true
        } catch {
            if request == photoBrowseRequestID, libraryID == snapshot?.manifest.libraryID { photoBrowseError = describe(error) }
            return false
        }
    }

    func reloadPhotoLibrary(loadMore: Bool = false) async {
        // A reload asked for directly reads the current filter, so a debounced one still waiting (from typing in the
        // search) has nothing left to do; left waiting, it started during a slow reload and threw its result away.
        if !loadMore { photoBrowseTask?.cancel(); photoBrowseTask = nil }
        let request = UUID(); photoBrowseRequestID = request
        let libraryID = snapshot?.manifest.libraryID
        isBrowsingPhotos = true
        defer { if request == photoBrowseRequestID { isBrowsingPhotos = false } }
        let filter = photoWallFilter()
        do {
            let store = try await workspace.library()
            let photos: [Photo], total: Int
            if let paths = photoImportPaths {
                let place = Dictionary(uniqueKeysWithValues: try await store.photoIDs(matching: filter, relativePaths: paths).enumerated().map { ($1, $0) })
                photos = try await store.photos(ids: Set(place.keys)).sorted { place[$0.id]! < place[$1.id]! }; total = photos.count
            } else {
                let page = try await store.browsePhotos(filter, limit: 200, offset: loadMore ? photoLibrary.count : 0)
                photos = page.photos; total = page.total
            }
            let days = loadMore ? photoDays : photoImportPaths == nil ? try await store.photoCountsByCaptureDay(filter) : nil
            guard request == photoBrowseRequestID, libraryID == snapshot?.manifest.libraryID else { return }
            settle(\.photoDays, days)
            settle(\.photoLibrary, loadMore && photoImportPaths == nil ? photoLibrary + photos : photos); settle(\.photoTotal, total); settle(\.hasMorePhotos, photoLibrary.count < total)
            settle(\.photoBrowseError, nil)
            if total > 0 { found(.photos, empty: false) } else if photoImportPaths == nil, photoFilter.search.isEmpty, !photoFilter.hasFilters { found(.photos, empty: true) }
            // A photo linked to an observation in the editor now belongs to that observation's outing.
            if !loadMore { await outingsModel.reloadPhotoLinks(store) }
            if !selectedPhotoIDs.isEmpty {
                let validIDs = try await store.photoIDs(matching: filter, relativePaths: photoImportPaths)
                guard request == photoBrowseRequestID, libraryID == snapshot?.manifest.libraryID else { return }
                selectedPhotoIDs.formIntersection(Set(validIDs))
            }
            if selectedPhotoID.map({ !selectedPhotoIDs.contains($0) }) ?? true {
                selectedPhotoID = photoLibrary.first(where: { selectedPhotoIDs.contains($0.id) })?.id
            }
            settle(\.importBatches, try await store.photoImportBatches(personID: selectedPersonID))
            settle(\.photoRecoveryCount, try await store.photoRecoveryCount())
            if selectedImportBatchID == nil || !importBatches.contains(where: { $0.id == selectedImportBatchID }) { selectedImportBatchID = importBatches.first?.id }
            await reloadImportLog()
        } catch {
            if request == photoBrowseRequestID, libraryID == snapshot?.manifest.libraryID { photoBrowseError = describe(error) }
        }
    }

    func reloadImportLog() async {
        guard let selectedImportBatchID else { importLogItems = []; return }
        do { settle(\.importLogItems, try await workspace.library().photoImportItems(batchID: selectedImportBatchID, personID: selectedPersonID)) }
        catch { photoError = describe(error) }
    }

    /// Asked for on every page a photo is on, so a reason it cannot be is said at the window's foot, over the viewer too.
    func revealPhoto(_ id: UUID) async {
        do {
            let url = try await workspace.library().originalPhotoURL(id: id)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { PhotoCopyStatus.shared.show(describe(error)) }
    }

    func imageData(for id: UUID, large: Bool = false, maxPixelSize: Int? = nil, expectedLibraryID: UUID? = nil) async throws -> Data {
        let store = try await workspace.library()
        if let expectedLibraryID, await store.snapshotIdentity() != expectedLibraryID { throw CancellationError() }
        return try await store.photoImageData(id: id, maxPixelSize: maxPixelSize ?? (large ? 4096 : 640))
    }

    func browseImportedPhotos(onlyNew: Bool = false, toInbox: Bool = false) async {
        guard !isBusy, let root = snapshot?.root, let batchID = selectedImportBatchID else { return }
        do {
            var paths = Set(importLogItems.filter { $0.status == "ready" || (!onlyNew && $0.status == "duplicate") }.compactMap(\.relativePath))
            if !onlyNew, importLogItems.contains(where: { $0.status == "duplicate" && $0.relativePath == nil }) {
                let hashes = try await Task.detached { try ImportBatchSelection.duplicateHashes(root: root, batchID: batchID) }.value
                guard !hashes.isEmpty else { throw PhotoEditingError.invalid(L("无法确定已存在的照片，请在照片页查看。")) }
                let store = try await workspace.library(); var offset = 0
                while true {
                    let page = try await store.photos(limit: 500, offset: offset)
                    paths.formUnion(page.filter { hashes.contains($0.fields.sha256) && $0.fields.fileState == .ready }.map { $0.fields.relativePath })
                    if page.count < 500 { break }; offset += page.count; try Task.checkCancellation()
                }
            }
            guard snapshot?.root == root, selectedImportBatchID == batchID else { return }
            // There is no joint view: show the batch as the member who took most of its photos.
            let store = try await workspace.library()
            var ids = Set<UUID>(), owners: [UUID: Int] = [:], offset = 0
            while true {
                let page = try await store.photos(limit: 500, offset: offset)
                for photo in page where paths.contains(photo.fields.relativePath) {
                    ids.insert(photo.id)
                    if let owner = photo.fields.photographerPersonID { owners[owner, default: 0] += 1 }
                }
                if page.count < 500 { break }; offset += page.count
            }
            guard snapshot?.root == root, selectedImportBatchID == batchID else { return }
            if let owner = owners.max(by: { $0.value < $1.value })?.key, perspectivePeople.contains(where: { $0.id == owner }) { selectedPersonID = owner }
            if toInbox {
                await openInbox(photos: ids, scopeName: L("本批新增照片"))
            } else {
                navigate(to: .photos) { photoImportPaths = paths; photoPathsTitle = L("导入批次"); photoFilter = PhotoBrowseFilter() }
                await reloadPhotoLibrary()
            }
        } catch { photoError = describe(error) }
    }
}

extension AppModel {
    /// Looks at one of these finished photos large, over the page, with the others on either side of it in this order.
    func viewPhotos(_ ids: [UUID], at id: UUID) async {
        do {
            let place = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            let photos = try await workspace.library().photos(ids: Set(ids)).sorted { place[$0.id] ?? 0 < place[$1.id] ?? 0 }
            if photos.contains(where: { $0.id == id }) { openPhotoBrowser(id, photos: photos) }
        } catch { PhotoCopyStatus.shared.show(describe(error)) }
    }
    /// The photos page with these finished photos alone, under what they are ("2026年12月2日 · 上野恩賜公園"), until 清除 or until it is left.
    func showPhotos(_ ids: Set<UUID>, title: String) async {
        guard !ids.isEmpty else { return }
        do {
            let paths = Set(try await workspace.library().photos(ids: ids).map(\.fields.relativePath))
            navigate(to: .photos) { photoImportPaths = paths; photoPathsTitle = title; photoFilter = PhotoBrowseFilter() }
            await reloadPhotoLibrary()
        } catch { PhotoCopyStatus.shared.show(describe(error)) }
    }
}
