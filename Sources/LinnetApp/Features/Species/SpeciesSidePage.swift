import LinnetCore
import SwiftUI

/// A species' own wall of photos, or the list of the times it was met, over its page and in its hand. Only for looking: 照片 and 出行 do the rest,
/// and a click at the upper right leads there.
struct SpeciesSidePage: View {
    let side: SpeciesPageModel.Side
    @ObservedObject var page: SpeciesPageModel
    let grid: SpeciesPageGeometry
    let name: String
    let taxonID: UUID
    @EnvironmentObject private var model: AppModel
    @FocusState private var focused: Bool
    /// Back from 照片 or 出行 it is where it was; opened anew it starts afresh (`SpeciesPageModel.side`).
    nonisolated static let memory = "species.side"
    private var context: String { "\(taxonID)|\(side)" }
    @State private var position = ScrollPosition()

    // Every part has a height that is known without laying it out. Left to be guessed, as a lazy stack does with what is not in view, a place
    // among hundreds of rows was years off, both on the way to a day and on coming back.
    static let top: CGFloat = 48, title: CGFloat = 36, line: CGFloat = 24, gap: CGFloat = 36, row: CGFloat = 36
    static func height(rows: Int) -> CGFloat { max(CGFloat(rows) * row - 12, line * 2 - 6) }
    static func height(photos: Int, lines: Int, cell: CGFloat) -> CGFloat { let rows = CGFloat((photos + 4) / 5); return max(rows * cell + (rows - 1) * 4, CGFloat(lines) * line - 6) }
    /// How far down the list is to be for a day to stand in the middle of the window.
    static func offset(of id: String, years: [(year: String, days: [SpeciesDay])], height: CGFloat) -> CGFloat {
        var y = top + title + line
        for year in years {
            y += gap
            if let at = year.days.firstIndex(where: { $0.id == id }) { return max(0, y - 12 + (CGFloat(at) + 0.5) * row - height / 2) }
            y += Self.height(rows: year.days.count)
        }
        return 0
    }
    /// Laid out only while in view, in room that is kept for it.
    private func kept(_ height: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) { content() }.frame(height: height, alignment: .top)
    }

    var body: some View {
        let face = SpeciesFace.of(name)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                face.text(name, size: face.title).foregroundStyle(AtlasStyle.Palette.ink.opacity(0.88)).frame(height: Self.title)
                HStack(alignment: .firstTextBaseline) {
                    Text(side == .works ? SpeciesText.works(page.works.count) : SpeciesText.sightings(page.sightings) + SpeciesText.gap + SpeciesText.places(page.places)).speciesText()
                    Spacer(minLength: 12)
                    SpeciesLink(side == .works ? L("在照片中查看") : L("在出行中查看")) {
                        if side == .works { Task { await model.showSpeciesActivityPhotos(taxonID) } } else { model.showSpeciesOutings(taxonID) }
                    }
                    .accessibilityIdentifier("lifedex.detail.elsewhere")
                }
                .frame(height: Self.line)
                if side == .works { wall } else { list }
            }
            .padding(.top, Self.top).padding(.horizontal, grid.side).padding(.bottom, 60)
            }
        .scrollPosition($position)
        .onAppear {
            guard side == .sightings, let here = page.day?.id, !ScrollMemory.needsRestore(Self.memory, context) else { return }
            position.scrollTo(y: Self.offset(of: here, years: years, height: grid.page.height))
            }
        .atlasRemembersScroll(page: Self.memory, context: context)
        .focusable().focused($focused).focusEffectDisabled().onAppear { focused = true }
        .onKeyPress(.escape) { page.side = nil; return .handled }
        .accessibilityElement(children: .contain).accessibilityIdentifier(side == .works ? "lifedex.detail.wall" : "lifedex.detail.list")
    }

    // MARK: Photos, day by day

    private var label: CGFloat { grid.module * 3 - SpeciesPageGeometry.gutter }
    /// The photos as they stand on the wall, for the viewer to go through: the latest day first and its latest photo, those without a date last.
    static func inOrder(_ days: [SpeciesDay], undated: [Photo]) -> [Photo] { days.reversed().flatMap { $0.works.reversed() } + undated }
    @ViewBuilder private var wall: some View {
        ForEach(page.days.filter { !$0.works.isEmpty }.reversed()) { day in
            let lines = day.visit.place == nil ? 2 : 3
            photos(day.works.reversed(), lines: lines) {
                SpeciesLink(OutingText.full(day.visit.date), size: 15, isActive: day.visit.outing != nil) { if let outing = day.visit.outing { model.openOuting(outing) } }.frame(height: Self.line)
                if let place = day.visit.place { let whole = SpeciesText.place(locationNameParts(place).primary); Text(verbatim: whole).speciesText().lineLimit(1).truncationMode(.tail).help(whole).frame(height: Self.line) }
            }
        }
        if !page.undated.isEmpty { photos(page.undated, lines: 2) { Text(L("日期未知")).speciesText(15).frame(height: Self.line) } }
    }
    private func photos(_ works: [Photo], lines: Int, @ViewBuilder _ said: () -> some View) -> some View {
        let cell = (grid.page.width - grid.side * 2 - label - SpeciesPageGeometry.gutter - 16) / 5, height = Self.height(photos: works.count, lines: lines, cell: cell), said = said()
        return kept(height) {
            HStack(alignment: .top, spacing: SpeciesPageGeometry.gutter) {
                VStack(alignment: .leading, spacing: 0) { said; Text(L("\(works.count) 张")).speciesText().frame(height: Self.line) }
                    .frame(width: label, alignment: .leading).modifier(Staying(room: height - CGFloat(lines) * Self.line)).padding(.top, -6)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
                    ForEach(works) { photo in
                        Button { model.openPhotoBrowser(photo.id, photos: Self.inOrder(page.days, undated: page.undated), backTitle: name) } label: {
                            Color.clear.aspectRatio(1, contentMode: .fit).overlay { StoredPhotoImage(photoID: photo.id, fill: true, targetPixelSize: 480, focus: .card).allowsHitTesting(false) }.clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo)).contentShape(.rect(cornerRadius: AtlasStyle.Radius.photo))
                        }
                        .buttonStyle(AtlasPhotoButtonStyle(kind: .open)).atlasPhotoHover(radius: AtlasStyle.Radius.photo).accessibilityLabel(PhotoSpokenName.text(photo, name: name))
                    }
                }
            }
        }
        .padding(.top, Self.gap)
    }

    // MARK: Sightings, year by year

    private var years: [(year: String, days: [SpeciesDay])] {
        Dictionary(grouping: page.days, by: { String($0.visit.date.prefix(4)) }).map { ($0.key, Array($0.value.reversed())) }.sorted { $0.0 > $1.0 }
    }
    private var list: some View {
        ForEach(years, id: \.year) { year in
            HStack(alignment: .top, spacing: SpeciesPageGeometry.gutter) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L("\(year.year)年")).speciesText(15).frame(height: 24)
                    let times = year.days.reduce(0) { $0 + ($1.visit.isListed && $1.visit.count != .none ? $1.visit.lists : 0) }
                    if times > 0 { Text(InterfaceLanguage.current == .english ? SpeciesText.sightings(times) : L("\(times) 次")).speciesText().frame(height: 24) }
                }
                .frame(width: label, alignment: .leading).modifier(Staying(room: Self.height(rows: year.days.count) - Self.line * 2)).padding(.top, -6)
                LazyVStack(spacing: 0) {
                    ForEach(Array(year.days.enumerated()), id: \.element.id) { index, day in
                        SpeciesSightingRow(day: day, saysDate: index == 0 || year.days[index - 1].visit.date != day.visit.date, isHere: day.id == page.day?.id, wide: grid.module >= 100) {
                            if let at = page.days.firstIndex(where: { $0.id == day.id }) { page.flow.stand(at: at, of: page.days.count) }
                            page.side = nil
                        }
                    }
                }
                .padding(.top, -12)
            }
            .frame(height: Self.height(rows: year.days.count), alignment: .top).padding(.top, Self.gap)
        }
    }
}

