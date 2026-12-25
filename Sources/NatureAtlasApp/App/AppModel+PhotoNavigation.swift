import Foundation
import NatureAtlasCore

/// A photo viewer put aside when its page was left, to be shown again on coming back.
struct ParkedViewer {
    let photoID: UUID
    let context: PhotoBrowserContext?
}

struct PhotoBrowserContext: Equatable {
    let photoIDs: [UUID]
    /// The viewer's back button: where it goes back to, short (a species when opened from its page); nil for the page.
    let backTitle: String?
    /// The photos themselves where the opener had them (the wall, a species' works), for the viewer's day strip and
    /// its inspector.
    let photos: [UUID: Photo]

    init(photoIDs: [UUID], backTitle: String? = nil, photos: [Photo] = []) {
        var seen = Set<UUID>()
        self.photoIDs = photoIDs.filter { seen.insert($0).inserted }
        self.backTitle = backTitle
        self.photos = Dictionary(photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

enum PhotoQuickCommand: Equatable {
    case rating(Int64?)
    case toggleFeatured

    init?(characters: String) {
        if characters.lowercased() == "f" { self = .toggleFeatured }
        else if characters.count == 1, let value = Int64(characters), (0...5).contains(value) {
            self = .rating(value == 0 ? nil : value)
        } else { return nil }
    }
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
                                                  backTitle: backTitle, photos: list)
        photoBrowserID = id
    }

    /// The photo viewer sits over the page; back on the wall the last photo looked at is chosen and brought into view.
    var isViewingPhoto: Bool { photoBrowserID != nil }
    func closePhotoViewer() {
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
        let left = context.photoIDs.filter { !gone.contains($0) }, at = context.photoIDs.firstIndex(of: id) ?? 0
        guard let next = gone.contains(id) ? context.photoIDs[at...].first(where: { !gone.contains($0) }) ?? left.last : id else { closePhotoViewer(); return }
        photoBrowserContext = PhotoBrowserContext(photoIDs: left, backTitle: context.backTitle, photos: left.compactMap { context.photos[$0] })
        photoBrowserID = next
    }

    func performPhotoQuickCommand(_ command: PhotoQuickCommand, ids: Set<UUID>) async {
        guard !isBusy, !activePhotoSelectionIsUpdating, !ids.isEmpty, ids.count <= 500 else { return }
        var edit = PhotoEdit()
        switch command {
        case .rating(let rating): edit.rating = .set(rating)
        case .toggleFeatured:
            do {
                let store = try await workspace.library()
                var allFeatured = true
                for id in ids {
                    let detail = try await store.photoDetail(id: id)
                    if !detail.photo.fields.isFeatured { allFeatured = false; break }
                }
                edit.featured = .set(!allFeatured)
            } catch { photoError = describe(error); return }
        }
        await quickPhotoEdit(edit, ids: ids)
    }
}
