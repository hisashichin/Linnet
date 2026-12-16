import NatureAtlasCore
import SwiftUI

struct PhotoEditorSelection: Identifiable {
    let id = UUID()
    let details: [PhotoDetail]
    var initialObservations: [Observation] = []
}

extension AppModel {
    func schedulePhotoBrowse() {
        guard !isRestoringBrowsePreferences else { return }
        photoBrowseTask?.cancel(); photoBrowseRequestID = UUID()
        isBrowsingPhotos = true
        photoBrowseTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            // From here on it is an ordinary reload, which a later direct one may supersede.
            self?.photoBrowseTask = nil
            await self?.reloadPhotoLibrary()
        }
    }

    func selectPhoto(_ id: UUID, extending: Bool, range: Bool) {
        guard activePhotos.contains(where: { $0.id == id }) else { return }
        photoSelectionRequestID = UUID()
        if range, let anchor = activePhotoSelectionAnchorID,
           let a = activePhotos.firstIndex(where: { $0.id == anchor }), let b = activePhotos.firstIndex(where: { $0.id == id }) {
            let span = Set(activePhotos[min(a,b)...max(a,b)].map(\.id))
            if extending { activeSelectedPhotoIDs.formUnion(span) } else { activeSelectedPhotoIDs = span }
        } else if extending {
            if activeSelectedPhotoIDs.contains(id) { activeSelectedPhotoIDs.remove(id) } else { activeSelectedPhotoIDs.insert(id) }
            activePhotoSelectionAnchorID = id
        } else { activeSelectedPhotoIDs = [id]; activePhotoSelectionAnchorID = id }
        activeSelectedPhotoID = activeSelectedPhotoIDs.contains(id) ? id : activePhotos.first(where: { activeSelectedPhotoIDs.contains($0.id) })?.id
    }

    func editSelectedPhotos(ids: Set<UUID>? = nil) async {
        guard !isBusy, !activePhotoSelectionIsUpdating else { return }
        let targets = ids ?? activeSelectedPhotoIDs
        guard !targets.isEmpty, targets.count <= 500 else { photoError = "每批请选择 1–500 张照片。"; return }
        isEditingArchive = true; defer { isEditingArchive = false }
        do {
            let store = try await workspace.library()
            var details: [PhotoDetail] = []
            for id in targets.sorted(by: { $0.uuidString < $1.uuidString }) { details.append(try await store.photoDetail(id: id)) }
            mappingTaxa = try await store.taxa(limit: 10_000)
            photoEditorSelection = PhotoEditorSelection(details: details)
        } catch { photoError = describe(error) }
    }

    func savePhotoEdit(_ selection: PhotoEditorSelection, edit: PhotoEdit) async throws {
        guard !isBusy else { throw AtlasDataError.operationInProgress }
        isEditingArchive = true
        do { _ = try await workspace.library().editPhotos(selection.details.map(\.editToken), edit: edit) }
        catch { isEditingArchive = false; throw error }
        isEditingArchive = false; photoError = nil
        await refresh()
    }

    func scheduleSpecies() {
        speciesTask?.cancel(); speciesRequestID = UUID()
        isBrowsingSpecies = true
        speciesTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            await self?.reloadSpecies()
        }
    }

    func reloadSpecies(loadMore: Bool = false) async {
        let request = UUID(); speciesRequestID = request
        let libraryID = snapshot?.manifest.libraryID
        isBrowsingSpecies = true
        defer { if request == speciesRequestID { isBrowsingSpecies = false } }
        var filter = speciesFilter; filter.personID = selectedPersonID
        do {
            let store = try await workspace.library()
            let requiresCompleteList = speciesPhotoScope != .all || !speciesClassificationSearch.isEmpty || speciesSort != .name
            let page = try await store.speciesLibrary(filter, limit: requiresCompleteList ? 500 : 200, offset: loadMore ? species.count : 0)
            var entries = page.entries
            if requiresCompleteList {
                // Presentation filters must cover every page, never just the first 200 taxa.
                while entries.count < page.total {
                    guard request == speciesRequestID, !Task.isCancelled else { return }
                    let next = try await store.speciesLibrary(filter, limit: 500, offset: entries.count)
                    guard !next.entries.isEmpty else { break }
                    entries += next.entries
                }
                let classification = speciesClassificationSearch.trimmingCharacters(in: .whitespacesAndNewlines)
                entries = entries.filter { entry in
                    let lineage = entry.taxon.fields.lineage
                    let matchesClass = classification.isEmpty || [lineage.kingdom, lineage.phylum, lineage.className, lineage.orderName, lineage.family, lineage.genus].compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(classification)
                    let matchesPhoto = speciesPhotoScope == .all || (speciesPhotoScope == .photographed ? entry.personalPhotoCount > 0 : entry.personalPhotoCount == 0)
                    return matchesClass && matchesPhoto
                }
                if speciesSort == .photos { entries.sort { $0.personalPhotoCount == $1.personalPhotoCount ? $0.taxon.fields.scientificName < $1.taxon.fields.scientificName : $0.personalPhotoCount > $1.personalPhotoCount } }
                if speciesSort == .firstObserved { entries.sort { ($0.firstObservedOn ?? "9999", $0.taxon.fields.scientificName) < ($1.firstObservedOn ?? "9999", $1.taxon.fields.scientificName) } }
            }
            guard request == speciesRequestID, libraryID == snapshot?.manifest.libraryID else { return }
            species = loadMore && !requiresCompleteList ? species + entries : entries
            speciesTotal = requiresCompleteList ? entries.count : page.total; speciesError = nil
        } catch { if request == speciesRequestID, libraryID == snapshot?.manifest.libraryID { speciesError = describe(error) } }
    }

    func saveTaxon(_ fields: TaxonFields, existing: Taxon?) async throws {
        guard !isBusy else { throw AtlasDataError.operationInProgress }
        isEditingArchive = true
        do { _ = try await workspace.library().saveTaxon(fields, id: existing?.id, expectedRevision: existing?.metadata.revision) }
        catch { isEditingArchive = false; throw error }
        isEditingArchive = false
        await refresh()
    }

    func setCover(_ detail: SpeciesDetail, photoID: UUID?) async throws {
        guard !isBusy else { throw AtlasDataError.operationInProgress }
        isEditingArchive = true
        do { try await workspace.library().setSpeciesCover(taxonID: detail.entry.id, photoID: photoID, expectedCoverStamp: detail.coverStamp) }
        catch { isEditingArchive = false; throw error }
        isEditingArchive = false
        await refresh()
    }

    /// Makes a photo the cover of its species in the atlas (the viewer's "设为…的封面"), then reads the atlas again so its
    /// card shows it at once.
    func setSpeciesCover(taxonID: UUID, photoID: UUID) async {
        do {
            let store = try await workspace.library()
            let detail = try await store.speciesDetail(taxonID: taxonID, personID: selectedPersonID)
            try await setCover(detail, photoID: photoID)
            if let snapshot { await personalLifeDex.load(store: store, root: snapshot.root, people: snapshot.people) }
        } catch { photoError = describe(error) }
    }

    /// A species page's "在照片中查看": the species' name goes into the wall's search, as "在出行中查看" does on 出行, so
    /// the page says what it shows (只看白鹭) and 清除 takes it away; only that species counts (`photoOnlySpecies`).
    func showSpeciesActivityPhotos(_ taxonID: UUID) async {
        let preference = SpeciesNamePreference(rawValue: UserDefaults.standard.string(forKey: SpeciesNamePreference.key) ?? "") ?? .automatic
        let name = personalLifeDex.cards.first { $0.taxon.id == taxonID }.map { personalLifeDex.names($0.taxon, preference: preference).primary }
        photoImportPaths = nil; photoFilter = PhotoBrowseFilter()
        if let name { photoFilter.search = name; photoOnlySpecies = taxonID } else { photoFilter.taxonID = taxonID }
        selection = .photos; await reloadPhotoLibrary()
    }


    func showSpeciesPhotos(_ taxonID: UUID, role: MediaRole? = nil) async {
        photoImportPaths = nil; photoFilter = PhotoBrowseFilter(); photoFilter.taxonID = taxonID; photoFilter.mediaRole = role
        selection = .photos; await reloadPhotoLibrary()
    }

}
