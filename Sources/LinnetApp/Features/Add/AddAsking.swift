import Foundation
import LinnetCore

/// One thing asked on 添加, by itself: which outing some photos are of, which day they were taken, or which species a name on
/// a checklist is. What bird is in a photo is never asked here, that is 出行's.
enum AddAsk: Equatable, Identifiable {
    enum Kind { case photos, names }
    case photos(UnplacedPhotos.Group)
    case name(TaxonSourceMapping)

    var kind: Kind { if case .photos = self { .photos } else { .names } }
    /// The same photos are asked about again once their time or what stands against them has changed.
    var id: String {
        switch self {
        case .photos(let group):
            let reason = switch group.reason { case .noOuting: "none"; case .away: "away"; case .undecided: "undecided"; case .future: "future"; case .noTime: "time" }
            return [reason, group.date ?? "", group.start ?? "", group.originals.first?.path ?? group.works.first?.photoID.uuidString ?? ""].joined(separator: "|")
        case .name(let mapping): return mapping.id.uuidString
        }
    }
    var group: UnplacedPhotos.Group? { if case .photos(let group) = self { group } else { nil } }
    /// Their day is asked, not their outing.
    var asksDay: Bool { group.map { $0.reason == .noTime || $0.reason == .future } ?? false }
    func shares(_ other: AddAsk) -> Bool {
        guard let mine = group, let theirs = other.group else { return false }
        let paths = Set(mine.originals.map(\.path)), works = Set(mine.works.map(\.photoID))
        return theirs.originals.contains { paths.contains($0.path) } || theirs.works.contains { works.contains($0.photoID) }
    }

    /// The photos to ask about. Finished photos with a name are seen by day on the works wall whether or not they are of an outing.
    static func photos(_ unplaced: UnplacedPhotos) -> [UnplacedPhotos.Group] { unplaced.groups.filter { $0.waiting > 0 } }
}

/// An answer to choose, the likeliest first.
struct AddAnswer: Equatable, Identifiable {
    enum Act: Equatable {
        /// Photos: into this outing, an outing of their own, another outing to be chosen; their day, or their camera's clock.
        case outing(OutingKey), make, other, day, clock
        /// A name: this species, or one to be searched for.
        case species(PhotoAssociationPicker.Choice), search
    }
    let act: Act
    let title: String
    var detail = ""
    /// The one to take when nothing speaks against it.
    var isBest = false
    var id: String {
        switch act {
        case .outing(let key): "outing|\(key.date)|\(key.place)|\(key.checklist)"; case .make: "make"; case .other: "other"; case .day: "day"; case .clock: "clock"
        case .species(let choice): "species|" + choice.scientificName.lowercased(); case .search: "search"
        }
    }

