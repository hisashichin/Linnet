import Foundation
import LinnetCore

/// A photo viewer put aside when its page was left, to be shown again on coming back.
struct ParkedViewer {
    let photoID: UUID
    let context: PhotoBrowserContext?
}

struct PhotoBrowserContext: Equatable {
    private(set) var photoIDs: [UUID]
    /// The viewer's back button: where it goes back to, short (a species when opened from its page); nil for the page.
    let backTitle: String?
    /// The photos themselves where the opener had them (the wall, a species' works), for the viewer's day strip and
    /// its inspector.
    private(set) var photos: [UUID: Photo]
    /// What the wall it was opened from shows. The wall is read page by page, and the viewer goes on with it (`readViewerOn`);
    /// nil for a list that was whole from the start.
    let wall: PhotoBrowseFilter?

    init(photoIDs: [UUID], backTitle: String? = nil, photos: [Photo] = [], wall: PhotoBrowseFilter? = nil) {
        var seen = Set<UUID>()
        self.photoIDs = photoIDs.filter { seen.insert($0).inserted }
        self.backTitle = backTitle
        self.photos = Dictionary(photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.wall = wall
    }
    /// The photos after its last one, in the wall's order.
    mutating func append(_ more: some Sequence<Photo>) {
        var known = Set(photoIDs)
        for photo in more where known.insert(photo.id).inserted { photoIDs.append(photo.id); photos[photo.id] = photo }
    }
    mutating func remove(_ gone: Set<UUID>) { photoIDs.removeAll(where: gone.contains); for id in gone { photos[id] = nil } }
    /// The same photos read again.
    mutating func renew(_ fresh: [Photo]) { let known = Set(photoIDs); for photo in fresh where known.contains(photo.id) { photos[photo.id] = photo } }
}

extension AppModel {
    var usesInboxPhotos: Bool { selection == .inbox }
    var activePhotos: [Photo] { usesInboxPhotos ? inboxPhotos : photoLibrary }
    var activePhotoTotal: Int { usesInboxPhotos ? inboxTotal : photoTotal }
    var activeSelectedPhotoIDs: Set<UUID> {
        get { usesInboxPhotos ? selectedInboxPhotoIDs : selectedPhotoIDs }
        set { if usesInboxPhotos { selectedInboxPhotoIDs = newValue } else { selectedPhotoIDs = newValue } }
    }
    var activeSelectedPhotoID: UUID? {
        get { usesInboxPhotos ? selectedInboxPhotoID : selectedPhotoID }
        set { if usesInboxPhotos { selectedInboxPhotoID = newValue } else { selectedPhotoID = newValue } }
    }
    var activePhotoScrollAnchorID: UUID? {
        get { usesInboxPhotos ? inboxPhotoScrollAnchorID : photoScrollAnchorID }
        set { if usesInboxPhotos { inboxPhotoScrollAnchorID = newValue } else { photoScrollAnchorID = newValue } }
    }
    var activePhotoSelectionAnchorID: UUID? {
        get { usesInboxPhotos ? inboxPhotoSelectionAnchorID : photoSelectionAnchorID }
        set { if usesInboxPhotos { inboxPhotoSelectionAnchorID = newValue } else { photoSelectionAnchorID = newValue } }
    }

    var activePhotoSelectionIsUpdating: Bool { usesInboxPhotos ? isBrowsingInbox : isBrowsingPhotos }

    func clearPhotoSelection() {
        photoSelectionRequestID = UUID()
        activeSelectedPhotoIDs = []; activeSelectedPhotoID = nil; activePhotoSelectionAnchorID = nil
    }

    func selectPhotoIDs(_ ids: Set<UUID>, focused: UUID?) {
        let visible = ids.intersection(Set(activePhotos.map(\.id)))
        let primary = focused.flatMap { visible.contains($0) ? $0 : nil } ?? activePhotos.first(where: { visible.contains($0.id) })?.id
        guard activeSelectedPhotoIDs != visible || activeSelectedPhotoID != primary else { return }
        photoSelectionRequestID = UUID()
        activeSelectedPhotoIDs = visible; activeSelectedPhotoID = primary
        activePhotoSelectionAnchorID = primary
    }

