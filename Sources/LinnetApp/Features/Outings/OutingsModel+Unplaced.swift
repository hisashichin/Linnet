import Foundation
import LinnetCore

/// The shown member's photos that went to no outing, for 添加, the page of them, and the outing pages near their days.
/// Apart from `OutingsModel`, which publishes on every step of processing.
@MainActor final class UnplacedStatus: ObservableObject {
    static let shared = UnplacedStatus()
    /// What was just done with some of them, over the page until the next thing is done or it is taken back.
    struct Done: Equatable { let id = UUID(); let text: String; let outing: OutingKey?; var undoable = false }
    @Published private(set) var found = UnplacedPhotos()
    /// The known place each group was taken near, by the group's id.
    private(set) var near: [String: NearbyPlace] = [:]
    /// The outing the photos without a time are most likely of, by the numbers of the photos beside them.
    @Published private(set) var likely: OutingKey?
    @Published var done: Done?
    private(set) var person: UUID?
    fileprivate(set) var working = false
    /// `likely`: left out where it was not looked for; what was found for the same photos then stands.
    func set(_ value: UnplacedPhotos, person: UUID, outings: [Outing] = [], likely: OutingKey?? = .none) {
        if self.person != person { done = nil }
        func untimed(_ photos: UnplacedPhotos) -> [String]? { photos.groups.first { $0.reason == .noTime }?.originals.map(\.path) }
        if let likely { if self.likely != likely { self.likely = likely } }
        else if self.person != person || untimed(value) != untimed(found), self.likely != nil { self.likely = nil }
        near = Dictionary(value.groups.compactMap { group in NearbyPlace.of(group, among: outings).map { (group.id, $0) } }, uniquingKeysWith: { a, _ in a })
        self.person = person
        if found != value { found = value }
    }
}

extension UnplacedPhotos {
    /// Amber while photos wait to be identified; finished ones that have a name can stay as they are, so their count is grey.
    var tone: AtlasStatusTone { waitingCount > 0 ? .attention : .neutral }
}