    /// `outings` are the member's, `near` the known place the photos were taken at, `likely` the outing their numbers point to.
    static func of(_ group: UnplacedPhotos.Group, outings: [Outing], near: NearbyPlace?, likely: OutingKey?) -> [AddAnswer] {
        let known = Dictionary(outings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), number = group.date.flatMap(OutingDays.number)
        // Two parks of one name in different towns are told apart by the whole of it.
        func called(_ outing: Outing, among day: [Outing]) -> String {
            let short = shortPlaceName(outing.placeName)
            return day.filter { shortPlaceName($0.placeName) == short }.map(\.id.place).reduce(into: Set<String>()) { $0.insert($1) }.count > 1 ? locationNameParts(outing.placeName).primary : short
        }
        func into(_ outing: Outing, among rivals: [Outing] = [], dated: Bool, best: Bool = false, why: String? = nil) -> AddAnswer {
            let day = dated ? OutingText.full(outing.date) : nil, span = hours(outing), count = outing.speciesCount > 0 ? L("\(outing.speciesCount) 种") : nil
            return AddAnswer(act: .outing(outing.id), title: called(outing, among: rivals), detail: why ?? [day, span, count].compactMap { $0 }.joined(separator: " · "), isBest: best)
        }
        let make = AddAnswer(act: .make, title: group.reason == .noOuting ? L("创建一次新出行") : L("单独创建一次出行"), detail: near.map { L("\(shortPlaceName($0.name))附近", as: "line") } ?? "", isBest: group.makesOuting)
        // Nowhere to put them while there is no outing at all.
        let other = outings.isEmpty ? [] : [AddAnswer(act: .other, title: L("归入其他出行…"))], clock = AddAnswer(act: .clock, title: L("修正拍摄时间…"))
        switch group.reason {
        case .noOuting:
            // Past midnight, or with a clock in another time zone, the outing is the day before's or after's.
            let beside = outings.filter { outing in number.flatMap { day in OutingDays.number(outing.date).map { abs($0 - day) == 1 } } ?? false }
            return [make] + beside.prefix(2).map { into($0, among: beside, dated: true) } + other + [clock]
        case .away:
            let day = outings.filter { $0.date == group.date }
            return [make] + day.prefix(2).map { into($0, among: day, dated: false) } + other + [clock]
        case .undecided(let keys):
            let day = keys.compactMap { known[$0] }.sorted { ($0.startTime ?? "") < ($1.startTime ?? "") }
            return day.prefix(3).map { into($0, among: day, dated: false) } + [make] + other + [clock]
        case .noTime:
            let guess = likely.flatMap { known[$0] }
            return (guess.map { [into($0, dated: true, best: true, why: OutingText.full($0.date) + " · " + L("文件编号与当天的照片相连"))] } ?? []) + [AddAnswer(act: .day, title: L("选择拍摄日期…"), isBest: guess == nil)] + other
        case .future: return [AddAnswer(act: .day, title: L("选择拍摄日期…"), isBest: true)] + other
        }
    }
    /// "08:05–09:10" of its checklists, or of its photos.
    static func hours(_ outing: Outing) -> String? {
        let windows = outing.timeWindows
        guard let first = windows.map(\.lowerBound).min(), let last = windows.map(\.upperBound).max() else { return nil }
        func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60 % 24, minutes % 60) }
        return first == last ? clock(first) : clock(first) + "–" + clock(last)
    }

    /// A species a name may be, and what speaks for it.
    struct Suggestion: Equatable { let choice: PhotoAssociationPicker.Choice; let why: String }
    /// `check` is what eBird's table says of the name; a species it names that the library has not got joins it when chosen. The list
    /// of names has the same.
    static func suggestions(_ mapping: TaxonSourceMapping, check: NameCheck?, taxa: [Taxon], labels: [BirdSpeciesLabel]) -> [Suggestion] {
        func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }
        var found: [Suggestion] = []
        func add(_ choice: PhotoAssociationPicker.Choice?, _ why: String) { if let choice, !found.contains(where: { same($0.choice.scientificName, choice.scientificName) }) { found.append(.init(choice: choice, why: why)) } }
        for scientific in check?.candidates ?? [] {
            add(taxa.first { same($0.fields.scientificName, scientific) }.map { .taxon($0) } ?? labels.first { same($0.scientificName, scientific) }.map { .label($0) }, L("eBird 分类表的建议"))
        }
        add(taxa.first { $0.id == check?.existingTaxonID }.map { .taxon($0) }, L("eBird 分类表的建议"))
        add(taxa.first { same($0.fields.scientificName, mapping.fields.originalScientificName) }.map { .taxon($0) } ?? labels.first { same($0.scientificName, mapping.fields.originalScientificName) }.map { .label($0) }, L("学名一致"))
        return found
    }
    static func of(_ mapping: TaxonSourceMapping, check: NameCheck?, taxa: [Taxon], labels: [BirdSpeciesLabel], name: (PhotoAssociationPicker.Choice) -> String) -> [AddAnswer] {
        let found = suggestions(mapping, check: check, taxa: taxa, labels: labels)
        return found.prefix(3).enumerated().map { index, item in AddAnswer(act: .species(item.choice), title: name(item.choice), detail: item.choice.scientificName + " · " + item.why, isBest: index == 0 && found.count == 1) }
            + [AddAnswer(act: .search, title: found.isEmpty ? L("搜索鸟种…") : L("其他鸟种…"), isBest: found.isEmpty)]
    }
}

