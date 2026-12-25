import NatureAtlasCore
import SwiftUI

struct PhotoEditorSelection: Identifiable {
    let id = UUID()
    let details: [PhotoDetail]
    /// Opened from 待核对 to settle when the photo was taken: that is all the window shows at first, and saving the time
    /// already there confirms it.
    var correctsCapture = false
    /// The original each photo was made from, where it is known: its time is the one to put right, and the photo's follows.
    var originals: [UUID: OriginalPhoto] = [:]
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

    func editSelectedPhotos(ids: Set<UUID>? = nil, correctsCapture: Bool = false) async {
        guard !isBusy, !activePhotoSelectionIsUpdating else { return }
        let targets = ids ?? activeSelectedPhotoIDs
        guard !targets.isEmpty, targets.count <= 500 else { photoError = L("每批请选择 1–500 张照片。"); return }
        isEditingArchive = true; defer { isEditingArchive = false }
        do {
            let store = try await workspace.library()
            var details: [PhotoDetail] = []
            for id in targets.sorted(by: { $0.uuidString < $1.uuidString }) { details.append(try await store.photoDetail(id: id)) }
            var originals: [UUID: OriginalPhoto] = [:]
            for (person, theirs) in Dictionary(grouping: details.map(\.photo), by: \.fields.photographerPersonID) {
                guard let person else { continue }
                originals.merge(try await store.originals(of: Set(theirs.map(\.id)), among: outingsModel.knownOriginals(person, in: self), personID: person)) { a, _ in a }
            }
            photoEditorSelection = PhotoEditorSelection(details: details, correctsCapture: correctsCapture, originals: originals)
        } catch { photoError = describe(error) }
    }

    func savePhotoEdit(_ selection: PhotoEditorSelection, edit: PhotoEdit) async throws {
        guard !isBusy else { throw AtlasDataError.operationInProgress }
        isEditingArchive = true
        var retimed = Set<UUID>()
        do {
            let library = try await workspace.library()
            // One time for a shot: said of the original, it is the finished photo's too. What the file says already is only
            // confirmed, on the photo itself.
            let time: String?? = if case .set(let value) = edit.correctedCaptureLocal { .some(value) } else { nil }
            let onOriginals = selection.details.filter { detail in time.map { time in selection.originals[detail.photo.id] != nil && (time == nil || time != detail.photo.fields.captureLocal) } ?? false }
            let moved = Set(onOriginals.map(\.photo.id)), others = selection.details.filter { !moved.contains($0.photo.id) }
            var rest = edit
            // Back to the file's time: one given to the photo alone goes as well.
            if time != .some(nil) { rest.correctedCaptureLocal = .unchanged; rest.correctedOffsetMinutes = .unchanged }
            if !onOriginals.isEmpty, !rest.isEmpty { _ = try await library.editPhotos(onOriginals.map(\.editToken), edit: rest) }
            if !others.isEmpty { _ = try await library.editPhotos(others.map(\.editToken), edit: edit) }
            let zone: Int64? = if case .set(let value) = edit.correctedOffsetMinutes { value } else { nil }
            for (person, theirs) in Dictionary(grouping: onOriginals, by: \.photo.fields.photographerPersonID) {
                guard let person, let time else { continue }
                let said = try await library.originalPlaces(personID: person)
                let undo = try await library.setOriginalPlaces(theirs.map { detail in
                    let original = selection.originals[detail.photo.id]!
                    return (original, OriginalPlaceNote(capturedAt: time, outing: said[OriginalNoteKey(original)]?.outing, offset: zone == detail.photo.fields.utcOffsetMinutes ? nil : zone))
                }, personID: person)
                if undo.changesTimes { retimed.insert(person) }
            }
        } catch { isEditingArchive = false; throw error }
        isEditingArchive = false; photoError = nil
        for person in retimed where await outingsModel.writeCaptureTimes(person, in: self) { OutingsModel.tellLightroom() }
        await refreshViewer()
        if retimed.isEmpty { await refresh() } else { await outingsModel.placesChanged(self, works: true) }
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
            // Said last, it stands over what was chosen in 封面和裁切 before; that window then starts with it.
            if let person = selectedPersonID { try await store.setSpeciesCoverChoice(CoverChoice(picture: .work(photoID), crop: nil), personID: person, taxonID: taxonID) }
            if let snapshot { await personalLifeDex.load(store: store, root: snapshot.root, people: snapshot.people) }
        } catch { photoError = describe(error) }
    }

    /// 封面和裁切 of a species, saved: the picture and its cut, or nil for the app's own choice.
    func saveSpeciesCover(taxonID: UUID, personID: UUID, _ choice: CoverChoice?) async {
        do {
            let store = try await workspace.library()
            // A finished photo is marked as the cover, as 设为物种封面 does. Going back takes the mark off this member's photo,
            // not off another's.
            var marks: UUID?? = nil
            if case .work(let id)? = choice?.picture { marks = .some(id) }
            else if choice == nil, let marked = try await store.markedSpeciesCover(taxonID: taxonID), personalLifeDex.cards.first(where: { $0.id == taxonID }).map({ personalLifeDex.holds(marked, $0, person: personID) }) == true { marks = .some(nil) }
            if let marks { try await setCover(try await store.speciesDetail(taxonID: taxonID, personID: personID), photoID: marks) }
            try await store.setSpeciesCoverChoice(choice, personID: personID, taxonID: taxonID)
            await personalLifeDex.refreshOriginalCovers(store: store)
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
