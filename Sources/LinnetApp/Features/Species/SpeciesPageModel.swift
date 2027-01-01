import LinnetCore
import SwiftUI

/// What a species' page shows: every time the member met it, with the photos of that day and the one that stands for it.
@MainActor final class SpeciesPageModel: ObservableObject {
    enum State: Equatable { case reading, ready, failed(String) }
    enum Side { case works, sightings }
    @Published private(set) var days: [SpeciesDay] = []
    @Published private(set) var state = State.reading
    /// The wall of its photos or the list of its sightings, over the page.
    @Published var side: Side? { didSet { if oldValue == nil, side != nil { ScrollMemory.saved[SpeciesSidePage.memory] = nil } } }
    /// The hue of each day's picture, by `SpeciesDay.id`.
    @Published private(set) var tints: [String: Tint] = [:] { didSet { hues &+= 1 } }
    private(set) var hues = 0
    let flow = SpeciesFlow()
    let flight = PhotoFlight()
    private(set) var taxonID: UUID?
    /// The day the page opened on, and the picture it was opened by, for going back the way it came.
    private(set) var opened: String?
    private var person: UUID?
    private var reading = UUID()
    /// The photo it is to open on, while it is not known yet on which day that is.
    private var aim: UUID?
    /// What was last read of a species, so that opening it again shows it at once.
    private static var kept: [String: [SpeciesDay]] = [:]
    static func forget() { kept = [:] }
    private var key: String { "\(taxonID?.uuidString ?? "")|\(person?.uuidString ?? "")" }

    /// Finished photos without a time are on no day; the wall has them last.
    @Published private(set) var undated: [Photo] = []
    var works: [Photo] { days.flatMap(\.works) + undated }
    var sightings: Int { days.reduce(0) { $0 + ($1.visit.isListed && $1.visit.outing != nil && $1.visit.count != .none ? $1.visit.lists : 0) } }
    var places: Int { Set(days.filter { $0.visit.isListed && $0.visit.count != .none }.compactMap { $0.visit.outing?.place }).count }
    /// Met on outings without a checklist only, by its photos: how many, and at how many places that have a name.
    var outings: Int { Set(days.compactMap(\.visit.outing)).count }
    var photographedPlaces: Int { Set(days.filter { $0.visit.outing != nil }.compactMap(\.visit.place)).count }
    var day: SpeciesDay? { days.indices.contains(flow.near) ? days[flow.near] : nil }
    func isOpen(on taxon: UUID, for person: UUID?) -> Bool { taxonID == taxon && self.person == person && !days.isEmpty }
    var isWhereItOpened: Bool { side == nil && opened != nil && day?.id == opened && flow.isAtRest }

