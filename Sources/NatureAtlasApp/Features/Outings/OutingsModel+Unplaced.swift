import Foundation
import NatureAtlasCore

/// The shown member's photos that went to no outing, for 整理's list, its page, and the outing pages near their days.
/// Apart from `OutingsModel`, which publishes on every step of processing.
@MainActor final class UnplacedStatus: ObservableObject {
    static let shared = UnplacedStatus()
    /// What was just done with some of them, over the page until the next thing is done or it is taken back.
    struct Done: Equatable { let id = UUID(); let text: String; let outing: OutingKey?; var undoable = false }
    @Published private(set) var found = UnplacedPhotos()
    /// The known place each group was taken near, by the group's id.
    private(set) var near: [String: NearbyPlace] = [:]
    @Published var done: Done?
    private(set) var person: UUID?
    fileprivate(set) var working = false
    func set(_ value: UnplacedPhotos, person: UUID, outings: [Outing] = []) {
        if self.person != person { done = nil }
        near = Dictionary(value.groups.compactMap { group in NearbyPlace.of(group, among: outings).map { (group.id, $0) } }, uniquingKeysWith: { a, _ in a })
        self.person = person
        if found != value { found = value }
    }
}

/// What the shown member could still enter on eBird, for 整理; read with the unplaced photos.
@MainActor final class EBirdGapsStatus: ObservableObject {
    static let shared = EBirdGapsStatus()
    @Published fileprivate(set) var found = EBirdGaps()
}

extension UnplacedPhotos {
    /// Amber while originals wait to be identified and picked; finished photos can stay as they are, so their count is grey.
    var tone: AtlasStatusTone { originalCount > 0 ? .attention : .neutral }
}

extension OutingsModel {
    /// Today on this Mac, yyyy-MM-dd.
    static func today() -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    func sorter(_ outings: [Outing], person: UUID, app: AppModel) async -> OriginalsSorter {
        OriginalsSorter(outings: outings, notes: (try? await app.workspace.library().originalPlaces(personID: person)) ?? [:])
    }

    /// Sorts the shown member's photos and keeps those that went to no outing. The originals are read from what is known of their
    /// folder; one never looked through is looked through now.
    func readUnplaced(_ app: AppModel, writes: Bool = true) async {
        guard let person = app.selectedPersonID else { return }
        if writes { await writeCaptureTimes(person, in: app) }
        guard let library = try? await app.workspace.library(), let mine = try? await library.outings(personID: person) else { UnplacedStatus.shared.set(UnplacedPhotos(), person: person); EBirdGapsStatus.shared.found = EBirdGaps(); return }
        let root = savedRoot(person), works = (try? await library.outingWorks(personID: person)) ?? [], links = (try? await library.photoOutingLinks()) ?? [:]
        var photos: [OriginalPhoto] = []
        if let root {
            photos = await cache(root).photos()
            if photos.isEmpty, await cache(root).awaitsReading { photos = (try? await cache(root).rescan(joining: true)) ?? [] }
        }
        // Photos in a folder chosen for an outing are that outing's, and the works made from them with them.
        let bound = allFolders(person), folders = bound.values.flatMap { $0.map(\.path) }, chosen = folders.isEmpty ? [] : await chosenPhotos()
        let chosenOf = mine.compactMap { item in self.folders(for: item.id, in: bound, among: mine).map { (item.id, OutingFolders.photos(chosen, root: Self.disk, folders: $0, date: item.date)) } }
        let decisions = (try? await library.originalDecisions(personID: person)) ?? [:], dismissed = (try? await library.dismissedEBirdGaps(personID: person)) ?? []
        let sorter = await sorter(mine, person: person, app: app), today = Self.today(), all = photos
        let value = await Task.detached(priority: .userInitiated) {
            let free = folders.isEmpty || root == nil ? all : all.filter { !OutingFolders.contains($0, root: root!, folders: folders) }
            let sorted = free.map(sorter.sort)
            var homes: [(photo: OriginalPhoto, outing: OutingKey?)] = chosen.map { ($0, nil) }
            for item in sorted { if case .placed(let key) = item.placement { homes.append((item.photo, key)) } else { homes.append((item.photo, nil)) } }
            let finished = WorksSorter(outings: mine, links: links).sort(works, originals: homes)
            // An outing with folders of its own has the photos in them, and no others.
            let own = Set(chosenOf.map(\.0))
            let theirs = homes.filter { $0.outing.map { !own.contains($0) } ?? false } + chosenOf.flatMap { key, photos in photos.map { (photo: $0, outing: Optional(key)) } }
            let byOuting = own.isEmpty ? finished : WorksSorter(outings: mine, links: links).sort(works, originals: theirs)
            return (UnplacedPhotos(sorted.filter { if case .placed = $0.placement { false } else { true } }, works: finished.unplaced, outings: mine, today: today),
                    EBirdGaps.find(outings: mine, originals: theirs, works: byOuting.placed, decisions: decisions, dismissed: dismissed))
        }.value
        guard app.selectedPersonID == person, !Task.isCancelled else { return }
        UnplacedStatus.shared.set(value.0, person: person, outings: mine)
        if EBirdGapsStatus.shared.found != value.1 { EBirdGapsStatus.shared.found = value.1 }
    }

