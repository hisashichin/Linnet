import LinnetCore
import SwiftUI

extension AppModel {
    /// The lists behind 添加, and their counts. (The statistics page reads the outings and the atlas itself: no report is read here.)
    func reloadReviewData() async { await reloadInbox() }
    func resetReviewState() {
        inboxRequest = UUID(); statisticsYear = nil
        inboxEntries = []; inboxCounts = []; organizeSpeciesNames = [:]; inboxTotal = 0; inboxError = nil
        inboxCategory = .unassociatedPhotos; organizeSection = nil; organizeTrail = []; organizeOrigin = nil; importedChecklists = [:]; inboxIncludesReferences = false
        inboxPhotos = []; selectedInboxPhotoIDs = []; selectedInboxPhotoID = nil
        inboxPhotoScrollAnchorID = nil; inboxPhotoSelectionAnchorID = nil; inboxPhotoScope = nil; inboxScopeName = L("所选照片"); isBrowsingInbox = false
        requestedMappingID = nil; verification = nil
    }
    /// The counts of what is left, by category.
    var organizeCounts: [InboxCategory: Int] { Dictionary(inboxCounts.map { ($0.category, $0.count) }, uniquingKeysWith: +) }
    /// The inbox list behind the shown page, when it is one (the works to identify, the imports or records to look at).
    var inboxTask: InboxCategory? { selection?.page == .inbox ? organizeSection?.inboxCategory : nil }
    /// With nothing left to identify, the works list shows the latest imported works and their species instead.
    var showsRecentWorks: Bool { inboxTask == .unidentifiedPhotos && inboxPhotoScope == nil && organizeCounts[.unidentifiedPhotos] == 0 && !inboxCounts.isEmpty }
    /// Whether the list has a further page to read. The latest works come in one go and hold no list entries (their
    /// count is the works shown), so counting entries against that total offered "载入更多 · 57 / 57" with nothing to add.
    var inboxHasMore: Bool { !showsRecentWorks && inboxEntries.count < inboxTotal }

