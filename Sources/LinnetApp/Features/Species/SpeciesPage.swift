import AppKit
import LinnetCore
import SwiftUI

/// A page's words are set on its lines: a view stands with its first baseline at `y`, in a box from `x` on.
private struct OnLine: ViewModifier {
    let x, y, width: CGFloat
    let alignment: HorizontalAlignment
    func body(content: Content) -> some View {
        content.lineLimit(1).frame(width: width, alignment: Alignment(horizontal: alignment, vertical: .center))
            .alignmentGuide(.top) { $0[.firstTextBaseline] - y }.alignmentGuide(.leading) { _ in -x }
    }
}
extension View {
    fileprivate func onLine(_ y: CGFloat, x: CGFloat, width: CGFloat, _ alignment: HorizontalAlignment) -> some View { modifier(OnLine(x: x, y: y, width: width, alignment: alignment)) }
    /// The page's own hand for words: 13, a little room between the letters, one ink.
    /// `pointed`: a link under the pointer, blue. Given here and not around it, where this ink would lie over it.
    func speciesText(_ size: CGFloat = 13, quiet: Bool = false, pointed: Bool = false) -> some View {
        font(.system(size: size)).tracking(size * 0.03).monospacedDigit().foregroundStyle(pointed ? AtlasStyle.Palette.blue : quiet ? AtlasStyle.Palette.soft : AtlasStyle.Palette.ink.opacity(0.88))
    }
}

enum SpeciesText {
    /// eBird's own name for a place; its two hyphens, which part the town from the place, are set as a space, or a comma between Latin words.
    static func place(_ name: String) -> String {
        name.replacingOccurrences(of: "--", with: name.unicodeScalars.contains { $0.value >= 0x2E80 } ? "\u{3000}" : ", ")
    }
    static let gap = "\u{3000}"
    /// A sentence for two lines: Chinese and Japanese part at the comma, for elsewhere a last syllable stood alone.
    static func parted(_ text: String) -> String { text.replacing(/[，、]/) { $0.output + "\n" } }
    static func works(_ count: Int) -> String { L("\(count) 张成片") }
    static func sightings(_ count: Int) -> String { L("\(count) 次观察") }
    static func outings(_ count: Int) -> String { L("\(count) 次出行") }
    static func places(_ count: Int) -> String { L("\(count) 个地点") }
    /// `short`: in the list, where a column holds it.
    static func count(_ count: SpeciesVisit.Count, short: Bool = false) -> String? {
        switch count {
        case .exact(let n): L("\(n) 只")
        case .uncounted: short ? L("未计数", as: "short") : L("未计数")
        case .unlisted: short ? L("未列入清单", as: "short") : L("未列入清单", as: "species")
        case .none: nil
        }
    }
}

/// Words that lead somewhere: a small arrow after them, outside the line they are set to; both turn blue under the pointer, which is a hand there
/// as on the bird's name. Words and arrow are one target, larger than they look, that takes no room on the page.
struct SpeciesLink<Words: View>: View {
    var arrow = "→"
    var isActive = true
    let action: () -> Void
    @ViewBuilder let words: (_ pointed: Bool) -> Words
    @State private var hovered = false
    var body: some View {
        let out: CGFloat = arrow == "→" ? -5 : -2, room = EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: arrow == "→" ? 24 : 18)
        if isActive {
            Button(action: action) {
                words(hovered)
                    .overlay(alignment: .trailing) {
                        Text(verbatim: arrow).font(.system(size: 11)).foregroundStyle(hovered ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink.opacity(0.42)).fixedSize()
                            .alignmentGuide(.trailing) { [out] _ in out }.accessibilityHidden(true)
                    }
                    .padding(room).contentShape(.rect)
            }
            .buttonStyle(.plain).pointerStyle(.link).onHover { hovered = $0 }
            .animation(.easeOut(duration: AtlasStyle.Motion.highlight), value: hovered)
            // Given back out here and not inside the button, which answers only within its own bounds.
            .padding(EdgeInsets(top: -room.top, leading: -room.leading, bottom: -room.bottom, trailing: -room.trailing))
        } else { words(false) }
    }
}
extension SpeciesLink where Words == AnyView {
    /// One text, blue under the pointer.
    init(_ text: String, size: CGFloat = 13, quiet: Bool = false, arrow: String = "→", isActive: Bool = true, action: @escaping () -> Void) {
        self.init(arrow: arrow, isActive: isActive, action: action) { pointed in
            AnyView(Text(text).speciesText(size, quiet: quiet, pointed: pointed))
        }
    }
}