    /// Leaves these gaps out from now on, or (with none given) asks about all of them again.
    func dismissGaps(_ keys: [String]?, undoManager: UndoManager?) async {
        guard let app, let person = app.selectedPersonID, let library = try? await app.workspace.library(), let before = try? await library.dismissedEBirdGaps(personID: person) else { return }
        await setDismissedGaps(keys.map { before.union($0) } ?? [], person: person, undoManager: undoManager)
    }
    private func setDismissedGaps(_ keys: Set<String>, person: UUID, undoManager: UndoManager?) async {
        guard let app, let library = try? await app.workspace.library(), let before = try? await library.dismissedEBirdGaps(personID: person), before != keys,
              (try? await library.setDismissedEBirdGaps(keys, personID: person)) != nil else { return }
        undoManager?.registerUndo(withTarget: self) { target in Task { @MainActor in await target.setDismissedGaps(before, person: person, undoManager: undoManager) } }
        undoManager?.setActionName(L("不补记此项"))
        await readUnplaced(app)
    }

    /// Puts a group's photos into an outing, whatever their time and position.
    func assign(_ group: UnplacedPhotos.Group, to outing: Outing, undoManager: UndoManager?) async {
        await place(group.originals.map { ($0, OriginalPlaceNote(capturedAt: $0.isTimeCorrected ? $0.capturedAt : nil, outing: outing.id)) }, works: .outing(group.works.map(\.photoID), outing.id),
                    person: outing.id.personID, undoManager: undoManager,
                    saying: L("已将 \(group.count) 张归入 \(OutingText.day(outing.date)) · \(shortPlaceName(outing.placeName))"), outing: outing.id)
    }
    /// Says when a group's photos were taken: the first at `time`, the rest by as much earlier or later.
    func correct(_ group: UnplacedPhotos.Group, first time: String, person: UUID, undoManager: UndoManager?) async {
        let times = UnplacedPhotos.times(group.originals.map(\.capturedAt) + group.works.map(\.capturedAt), first: time)
        guard times.count == group.count else { return }
        await place(zip(group.originals, times).map { ($0, OriginalPlaceNote(capturedAt: $1)) }, works: .times(zip(group.works, times.dropFirst(group.originals.count)).map { (id: $0.photoID, time: Optional($1)) }),
                    person: person, undoManager: undoManager,
                    saying: L("已将 \(group.count) 张的拍摄时间记为 \(OutingText.day(String(time.prefix(10))))"), outing: nil)
    }
    /// Puts these cameras' clocks right for the open outing's photos: `shift` seconds from what each recorded, 0 to take it
    /// back. Finished photos follow their originals; one without an original here may have the right time already.
    func correctClocks(_ cameras: Set<String>, by shift: Int, undoManager: UndoManager?) async {
        guard let outing = selected else { return }
        await correctClocks(photos, [], of: cameras, by: shift, person: outing.id.personID, undoManager: undoManager, onOuting: true)
    }
    /// The same for photos that went to no outing: they may find theirs by it.
    func correctClocks(_ cameras: Set<String>, of group: UnplacedPhotos.Group, by shift: Int, person: UUID, undoManager: UndoManager?) async {
        await correctClocks(group.originals, group.works, of: cameras, by: shift, person: person, undoManager: undoManager, onOuting: false)
    }
    private func correctClocks(_ originals: [OriginalPhoto], _ works: [OutingWork], of cameras: Set<String>, by shift: Int, person: UUID, undoManager: UndoManager?, onOuting: Bool) async {
        // An outing said by hand stays said.
        guard let app, let said = try? await app.workspace.library().originalPlaces(personID: person) else { return }
        func right(_ camera: String?, _ recorded: String?, _ now: String?) -> String? {
            guard cameras.contains(CameraTimes.key(camera)), let time = recorded.flatMap({ CaptureClock.moved(String($0.prefix(19)), by: shift) }), time != now.map({ String($0.prefix(19)) }) else { return nil }
            return time
        }
        let notes = originals.compactMap { photo -> (photo: OriginalPhoto, note: OriginalPlaceNote?)? in
            right(photo.camera, photo.cameraTime, photo.capturedAt).map { (photo, OriginalPlaceNote(capturedAt: shift == 0 ? nil : $0, outing: said[OriginalNoteKey(photo)]?.outing)) }
        }
        let times = works.compactMap { work -> (id: UUID, time: String?)? in right(work.camera, work.fileTime, work.capturedAt).map { (work.photoID, shift == 0 ? nil : $0) } }
        let count = notes.count + times.count, amount = CaptureClocks.amount(shift)
        guard count > 0 else { return }
        await place(notes, works: .times(times), person: person, undoManager: undoManager,
                    saying: shift == 0 ? L("已恢复 \(count) 张的拍摄时间") : shift > 0 ? L("已将 \(count) 张的拍摄时间延后 \(amount)") : L("已将 \(count) 张的拍摄时间提前 \(amount)"), outing: nil, below: onOuting)
    }
    /// Takes back what was said of the open outing's photos: they go where their own time and position put them.
    func forgetPlaces(undoManager: UndoManager?) async {
        guard let outing = selected else { return }
        let photos = photos.filter { placedByHand.contains($0.id) }, works = Array(worksByHand)
        await place(photos.map { ($0, nil) }, works: .forget(works), person: outing.id.personID, undoManager: undoManager, saying: L("已恢复 \(photos.count + works.count) 张的自动归入"), outing: nil)
    }

