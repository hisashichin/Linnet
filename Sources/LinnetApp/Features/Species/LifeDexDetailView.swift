import LinnetCore
import SwiftUI

/// The measures of a species' page: the photo and, under it, the sightings; beside them one unbroken column that says at each height what stands at its left: what bird it is
/// beside the photo, what was seen of it beside the sightings, on the same lines.
struct SpeciesPageLayout: Equatable {
    let width: CGFloat
    static let gap: CGFloat = 22, inset: CGFloat = 24, label: CGFloat = 56
    /// From the photo to the headings under it; the column's hairline runs through the middle.
    static let between: CGFloat = 34, heading: CGFloat = 24, underHeading: CGFloat = 10
    /// A sighting's height, which the column's rows share, and how many are shown.
    static let row: CGFloat = 60, rows = 4, listInset: CGFloat = 6
    static var listHeight: CGFloat { row * CGFloat(rows) + listInset * 2 }
    var side: CGFloat { min(380, max(340, (width * 0.35).rounded())) }
    var photoWidth: CGFloat { max(0, width - Self.gap - side) }
    /// The camera's 3:2, but never so tall that a wide window shows only the photo.
    var photoHeight: CGFloat { min(500, (photoWidth * 2 / 3).rounded()) }
    /// The height of the photo beside an introduction this tall (its half of the gap included): a long name makes both taller.
    func photoHeight(beside introduction: CGFloat) -> CGFloat { max(photoHeight, introduction - Self.between / 2) }
}

/// What a species page last showed, by species and member, so opening it again shows that at once and reads afresh
/// behind it (the page used to open empty, with a spinner, and then fill in and push everything down).
@MainActor enum LifeDexDetailCache {
    struct Content {
        var history: [ObservationJournalEntry]; var sightings: Int; var works: [Photo]; var workTotal: Int
        var firstLocations: [UUID: Location]
        /// What tells two readings apart, for setting only what changed.
        var signature: String {
            ([history.map { $0.id.uuidString }.joined(separator: ","), String(sightings), works.map { "\($0.id)\($0.metadata.revision)" }.joined(separator: ","),
              String(workTotal), firstLocations.map { "\($0.key)\($0.value.id)" }.sorted().joined(separator: ",")]).joined(separator: "|")
        }
    }
    static var content: [String: Content] = [:]
    static func key(_ taxonID: UUID, _ personID: UUID?) -> String { taxonID.uuidString + "|" + (personID?.uuidString ?? "") }
}

/// One species' page, opened from a card: its photo beside what bird it is, the sightings beside what they come to, and
/// the works as their own wall below. For a species nobody has a photo of yet the small feather of its card stands where the
/// photo will be. Nothing is said twice.
struct LifeDexDetailView: View {
    let taxonID: UUID
    @ObservedObject var browser: LifeDexBrowserModel
    init(taxonID: UUID, browser: LifeDexBrowserModel) {
        self.taxonID = taxonID; self.browser = browser
        if let kept = LifeDexDetailCache.content[LifeDexDetailCache.key(taxonID, browser.personID)] {
            _history = State(initialValue: kept.history); _sightings = State(initialValue: kept.sightings)
            _works = State(initialValue: kept.works); _workTotal = State(initialValue: kept.workTotal)
            _firstLocations = State(initialValue: kept.firstLocations)
            _loaded = State(initialValue: true); _loading = State(initialValue: false)
        }
    }
    @EnvironmentObject private var model: AppModel
    @Environment(\.atlasPageInset) private var inset
    @Environment(\.atlasContentMaxWidth) private var contentLimit
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var history: [ObservationJournalEntry] = []
    @State private var sightings = 0
    @State private var works: [Photo] = []
    @State private var workTotal = 0
    @State private var firstLocations: [UUID: Location] = [:]
    @State private var error: String?
    @State private var loading = true
    @State private var allWorks = false
    /// The page's width, and what its margins leave of it. Worked out as the page was measured, it kept the margins of a larger window.
    @State private var given: CGFloat = 960
    private var width: CGFloat { max(320, (AtlasPageMetrics.contentWidth(given, limit: contentLimit) - inset * 2).rounded(.down)) }
    @FocusState private var focused: Bool
    @AppStorage(SpeciesNamePreference.key) private var namePreference = SpeciesNamePreference.automatic
    @AppStorage(SpeciesSecondNamePreference.key) private var secondName = SpeciesSecondNamePreference.off
    @AppStorage(SpeciesSecondNamePreference.scientificKey) private var showScientific = true
    /// How tall the names and the classification beside the photo are.
    @State private var introHeight: CGFloat = 0
    @State private var allSightings = false
    /// Whether this species' sightings and works have been read once, so the numbers never show a passing 0.
    @State private var loaded = false
    /// 封面和裁切 for this species, while it is open.
    @State private var coverSubject: CoverEditor.Subject?
    private var record: LifeDexCardRecord? { browser.cards.first { $0.id == taxonID } }
    @ObservedObject private var iucnSync = IUCNSync.shared
    private var iucn: IUCNStatus? { record.flatMap { iucnSync.status(browser.iucnSpecies($0.taxon)) } }