/// Goes through what only the person can settle, one thing after another: each can be left for later, and the one before can be
/// gone back to and answered otherwise.
@MainActor final class AddAsking: ObservableObject {
    static let shared = AddAsking()
    struct Step: Identifiable {
        var ask: AddAsk
        /// What was chosen (`AddAnswer.id`), or `many`, for all of its kind at once.
        var answer: String?
        /// How many things that settled.
        fileprivate(set) var counts = 1
        /// The outing, the day or the species chosen where the answer leads to a choice of its own.
        var said: String?
        /// As the photos were when they were first asked about: the known place they were taken at, the outing their numbers point to.
        var near: NearbyPlace?
        var likely: OutingKey?
        fileprivate var takeBack: OutingsModel.TakeBack?
        var id: String { ask.id }
    }
    static let many = "many"
    /// Those shown so far; past the last one there is nothing left to ask.
    @Published private(set) var steps: [Step] = []
    @Published private(set) var index = 0
    /// The answer being carried out.
    @Published private(set) var working: String?
    @Published private(set) var error: String?
    @Published private(set) var names: [TaxonSourceMapping] = []
    @Published private(set) var taxa: [Taxon] = []
    @Published private(set) var outings: [Outing] = []
    @Published private(set) var plan: TaxonomyMatchPlan?
    @Published private(set) var checks: [String: NameCheck]?
    /// Read for this member; nil while nothing is asked.
    @Published private(set) var person: UUID?
    /// What there is to ask has been read.
    @Published private(set) var isReady = false
    /// Which kind comes before the other.
    private(set) var first = AddAsk.Kind.photos
    private var unplaced: UnplacedPhotos { UnplacedStatus.shared.person == person ? UnplacedStatus.shared.found : UnplacedPhotos() }

    /// What is still to be asked, without those shown already.
    var open: [AddAsk] {
        let photos = AddAsk.photos(unplaced).map(AddAsk.photos), names = names.map(AddAsk.name), shown = Set(steps.map(\.id))
        return (first == .photos ? photos + names : names + photos).filter { !shown.contains($0.id) }
    }
    var step: Step? { steps.indices.contains(index) ? steps[index] : nil }
    var total: Int { steps.count + open.count + (names.isEmpty ? expected : 0) }
    /// How many names there are, while they are being read.
    private var expected = 0
    var settled: Int { steps.reduce(0) { $0 + ($1.answer == nil ? 0 : $1.counts) } }
    var left: Int { total - steps.filter { $0.answer != nil }.count }
    /// Photos of days without an outing, each to be made one; and the names eBird's table settles by itself.
    var makeable: [UnplacedPhotos.Group] { AddAsk.photos(unplaced).filter(\.makesOuting) }
    var automatic: Int { checks.map { NameCheckIndex.tally(names.map(\.fields), $0).automatic } ?? 0 }

    func begin(_ kind: AddAsk.Kind, in app: AppModel) async {
        end(); first = kind; person = app.selectedPersonID
        // What the page before counted is asked at once; the names, and what the table says of them, follow.
        expected = app.organizeCounts[.pendingMappings] ?? 0
        if app.outingsModel.loadedPerson != person { await app.outingsModel.load(app, detail: false) }
        if UnplacedStatus.shared.person != person { await app.outingsModel.readUnplaced(app) }
        guard person == app.selectedPersonID else { return }
        outings = app.outingsModel.outings
        if kind == .photos, !open.isEmpty { show(); isReady = true }
        await read(app, names: true)
        guard person == app.selectedPersonID else { return }
        expected = 0; show(); isReady = true
    }
    /// What eBird's table says of the names, once the first of them is asked: it reads every record that has one, and the answers
    /// about photos would wait for it.
    func check(in app: AppModel) async {
        guard checks == nil, !names.isEmpty, let found = try? await app.workspace.library().previewInstalledEBirdMatch(), person == app.selectedPersonID else { return }
        plan = found; checks = NameCheckIndex.build(NameCheckIndex.rows(found))
    }
    /// Asked anew the next time the page opens.
    func end(before kind: AddAsk.Kind = .photos) { steps = []; index = 0; names = []; expected = 0; person = nil; isReady = false; plan = nil; checks = nil; error = nil; working = nil; first = kind }
    /// Back from the list: what was settled there is not asked here any more.
    func resume(in app: AppModel) async {
        guard isReady, working == nil else { return }
        await read(app, names: true); settleShown(); show()
    }
    /// The rest of the app takes in what was answered: once, when all of it is, or the page is left.
    func tellTheRest(of app: AppModel) async {
        let outings = app.outingsModel; outings.holds = false
        guard outings.owes else { return }
        outings.owes = false; await app.reloadObservationData(onlyIfChanged: true); await app.refresh()
    }