    func selectAllFilteredPhotos() async {
        guard !isBusy else { return }
        let request = UUID(); photoSelectionRequestID = request
        let libraryID = snapshot?.manifest.libraryID, person = selectedPersonID, page = selection
        if usesInboxPhotos {
            let category = inboxCategory
            while inboxHasMore {
                let count = inboxEntries.count
                await reloadInbox(loadMore: true)
                guard photoSelectionRequestID == request, page == selection, person == selectedPersonID, category == inboxCategory, libraryID == snapshot?.manifest.libraryID else { return }
                if inboxEntries.count == count { break }
            }
            selectPhotoIDs(Set(activePhotos.map(\.id)), focused: activeSelectedPhotoID ?? activePhotos.first?.id)
            return
        }
        let original = photoFilter, paths = photoImportPaths
        var filter = original; filter.personID = person
        do {
            let ids = try await workspace.library().photoIDs(matching: filter, relativePaths: paths)
            guard photoSelectionRequestID == request, selection == page, selectedPersonID == person, photoFilter == original, photoImportPaths == paths,
                  libraryID == snapshot?.manifest.libraryID else { return }
            activeSelectedPhotoIDs = Set(ids)
            activeSelectedPhotoID = activeSelectedPhotoID.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
            activePhotoSelectionAnchorID = activeSelectedPhotoID
        } catch { photoError = describe(error) }
    }

    func openPhotoBrowser(_ id: UUID, photos: [Photo]? = nil, backTitle: String? = nil) {
        let list = photos ?? activePhotos, ids = list.map(\.id)
        photoBrowserContext = PhotoBrowserContext(photoIDs: ids.contains(id) ? ids : [id],
                                                  backTitle: backTitle, photos: list, wall: photos == nil && !usesInboxPhotos && photoImportPaths == nil ? wallNow : nil)
        photoBrowserID = id
        readViewerOn()
    }

    private var wallNow: PhotoBrowseFilter { var filter = photoFilter; filter.direction = photoWallOldestFirst ? .ascending : .descending; return filter }
    /// How many photos before the last one read the next are asked for: at a held-down arrow's pace they are there in time.
    static let viewerAhead = 60
    /// Opened from the wall, the viewer goes on as far as the wall does. It takes what the wall has read since, and has more read when the
    /// last photo comes near, when the day shown may not be whole yet, and when a refresh left the wall shorter than the viewer.
    func readViewerOn() {
        // Not while the library is read again: the wall may still have a photo just taken out.
        guard !isLoading, let opened = photoBrowserContext, let wall = opened.wall, wall == wallNow, photoImportPaths == nil, let id = photoBrowserID else { return }
        // After the last of them the wall still has: given another species or time meanwhile, the very last may be gone from it.
        let end = photoLibrary.count < opened.photoIDs.count ? nil : opened.photoIDs.reversed().lazy.compactMap { id in self.photoLibrary.lastIndex { $0.id == id } }.first
        if let end, end + 1 < photoLibrary.count { photoBrowserContext?.append(photoLibrary[(end + 1)...]) }
        // Nor again and again where the library cannot be read.
        guard hasMorePhotos, !isBrowsingPhotos, photoBrowseError == nil, let context = photoBrowserContext, let last = context.photoIDs.last else { return }
        let count = context.photoIDs.count, read = photoLibrary.count, day = viewerDay
        guard count - (context.photoIDs.firstIndex(of: id) ?? 0) <= Self.viewerAhead || read < count || day != nil && context.photos[last]?.capturedDay == day else { return }
        Task { if !isBrowsingPhotos, await readPhotoWall(to: max(read, count) + 1), photoLibrary.count > read { readViewerOn() } }
    }

    /// The photo viewer sits over the page; back on the wall the last photo looked at is chosen and brought into view.
    var isViewingPhoto: Bool { photoBrowserID != nil }
    func closePhotoViewer() {
        // On a species' page the photo goes back into its cover first.
        if selection == .species, photoBrowserID != nil, speciesPage.flight.closes(page: speciesPage, model: self) { return }
        endPhotoViewer()
    }
    func endPhotoViewer() {
        guard let id = photoBrowserID else { return }
        if [.photos, .inbox].contains(selection), activePhotos.contains(where: { $0.id == id }) {
            activeSelectedPhotoIDs = [id]; activeSelectedPhotoID = id; activePhotoSelectionAnchorID = id
            photoRevealRequest = id
        }
        photoBrowserID = nil; photoBrowserContext = nil; isPhotoImmersive = false
    }

    /// Photos just taken out are looked at no more: the viewer goes on to the next one, or closes after the last.
    func leaveViewer(of gone: Set<UUID>) {
        guard let id = photoBrowserID, let context = photoBrowserContext, !gone.isDisjoint(with: context.photoIDs) else { return }
        let at = context.photoIDs.firstIndex(of: id) ?? 0
        guard let next = gone.contains(id) ? context.photoIDs[at...].first(where: { !gone.contains($0) }) ?? context.photoIDs.last(where: { !gone.contains($0) }) : id else { endPhotoViewer(); return }
        photoBrowserContext?.remove(gone); photoBrowserID = next
    }
}