    var body: some View {
        Group {
            if let record {
                ScrollView {
                    // The way back is in the toolbar, where the viewer's is.
                    VStack(alignment: .leading, spacing: 0) {
                        // Above the photo, whose column runs on beside the sightings with nothing between.
                        if let question = browser.question(taxonID) { LifeDexQuestionNotice(question: question).padding(.bottom, 16) }
                        if let error { Text(error).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.red).textSelection(.enabled).padding(.bottom, 12) }
                        opening(record)
                        // Without works the numbers already say 0; an empty wall would say it again.
                        if !works.isEmpty { worksSection.padding(.top, 30) }
                    }
                    .atlasPagePadding().frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .atlasGivenWidth { given = $0 }
                // Holding focus lets Escape (and ⌘[) lead back to the grid.
                .focusable().focused($focused).focusEffectDisabled()
                .onAppear { focused = true }
                .onKeyPress(.escape) { model.leaveSpeciesPage(); return .handled }
            } else if browser.loading || browser.records.isEmpty {
                // Opened straight from a saved page: the atlas is still being read, which is not a missing record.
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: AtlasStyle.Spacing.section) {
                    AtlasUnavailable(title: L("无法读取此物种"), icon: "exclamationmark.triangle", description: L("请返回图鉴后重试。"))
                }.atlasPagePadding()
            }
        }
        .atlasRemembersScroll(page: "species", context: taxonID.uuidString)
        .sheet(item: $coverSubject) { CoverEditor(subject: $0).environmentObject(model) }
        .accessibilityIdentifier("lifedex.detail")
        // Opened straight from a saved page, the atlas may still be loading; read again once its record is there.
        .task(id: "\(taxonID)-\(browser.personID?.uuidString ?? "")-\(model.archiveDisplayRevision)-\(record != nil)") { await loadContext() }
    }

    private func entry(_ record: LifeDexCardRecord) -> PersonalLifeDexEntry? {
        record.entries.first { $0.owner.id == browser.personID } ?? record.entries.first
    }
    /// The first sighting's day and place on their own.
    private func first(_ record: LifeDexCardRecord) -> (day: String, place: Text?)? {
        guard let entry = entry(record), let date = entry.state.discovery?.firstKnownOn else { return nil }
        return (OutingText.full(String(date.prefix(10))), firstLocations[entry.owner.id].map { AtlasTypesetting.place(locationNameParts($0.fields.name).primary, location: $0) })
    }
    private func backTitle() -> String? { record.map { browser.names($0.taxon, preference: namePreference).primary } }

    // MARK: The photo and what stands beside it

    private func opening(_ record: LifeDexCardRecord) -> some View {
        typealias Page = SpeciesPageLayout
        let page = Page(width: width), photo = page.photoHeight(beside: introHeight)
        return HStack(alignment: .top, spacing: Page.gap) {
            VStack(alignment: .leading, spacing: 0) {
                cover(record, width: page.photoWidth).frame(height: photo)
                sightingsSection(record).padding(.top, Page.between)
            }
            .frame(width: page.photoWidth)
            VStack(alignment: .leading, spacing: 0) {
                introduction(record).frame(minHeight: page.photoHeight + Page.between / 2, alignment: .top)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if abs($0 - introHeight) > 0.5 { introHeight = $0 } }
                    .overlay(alignment: .bottom) { hairline }
                summary(record).padding(.top, Page.between / 2).padding(.horizontal, Page.inset)
            }
            .frame(width: page.side)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        }
        .foregroundStyle(AtlasStyle.Palette.ink)
    }
    private var hairline: some View { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.07)).frame(height: 1).allowsHitTesting(false) }

    /// The chosen work, or without a finished photo the confirmed original the atlas uses (marked 原片); the feather with neither.
    @ViewBuilder private func cover(_ record: LifeDexCardRecord, width: CGFloat) -> some View {
        let picture = browser.picture(record), photo: UUID? = switch picture { case .work(let shown, _): shown; case .original: nil; case nil: works.first?.id }
        let crop: CoverCrop? = if case .work(_, let crop)? = picture { crop } else { nil }, pixels = max(1400, Int(width * 2))
        if let photo {
            Button { if works.contains(where: { $0.id == photo }) { model.openPhotoBrowser(photo, photos: works, backTitle: backTitle()) } } label: {
                Color.clear.overlay { StoredPhotoImage(photoID: photo, fill: true, targetPixelSize: pixels, focus: .whole, crop: crop).allowsHitTesting(false) }
                    .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card)).contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
            }
            .buttonStyle(AtlasPhotoButtonStyle(kind: .open)).coverButton(lights: true) { chooseCover(record) }.contextMenu { Button(L("封面和裁切…")) { chooseCover(record) } }
        } else if let original = browser.originalCover(record) {
            OriginalCoverImage(cover: original, pixels: pixels).clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                .coverButton { chooseCover(record) }.contextMenu { Button(L("封面和裁切…")) { chooseCover(record) } }
        } else {
            AtlasPlume(year: AtlasPlume.year(of: record)).clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        }
    }

    /// What bird it is. The number has the corner to itself and the names sit on the classification; what room is left
    /// lies between the two, where a long name grows into it. (With the room under the names, they stood apart from the
    /// classification and crowded the number.)
    private func introduction(_ record: LifeDexCardRecord) -> some View {
        let f = record.taxon.fields, names = browser.names(record.taxon, preference: namePreference)
        let second = secondName.name(f, primary: names.primary) { browser.localName(record.id, language: $0) }
        return VStack(alignment: .leading, spacing: 0) {
            Text(entry(record).map { String(format: "No. %04d", $0.number) } ?? " ").font(AtlasStyle.Scale.section).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
            Spacer(minLength: 20)
            AtlasTypesetting.text(names.primary).font(AtlasStyle.Scale.speciesTitle).italic(names.primaryIsScientific).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                .speciesNameLink(names.primary, to: browser.eBirdSpeciesPage(record.taxon))
            if let second { AtlasTypesetting.text(second).font(AtlasStyle.Scale.cardTitle.weight(.regular)).padding(.top, 2) }
            if showScientific, !names.primaryIsScientific {
                AtlasTypesetting.text(f.scientificName).italic().font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).padding(.top, 4)
            }
            VStack(spacing: 0) {
                ForEach(Array(factRows(record.taxon).enumerated()), id: \.offset) { _, row in
                    let scale = isScale(row.value)
                    HStack(alignment: scale ? .center : .firstTextBaseline, spacing: 0) {
                        sideLabel(row.name)
                        factView(row.value, taxon: record.taxon, scale: SpeciesPageLayout(width: width).side - SpeciesPageLayout.inset * 2 - SpeciesPageLayout.label).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(AtlasStyle.Scale.body).padding(.vertical, 9).frame(minHeight: 36)
                    .overlay(alignment: .top) { hairline }
                }
            }
            .padding(.top, 22)
        }
        .textSelection(.enabled)
        .padding(.top, 22).padding(.horizontal, SpeciesPageLayout.inset).padding(.bottom, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func sideLabel(_ text: String) -> some View {
        Text(text).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).frame(width: SpeciesPageLayout.label, alignment: .leading)
    }

    /// What was seen of it, on the lines of the sightings at its left: the numbers take the first row, the first sighting
    /// the second, the months the last two, each in the middle of its own.
    private func summary(_ record: LifeDexCardRecord) -> some View {
        typealias Page = SpeciesPageLayout
        let months = SpeciesMonths.seen(browser.sightings(of: record)?.months ?? [], first: entry(record)?.state.discovery?.firstKnownOn)
        let places = Set(history.compactMap { $0.location?.id }).count
        return VStack(alignment: .leading, spacing: Page.underHeading) {
            sectionTitle(L("观察概况"), "").frame(height: Page.heading)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if loaded {
                        count(sightings, L("次观察", as: sightings == 1 ? "one" : nil)); count(places, L("个地点", as: places == 1 ? "one" : nil)); count(workTotal, L("张成片", as: workTotal == 1 ? "one" : nil))
                    } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, alignment: .leading) }
                }
                .frame(height: Page.row).overlay(alignment: .bottom) { hairline }
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    sideLabel(L("首见"))
                    VStack(alignment: .leading, spacing: 2) {
                        let first = first(record)
                        Text(first?.day ?? "—").monospacedDigit()
                        if let place = first?.place { place.foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
                        // Its line is kept while the place is read, so the day does not move up when it comes.
                        else if !loaded { Text(verbatim: " ").accessibilityHidden(true) }
                    }
                    .font(AtlasStyle.Scale.body).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: Page.row).overlay(alignment: .bottom) { hairline }
                HStack(alignment: .firstTextBaseline, spacing: 0) { sideLabel(L("月份")); SpeciesMonths(months: months) }
                    .frame(height: Page.row * CGFloat(Page.rows - 2))
            }
            .padding(.vertical, Page.listInset)
        }
    }
    /// The number over its unit, a third of the column each, so four figures and a longer language fit.
    private func count(_ value: Int, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value.grouped).font(AtlasStyle.Scale.metric)
            Text(unit).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
        }
        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    /// Every finished photo of the species and every original confirmed as it, whose file is here.
    private func chooseCover(_ record: LifeDexCardRecord) {
        guard let person = (entry(record)?.owner.id) else { return }
        Task {
            guard let store = try? await model.workspace.library() else { return }
            let confirmed = (try? await store.confirmedOriginals(personIDs: [person], taxonIDs: [taxonID])) ?? [], root = browser.originalsRoot(person)
            let originals = await Task.detached(priority: .userInitiated) {
                var seen = Set<String>()
                return confirmed.compactMap { original -> CoverEditor.Original? in
                    let key = OriginalNoteKey(path: original.path, capturedAt: original.capturedAt, fileSize: 0).text
                    return seen.insert(key).inserted ? OriginalCover.file(original.path, root: root).map { CoverEditor.Original(key: key, url: $0.url) } : nil
                }
            }.value
            let choice = browser.coverChoices[person]?[taxonID], marked = (try? await store.markedSpeciesCover(taxonID: taxonID)) ?? nil
            // As the library ranks them without a cover chosen: 精选, then the stars.
            let own = works.min { a, b in
                (a.fields.isFeatured ? 0 : 1, -(a.fields.rating ?? 0), a.id.uuidString) < (b.fields.isFeatured ? 0 : 1, -(b.fields.rating ?? 0), b.id.uuidString)
            }?.id
            coverSubject = CoverEditor.Subject(title: L("\(browser.names(record.taxon, preference: namePreference).primary)的封面"), subtitle: L("用于图鉴、物种页和首页"),
                                               previews: [CGSize(width: 112, height: 112), CGSize(width: 168, height: 112)], works: works.map(\.id), originals: originals,
                                               current: browser.shownCover(record, originals: originals), isChosen: choice != nil || marked.map { browser.holds($0, record, person: person) } == true,
                                               automatic: own.map { .work($0) } ?? browser.originalCovers[person]?[taxonID].flatMap { cover in originals.first { $0.url == cover.url } }.map { .original($0.key) },
                                               ownCut: { key in browser.originalCovers[person]?[taxonID].flatMap { cover in originals.contains { $0.key == key && $0.url == cover.url } ? cover.ownCut(aspect: 1) : nil } }) { choice in
                await model.saveSpeciesCover(taxonID: taxonID, personID: person, choice)
            }
        }
    }
    private func sectionTitle(_ title: String, _ subtitle: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(AtlasStyle.Scale.section)
            Text(subtitle).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
        }
    }

    // MARK: Works

    /// The works as the works wall shows them: dense squares cut from the middle of each photo, as many a row as the
    /// wall's medium size; two rows until the pill shows the rest. A click opens the viewer.
    private var workColumns: Int { PhotoTimeline.columns(size: 1, width: width) }
    private var worksSection: some View {
        let limit = workColumns * 2
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                sectionTitle(L("成片"), "")
                Spacer(minLength: 8)
                if works.count > limit {
                    // The page reads up to 200; past that it opens what it read and 照片 has them all.
                    Button(allWorks ? L("收起") : workTotal > works.count ? L("展开前 \(works.count) 张") : L("全部 \(works.count) 张")) {
                        allWorks.toggle()
                    }.buttonStyle(AtlasTintedButtonStyle(symbol: allWorks ? "chevron.up" : "chevron.down"))
                }
                if workTotal > works.count {
                    Button(L("在照片中查看全部 \(workTotal) 张")) { Task { await model.showSpeciesActivityPhotos(taxonID) } }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right"))
                }
            }
            if works.isEmpty {
                Text(loading ? L("正在读取…") : L("尚无成片。")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
                    .padding(22).frame(maxWidth: .infinity, alignment: .leading)
                    .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            }
            VStack(spacing: 0) {
                workGrid(works.prefix(limit))
                AtlasDrawer(open: allWorks, gap: 4) { workGrid(works.dropFirst(limit)) }
            }
        }
    }
    private func workGrid(_ part: ArraySlice<Photo>) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: workColumns), spacing: 4) {
            ForEach(part) { photo in
                // No caption on hover: the squares stay plain; brighter with a light edge is enough.
                PhotoTimelineCell(photo: photo, selected: false, name: nil,
                                  hover: { _ in }, select: { model.openPhotoBrowser(photo.id, photos: works, backTitle: backTitle()) },
                                  open: { model.openPhotoBrowser(photo.id, photos: works, backTitle: backTitle()) }, press: .open, spoken: backTitle()) {
                    Button(L("查看大图")) { model.openPhotoBrowser(photo.id, photos: works, backTitle: backTitle()) }
                    Button(L("在 Finder 中显示")) { Task { await model.revealPhoto(photo.id) } }
                }
            }
        }
    }

    // MARK: Sightings

    private func countText(_ observation: Observation) -> String {
        switch observation.fields.count { case .exact(let n): L("\(n) 只"); case .unknown: L("未计数"); case .notRecorded: "" }
    }
    /// Each sighting has the height of the column's rows beside it, few or many; "全部 N 次" lets the rest scroll inside that height, as
    /// the statistics' lists do.
    private func sightingsSection(_ record: LifeDexCardRecord) -> some View {
        typealias Page = SpeciesPageLayout
        let latest = Array(history.prefix(Page.rows)), more = history.count > Page.rows
        return VStack(alignment: .leading, spacing: Page.underHeading) {
            HStack(spacing: 10) {
                sectionTitle(L("观察记录"), "")
                Spacer(minLength: 8)
                if more || allSightings {
                    Button(allSightings ? L("收起") : L("全部 \(sightings) 次")) { allSightings.toggle() }.buttonStyle(AtlasTintedButtonStyle(symbol: allSightings ? "chevron.up" : "chevron.down"))
                        .accessibilityIdentifier("lifedex.detail.allSightings")
                }
                if sightings > 0 {
                    Button(L("在出行中查看")) { model.showSpeciesOutings(taxonID) }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right"))
                        .accessibilityIdentifier("lifedex.detail.outings")
                }
            }
            .frame(height: Page.heading)
            Group {
                if loading && history.isEmpty {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if history.isEmpty {
                    Text(record.photographed ? L("由已确认的照片计入，尚无观察记录。") : browser.question(taxonID) != nil ? L("记录暂不计入，处理后恢复显示。") : L("尚无观察记录。"))
                        .font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
                        .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if allSightings {
                    AtlasScrollingList(rowHeight: Page.row, unit: L("次")) {
                        ForEach(history) { item in sightingRow(item, last: item.id == history.last?.id) }
                        if sightings > history.count { listedOnly }
                    }
                } else {
                    VStack(spacing: 0) { ForEach(latest) { item in sightingRow(item, last: item.id == latest.last?.id) } }.frame(maxHeight: .infinity, alignment: .top)
                }
            }
            // The same inset all round, so a highlighted first or last row sits as far from the edge as from the sides.
            .padding(Page.listInset)
            .frame(height: Page.listHeight, alignment: .top)
            .frame(maxWidth: .infinity)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        }
    }
    private var listedOnly: some View {
        Text(L("仅列出最近 \(history.count) 次，完整记录请在出行中查看。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            .padding(.horizontal, 8).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
    }
    /// Date and weekday, the place in its own words with the English below, the count; a click opens that outing.
    private func sightingRow(_ item: ObservationJournalEntry, last: Bool) -> some View {
        let f = item.observation.fields, place = item.location.map { locationNameParts($0.fields.name) }
        return Button { Task { await model.openOuting(forObservation: item.id) } } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(OutingText.full(f.observedOn)).font(AtlasStyle.Scale.body.weight(.medium)).monospacedDigit()
                    Text([OutingText.weekday(f.observedOn), f.observedTime.map { String($0.prefix(5)) }].compactMap { $0 }.joined(separator: " "))
                        .font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                }.frame(width: 112, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    (place.map { AtlasTypesetting.place($0.primary, location: item.location) } ?? Text(L("地点未记录"))).font(AtlasStyle.Scale.body).lineLimit(1)
                    if let english = place?.secondary { AtlasTypesetting.text(english).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
                }
                Spacer(minLength: 8)
                Text(countText(item.observation)).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).fixedSize()
                AtlasIcon(symbol: "chevron.right", size: 10).foregroundStyle(AtlasStyle.Palette.faint)
            }
            .foregroundStyle(AtlasStyle.Palette.ink)
            .padding(.horizontal, 8).padding(.vertical, 10)
            .frame(height: SpeciesPageLayout.row).contentShape(.rect)
        }
        .buttonStyle(.plain).atlasHover(radius: AtlasStyle.Radius.thumbnail)
        // Hairlines run the row's width, as the table's beside it do.
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.06)).frame(height: 1).padding(.horizontal, 8).allowsHitTesting(false) } }
        .accessibilityIdentifier("lifedex.evidence." + item.id.uuidString)
    }

    // MARK: Species facts

    /// The classification, the Latin first with the order's and family's name after it when the species names are in the
    /// interface's language (those lists are in it; there are no reliable names for genera), and the IUCN status on its
    /// scale, and where they come from.
    private func factRows(_ taxon: Taxon) -> [(name: String, value: FactValue)] {
        let l = taxon.fields.lineage, sameLanguage = namePreference.language().rawValue == InterfaceLanguage.current.rawValue
        func clean(_ value: String?) -> String? { value.flatMap { let v = $0.trimmingCharacters(in: .whitespaces); return v.isEmpty ? nil : v } }
        func ranked(_ latin: String?, _ local: (String) -> String) -> FactValue? {
            clean(latin).map { latin in let name = local(latin); return .rank(local: name == latin || !sameLanguage ? nil : name, latin: latin) }
        }
        return [
            ranked(l.orderName, browser.orderName).map { (L("目"), $0) },
            ranked(l.family, browser.familyName).map { (L("科"), $0) },
            clean(l.genus).map { (L("属"), .italic($0)) },
            ("IUCN", .iucn),
            sources(taxon).isEmpty ? nil : (L("来源"), .sources(sources(taxon))),
        ].compactMap { $0 }
    }
    private func isScale(_ value: FactValue) -> Bool { if case .iucn = value { iucn?.isAssessed == true } else { false } }
    private enum FactValue { case text(String), japanese(String), italic(String), quiet(String), rank(local: String?, latin: String), iucn, sources([FactSource]) }
    private struct FactSource: Identifiable { let name: String; let url: URL; var id: String { name } }
    @ViewBuilder private func factView(_ value: FactValue, taxon: Taxon, scale: CGFloat? = nil) -> some View {
        switch value {
        case .text(let text): Text(text)
        case .japanese(let text): Text(text).typesettingLanguage(Locale.Language(identifier: "ja"))
        case .italic(let text): Text(text).italic()
        case .quiet(let text): Text(text).foregroundStyle(AtlasStyle.Palette.soft)
        case .rank(let local, let latin):
            // Orders and families are upright (only genera and species are italic); the Latin first, the name after.
            if let local { Text.run([Text(latin), Text(" · ").foregroundStyle(AtlasStyle.Palette.faint), Text(local).foregroundStyle(AtlasStyle.Palette.soft)]) } else { Text(latin) }
        case .iucn: iucnFact(width: scale)
        case .sources(let sources):
            HStack(spacing: 5) {
                ForEach(sources) { source in
                    if source.id != sources.first?.id { Text("·").foregroundStyle(AtlasStyle.Palette.faint) }
                    Link(destination: source.url) { HStack(spacing: 3) { Text(source.name); AtlasIcon(symbol: "arrow.up.right", size: 10) }.atlasTextHover() }
                        .buttonStyle(.plain).foregroundStyle(AtlasStyle.Palette.blue)
                }
            }
            .font(AtlasStyle.Scale.supporting)
        }
    }
    /// Where the names and classification come from (eBird asks for it, with a link, wherever its data is shown) and,
    /// when there is a status, the Red List: each the species' own page when it is known.
    private func sources(_ taxon: Taxon) -> [FactSource] {
        var sources: [FactSource] = []
        if let page = browser.eBirdPage(taxon) { sources.append(FactSource(name: "eBird", url: page)) }
        if let url = iucn?.url {
            sources.append(FactSource(name: L("IUCN 红色名录"), url: url))
        }
        return sources
    }
    /// The scale with the species' place on it; or why there is none.
    @ViewBuilder private func iucnFact(width: CGFloat?) -> some View {
        if let status = iucn, status.isAssessed {
            VStack(alignment: .leading, spacing: 0) {
                IUCNScale(category: status.category, width: width)
                // The category is on the scale; the Red List is named in the row below.
                if let note = iucnNote(status) {
                    Text(note).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 8)
                }
            }
        } else {
            Text(iucn == nil ? L("随 App 的红色名录资料中尚无此物种。") : L("IUCN 未单独评估此物种。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
        }
    }

    /// DD and NE, which are not on the scale, by name; the Red List's own name for the species, or the species it counts it under.
    private func iucnNote(_ status: IUCNStatus) -> String? {
        let parts = [IUCNScale.codes.contains(status.category) ? nil : status.name, status.listedName.map { status.isWithin ? L("IUCN 归入 \($0)") : L("IUCN 学名 ") + $0 }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func loadContext() async {
        guard let record else { loading = browser.loading; return }
        // With last time's content on show, reading again stays out of sight.
        if !loaded { loading = true }
        if error != nil { error = nil }
        defer { if loading { loading = false } }
        do {
            let store = try await model.workspace.library()
            var filter = ObservationJournalFilter(); filter.taxonID = taxonID
            filter.personID = model.selectedPersonID; filter.lifeDexEvidenceOnly = true
            let journal = try await store.observationJournal(filter, limit: 200)
            var photos = PhotoBrowseFilter(); photos.taxonID = taxonID; photos.personID = model.selectedPersonID
            photos.mediaRole = .personal; photos.lifeDexEvidenceOnly = true
            let page = try await store.browsePhotos(photos, limit: 200)
            let locations = try await lifeDexFirstLocations(store: store, record: record)
            guard !Task.isCancelled else { return }
            let key = LifeDexDetailCache.key(taxonID, browser.personID)
            let fresh = LifeDexDetailCache.Content(history: journal.entries, sightings: journal.total, works: page.photos, workTotal: page.total,
                                                   firstLocations: locations)
            // Set only when something changed, so a page shown from what was kept does not redraw for the same content.
            if !loaded || fresh.signature != LifeDexDetailCache.content[key]?.signature {
                history = journal.entries; sightings = journal.total; loaded = true
                works = page.photos; workTotal = page.total
                firstLocations = locations
            }
            LifeDexDetailCache.content[key] = fresh
        } catch { if !Task.isCancelled { self.error = model.describe(error) } }
    }
}

/// The months of the year a species was ever recorded in, all years together: twelve numbered squares in order,
/// two rows of six over the whole width, the recorded ones blue, so when it is around shows at a glance.
struct SpeciesMonths: View {
    let months: Set<Int>
    /// From the "yyyy-MM" of every outing it was on, and its first date (a first sighting may come from a photo alone).
    nonisolated static func seen(_ months: Set<String>, first: String?) -> Set<Int> {
        Set(months.union(first.map { [$0] } ?? []).compactMap { value in
            let parts = value.split(separator: "-")
            return parts.count >= 2 ? Int(parts[1]).flatMap { (1...12).contains($0) ? $0 : nil } : nil
        })
    }
    var body: some View {
        VStack(spacing: 4) { row(1...6); row(7...12) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("观察到的月份：") + months.sorted().map { L("\($0) 月") }.joined(separator: L("、")))
    }
    private func row(_ range: ClosedRange<Int>) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(range), id: \.self) { month in
                let on = months.contains(month)
                Text(verbatim: "\(month)").font(AtlasStyle.Scale.label).monospacedDigit()
                    .foregroundStyle(on ? AtlasStyle.Palette.blue : AtlasStyle.Palette.faint)
                    .frame(minWidth: 26, maxWidth: .infinity, minHeight: 29)
                    .background(on ? AtlasStyle.Palette.selectedFill : AtlasStyle.Palette.ink.opacity(0.04), in: .rect(cornerRadius: AtlasStyle.Radius.tag))
            }
        }
    }
}