    /// The names that wait and what the answers are made of.
    private func read(_ app: AppModel, names readsNames: Bool) async {
        guard let person, let library = try? await app.workspace.library() else { return }
        outings = app.outingsModel.outings
        guard readsNames else { return }
        var filter = InboxFilter(); filter.personID = person
        let waiting = Set(((try? await library.inbox(.pendingMappings, filter: filter, limit: 500))?.entries ?? []).compactMap(\.mappingID))
        var found: [TaxonSourceMapping] = [], offset = 0
        while found.count < waiting.count, let page = try? await library.taxonMappings(offset: offset), !page.isEmpty { found += page.filter { waiting.contains($0.id) }; offset += page.count }
        guard person == app.selectedPersonID else { return }
        names = found.sorted { $0.fields.originalScientificName < $1.fields.originalScientificName }
        if !names.isEmpty || taxa.isEmpty { taxa = (try? await library.taxa(limit: 10_000)) ?? [] }
    }

    /// Puts the next open thing after those shown, where there is one.
    private func show() { if index == steps.count, let next = open.first { insert(next) } }
    private func insert(_ ask: AddAsk) { steps.insert(Step(ask: ask, near: ask.group.flatMap { UnplacedStatus.shared.near[$0.id] }, likely: UnplacedStatus.shared.likely), at: index) }
    /// On to the next: this one keeps its answer, or is left for later.
    func next() {
        error = nil; index = min(index + 1, steps.count)
        settleShown(); show()
    }
    /// One passed over before may have been settled by an answer since.
    private func settleShown() { while let step, step.answer == nil, !stands(step.ask) { steps.remove(at: index) } }
    func previous() { guard index > 0 else { return }; error = nil; index -= 1 }
    private func stands(_ ask: AddAsk) -> Bool {
        switch ask { case .photos: AddAsk.photos(unplaced).contains { AddAsk.photos($0).id == ask.id }; case .name(let mapping): names.contains { $0.id == mapping.id } }
    }

    /// Carries out an answer and goes on. Chosen again it stands as it is; another one first takes back the one before, and
    /// whatever was said of the same photos after it. `perform` gives how to take it back, or throws.
    private func settle(_ id: String, saying said: String? = nil, counting counts: Int = 1, in app: AppModel, _ perform: () async throws -> OutingsModel.TakeBack?) async {
        guard working == nil, step != nil else { return }
        if step?.answer == id, step?.said == said { next(); return }
        working = id; error = nil; defer { working = nil }
        app.outingsModel.holds = true
        let place = index, ask = steps[place].ask
        for later in steps.indices.reversed() where later > place && steps[later].ask.shares(ask) { await steps[later].takeBack?(); steps.remove(at: later) }
        if let back = steps[place].takeBack { await back(); steps[place].takeBack = nil; steps[place].answer = nil; steps[place].said = nil }
        if case .photos = ask {
            // As they stand now.
            guard let now = AddAsk.photos(unplaced).map(AddAsk.photos).first(where: { $0.id == ask.id }) ?? AddAsk.photos(unplaced).map(AddAsk.photos).first(where: { $0.shares(ask) }) else { await read(app, names: false); next(); return }
            steps[place].ask = now
        }
        UnplacedStatus.shared.done = nil
        do {
            let back = try await perform()
            if back == nil, case .photos = ask, let said = UnplacedStatus.shared.done?.text { error = said; UnplacedStatus.shared.done = nil; return }
            UnplacedStatus.shared.done = nil
            steps[place].takeBack = back; steps[place].answer = id; steps[place].said = said; steps[place].counts = counts
            await read(app, names: ask.kind == .names)
            // With their day known, which outing the same photos are of comes right after.
            if let after = open.first(where: { $0.shares(ask) }) { index += 1; insert(after); index -= 1 }
            next()
        } catch { self.error = app.describe(error) }
    }
    private var group: UnplacedPhotos.Group? { step?.ask.group }