    func reloadInbox(loadMore: Bool = false) async {
        let request = UUID(); inboxRequest = request; let root = snapshot?.root
        isBrowsingInbox = true
        defer { if request == inboxRequest { isBrowsingInbox = false } }
        var filter = InboxFilter(); filter.personID = selectedPersonID; filter.includeExternalReferences = inboxIncludesReferences
        do {
            let store = try await workspace.library()
            let counts = try await store.inboxCounts(filter)
            guard request == inboxRequest, root == snapshot?.root else { return }
            inboxCounts = counts
            // The counts decide the item shown when none is picked; an import's own page loads nothing here.
            guard let category = inboxTask else { inboxError = nil; return }
            inboxCategory = category
            if showsRecentWorks { try await loadRecentWorks(store, request: request, root: root); return }
            organizeSpeciesNames = [:]
            let scope = category.isPhotoTask ? inboxPhotoScope : nil
            let page = try await store.inbox(category, filter: filter, offset: loadMore ? inboxEntries.count : 0)
            var entries = loadMore ? inboxEntries + page.entries : page.entries
            var total = page.total
            if let scope {
                entries = page.entries
                var scanned = entries.count
                while scanned < page.total {
                    let next = try await store.inbox(category, filter: filter, offset: scanned)
                    guard request == inboxRequest, !next.entries.isEmpty else { return }
                    entries += next.entries; scanned += next.entries.count
                }
                entries = entries.filter { $0.photoID.map(scope.contains) == true }
                total = entries.count
            }
            var photos: [Photo] = []
            if category.isPhotoTask {
                for entry in entries {
                    guard request == inboxRequest else { return }
                    if let id = entry.photoID { photos.append(try await store.photoDetail(id: id).photo) }
                }
            }
            guard request == inboxRequest, root == snapshot?.root else { return }
            inboxEntries = entries; inboxTotal = total; inboxPhotos = photos; inboxError = nil
            keepVisibleInboxSelection()
        } catch { if request == inboxRequest { inboxError = describe(error) } }
    }
    /// The latest works that came in (new works from the works folder, or an earlier import), each with its species.
    private func loadRecentWorks(_ store: LibraryStore, request: UUID, root: URL?) async throws {
        var photos: [Photo] = [], names: [UUID: String] = [:]
        // As every other page names a species: in the language chosen in 设置, eBird's own name filling in for a missing one.
        let preference = SpeciesNamePreference(rawValue: UserDefaults.standard.string(forKey: SpeciesNamePreference.key) ?? "") ?? .automatic
        await personalLifeDex.loadNames(preference.language(), store: store)
        let batch = importBatches.first(where: { $0.readyCount > 0 })
        let arrival = WorksFolderStatus.shared.arrivals.first { $0.personID == selectedPersonID }
        var ids: [UUID] = []
        if let arrival, batch.map({ $0.createdAt < arrival.latest }) ?? true {
            ids = arrival.photoIDs
        } else if let batch {
            let paths = Set(try await store.photoImportItems(batchID: batch.id, personID: selectedPersonID).filter { $0.status == "ready" }.compactMap(\.relativePath))
            var filter = PhotoBrowseFilter(); filter.personID = selectedPersonID
            ids = paths.isEmpty ? [] : try await store.photoIDs(matching: filter, relativePaths: paths)
        }
        do {
            for id in ids.prefix(120) {
                guard request == inboxRequest else { return }
                let detail = try await store.photoDetail(id: id)
                photos.append(detail.photo)
                names[id] = detail.isNonBird ? L("非鸟类")
                    : detail.taxa.map { personalLifeDex.names($0.taxon, preference: preference).primary }.joined(separator: L("、"))
            }
            photos.sort { (PhotoTimeline.captured($0) ?? "") > (PhotoTimeline.captured($1) ?? "") }
        }
        guard request == inboxRequest, root == snapshot?.root else { return }
        inboxEntries = []; inboxTotal = photos.count; inboxPhotos = photos; organizeSpeciesNames = names; inboxError = nil
        keepVisibleInboxSelection()
    }
    private func keepVisibleInboxSelection() {
        let visible = Set(inboxPhotos.map(\.id))
        selectedInboxPhotoIDs.formIntersection(visible)
        if selectedInboxPhotoID.map(selectedInboxPhotoIDs.contains) != true {
            selectedInboxPhotoID = inboxPhotos.first { selectedInboxPhotoIDs.contains($0.id) }?.id
        }
    }
    /// Back to what 添加 opens on: the two ways in, and what was added lately. A batch that is done is put away.
    func showAddPage() {
        PhotoCopyStatus.shared.clearFinished(); justImported = nil; organizeSection = nil; organizeTrail = []; organizeOrigin = nil; inboxPhotoScope = nil
        if selection != .inbox { navigate(to: .inbox) }
    }
    /// Where the open page of 添加 leads back to: the page it was opened from, there or elsewhere in the app. Nil where there is
    /// none: on what 添加 opens on, and while a batch is on its way in, which is finished or cancelled.
    var organizeBackTitle: String? {
        guard let section = organizeSection, section.isPage else { return nil }
        return organizeTrail.last?.backTitle ?? originSpeciesName ?? (organizeOrigin ?? .inbox).title
    }
    /// A species' page that sent here to settle something, by its name, as the viewer opened there leads back.
    private var originSpeciesName: String? {
        organizeOrigin == .species ? personalLifeDex.state.path.last.flatMap(speciesName) : nil
    }
    func leaveOrganizePage() {
        guard organizeBackTitle != nil else { return }
        inboxPhotoScope = nil
        if let last = organizeTrail.popLast() { let trail = organizeTrail; openOrganize(last); organizeTrail = trail }
        else if let origin = organizeOrigin { organizeSection = nil; navigate(to: origin) }
        else { showAddPage() }
    }
    /// A batch given up before it was added, or with nothing new in it: back to the page it was begun on, as that was left. Begun on
    /// 添加, or gone on with there after another page was looked at, it ends there.
    func leaveBatch() {
        organizeSection = nil
        if selection == .inbox, let origin = organizeOrigin { navigate(to: origin) }
    }
    /// Shows one page of 添加: a batch on its way in, what came in, or something left to look at.
    func openOrganize(_ section: OrganizeSection) {
        if selection != .inbox { organizeTrail = []; organizeOrigin = selection }
        // A batch is shown once while it is read and again when it is, begun where it was all the same.
        else if let shown = organizeSection, shown.isPage == section.isPage { if shown.isPage, shown != section { organizeTrail.append(shown) } }
        else { organizeTrail = []; organizeOrigin = nil }
        organizeSection = section; csvRefusal = nil
        switch section {
        case .csvBatch(let id): selectedCSVBatchID = id
        case .jpegBatch(let id): selectedImportBatchID = id
        default: break
        }
        if section != .unidentified { inboxPhotoScope = nil }
        if selection != .inbox { parkedViewers[.inbox] = nil; navigate(to: .inbox) }
        isInspectorPresented = supportsInspector && inspectorPreference
    }
    /// Asks about what needs the person, one thing after another, from the first; `kind` comes before the other.
    func askQuestions(_ kind: AddAsk.Kind = .photos) {
        AddAsking.shared.end(before: kind); openOrganize(.questions)
    }
    /// What the person was sent to do: the works to identify come with the side they are named in, closed by hand before or not.
    func dealWith(_ section: OrganizeSection) {
        openOrganize(section)
        if section == .unidentified { isInspectorPresented = true }
    }
    /// The works to identify, all of them or only some (from the works wall or an import).
    func openInbox(photos ids: Set<UUID>? = nil, scopeName: String = L("所选照片")) async {
        inboxPhotoScope = ids; inboxScopeName = scopeName
        inboxEntries = []; inboxPhotos = []; inboxTotal = 0
        openOrganize(.unidentified)
        await reloadInbox()
    }
    func openInboxEntry(_ entry: InboxEntry) async {
        if let photo = entry.photoID, entry.photoImportBatchID == nil { await editSelectedPhotos(ids: [photo]); return }
        if let observation = entry.observationID {
            await openOuting(forObservation: observation); return
        }
        if let mapping = entry.mappingID { requestedMappingID = mapping; openOrganize(.mappings); return }
        if let batch = entry.photoImportBatchID { openOrganize(.jpegBatch(batch)); await reloadImportLog(); return }
        if let batch = entry.observationImportBatchID { openOrganize(.csvBatch(batch)); await reloadCSVLog() }
    }
}