func lifeDexFirstLocations(store: LibraryStore, record: LifeDexCardRecord) async throws -> [UUID: Location] {
    var locations: [UUID: Location] = [:]
    for entry in record.entries {
        guard let discovery = entry.state.discovery else { continue }
        for evidence in discovery.evidence where locations[entry.owner.id] == nil {
            try Task.checkCancellation()
            if evidence.kind == .observation {
                var exact = ObservationJournalFilter(); exact.observationID = evidence.recordID
                if let original = try await store.observationJournal(exact, limit: 1).entries.first,
                   original.observation.fields.observedOn == discovery.firstKnownOn, original.observation.fields.taxonID == record.id,
                   original.observers.contains(where: { $0.id == entry.owner.id }) { locations[entry.owner.id] = original.location }
            } else if evidence.kind == .photo {
                let photo = try await store.photoDetail(id: evidence.recordID).photo
                if photo.fields.photographerPersonID == entry.owner.id, let id = photo.fields.locationID {
                    locations[entry.owner.id] = try await store.locations(limit: 10_000).first { $0.id == id }
                }
            }
        }
    }
    return locations
}

extension IUCNStatus {
    private static let names = ["EX": "绝灭", "EW": "野外绝灭", "CR": "极危", "EN": "濒危", "VU": "易危", "NT": "近危", "LC": "无危", "DD": "数据缺乏", "NE": "未予评估"]
    static func name(of category: String) -> String { names[category].map { L(text: $0) } ?? category }
    var name: String { Self.name(of: category) }
    /// The Red List's own colours, so the categories read as they do everywhere else.
    static func colors(_ category: String) -> (fill: Color, text: Color) {
        func rgb(_ hex: Int) -> Color { Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255) }
        let dark = rgb(0x0E2A0B)
        switch category {
        case "EX": return (rgb(0x000000), .white)
        case "EW": return (rgb(0x542344), .white)
        case "CR": return (rgb(0xD81E05), .white)
        case "EN": return (rgb(0xFC7F3F), rgb(0x2A1206))
        case "VU": return (rgb(0xF9E814), rgb(0x2A2600))
        case "NT": return (rgb(0xCCE226), rgb(0x232A06))
        case "LC": return (rgb(0x60C659), dark)
        default: return (rgb(0xD1D1C6), rgb(0x2A2A26))
        }
    }
}