/// EX to LC as seven small circles in their places, in three groups as the Red List draws them; only the species' own is coloured.
struct SpeciesGrade: View {
    let category: String?
    static let codes = ["EX", "EW", "CR", "EN", "VU", "NT", "LC"]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Self.codes, id: \.self) { code in
                let on = code == category
                Circle().fill(on ? IUCNStatus.colors(code).fill : .clear).overlay { if !on { Circle().strokeBorder(AtlasStyle.Palette.ink.opacity(0.34), lineWidth: 1) } }
                    .frame(width: 8, height: 8).padding(.leading, code == "CR" || code == "NT" ? 7 : 0)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The months it was ever met in, all years together: twelve in a row, each of those met under the same ink as the page with a small dot below.
struct SpeciesMonthRow: View {
    let months: Set<Int>
    let width: CGFloat
    var body: some View {
        let cell = min(22, (width / 12).rounded(.down)), names = InterfaceLanguage.current == .english ? ["J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D"] : (1...12).map(String.init)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(1...12, id: \.self) { month in
                let on = months.contains(month)
                Text(verbatim: names[month - 1]).font(.system(size: 13)).monospacedDigit().foregroundStyle(AtlasStyle.Palette.ink.opacity(on ? 0.88 : 0.27)).fixedSize().frame(width: cell)
                    .overlay(alignment: .bottom) { if on { Circle().fill(AtlasStyle.Palette.ink.opacity(0.72)).frame(width: 3, height: 3).offset(y: 5) } }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("观察到的月份：") + months.sorted().map { L("\($0) 月") }.joined(separator: L("、")))
    }
}

/// A species' page: one time it was met at a time, its photo in the middle and the other times at both sides;
/// below, on three columns, what was seen that time, what bird it is, and how the member and it have met.
struct SpeciesPage: View {
    let taxonID: UUID
    @ObservedObject var browser: LifeDexBrowserModel
    @ObservedObject var page: SpeciesPageModel
    /// While a card of the atlas grows into the middle picture, or goes back: the picture is not here, and the words come last. 1 when it is all here.
    var arrival: CGFloat = 1
    var showsPicture = true
    /// Not while it comes or goes: nothing on it is lit then.
    var answers = true
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var iucnSync = IUCNSync.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @AppStorage(SpeciesNamePreference.key) private var namePreference = SpeciesNamePreference.automatic
    @AppStorage(SpeciesSecondNamePreference.key) private var secondName = SpeciesSecondNamePreference.off
    @AppStorage(SpeciesSecondNamePreference.scientificKey) private var showScientific = true
    @State private var coverSubject: CoverEditor.Subject?
    @State private var firstPlace: Location?
    @State private var waited = false
    /// The photo last looked at in the viewer: the page is on its day when the viewer closes.
    @State private var viewed: UUID?
    @FocusState private var focused: Bool

    init(taxonID: UUID, browser: LifeDexBrowserModel, page: SpeciesPageModel, arrival: CGFloat = 1, showsPicture: Bool = true, answers: Bool = true) {
        self.taxonID = taxonID; self.browser = browser; self.page = page; self.arrival = arrival; self.showsPicture = showsPicture; self.answers = answers
    }
    private var record: LifeDexCardRecord? { browser.cards.first { $0.id == taxonID } }
    private var question: LifeDexQuestion? { browser.question(taxonID) }
    /// Nothing that counts yet: what is to be settled stands where the day would.
    private var isUnsettled: Bool { question.map { $0.kind != .taxonomyChanged } ?? false }

    var body: some View {
        Group {
            if let record {
                GeometryReader { box in content(record, grid: SpeciesPageGeometry(page: box.size)) }
                    .background { ground.opacity(arrival == 1 ? 1 : 0.002) }
                    .focusable().focused($focused).focusEffectDisabled().onAppear { focused = true }
                    .onKeyPress(phases: [.down, .repeat]) { key($0) }
            } else if browser.loading || browser.records.isEmpty {
                // Opened straight from a saved page: the atlas is still being read, which is not a missing record.
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                AtlasUnavailable(title: L("无法读取此物种"), icon: "exclamationmark.triangle", description: L("请返回图鉴后重试。")).atlasPagePadding()
            }
        }
        .foregroundStyle(AtlasStyle.Palette.ink)
        .sheet(item: $coverSubject) { CoverEditor(subject: $0).environmentObject(model) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("lifedex.detail")
        .task(id: "\(taxonID)-\(browser.personID?.uuidString ?? "")-\(model.archiveDisplayRevision)-\(browser.derivedRevision)-\(record != nil)") {
            if page.taxonID != taxonID { page.open(taxonID, browser: browser, photo: nil, model: model) }
            await page.read(model, browser: browser)
            if let record, let store = try? await model.workspace.library(), let owner = entry(record)?.owner.id { firstPlace = (try? await lifeDexFirstLocations(store: store, record: record))?[owner] }
        }
        .background { AtDay(place: page.flow.settled) { Color.clear.task(id: "\(page.flow.settled.index)-\(page.days.count)-\(page.state == .ready)") { await page.readTints(around: page.flow.settled.index, model: model) } } }
        .task { try? await Task.sleep(for: .milliseconds(500)); waited = true }
        .onChange(of: reduceMotion, initial: true) { _, still in page.flow.still = still }
        .onChange(of: model.photoBrowserID) { _, id in
            if let id { viewed = id } else if let last = viewed { viewed = nil; page.turn(to: last); focused = true }
        }
        .onChange(of: page.side) { _, side in if side == nil { focused = true } }
    }
    private var ground: some View {
        Group { if isUnsettled { Tint.plain(dark: scheme == .dark).color } else { SpeciesGround(flow: page.flow, page: page) } }
    }
    private func entry(_ record: LifeDexCardRecord) -> PersonalLifeDexEntry? { record.entries.first { $0.owner.id == browser.personID } ?? record.entries.first }

    // MARK: Keys

    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard !model.isViewingPhoto else { return .ignored }
        if press.key == .escape { back(); return .handled }
        guard page.side == nil else { return .ignored }
        switch press.key {
        case .leftArrow, .downArrow: page.flow.step(-1)
        case .rightArrow, .upArrow: page.flow.step(1)
        case .home: page.flow.go(to: 0)
        case .end: page.flow.go(to: page.flow.last)
        case .space, .return: look()
        default: return .ignored
        }
        return .handled
    }
    private func back() { if page.side != nil { page.side = nil } else { model.leaveSpeciesPage() } }

    // MARK: What it leads to

    private func name(_ record: LifeDexCardRecord) -> SpeciesNamePresentation { browser.names(record.taxon, preference: namePreference) }
    /// The day's photo large, with all its others after it, from day to day.
    private func look(_ photo: UUID? = nil) {
        guard let record, let day = page.day else { return }
        let shown: UUID? = if case .work(let id, _)? = day.cover { id } else { day.works.first?.id }
        guard let id = photo ?? shown else { return }
        page.flight.open(id, photos: page.works, backTitle: name(record).primary, page: page, model: model)
    }
    private func edit() { if let record, let day = page.day { coverSubject = page.coverSubject(day, name: name(record).primary, browser: browser, model: model) } }

    // MARK: The page

    @ViewBuilder private func content(_ record: LifeDexCardRecord, grid: SpeciesPageGeometry) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: grid.page.width, height: grid.page.height)
                .onGeometryChange(for: CGRect.self) { [grid] in
                    let there = $0.frame(in: .named(PhotoFlight.space)).origin
                    return CGRect(x: there.x + grid.middle - grid.cover / 2, y: there.y + grid.top, width: grid.cover, height: grid.cover)
                } action: { page.flight.cover = $0 }
            LeafingScroll(active: page.side == nil && !model.isViewingPhoto && coverSubject == nil && !isUnsettled, touch: { page.flow.touch($0) }, push: { page.flow.push($0) }, notch: { page.flow.step($0) })
                .frame(width: grid.page.width, height: grid.page.height).accessibilityHidden(true)
            Group { if isUnsettled || page.days.isEmpty { plate(grid).opacity(showsPicture ? 1 : 0) } else { AtDay(place: page.flow.settled) { covers(record, grid: grid) } } }
            // One layer, coming and going as one.
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: grid.page.width, height: grid.page.height).allowsHitTesting(false)
                if let question, question.kind == .taxonomyChanged { notice(question).onLine(28, x: grid.side, width: grid.page.width - grid.side * 2, .leading) }
                bird(record, grid: grid)
                time(record, grid: grid)
                meetings(record, grid: grid)
                standing(record, grid: grid)
            }
            .modifier(Comes(isHere: arrival == 1))
        }
        .frame(width: grid.page.width, height: grid.page.height, alignment: .topLeading)
        .allowsHitTesting(page.side == nil && arrival == 1 && answers)
        // Only when it is so: said to be shown, it would show the words of the days beside this one too (`OfTheDay`).
        .accessibilityHidden(true, isEnabled: page.side != nil)
        .overlay {
            if let side = page.side {
                SpeciesSidePage(side: side, page: page, grid: grid, name: name(record).primary, taxonID: taxonID)
                    .background { ground }.transition(.opacity.animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion)))
            }
        }
    }
    private func covers(_ record: LifeDexCardRecord, grid: SpeciesPageGeometry) -> some View {
        let day = page.day
        return ZStack(alignment: .topLeading) {
            SpeciesCoverRow(flow: page.flow, page: page, flight: page.flight, grid: grid, year: AtlasPlume.year(of: record), fans: !(question?.kind == .taxonomyChanged && !grid.roomy), arrival: arrival, showsMiddle: showsPicture, answers: answers, open: { look($0) }, edit: edit)
                .contextMenu {
                    if let day {
                        if !day.works.isEmpty { Button(L("查看大图")) { look() } }
                        if day.cover != nil { Button(L("封面和裁切…")) { edit() } }
                        if let outing = day.visit.outing { Button(L("打开本次出行")) { model.openOuting(outing) } }
                    }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(day.map(spoken) ?? "").accessibilityAddTraits(.isButton)
                .accessibilityAdjustableAction { page.flow.step($0 == .increment ? 1 : -1) }.accessibilityAction { look() }.accessibilityIdentifier("lifedex.detail.covers")
            if page.days.count > 1 { SpeciesDayLine(flow: page.flow, place: page.flow.place, days: page.days, grid: grid).modifier(Comes(isHere: arrival == 1)) }
        }
    }
    private func spoken(_ day: SpeciesDay) -> String {
        [OutingText.full(day.visit.date), day.visit.place.map { SpeciesText.place(locationNameParts($0).primary) }, SpeciesText.count(day.visit.count), day.works.isEmpty || page.state == .reading ? nil : SpeciesText.works(day.works.count)].compactMap { $0 }.joined(separator: L("，"))
    }
    /// Where a picture would be: while the days are read, when they could not be, and for what does not count yet.
    private func plate(_ grid: SpeciesPageGeometry) -> some View {
        let plate = Tint.plate(dark: scheme == .dark).color
        return ZStack(alignment: .topLeading) {
            plate.overlay {
                if let question, isUnsettled {
                    if question.kind != .photoMissing, let photo = question.photoID ?? record?.representativePhoto?.id { StoredPhotoImage(photoID: photo, fill: true, targetPixelSize: Int(grid.cover * 2), focus: .card, plate: plate) }
                    else { AtlasIcon(symbol: question.symbol, size: 18).foregroundStyle(AtlasStyle.Palette.soft) }
                }
            }
            .frame(width: grid.cover, height: grid.cover).clipShape(.rect(cornerRadius: AtlasStyle.Radius.card)).offset(x: grid.middle - grid.cover / 2, y: grid.top)
            if page.state == .reading, !isUnsettled, waited { ProgressView().controlSize(.small).position(x: grid.middle, y: grid.strokes - 7) }
        }
    }

    // MARK: What bird it is

    @ViewBuilder private func bird(_ record: LifeDexCardRecord, grid: SpeciesPageGeometry) -> some View {
        let names = name(record), fields = record.taxon.fields, lines = grid.lines, x = grid.middle - grid.cover / 2
        let face = names.primaryIsScientific ? SpeciesFace.scientific : .of(names.primary, language: namePreference.language()), title = face.title(names.primary, in: grid.cover)
        let second = secondName.name(fields, primary: names.primary) { browser.localName(record.id, language: $0) }
        ForEach(Array(title.lines.enumerated()), id: \.offset) { index, line in
            SpeciesPageName(text: face.text(line, size: title.size), name: names.primary, page: index == title.lines.count - 1 ? browser.eBirdSpeciesPage(record.taxon) : nil)
                .onLine(grid.head - CGFloat(title.lines.count - 1 - index) * 27, x: x, width: grid.cover, .center)
        }
        if let second {
            let face = SpeciesFace.of(second)
            face.text(second, size: face.fitted(second, in: grid.cover, full: face.second, least: 0.7)).foregroundStyle(AtlasStyle.Palette.ink.opacity(0.88)).onLine(lines[0], x: x, width: grid.cover, .center)
        }
        if showScientific, !names.primaryIsScientific {
            SpeciesFace.scientific.text(fields.scientificName, size: 17.5).foregroundStyle(AtlasStyle.Palette.ink.opacity(0.72)).textSelection(.enabled).onLine(lines[second == nil ? 0 : 1], x: x, width: grid.cover, .center)
        }
        Text(verbatim: entry(record).map { $0.counts ? $0.formattedNumber : L("未编号") } ?? "").speciesText().onLine(lines[2], x: x, width: grid.cover, .center)
        rank(fields.lineage.orderName, browser.orderName).onLine(lines[3], x: x, width: grid.cover, .center)
        rank(fields.lineage.family, browser.familyName).onLine(lines[4], x: x, width: grid.cover, .center)
    }
    /// The order or the family: its name in the language of the page, the Latin after it, quieter; the Latin alone where there is no other.
    private func rank(_ latin: String?, _ local: (String) -> String) -> some View {
        let latin = latin?.trimmingCharacters(in: .whitespaces) ?? "", name = local(latin), named = !latin.isEmpty && name != latin && namePreference.language().rawValue == InterfaceLanguage.current.rawValue
        return (named ? Text("\(Text(name)) \(Text(verbatim: latin).foregroundStyle(AtlasStyle.Palette.soft))") : Text(verbatim: latin)).speciesText()
    }

    // MARK: This time

    @ViewBuilder private func time(_ record: LifeDexCardRecord, grid: SpeciesPageGeometry) -> some View {
        let lines = grid.lines, x = grid.side, width = grid.text
        if let question, isUnsettled {
            reason(question.reason, color: Color(red: 0.88, green: 0.57, blue: 0.06)).onLine(grid.head, x: x, width: width, .leading)
            SpeciesLink(question.answer) { answer(question) }.onLine(lines[1], x: x, width: width, .leading)
        } else if page.days.isEmpty {
            if case .failed = page.state {
                reason(L("读取这种鸟的记录时出错"), color: AtlasStyle.Palette.red).onLine(grid.head, x: x, width: width, .leading)
                SpeciesLink(L("重试")) { Task { await page.read(model, browser: browser) } }.onLine(lines[1], x: x, width: width, .leading)
            }
        } else {
            AtDay(place: page.flow.told) {
                ForEach(page.flow.told.days.filter { page.days.indices.contains($0) }.map { (index: $0, day: page.days[$0]) }, id: \.day.id) { time($0.day, grid: grid).modifier(OfTheDay(flow: page.flow, index: $0.index)) }
            }
        }
    }
    @ViewBuilder private func time(_ day: SpeciesDay, grid: SpeciesPageGeometry) -> some View {
        let lines = grid.lines, x = grid.side, width = grid.text, visit = day.visit
        Group {
            SpeciesLink(isActive: visit.outing != nil, action: { if let outing = visit.outing { model.openOuting(outing) } }) { pointed in
                let rest = [OutingText.weekday(visit.date), visit.time].compactMap { $0 }.map { SpeciesText.gap + $0 }.joined()
                Text("\(Text(OutingText.full(visit.date)).font(.system(size: 15)))\(Text(verbatim: rest).foregroundStyle(pointed ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft))").speciesText(pointed: pointed)
            }
            .accessibilityIdentifier("lifedex.detail.day").onLine(grid.head, x: x, width: width, .leading)
            placeName(visit.place, region: visit.region).onLine(lines[0], x: x, width: width, .leading)
            HStack(alignment: .firstTextBaseline, spacing: 13) {
                if let count = SpeciesText.count(visit.count) { Text(count).speciesText() }
                // Until they are read only the one on the card is known, which is no number to say.
                if page.state != .reading {
                    Group {
                        if !day.works.isEmpty { SpeciesLink(SpeciesText.works(day.works.count)) { look() }.accessibilityIdentifier("lifedex.detail.dayWorks") }
                        else if !day.originals.isEmpty { Text(L("\(day.originals.count) 张原片")).speciesText() }
                    }.transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: page.state == .reading)
            .onLine(lines[1], x: x, width: width, .leading)
        }
    }
    @ViewBuilder private func placeName(_ place: String?, region: String?) -> some View {
        if let place {
            let whole = SpeciesText.place(locationNameParts(place).primary)
            (AtlasTypesetting.language(of: whole, region: region).map { Text(verbatim: whole).typesettingLanguage($0) } ?? Text(verbatim: whole)).speciesText().truncationMode(.tail).help(whole)
        } else { Text(L("地点未记录")).speciesText(quiet: true) }
    }
    /// One sentence with a dot outside the line of the text; on two lines where its column is too narrow, never smaller than the words beside it.
    private func reason(_ text: String, color: Color) -> some View {
        // As large as what stands opposite it while it is short enough for one line; in English and Japanese most are longer.
        let small: CGFloat = InterfaceLanguage.current == .chinese ? 15 : 13
        return ViewThatFits(in: .horizontal) {
            Text(text).speciesText(15).fixedSize()
            Text(text).speciesText(small).fixedSize()
            Text(SpeciesText.parted(text)).speciesText(small).lineLimit(2)
        }
        .lineHeight(.exact(points: 24))
        .overlay(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
            Circle().fill(color).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + small * 0.36 }.offset(x: -14)
        }
    }
    private func notice(_ question: LifeDexQuestion) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) { reason(question.reason, color: Color(red: 0.88, green: 0.57, blue: 0.06)); SpeciesLink(question.answer) { answer(question) } }
    }
    @Environment(\.atlasOpenSettings) private var openSettings
    private func answer(_ question: LifeDexQuestion) { model.answer(question.kind, photoID: question.photoID, taxonID: question.taxon.id) { openSettings($0) } }

    // MARK: How it stands, and where that is from

    @ViewBuilder private func standing(_ record: LifeDexCardRecord, grid: SpeciesPageGeometry) -> some View {
        let status = iucnSync.status(browser.iucnSpecies(record.taxon)), lines = grid.lines, x = grid.side, width = grid.text
        let assessed = status?.isAssessed == true, note = status.flatMap { status in status.listedName.map { (within: status.isWithin, name: $0) } }.flatMap { assessed ? $0 : nil }
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            SpeciesGrade(category: assessed ? status?.category : nil).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
            if let status, assessed { Text("\(Text(status.name)) \(Text(verbatim: status.category).foregroundStyle(AtlasStyle.Palette.soft))").speciesText() }
            else { Text(status == nil ? L("资料中尚无") : L("未单独评估")).speciesText(quiet: true) }
        }
        .accessibilityElement(children: .combine).onLine(lines[note == nil ? 3 : 2], x: x, width: width, .leading)
        if let note {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(note.within ? L("IUCN 归入") : L("IUCN 学名")).speciesText(quiet: true); SpeciesFace.scientific.text(note.name, size: 14.5).foregroundStyle(AtlasStyle.Palette.soft)
            }
            .onLine(lines[3], x: x, width: width, .leading)
        }
        HStack(alignment: .firstTextBaseline, spacing: 11) {
            Text(L("来源")).speciesText(11, quiet: true)
            if let url = browser.eBirdPage(record.taxon) { SpeciesLink("eBird", size: 11, quiet: true, arrow: "↗") { NSWorkspace.shared.open(url) }.padding(.trailing, 15) }
            if assessed, let url = status?.url { SpeciesLink(L("IUCN 红色名录"), size: 11, quiet: true, arrow: "↗") { NSWorkspace.shared.open(url) } }
        }
        .onLine(lines[4], x: x, width: width, .leading)
    }

    // MARK: The member and it

    @ViewBuilder private func meetings(_ record: LifeDexCardRecord, grid: SpeciesPageGeometry) -> some View {
        let lines = grid.lines, x = grid.page.width - grid.side - grid.text, width = grid.text
        let first = entry(record)?.state.discovery?.firstKnownOn, months = isUnsettled ? [] : SpeciesMonths.seen((browser.sightings(of: record)?.months ?? []).union(page.days.map { String($0.visit.date.prefix(7)) }), first: first)
        if isUnsettled {
            Text(L("记录暂不计入")).speciesText(15).onLine(grid.head, x: x, width: width, .trailing)
            Text(L("处理后恢复显示")).speciesText().onLine(lines[0], x: x, width: width, .trailing)
        } else if !page.days.isEmpty {
            let sightings = page.sightings, places = sightings > 0 ? page.places : page.photographedPlaces, works = page.state == .reading ? 0 : page.works.count
            SpeciesLink(sightings > 0 ? SpeciesText.sightings(sightings) : page.outings > 0 ? SpeciesText.outings(page.outings) : L("没有出行记录"), size: 15, isActive: (sightings > 0 || page.outings > 0) && page.days.count > 1) { page.side = .sightings }
                .accessibilityIdentifier("lifedex.detail.sightings").onLine(grid.head, x: x, width: width, .trailing)
            if places > 0 { Text(SpeciesText.places(places)).speciesText().onLine(lines[0], x: x, width: width, .trailing) }
            // Put on its line from outside: what fades in must not be what is placed, or it is placed in the box around it.
            HStack(alignment: .firstTextBaseline, spacing: 0) { if works > 0 { SpeciesLink(SpeciesText.works(works)) { page.side = .works }.accessibilityIdentifier("lifedex.detail.works").transition(.opacity) } }
                .animation(.easeOut(duration: 0.2), value: page.state == .reading).onLine(lines[places > 0 ? 1 : 0], x: x, width: width, .trailing)
            if let first { Text(L("首见 \(OutingText.full(String(first.prefix(10))))")).speciesText().onLine(lines[2], x: x, width: width, .trailing) }
            // The outing of that day has eBird's name for the place, which the record it was first known by may be without.
            if page.days.count > 1, let place = page.days.first(where: { $0.visit.date == first.map { String($0.prefix(10)) } })?.visit.place ?? firstPlace?.fields.name {
                placeName(place, region: nil).onLine(lines[3], x: x, width: width, .trailing)
            }
        }
        if !page.days.isEmpty || isUnsettled { SpeciesMonthRow(months: months, width: width).offset(x: 3.5).onLine(lines[4], x: x, width: width, .trailing) }
    }
}