    func put(_ id: String, into outing: Outing, in app: AppModel) async {
        await settle(id, saying: id == "other" ? OutingText.full(outing.date) + " · " + shortPlaceName(outing.placeName) : nil, in: app) { guard let group else { return nil }; return await app.outingsModel.assign(group, to: outing, undoManager: nil) }
    }
    func make(_ id: String, in app: AppModel) async {
        await settle(id, in: app) { guard let group else { return nil }; return await app.outingsModel.makeOutings(of: [group], alone: !group.makesOuting, undoManager: nil) }
    }
    /// Every day without an outing at once: for years of photos and no checklists.
    func makeAll(in app: AppModel) async { let all = makeable; await settle(Self.many, counting: all.count, in: app) { await app.outingsModel.makeOutings(of: all, undoManager: nil) } }
    func date(_ time: String, in app: AppModel) async {
        await settle("day", saying: OutingText.full(String(time.prefix(10))) + " " + time.dropFirst(11).prefix(5), in: app) { guard let group, let person else { return nil }; return await app.outingsModel.correct(group, first: time, person: person, undoManager: nil) }
    }
    func shift(_ camera: String, by seconds: Int, in app: AppModel) async {
        await settle("clock", saying: CaptureClocks.amount(seconds), in: app) { guard let group, let person else { return nil }; return await app.outingsModel.correctClocks([camera], of: group, by: seconds, person: person, undoManager: nil) }
    }
    /// A name confirmed before is corrected; it has no way back to being open.
    func name(_ id: String, as choice: PhotoAssociationPicker.Choice, called name: String, in app: AppModel) async {
        guard case .name(let mapping)? = step?.ask else { return }
        await settle(id, saying: id == "search" ? name : nil, in: app) {
            let library = try await app.workspace.library()
            let taxon: UUID = switch choice { case .taxon(let taxon): taxon.id; case .label(let label): try await app.withEBirdReference(fetching: {}) { try await library.birdTaxon(for: label) } }
            var now = mapping, offset = 0
            while let page = try? await library.taxonMappings(offset: offset), !page.isEmpty { if let found = page.first(where: { $0.id == mapping.id }) { now = found; break }; offset += page.count }
            guard !app.isBusy else { throw AtlasDataError.operationInProgress }
            if now.fields.status != .confirmed { try await library.confirmTaxonMapping(id: now.id, expectedRevision: now.metadata.revision, existingTaxonID: taxon) }
            else if now.fields.taxonID != taxon { _ = try await library.correctTaxonMapping(id: now.id, expectedRevision: now.metadata.revision, existingTaxonID: taxon, reason: L("逐件确认时改选")) }
            app.outingsModel.owes = true
            return nil
        }
    }
    /// All the names the table is sure of, this one among them or not.
    func nameAll(in app: AppModel) async {
        guard let plan else { return }
        let sure = step.map { step in if case .name(let mapping) = step.ask { checks.flatMap { NameCheckIndex.check($0, mapping.fields) }?.automatic == true } else { false } } ?? false
        func apply() async throws {
            _ = try await app.workspace.library().applyEBirdTaxonomy(planID: plan.id); self.plan = nil; app.outingsModel.owes = true
        }
        if sure { await settle(Self.many, counting: automatic, in: app) { try await apply(); return nil } }
        else {
            guard working == nil else { return }
            working = Self.many; error = nil; defer { working = nil }
            do { try await apply(); await read(app, names: true) } catch { self.error = app.describe(error) }
        }
        checks = nil; await check(in: app)
    }
}