/// The category's code in its colour and its Chinese name: "LC 无危".
/// The category's code alone in its colour, for the atlas ordered by conservation status; a hollow dash for a species
/// that is not assessed.
struct IUCNCodeChip: View {
    let category: String?
    var body: some View {
        let graded = category.flatMap(IUCNStatus.severity) != nil || category == "DD"
        let colors = IUCNStatus.colors(category ?? "")
        Text(graded ? category ?? "" : "–").font(AtlasStyle.Scale.badge).monospaced()
            .foregroundStyle(graded ? colors.text : AtlasStyle.Palette.faint)
            .padding(.horizontal, 5).frame(minWidth: 24, minHeight: 16)
            .background { if graded { Capsule().fill(colors.fill) } }
            .overlay { if !graded { Capsule().strokeBorder(AtlasStyle.Palette.ink.opacity(0.22), lineWidth: 1) } }
            .fixedSize()
            .accessibilityLabel(graded ? "IUCN " + IUCNStatus.name(of: category ?? "") : L("IUCN 等级未取得"))
    }
}

/// EX to LC as circles, named as the Red List draws its scale: 绝灭, a brace over the three 受威胁 categories and 无危
/// above, 野外绝灭 and 近危 below, each pointed at by a short tick. Only the species' own category is coloured; DD and
/// NE are not on the scale, so none is.
struct IUCNScale: View {
    let category: String
    static let codes = ["EX", "EW", "CR", "EN", "VU", "NT", "LC"]
    /// How wide it is to be, its first and last circles at the ends; as narrow as it reads well when not given.
    var width: CGFloat? = nil
    private static let size: CGFloat = 26, circlesTop: CGFloat = 30, height: CGFloat = 86
    private var gap: CGFloat { width.map { max(4, ($0 - Self.size * 7) / 6) } ?? 6 }
    private var full: CGFloat { Self.size * 7 + gap * 6 }
    private func centre(_ index: Int) -> CGFloat { CGFloat(index) * (Self.size + gap) + Self.size / 2 }