/// Worked out anew with every day the page settles on, and nothing around it.
private struct AtDay<Place: ObservableObject, Content: View>: View {
    @ObservedObject var place: Place
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// What is said of a day: gone halfway to the next, whose words come then. Those of the days beside it are there already, unseen, and only fade.
private struct OfTheDay: ViewModifier {
    @ObservedObject var flow: SpeciesFlow
    let index: Int
    func body(content: Content) -> some View {
        // Drawn a little past the first or the last, they stay.
        let at = min(Double(flow.last), max(0, flow.position)), away = min(1, max(0, (abs(at - Double(index)) - 0.12) / 0.34))
        content.opacity(1 - away * away * (3 - 2 * away)).allowsHitTesting(away < 1).accessibilityHidden(away == 1)
    }
}

/// What comes when a card has nearly grown into its page, and is the first to go when it goes back. Until then not quite gone: what comes from
/// nothing is drawn only as it comes, and that stopped the picture on its way.
struct Comes: ViewModifier {
    let isHere: Bool
    func body(content: Content) -> some View {
        content.opacity(isHere ? 1 : 0.002).animation(isHere ? .easeOut(duration: 0.2).delay(0.24) : .easeOut(duration: 0.16), value: isHere)
    }
}

/// The bird's name, which leads to its page on eBird: blue under the pointer, with an arrow that has no room of its own.
private struct SpeciesPageName: View {
    let text: Text
    let name: String
    let page: URL?
    @State private var hovered = false
    var body: some View {
        if let page {
            Link(destination: page) {
                text.foregroundStyle(hovered ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink.opacity(0.88))
                    .overlay(alignment: .trailing) { Text(verbatim: "↗").font(.system(size: 15)).foregroundStyle(AtlasStyle.Palette.blue).fixedSize().alignmentGuide(.trailing) { _ in -8 }.opacity(hovered ? 1 : 0).accessibilityHidden(true) }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain).pointerStyle(.link).onHover { hovered = $0 }.animation(.easeOut(duration: AtlasStyle.Motion.highlight), value: hovered)
            .atlasTooltip(L("在 eBird 中查看"))
            .contextMenu { Button(L("拷贝名称")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(name, forType: .string) } }
            .accessibilityLabel(name).accessibilityIdentifier("lifedex.detail.name")
        } else { text.foregroundStyle(AtlasStyle.Palette.ink.opacity(0.88)).textSelection(.enabled) }
    }
}