extension OutingsModel {
    /// Takes back what was just done, for where one thing is asked after another (`AddAsking`).
    typealias TakeBack = @MainActor () async -> Void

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
        // While one thing is asked after another they are at hand, and what eBird lacks is left for the end.
        let known = holds && loadedPerson == person ? outings : nil, finds = !holds
        guard let library = try? await app.workspace.library(), let mine = known == nil ? try? await library.outings(personID: person) : known else { UnplacedStatus.shared.set(UnplacedPhotos(), person: person); gaps = EBirdGaps(); return }
        let root = savedRoot(person), works = (try? await library.outingWorks(personID: person)) ?? [], links = (try? await library.photoOutingLinks()) ?? [:]
        var photos: [OriginalPhoto] = []
        if let root {
            photos = await cache(root).photos()
            if photos.isEmpty, await cache(root).awaitsReading { photos = (try? await cache(root).rescan(joining: true)) ?? [] }
        }
        // Photos in a folder chosen for an outing are that outing's, and the works made from them with them.
        let bound = allFolders(person), folders = bound.values.flatMap { $0.map(\.path) }, chosen = folders.isEmpty ? [] : await chosenPhotos()
        let chosenOf = mine.compactMap { item in self.folders(for: item.id, in: bound, among: mine).map { (item.id, OutingFolders.photos(chosen, root: Self.disk, folders: $0, date: item.date)) } }
        let decided = finds ? (try? await library.decidedSpecies(personID: person)) ?? [:] : [:], dismissed = finds ? (try? await library.dismissedEBirdGaps(personID: person)) ?? [] : []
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
            let unplaced = UnplacedPhotos(sorted.filter { if case .placed = $0.placement { false } else { true } }, works: finished.unplaced, outings: mine, today: today)
            let untimed = unplaced.groups.first { $0.reason == .noTime }?.originals ?? []
            return (unplaced: unplaced, likely: untimed.isEmpty ? nil : UnplacedPhotos.neighbour(of: untimed, among: theirs.compactMap { item in item.outing.map { (item.photo, $0) } }),
                    placed: theirs, works: byOuting.placed, days: finds ? EBirdGaps.days(outings: mine, originals: theirs, works: byOuting.placed, decided: decided) : [])
        }.value
        guard app.selectedPersonID == person, !Task.isCancelled else { return }
        UnplacedStatus.shared.set(value.unplaced, person: person, outings: mine, likely: .some(value.likely))
        guard finds else { return }
        var decisions: [OriginalIdentity: [OriginalDecision]] = [:]
        for day in value.days { decisions.merge((try? await library.originalDecisions(personID: person, date: day)) ?? [:]) { a, _ in a } }
        let named = decisions, found = await Task.detached(priority: .userInitiated) { EBirdGaps.find(outings: mine, originals: value.placed, works: value.works, decisions: named, dismissed: dismissed) }.value
        guard app.selectedPersonID == person, !Task.isCancelled else { return }
        if gaps != found { gaps = found }
        // The birds of an outing made from photos are those named in them: read again, so its row and what to enter on eBird
        // say what was just confirmed.
        if loadedPerson == person, outings != mine, let now = try? await library.outings(personID: person) { take(now, of: person) }
    }

    /// Leaves these gaps out from now on, or (with none given) asks about all of them again.
    func dismissGaps(_ keys: [String]?, undoManager: UndoManager?) async {
        guard let app, let person = app.selectedPersonID, let library = try? await app.workspace.library(), let before = try? await library.dismissedEBirdGaps(personID: person) else { return }
        await setDismissedGaps(keys.map { before.union($0) } ?? [], person: person, undoManager: undoManager)
    }
    /// `opens`: the outing to go back to, when this takes back what made it leave the list.
    private func setDismissedGaps(_ keys: Set<String>, person: UUID, undoManager: UndoManager?, opens: OutingKey? = nil) async {
        guard let app, let library = try? await app.workspace.library(), let before = try? await library.dismissedEBirdGaps(personID: person), before != keys,
              (try? await library.setDismissedEBirdGaps(keys, personID: person)) != nil else { return }
        let open = selectedID, listed = shown.map(\.id)
        undoManager?.registerUndo(withTarget: self) { target in Task { @MainActor in await target.setDismissedGaps(before, person: person, undoManager: undoManager, opens: open) } }
        undoManager?.setActionName(L("不补记此项"))
        await readUnplaced(app)
        guard checklistKind == .gaps, selectedID == open else { return }
        let left = shown.map(\.id)
        if let opens, left.contains(opens) { select(opens) }
        else if let open, !left.contains(open), let next = Self.next(after: open, in: listed, left: left, oldestFirst: oldestFirst) { select(next) }
    }
    /// What takes the place of an outing that left the list: the one under it, or the last where it was the last itself.
    nonisolated static func next(after gone: OutingKey, in listed: [OutingKey], left: [OutingKey], oldestFirst: Bool = false) -> OutingKey? {
        let listed = oldestFirst ? listed.reversed() : listed, left = Set(left)
        guard let place = listed.firstIndex(of: gone) else { return nil }
        return listed[(place + 1)...].first(where: left.contains) ?? listed[..<place].last(where: left.contains)
    }

    /// Puts a group's photos into an outing, whatever their time and position.
    @discardableResult
    func assign(_ group: UnplacedPhotos.Group, to outing: Outing, undoManager: UndoManager?) async -> TakeBack? {
        await place(group.originals.map { ($0, OriginalPlaceNote(capturedAt: $0.isTimeCorrected ? $0.capturedAt : nil, outing: outing.id)) }, works: .outing(group.works.map(\.photoID), outing.id),
                    person: outing.id.personID, undoManager: undoManager,
                    saying: L("已将 \(group.count) 张归入 \(OutingText.day(outing.date)) · \(shortPlaceName(outing.placeName))"), outing: outing.id)
    }
    /// Photos just added: those that belong to no outing by themselves go where was said before they were copied — into an
    /// outing made of them, or the one chosen. `choices` by day (`AddedDay.id`).
    func settle(originals: [String], works: [String], root: URL?, person: UUID, choices: [String: AddedDay.Choice], places: [(spot: PhotoSpot, place: PhotoPlace)] = [], in app: AppModel) async {
        guard app.selectedPersonID == person, choices.values.contains(where: { $0 != .later }), let library = try? await app.workspace.library() else { return }
        // 出行 was not opened yet: it reads its outings now, or none could be made.
        if self.app == nil { await load(app, detail: false) }
        if let root, !originals.isEmpty { _ = try? await OriginalsCache.shared(root: root).rescan() }
        await readUnplaced(app)
        let status = UnplacedStatus.shared, before = status.done, added = Set(originals), workIDs = works.isEmpty ? [] : (try? await library.workIDs(personID: person, paths: works)) ?? []
        for (day, choice) in choices.sorted(by: { $0.key < $1.key }) {
            guard case .outing(let key) = choice else { continue }
            let groups = status.found.groups.filter { ($0.date ?? "") == day }
            let photos = groups.flatMap(\.originals).filter { added.contains($0.path) }, finished = groups.flatMap(\.works).filter { workIDs.contains($0.photoID) }
            guard !photos.isEmpty || !finished.isEmpty else { continue }
            await place(photos.map { ($0, OriginalPlaceNote(capturedAt: $0.isTimeCorrected ? $0.capturedAt : nil, outing: key)) }, works: .outing(finished.map(\.photoID), key),
                        person: person, undoManager: nil, saying: "", outing: key)
        }
        let making = status.found.groups.filter { group in
            choices[group.date ?? ""] == .create && group.makesOuting && (group.originals.contains { added.contains($0.path) } || group.works.contains { workIDs.contains($0.photoID) })
        }
        if !making.isEmpty { await makeOutings(of: making, at: places, undoManager: nil) }
        // Said on the page of the copy itself, not on that of the photos of no outing.
        status.done = before
    }
    /// Says when a group's photos were taken: the first at `time`, the rest by as much earlier or later.
    @discardableResult
    func correct(_ group: UnplacedPhotos.Group, first time: String, person: UUID, undoManager: UndoManager?) async -> TakeBack? {
        let times = UnplacedPhotos.times(group.originals.map(\.capturedAt) + group.works.map(\.capturedAt), first: time)
        guard times.count == group.count else { return nil }
        return await place(zip(group.originals, times).map { ($0, OriginalPlaceNote(capturedAt: $1)) }, works: .times(zip(group.works, times.dropFirst(group.originals.count)).map { (id: $0.photoID, time: Optional($1)) }),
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
    @discardableResult
    func correctClocks(_ cameras: Set<String>, of group: UnplacedPhotos.Group, by shift: Int, person: UUID, undoManager: UndoManager?) async -> TakeBack? {
        await correctClocks(group.originals, group.works, of: cameras, by: shift, person: person, undoManager: undoManager, onOuting: false)
    }
    @discardableResult
    private func correctClocks(_ originals: [OriginalPhoto], _ works: [OutingWork], of cameras: Set<String>, by shift: Int, person: UUID, undoManager: UndoManager?, onOuting: Bool) async -> TakeBack? {
        // An outing said by hand stays said.
        guard let app, let said = try? await app.workspace.library().originalPlaces(personID: person) else { return nil }
        func right(_ camera: String?, _ recorded: String?, _ now: String?) -> String? {
            guard cameras.contains(CameraTimes.key(camera)), let time = recorded.flatMap({ CaptureClock.moved(String($0.prefix(19)), by: shift) }), time != now.map({ String($0.prefix(19)) }) else { return nil }
            return time
        }
        let notes = originals.compactMap { photo -> (photo: OriginalPhoto, note: OriginalPlaceNote?)? in
            right(photo.camera, photo.cameraTime, photo.capturedAt).map { (photo, OriginalPlaceNote(capturedAt: shift == 0 ? nil : $0, outing: said[OriginalNoteKey(photo)]?.outing)) }
        }
        let times = works.compactMap { work -> (id: UUID, time: String?)? in right(work.camera, work.fileTime, work.capturedAt).map { (work.photoID, shift == 0 ? nil : $0) } }
        let count = notes.count + times.count, amount = CaptureClocks.amount(shift)
        guard count > 0 else { return nil }
        return await place(notes, works: .times(times), person: person, undoManager: undoManager,
                    saying: shift == 0 ? L("已恢复 \(count) 张的拍摄时间") : shift > 0 ? L("已将 \(count) 张的拍摄时间延后 \(amount)") : L("已将 \(count) 张的拍摄时间提前 \(amount)"), outing: nil, below: onOuting)
    }
    /// Takes back what was said of the open outing's photos: they go where their own time and position put them.
    func forgetPlaces(undoManager: UndoManager?) async {
        guard let outing = selected else { return }
        let photos = photos.filter { placedByHand.contains($0.id) }, works = Array(worksByHand)
        await place(photos.map { ($0, nil) }, works: .forget(works), person: outing.id.personID, undoManager: undoManager, saying: L("已恢复 \(photos.count + works.count) 张的自动归入"), outing: nil, below: true)
    }

    /// What is said of the finished photos that go along.
    private enum WorksChange { case outing([UUID], OutingKey), times([(id: UUID, time: String?)]), forget([UUID]) }
    /// `below`: said at the window's foot, on a page that has no line of its own for it.
    @discardableResult
    private func place(_ notes: [(photo: OriginalPhoto, note: OriginalPlaceNote?)], works: WorksChange, person: UUID, undoManager: UndoManager?, saying text: String, outing: OutingKey?, below: Bool = false) async -> TakeBack? {
        let status = UnplacedStatus.shared
        guard let app, !status.working else { return nil }
        status.working = true; defer { status.working = false }
        do {
            let library = try await app.workspace.library(), undo = try await library.setOriginalPlaces(notes, personID: person)
            var worksUndo: WorkPlacesUndo?
            switch works {
            case .outing(let ids, let key): if !ids.isEmpty { worksUndo = try await library.setWorkOuting(ids, key) }
            case .times(let times): if !times.isEmpty { worksUndo = try await library.setWorkTimes(times) }
            case .forget(let ids): if !ids.isEmpty { worksUndo = try await library.forgetWorkOuting(ids) }
            }
            guard undo.count + (worksUndo?.count ?? 0) > 0 else { return nil }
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
            undoManager?.registerUndo(withTarget: self) { target in Task { @MainActor in Self.unsay(text); await target.undoPlaces(undo, worksUndo) } }
            undoManager?.setActionName(undo.changesTimes ? L("修正拍摄时间") : L("归入出行"))
            status.working = false
            if undo.changesTimes, await writeCaptureTimes(person, in: app), let lightroom = Self.lightroomNote { PhotoCopyStatus.shared.show(below ? L("\(text)。\(lightroom)") : lightroom) }
            return { [weak self] in await self?.undoPlaces(undo, worksUndo) }
        } catch {
            if below { PhotoCopyStatus.shared.show(app.describe(error)) } else { status.done = .init(text: app.describe(error), outing: nil) }
            return nil
        }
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
        if works, let library = try? await app.workspace.library() { await reloadPhotoLinks(library); if holds { owes = true } else { await app.refresh() } }
        await readUnplaced(app, writes: writes)
        if holds { owes = true; return }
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
    /// `alone`: also of photos that could be of an outing of that day, when the person says they are of none. `chosen`: where they were said to be
    /// taken; else the known place near by, or what their folder is named after.
    @discardableResult
    func makeOutings(of groups: [UnplacedPhotos.Group], alone: Bool = false, at chosen: [(spot: PhotoSpot, place: PhotoPlace)] = [], undoManager: UndoManager?) async -> TakeBack? {
        let status = UnplacedStatus.shared
        guard let app, let person = app.selectedPersonID, !status.working else { return nil }
        // Its province, off the map in the app: for the outings map and for the birds to expect there. Nothing is sent anywhere.
        let places = Dictionary(groups.compactMap { group in group.latitude.flatMap { a in group.longitude.map { (group.id, (a, $0)) } } }, uniquingKeysWith: { a, _ in a })
        let provinces = await Task.detached(priority: .userInitiated) { places.compactMapValues { ProvinceShapes.code(latitude: $0.0, longitude: $0.1) } }.value
        let known = PhotoPlace.known(from: outings)
        let made = groups.compactMap { group -> PhotoMadeOuting? in
            guard group.makesOuting || alone, let date = group.date, let start = group.start, let end = group.end else { return nil }
            let spot = group.spot, region = provinces[group.id].map(OutingRegions.eBirdCode(shape:))
            // Of the same day: by where they were taken, or as the one without a position.
            let said = chosen.first { $0.spot.id.hasPrefix(date) && ($0.spot.isSame(as: spot) || $0.spot.position == nil && spot.position == nil) }?.place
            return PhotoMadeOuting(personID: person, date: date, start: start, end: end, name: "", latitude: group.latitude, longitude: group.longitude, place: nil, region: region)
                .at(said ?? SpotPlaces().place(of: spot, known: known, mapped: region))
        }
        guard !made.isEmpty else { return nil }
        status.working = true; defer { status.working = false }
        do {
            try await app.workspace.library().savePhotoOutings(made)
            await outingsChanged(app)
            let first = outings.first { $0.fromPhotos?.id == made[0].id }
            status.done = .init(text: made.count == 1 ? L("已创建出行：\(OutingText.day(made[0].date))") + (first.map { " · " + shortPlaceName($0.placeName) } ?? "") : L("已创建 \(made.count) 次出行"), outing: first?.id, undoable: undoManager != nil)
            undoManager?.registerUndo(withTarget: self) { target in Task { @MainActor in await target.removePhotoOutings(made, undoManager: nil) } }
            undoManager?.setActionName(L("创建出行"))
            status.working = false
            Task { await fillCities(of: made) }
            // Between two outings of the day they may still be of either: they go where they were said to.
            var assigned: TakeBack?
            if alone, let group = groups.first, let first, status.found.groups.contains(where: { $0.originals.contains { group.originals.contains($0) } }) { assigned = await assign(group, to: first, undoManager: nil) }
            return { [weak self] in await assigned?(); await self?.removePhotoOutings(made, undoManager: nil) }
        } catch { status.done = .init(text: app.describe(error), outing: nil); return nil }
    }
    /// A photo of each of these outings, where there is one: an original of its day, or a finished photo.
    func pictures(of keys: [OutingKey], in app: AppModel) async -> [OutingKey: AddPicture] {
        guard let person = app.selectedPersonID, let library = try? await app.workspace.library(), let mine = try? await library.outings(personID: person) else { return [:] }
        let wanted = Set(keys), days = Set(mine.filter { wanted.contains($0.id) }.map(\.date)), root = savedRoot(person), sorter = await sorter(mine, person: person, app: app)
        let photos = root == nil ? [] : await cache(root!).photos(), works = (try? await library.outingWorks(personID: person)) ?? [], links = (try? await library.photoOutingLinks()) ?? [:]
        return await Task.detached(priority: .userInitiated) {
            var found: [OutingKey: AddPicture] = [:]
            let placed = Dictionary(grouping: photos.compactMap { photo -> (OutingKey, OriginalPhoto)? in
                guard photo.date.map(days.contains) ?? false, case .placed(let key) = sorter.sort(photo).placement, wanted.contains(key) else { return nil }
                return (key, photo)
            }, by: \.0)
            for (key, own) in placed { found[key] = .file(root!.appendingPathComponent(own[own.count / 2].1.path)) }
            for (key, own) in WorksSorter(outings: mine, links: links).sort(works, originals: []).placed where wanted.contains(key) && found[key] == nil { found[key] = own.first.map { .work($0.photoID) } }
            return found
        }.value
    }
    /// Which others are of the same place under the same name, or both without one: within five kilometres, or, where no photo has a
    /// position, by the name itself.
    func alike(_ made: PhotoMadeOuting) -> [PhotoMadeOuting] {
        outings.compactMap(\.fromPhotos).filter { other in
            guard other.id != made.id, other.name == made.name else { return false }
            guard let a = made.latitude, let b = made.longitude, let c = other.latitude, let d = other.longitude else { return !made.name.isEmpty && made.latitude == nil && other.latitude == nil }
            return Outing.kilometers((a, b), (c, d)) <= 5
        }
    }
    /// Says where an outing made from photos was, and with it the others of that place; or only which region it was in.
    func setPlace(_ place: PhotoPlace, better: (@MainActor () async -> PhotoPlace)? = nil, of made: PhotoMadeOuting, undoManager: UndoManager?) async {
        guard let app, let library = try? await app.workspace.library() else { return }
        let place = await better?() ?? place, before = [made] + (place.name == made.name ? [] : alike(made)), after = before.map { $0.at(place) }
        guard after != before else { return }
        do {
            try await library.savePhotoOutings(after); await outingsChanged(app)
            undoManager?.registerUndo(withTarget: self) { target in Task { @MainActor in await target.putBack(before, undoManager: undoManager, again: after) } }
            undoManager?.setActionName(L("更改地点"))
        } catch { report(app.describe(error)) }
    }
    private func putBack(_ made: [PhotoMadeOuting], undoManager: UndoManager?, again: [PhotoMadeOuting]) async {
        guard let app, let library = try? await app.workspace.library() else { return }
        do { try await library.savePhotoOutings(made); await outingsChanged(app) } catch { report(app.describe(error)) }
        undoManager?.registerUndo(withTarget: self) { target in Task { @MainActor in await target.putBack(again, undoManager: undoManager, again: made) } }
    }
    /// The city of outings made where nobody chose a place, once the map answers. One taken back or changed meanwhile stays as it is.
    private func fillCities(of made: [PhotoMadeOuting]) async {
        var found: [(at: (Double, Double), city: String?)] = []
        for item in made where item.city == nil && item.place == nil && item.isPinned != true {
            guard let a = item.latitude, let b = item.longitude else { continue }
            if !found.contains(where: { Outing.kilometers($0.at, (a, b)) <= 5 }) { found.append(((a, b), await PlaceFinder.shared.city(a, b))) }
        }
        guard found.contains(where: { $0.city != nil }), let app, let library = try? await app.workspace.library() else { return }
        let now = Dictionary(outings.compactMap(\.fromPhotos).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let better = made.compactMap { item -> PhotoMadeOuting? in
            guard now[item.id] == item, item.city == nil, let a = item.latitude, let b = item.longitude, let city = found.first(where: { Outing.kilometers($0.at, (a, b)) <= 5 })?.city else { return nil }
            var place = item.chosen; place.city = city; return item.at(place)
        }
        guard !better.isEmpty else { return }
        try? await library.savePhotoOutings(better); await outingsChanged(app)
    }
    /// The photos go back among those of no outing; what was decided on them stays.
    func removePhotoOutings(_ made: [PhotoMadeOuting], undoManager: UndoManager?) async {
        guard let app else { return }
        do {
            try await app.workspace.library().removePhotoOutings(made.map(\.id))
            await outingsChanged(app)
            let text = made.count == 1 ? L("已取消本次出行，照片移回“未归入的照片”") : L("已取消 \(made.count) 次出行，照片移回“未归入的照片”")
            UnplacedStatus.shared.done = .init(text: text, outing: nil, undoable: undoManager != nil)
            // Asked for on its own page, which shows another outing now. After the last one it shows those photos, and that line over them.
            if undoManager != nil, !outings.isEmpty { PhotoCopyStatus.shared.show(text) }
            undoManager?.registerUndo(withTarget: self) { target in
                Task { @MainActor in Self.unsay(text); try? await app.workspace.library().savePhotoOutings(made); await target.outingsChanged(app); UnplacedStatus.shared.done = nil }
            }
            undoManager?.setActionName(L("取消出行"))
        } catch {
            if undoManager != nil { PhotoCopyStatus.shared.show(app.describe(error)) } else { UnplacedStatus.shared.done = .init(text: app.describe(error), outing: nil) }
        }
    }
    /// What the window's foot still says of something taken back.
    private static func unsay(_ text: String) { if PhotoCopyStatus.shared.notice?.hasPrefix(text) == true { PhotoCopyStatus.shared.notice = nil } }
    private func outingsChanged(_ app: AppModel) async {
        await load(app, detail: !holds); await readUnplaced(app)
        if holds { owes = true; return }
        // The home page, the photos and the statistics count outings too.
        await app.refresh()
    }
}