/// A year, or a day, stays at the top of the window as long as what belongs to it passes by.
private struct Staying: ViewModifier {
    let room: CGFloat
    func body(content: Content) -> some View {
        content.visualEffect { [room] content, place in content.offset(y: min(max(0, 20 - place.frame(in: .scrollView(axis: .vertical)).minY), max(0, room))) }
    }
}

/// One time it was met: when, where, how many and with how many photos; a click turns the page to it.
struct SpeciesSightingRow: View {
    let day: SpeciesDay
    let saysDate, isHere, wide: Bool
    let open: () -> Void
    @State private var hovered = false
    /// In English short in any width (“99 finished photos” pushed the counts beside it out of their line), and the column has room for three digits.
    static func works(_ count: Int, wide: Bool) -> String { wide && InterfaceLanguage.current != .english ? SpeciesText.works(count) : L("\(count) 张") }
    static func worksWidth(wide: Bool) -> CGFloat { wide ? 84 : InterfaceLanguage.current == .english ? 76 : 62 }
    var body: some View {
        let visit = day.visit, whole = visit.place.map { SpeciesText.place(locationNameParts($0).primary) } ?? L("地点未记录"), date = visit.date.split(separator: "-").compactMap { Int($0) }
        Button(action: open) {
            HStack(spacing: wide ? 20 : 14) {
                Text(saysDate && date.count == 3 ? L("\(date[1])月\(date[2])日") : "").speciesText().frame(width: wide ? 72 : 62, alignment: .leading)
                HStack(spacing: 0) { Text(saysDate ? OutingText.weekday(visit.date) : ""); Spacer(minLength: 4); Text(verbatim: visit.time ?? "") }.speciesText(quiet: true).frame(width: wide ? 96 : 84)
                Text(verbatim: whole).speciesText().truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading).help(whole)
                Text(SpeciesText.count(visit.count, short: true) ?? "").speciesText().fixedSize().frame(minWidth: wide ? 76 : 68, alignment: .trailing)
                Text(day.works.isEmpty ? "" : Self.works(day.works.count, wide: wide)).speciesText().fixedSize().frame(minWidth: Self.worksWidth(wide: wide), alignment: .trailing)
            }
            .lineLimit(1).frame(height: SpeciesSidePage.row).padding(.horizontal, 10)
            .background(AtlasStyle.Palette.ink.opacity(hovered || isHere ? 0.05 : 0), in: .rect(cornerRadius: AtlasStyle.Radius.control)).contentShape(.rect)
        }
        .buttonStyle(.plain).padding(.horizontal, -10).onHover { hovered = $0 }.accessibilityIdentifier("lifedex.evidence." + day.id)
    }
}