    /// What is said of the finished photos that go along.
    private enum WorksChange { case outing([UUID], OutingKey), times([(id: UUID, time: String?)]), forget([UUID]) }
    /// `below`: said at the window's foot, on a page that has no line of its own for it.
    private func place(_ notes: [(photo: OriginalPhoto, note: OriginalPlaceNote?)], works: WorksChange, person: UUID, undoManager: UndoManager?, saying text: String, outing: OutingKey?, below: Bool = false) async {
        let status = UnplacedStatus.shared
        guard let app, !status.working else { return }
        status.working = true; defer { status.working = false }
        do {
            let library = try await app.workspace.library(), undo = try await library.setOriginalPlaces(notes, personID: person)
            var worksUndo: WorkPlacesUndo?
            switch works {
            case .outing(let ids, let key): if !ids.isEmpty { worksUndo = try await library.setWorkOuting(ids, key) }
            case .times(let times): if !times.isEmpty { worksUndo = try await library.setWorkTimes(times) }
            case .forget(let ids): if !ids.isEmpty { worksUndo = try await library.forgetWorkOuting(ids) }
            }
            guard undo.count + (worksUndo?.count ?? 0) > 0 else { return }
            // The pages first: thousands of .xmp files take seconds.
            await placesChanged(app, works: worksUndo != nil || undo.changesTimes, writes: false)
            if below { PhotoCopyStatus.shared.show(text) }
            // Where they went, once they are sorted again: a corrected day may have its one outing.
            var went = outing
            if went == nil {
                let mine = (try? await library.outings(personID: person)) ?? [], sorter = await sorter(mine, person: person, app: app)
                var keys = Set(notes.compactMap { item -> OutingKey? in
                    // Taken back, a photo has its camera's time again, not the one it came with.
                    let photo = item.note?.capturedAt == nil ? item.photo.cameraTime.map(item.photo.corrected) ?? item.photo : item.photo
                    return if case .placed(let key) = sorter.sort(photo).placement { key } else { nil }
                })
                if case .times(let times) = works, !times.isEmpty {
                    let ids = Set(times.map(\.id)), sorter = WorksSorter(outings: mine)
                    for work in (try? await library.outingWorks(personID: person)) ?? [] where ids.contains(work.photoID) { if case .placed(let key) = sorter.place(work) { keys.insert(key) } }
                }
                if keys.count == 1 { went = keys.first }
            }
            status.done = .init(text: text, outing: went, undoable: undoManager != nil)
            undoManager?.registerUndo(withTarget: self) { target in Task { @MainActor in await target.undoPlaces(undo, worksUndo) } }
            undoManager?.setActionName(undo.changesTimes ? L("修正拍摄时间") : L("归入出行"))
            status.working = false
            if undo.changesTimes, await writeCaptureTimes(person, in: app), let lightroom = Self.lightroomNote { PhotoCopyStatus.shared.show(below ? L("\(text)。\(lightroom)") : lightroom) }
        } catch { status.done = .init(text: app.describe(error), outing: nil) }
    }
    private func undoPlaces(_ undo: OriginalPlacesUndo, _ works: WorkPlacesUndo?) async {
        guard let app else { return }
        do {
            let library = try await app.workspace.library()
            try await library.undoOriginalPlaces(undo)
            if let works { try await library.undoWorkPlaces(works) }
            await placesChanged(app, works: works != nil || undo.changesTimes, writes: false)
            UnplacedStatus.shared.done = .init(text: L("已撤销，\(undo.count + (works?.count ?? 0)) 张回到原处"), outing: nil)
            if undo.changesTimes, await writeCaptureTimes(undo.personID, in: app) { Self.tellLightroom() }
        }
        catch { UnplacedStatus.shared.done = .init(text: app.describe(error), outing: nil) }
    }
    /// The open outing and the list's counts read their photos again; finished photos are also on the wall and in the atlas.
    /// `writes`: whether corrected times still to be written are, before anything shows.
    func placesChanged(_ app: AppModel, works: Bool, writes: Bool = true) async {
        if works, let library = try? await app.workspace.library() { await reloadPhotoLinks(library); await app.refresh() }
        await readUnplaced(app, writes: writes)
        if loadedPerson == app.selectedPersonID, selected != nil { await loadDetail() }
    }
}

