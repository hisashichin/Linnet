import Foundation
import LinnetCore

struct AtlasBrowsePreferences: Codable {
    var photos = PhotoBrowseFilter()
}

extension AppModel {
    private func browsePreferencesKey(person: UUID?) -> String? {
        guard let snapshot else { return nil }
        return "atlas.filters.v1." + snapshot.manifest.libraryID.uuidString + "." + snapshot.root.standardizedFileURL.path + "." + (person?.uuidString ?? "joint")
    }
    func persistBrowsePreferences(person: UUID? = nil, useCurrentPerson: Bool = true) {
        guard !isRestoringBrowsePreferences, let key = browsePreferencesKey(person: useCurrentPerson ? selectedPersonID : person) else { return }
        var value = AtlasBrowsePreferences()
        value.photos = photoFilter
        // Navigation context is transient; opening evidence must not become a saved restriction.
        value.photos.observationID = nil
        // A search is for now: kept while the app is open, for each member, and gone when it is opened again.
        photoSearches[key] = (photoFilter.search, photoFilter.searchWords)
        value.photos.search = ""; value.photos.searchWords = nil
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
    func restoreBrowsePreferences() {
        let previous = isRestoringBrowsePreferences; isRestoringBrowsePreferences = true
        defer { isRestoringBrowsePreferences = previous }
        let saved = browsePreferencesKey(person: selectedPersonID).flatMap { UserDefaults.standard.data(forKey: $0) }.flatMap { try? JSONDecoder().decode(AtlasBrowsePreferences.self, from: $0) } ?? AtlasBrowsePreferences()
        photoFilter = saved.photos
        // Those kept by earlier versions are dropped too.
        let search = browsePreferencesKey(person: selectedPersonID).flatMap { photoSearches[$0] }
        photoFilter.search = search?.words ?? ""; photoFilter.searchWords = search?.read
        photoImportPaths = nil
        photoBrowseTask?.cancel(); photoBrowseRequestID = UUID()
    }
    func clearPhotoFilters() {
        let alone = photoImportPaths != nil
        photoImportPaths = nil; photoFilter.clearFilters()
        // Shown alone, they are no part of the filter, and with that as it was nothing reads the wall again.
        if alone { if selection == .photos { clearPhotoSelection() }; schedulePhotoBrowse() }
    }
    func loadFilterTaxa() async {
        guard let root = snapshot?.root else { return }
        if filterTaxaRoot == root { return }
        do {
            var all: [Taxon] = []; var offset = 0
            let store = try await workspace.library()
            while true {
                let page = try await store.taxa(limit: 500, offset: offset); all += page
                if page.count < 500 { break }; offset += page.count
                try Task.checkCancellation()
            }
            guard root == snapshot?.root else { return }
            settle(\.filterTaxa, all); filterTaxaRoot = root; settle(\.filterTaxaError, nil)
        } catch { if root == snapshot?.root { filterTaxaError = describe(error) } }
    }
}