    /// Shows a species at once with what is known without reading: where it was met, and the picture of its card.
    /// `photo`: the one that was clicked elsewhere.
    func open(_ taxonID: UUID, browser: LifeDexBrowserModel, photo: Photo?, model: AppModel) {
        reading = UUID(); self.taxonID = taxonID; person = browser.personID; side = nil; state = .reading; tints = [:]; undated = []
        let record = browser.cards.first { $0.id == taxonID }, card = record.flatMap(browser.picture)
        let works = [photo, record.flatMap { browser.cardWork($0) ?? browser.bestWork($0) }].compactMap { $0 }.reduce(into: [Photo]()) { all, one in if !all.contains(where: { $0.id == one.id }) { all.append(one) } }
        if let kept = Self.kept[key], works.allSatisfy({ work in SpeciesDay.taken(work) == nil || kept.contains { $0.works.contains { $0.id == work.id } } }) {
            days = kept; state = .ready
            // Another may have been chosen for the card since.
            if let card, let at = days.firstIndex(where: { $0.holds(card) }) { days[at].cover = card }
        } else {
            // The card's picture may be an original, which is not read yet either.
            let original: ConfirmedOriginal? = if case .original(let cover)? = card { cover.original } else { nil }
            days = SpeciesDay.made(visits: browser.visits(taxonID), works: works, originals: original.map { [$0] } ?? [], outings: person.flatMap { browser.outingDays[$0] } ?? [:])
            for i in days.indices { days[i].cover = cover(days[i], card: card, browser: browser, scores: [:]) }
        }
        flow.stand(at: SpeciesDay.start(days, photo: photo?.id, card: card), of: days.count)
        opened = day?.id
        let wanted: UUID? = if let photo { photo.id } else if case .work(let id, _)? = card { id } else { nil }
        aim = wanted.flatMap { id in days.contains { $0.works.contains { $0.id == id } } ? nil : id }
        // The hue of its picture from the atlas' own copy, so that the ground has it from the start.
        if let day, case .work(let id, _)? = day.cover, let image = StoredPhotoImage.kept(id, side: 1024, model: model)?.cgImage(forProposedRect: nil, context: nil, hints: nil), let tint = Tint.average(image) { tints[day.id] = tint }
    }
    /// A card is growing into its page: what is read meanwhile waits, for taking it in stopped the picture on its way.
    var isComing = false
    /// How large the picture in the middle is read, as the covers say.
    var pixels = 1024
    private func arrived() async { while isComing, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) } }
    func close() { reading = UUID(); flow.stop(); taxonID = nil; opened = nil; aim = nil; side = nil; days = []; tints = [:]; undated = [] }

    /// What stands for a day: on the day of the card's own picture that one, cut as on the card, for the card grows into it; else what was chosen for that
    /// outing, else the best of the day. Chosen for the species and for the outing apart, they could be two photos, or one cut in two ways, and the one
    /// turned into the other as soon as the page was there.
    private func cover(_ day: SpeciesDay, card: LifeDexBrowserModel.Picture?, browser: LifeDexBrowserModel, scores: [UUID: Double]) -> LifeDexBrowserModel.Picture? {
        if let card, day.holds(card) { return card }
        if let chosen = browser.outingCover(day.visit) {
            switch chosen.picture {
            case .work(let id): if day.works.contains(where: { $0.id == id }) { return .work(id, chosen.crop) }
            case .original(let key):
                if let original = day.originals.first(where: { OriginalNoteKey(path: $0.path, capturedAt: $0.capturedAt, fileSize: 0).text == key }),
                   let url = OriginalCover.file(original.path, root: browser.originalsRoot(original.personID))?.url {
                    return .original(OriginalCover(originalID: original.originalID, url: url, crop: chosen.crop?.standing(in: url), isChosen: true, original: original))
                }
            }
        }
        return SpeciesDay.best(day.works) { scores[$0.id] }.map { .work($0.id, nil) }
    }

    func read(_ model: AppModel, browser: LifeDexBrowserModel) async {
        guard let taxonID, let person else { return }
        let token = UUID(); reading = token
        do {
            // The picture in the middle first: behind the reading of a thousand photos of the species, it left a hole for the better part of a second.
            if case .work(let id, _)? = day?.cover { _ = await StoredPhotoImage.picture(id, pixels: pixels, model: model) }
            guard token == reading, !Task.isCancelled else { return }
            let store = try await model.workspace.library()
            var filter = PhotoBrowseFilter(); filter.taxonID = taxonID; filter.personID = person; filter.mediaRole = .personal; filter.lifeDexEvidenceOnly = true
            var works: [Photo] = [], total = 1
            while works.count < total, works.count < 3000 {
                let page = try await store.browsePhotos(filter, limit: 5000, offset: works.count)
                total = page.total; works += page.photos
                if page.photos.isEmpty { break }
            }
            let originals = try await store.confirmedOriginals(personIDs: [person], taxonIDs: [taxonID])
            guard token == reading, !Task.isCancelled else { return }
            var fresh = SpeciesDay.made(visits: browser.visits(taxonID), works: works, originals: originals, outings: browser.outingDays[person] ?? [:])
            // A finished photo is as good as the original it was made of.
            let scores = await browser.scores(works: works, originals: originals, person: person)
            await arrived()
            guard token == reading, !Task.isCancelled else { return }
            let card = browser.cards.first { $0.id == taxonID }.flatMap(browser.picture), before = Dictionary(days.map { ($0.id, $0.cover) }, uniquingKeysWith: { a, _ in a })
            var open = Set<String>()
            for i in fresh.indices {
                fresh[i].cover = cover(fresh[i], card: card, browser: browser, scores: scores)
                guard fresh[i].cover == nil, !fresh[i].originals.isEmpty else { continue }
                open.insert(fresh[i].id)
                // An original found last time stays until it has been looked for again.
                if case .original? = before[fresh[i].id] ?? nil { fresh[i].cover = before[fresh[i].id] ?? nil }
            }
            let onDays = Set(fresh.flatMap(\.works).map(\.id)), rest = works.filter { !onDays.contains($0.id) }
            if rest != undated { undated = rest }
            show(fresh); state = .ready
            for day in days { if tints[day.id] != nil, let cover = day.cover, before[day.id] ?? nil != cover { follow(cover, on: day.id, model: model) } }
            // The days with originals alone, those without a picture first, then the nearest. One that has its picture is looked at again: a box may have
            // been drawn around its bird on the desk since, or its stars changed.
            let bare = days.enumerated().filter { open.contains($0.element.id) }
                .sorted { ($0.element.cover == nil ? 0 : 1, abs($0.offset - flow.near)) < ($1.element.cover == nil ? 0 : 1, abs($1.offset - flow.near)) }
            await browser.originalCovers(of: bare.map { ($0.element.id, $0.element.originals) }, taxon: taxonID, person: person, store: store) { id, cover in
                guard token == reading, let at = days.firstIndex(where: { $0.id == id }), days[at].cover != .original(cover) else { return }
                days[at].cover = .original(cover)
                if abs(at - flow.near) <= 3 { follow(.original(cover), on: id, model: model) } else { tints[id] = nil }
            }
            if token == reading { Self.kept[key] = days }
        } catch { if token == reading, !Task.isCancelled { state = days.isEmpty ? .failed(model.describe(error)) : .ready } }
    }
    /// The hue goes with a picture that took another's place; until it is known the one before stays.
    private func follow(_ cover: LifeDexBrowserModel.Picture, on id: String, model: AppModel) {
        Task { if let tint = await Self.tint(of: cover, model: model), days.first(where: { $0.id == id })?.cover == cover { tints[id] = tint } }
    }
    /// The page stays on the day it was on.
    private func show(_ fresh: [SpeciesDay]) {
        guard fresh != days else { return }
        let here = day?.id, wasOpened = opened == here, aimed = aim.flatMap { id in fresh.firstIndex { $0.works.contains { $0.id == id } } }
        aim = nil; days = fresh
        if let aimed, wasOpened, flow.isAtRest { flow.stand(at: aimed, of: fresh.count) }
        else if let here, let at = fresh.firstIndex(where: { $0.id == here }) { if at != flow.near || flow.count != fresh.count { flow.stand(at: at, of: fresh.count) } }
        else { flow.stand(at: min(flow.near, max(0, fresh.count - 1)), of: fresh.count) }
        if wasOpened { opened = day?.id }
    }
    /// After the viewer: on the day of the photo last looked at.
    func turn(to photo: UUID) { if let at = days.firstIndex(where: { $0.works.contains { $0.id == photo } }), at != flow.near { flow.stand(at: at, of: days.count) } }

    // MARK: The ground's colour

    func ground(_ day: SpeciesDay, dark: Bool) -> Tint {
        guard day.cover != nil else { return SkyLight.hue(sun: day.sun).ground(dark: dark) }
        return tints[day.id].map { $0.ground(dark: dark) } ?? .plain(dark: dark)
    }
    func readTints(around index: Int, model: AppModel) async {
        // All of them, the nearest first, so that none is missing wherever it is sent; an original's is read only near by, for its picture is taken out of
        // the RAW. Known hues redraw the page: the first few at once, the others in batches while it rests.
        var found: [String: Tint] = [:], read = 0
        func keep(_ waits: Bool) async {
            await arrived()
            while waits, !flow.isAtRest, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(120)) }
            if !Task.isCancelled, !found.isEmpty { tints.merge(found) { $1 }; found = [:] }
        }
        let wanted = days.indices.sorted { abs($0 - index) < abs($1 - index) }.filter { at in
            guard tints[days[at].id] == nil, let cover = days[at].cover else { return false }
            return if case .original = cover { abs(at - index) <= 3 } else { true }
        }.prefix(400).map { days[$0] }
        for day in wanted {
            guard let cover = day.cover else { continue }
            if read == 5 || read > 5 && read % 25 == 0 { await keep(read > 5) }
            read += 1
            let tint = await Self.tint(of: cover, model: model)
            guard !Task.isCancelled else { return }
            if let tint { found[day.id] = tint }
        }
        await keep(read > 5)
    }
    private static func tint(of cover: LifeDexBrowserModel.Picture, model: AppModel) async -> Tint? {
        let image: CGImage? = switch cover {
        case .work(let id, _): await StoredPhotoImage.picture(id, pixels: 160, model: model)
        case .original(let original): await OriginalThumbnails.shared.image(original.url, region: original.crop == nil ? original.around : nil, side: 1024)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return image.flatMap(Tint.average)
    }

    // MARK: 封面和裁切

    /// For the day in the middle: which of its pictures stands for it, and how it is cut.
    func coverSubject(_ day: SpeciesDay, name: String, browser: LifeDexBrowserModel, model: AppModel) -> CoverEditor.Subject? {
        guard let taxonID, let person else { return nil }
        let originals = day.originals.compactMap { original -> CoverEditor.Original? in
            OriginalCover.file(original.path, root: browser.originalsRoot(person)).map { CoverEditor.Original(key: OriginalNoteKey(path: original.path, capturedAt: original.capturedAt, fileSize: 0).text, url: $0.url) }
        }
        guard !day.works.isEmpty || !originals.isEmpty else { return nil }
        let record = browser.cards.first { $0.id == taxonID }, chosen = browser.outingCover(day.visit)
        let current: CoverChoice? = switch day.cover {
        case .work(let id, let crop): CoverChoice(picture: .work(id), crop: crop)
        case .original(let cover): originals.first { $0.url == cover.url }.map { CoverChoice(picture: .original($0.key), crop: cover.crop) }
        case nil: nil
        }
        let slot = day.visit.slot ?? days.lazy.compactMap(\.visit.slot).first ?? record.map { browser.eBirdCode($0.taxon) ?? $0.taxon.fields.scientificName }
        // Whether the atlas shows this day now.
        let onCard = record.flatMap(browser.picture).map(day.holds) ?? false
        return CoverEditor.Subject(title: L("\(name)的封面"), subtitle: OutingText.full(day.visit.date), works: day.works.map(\.id), originals: originals, current: current, isChosen: chosen != nil,
                                   automatic: day.works.first.map { .work($0.id) } ?? originals.first.map { .original($0.key) },
                                   ownCut: { key in if case .original(let cover)? = day.cover, originals.contains(where: { $0.key == key && $0.url == cover.url }) { cover.ownCut(aspect: 1) } else { nil } },
                                   also: CoverEditor.Also(title: L("图鉴也用这张"), isOn: onCard)) { [weak self] choice, also in
            if let outing = day.visit.outing, let slot, let store = try? await model.workspace.library() { try? await browser.setOutingCover(choice, outing: outing, slot: slot, store: store); await model.outingsModel.coverChanged(outing) }
            // The atlas follows only when it is told to; a card that already shows this day goes with it.
            if also, let picked = choice ?? current { await model.saveSpeciesCover(taxonID: taxonID, personID: person, picked) }
            else if !also, onCard, let record, browser.coverChoice(record) != nil { await model.saveSpeciesCover(taxonID: taxonID, personID: person, nil) }
            await self?.read(model, browser: browser)
        }
    }
}