    var body: some View {
        let line = AtlasStyle.Palette.ink.opacity(0.3)
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                var path = Path()
                // Ticks above 绝灭 and 无危, below 野外绝灭 and 近危.
                for index in [0, 6] { path.move(to: CGPoint(x: centre(index), y: 18)); path.addLine(to: CGPoint(x: centre(index), y: 25)) }
                let below = Self.circlesTop + Self.size
                for index in [1, 5] { path.move(to: CGPoint(x: centre(index), y: below + 4)); path.addLine(to: CGPoint(x: centre(index), y: below + 11)) }
                // The brace over CR, EN and VU.
                let left = centre(2) - Self.size / 2 + 2, right = centre(4) + Self.size / 2 - 2, middle = (left + right) / 2
                path.move(to: CGPoint(x: left, y: 27))
                path.addQuadCurve(to: CGPoint(x: left + 5, y: 22), control: CGPoint(x: left, y: 22))
                path.addLine(to: CGPoint(x: middle - 4, y: 22))
                path.addQuadCurve(to: CGPoint(x: middle, y: 18), control: CGPoint(x: middle, y: 22))
                path.addQuadCurve(to: CGPoint(x: middle + 4, y: 22), control: CGPoint(x: middle, y: 22))
                path.addLine(to: CGPoint(x: right - 5, y: 22))
                path.addQuadCurve(to: CGPoint(x: right, y: 27), control: CGPoint(x: right, y: 22))
                context.stroke(path, with: .color(line), lineWidth: 1)
            }
            label(L("绝灭"), x: centre(0), y: 7)
            label(L("受威胁"), x: centre(3), y: 7)
            // "Least Concern" centred on its circle would reach over the edge.
            label(L("无危"), x: centre(6) - (InterfaceLanguage.current == .english ? width == nil ? 10 : 26 : 0), y: 7)
            label(L("野外绝灭"), x: centre(1), y: Self.height - 7)
            label(L("近危"), x: centre(5), y: Self.height - 7)
            HStack(spacing: gap) {
                ForEach(Self.codes, id: \.self) { code in
                    let on = code == category, colors = IUCNStatus.colors(code)
                    Text(code).font(AtlasStyle.Scale.badge).foregroundStyle(on ? colors.text : AtlasStyle.Palette.soft)
                        .frame(width: Self.size, height: Self.size)
                        .background { Circle().fill(on ? colors.fill : .clear) }
                        .overlay { Circle().strokeBorder(on ? colors.fill : AtlasStyle.Palette.ink.opacity(0.25), lineWidth: 1.2) }
                }
            }
            .offset(y: Self.circlesTop)
        }
        .frame(width: full, height: Self.height, alignment: .topLeading)
        .accessibilityElement(children: .ignore).accessibilityLabel(L("IUCN 等级 ") + IUCNStatus.name(of: category))
    }
    private func label(_ text: String, x: CGFloat, y: CGFloat) -> some View {
        Text(text).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).fixedSize().position(x: x, y: y)
    }
}