/// A known place near where photos were taken, which an outing made of them is named after.
struct NearbyPlace: Equatable {
    let name: String
    let place: String
    let latitude: Double
    let longitude: Double
    /// The nearest place of the member's outings within the five kilometres that count as one.
    static func of(_ group: UnplacedPhotos.Group, among outings: [Outing]) -> NearbyPlace? {
        guard let latitude = group.latitude, let longitude = group.longitude else { return nil }
        return outings.compactMap { outing -> (Outing, Double)? in
            // A place named by hand for one outing from photos is as good a name as a checklist's; one without a name is none.
            guard let a = outing.latitude, let b = outing.longitude, outing.fromPhotos?.name.isEmpty != true else { return nil }
            return (outing, Outing.kilometers((latitude, longitude), (a, b)))
        }.filter { $0.1 <= 5 }.min { $0.1 < $1.1 }.flatMap { outing, _ in NearbyPlace(name: outing.placeName, place: outing.id.place, latitude: outing.latitude!, longitude: outing.longitude!) }
    }
}

extension OutingsModel {
    /// Makes an outing of each group: that day, from the first photo to the last, at the known place near by or a place without
    /// a name yet. Its photos go there by the usual rule. An eBird checklist of that time and place takes its place later.
    func makeOutings(of groups: [UnplacedPhotos.Group], undoManager: UndoManager?) async {
        let status = UnplacedStatus.shared
        guard let app, let person = app.selectedPersonID, !status.working else { return }
        // Its province, off the map in the app: for the outings map and for the birds to expect there. Nothing is sent anywhere.
        let places = Dictionary(groups.compactMap { group in group.latitude.flatMap { a in group.longitude.map { (group.id, (a, $0)) } } }, uniquingKeysWith: { a, _ in a })
        let provinces = await Task.detached(priority: .userInitiated) { places.compactMapValues { ProvinceShapes.code(latitude: $0.0, longitude: $0.1) } }.value
        let made = groups.compactMap { group -> PhotoMadeOuting? in
            guard group.makesOuting, let date = group.date, let start = group.start, let end = group.end else { return nil }
            let near = status.near[group.id]
            return PhotoMadeOuting(personID: person, date: date, start: start, end: end, name: near?.name ?? "", latitude: near?.latitude ?? group.latitude, longitude: near?.longitude ?? group.longitude, place: near?.place, region: provinces[group.id].map(OutingRegions.eBirdCode))
        }
        guard !made.isEmpty else { return }
        status.working = true; defer { status.working = false }
        do {
            try await app.workspace.library().savePhotoOutings(made)
            await outingsChanged(app)
            let first = outings.first { $0.fromPhotos?.id == made[0].id }
            status.done = .init(text: made.count == 1 ? L("已创建出行：\(OutingText.day(made[0].date))") + (first.map { " · " + shortPlaceName($0.placeName) } ?? "") : L("已创建 \(made.count) 次出行"), outing: first?.id, undoable: undoManager != nil)
            undoManager?.registerUndo(withTarget: self) { target in Task { @MainActor in await target.removePhotoOutings(made, undoManager: nil) } }
            undoManager?.setActionName(L("创建出行"))
        } catch { status.done = .init(text: app.describe(error), outing: nil) }
    }
    func rename(_ made: PhotoMadeOuting, to name: String) async {
        guard let app else { return }
        var made = made; made.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do { try await app.workspace.library().savePhotoOutings([made]); await outingsChanged(app) } catch { report(app.describe(error)) }
    }
    /// The photos go back among those of no outing; what was decided on them stays.
    func removePhotoOutings(_ made: [PhotoMadeOuting], undoManager: UndoManager?) async {
        guard let app else { return }
        do {
            try await app.workspace.library().removePhotoOutings(made.map(\.id))
            await outingsChanged(app)
            UnplacedStatus.shared.done = .init(text: made.count == 1 ? L("已取消本次出行，照片移回“未归入的照片”") : L("已取消 \(made.count) 次出行，照片移回“未归入的照片”"), outing: nil, undoable: undoManager != nil)
            undoManager?.registerUndo(withTarget: self) { target in
                Task { @MainActor in try? await app.workspace.library().savePhotoOutings(made); await target.outingsChanged(app); UnplacedStatus.shared.done = nil }
            }
            undoManager?.setActionName(L("取消出行"))
        } catch { UnplacedStatus.shared.done = .init(text: app.describe(error), outing: nil) }
    }
    private func outingsChanged(_ app: AppModel) async {
        await load(app); await readUnplaced(app)
        // The home page, the photos and the statistics count outings too.
        await app.refresh()
    }
}
