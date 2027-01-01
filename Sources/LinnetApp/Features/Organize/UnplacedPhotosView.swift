import LinnetCore
import SwiftUI

/// 整理's page for photos that went to no outing: grouped by day and by why, each group with the one thing to do about it.
/// What is said here is kept in the library; the files stay as they are.
struct UnplacedPhotosView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var status = UnplacedStatus.shared
    var body: some View {
        ImportPage {
            ImportTitleRow(title: L("未归入的照片"), subtitle: status.found.count > 0 ? L("\(status.found.count) 张 · 归入后可在出行中查看") : "") { MakeAllButton() }
        } content: {
            UnplacedDoneNote()
            if status.found.groups.isEmpty {
                VStack(spacing: AtlasStyle.Spacing.xs) {
                    AtlasIcon(symbol: "checkmark.circle", size: 22).foregroundStyle(AtlasStyle.Palette.faint)
                    Text(L("照片均已归入出行")).font(AtlasStyle.Scale.cardTitle.weight(.semibold))
                }
                .frame(maxWidth: .infinity).padding(.vertical, AtlasStyle.Spacing.large)
                .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            } else { UnplacedGroups(groups: status.found.groups) }
        }
        .task(id: model.selectedPersonID) { await model.outingsModel.readUnplaced(model) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.unplacedPhotos")
    }
}

/// 出行 without any outing yet but with photos: the same groups, each to be made an outing with one click.
struct UnplacedStartView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var status = UnplacedStatus.shared
    var body: some View {
        ImportPage {
            ImportTitleRow(title: L("拍摄的照片"), subtitle: model.usesEBird ? L("\(status.found.count) 张没有对应的清单，可直接创建出行") : L("\(status.found.count) 张尚未归入出行，每天可创建一次")) {
                Button(L("导入 eBird 清单")) { Task { await model.chooseObservationCSV() } }.buttonStyle(AtlasTintedButtonStyle(height: 32)).disabled(model.isBusy)
                MakeAllButton()
            }
        } content: { UnplacedDoneNote(); UnplacedGroups(groups: status.found.groups) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("outings.start")
    }
}

/// Every group that can be one, made an outing at once: for someone with years of photos and no checklists.
private struct MakeAllButton: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var status = UnplacedStatus.shared
    @Environment(\.undoManager) private var undoManager
    var body: some View {
        let groups = status.found.groups.filter(\.makesOuting)
        if groups.count > 1 {
            Button(L("全部创建为出行（\(groups.count) 次）")) { Task { await model.outingsModel.makeOutings(of: groups, undoManager: undoManager) } }
                .buttonStyle(AtlasTintedButtonStyle(role: .main, symbol: "plus", height: 32)).disabled(model.isBusy).accessibilityIdentifier("unplaced.makeAll")
        }
    }
}

/// What was just done, with the way to where they went and to take it back.
struct UnplacedDoneNote: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var status = UnplacedStatus.shared
    @Environment(\.undoManager) private var undoManager
    var body: some View {
        if let done = status.done {
            ImportNote(icon: "checkmark.circle", text: done.text) {
                if undoManager?.canUndo == true, done.undoable { Button(L("撤销")) { undoManager?.undo() }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.uturn.backward")) }
                if let outing = done.outing { Button(L("查看出行")) { model.openOuting(outing) }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right")) }
            }
            .accessibilityIdentifier("unplaced.done")
        }
    }
}

/// The head of one day's photos, or of one outing, in 整理: the date with what can be done at its right, and what is in it
/// on a line of its own the whole width across. Beside each other, a narrow window broke the date in two and cut the end
/// off the line, which says how many photos have no name yet.
struct OrganizeGroupHeader<Actions: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let actions: Actions
    var body: some View {
        ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: AtlasStyle.Spacing.small) { name; Spacer(minLength: 8); actions }.frame(minHeight: 26)
                // However long, it does not decide where the buttons stand.
                line.frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            // Three buttons and a date in English leave no room for each other in a narrow window.
            VStack(alignment: .leading, spacing: 2) {
                name.frame(minHeight: 26)
                line
                HStack(spacing: AtlasStyle.Spacing.small) { actions }.padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var name: some View { Text(title).font(AtlasStyle.Scale.body.weight(.semibold)).monospacedDigit().lineLimit(1) }
    private var line: some View {
        Text(detail).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }
}

struct UnplacedGroups: View {
    let groups: [UnplacedPhotos.Group]
    var body: some View { ForEach(groups) { UnplacedGroupSection(group: $0) } }
}

private struct UnplacedGroupSection: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.undoManager) private var undoManager
    let group: UnplacedPhotos.Group
    @State private var choosing = false
    @State private var dating = false
    @State private var all = false
    private static let shown = 24
    private var outings: OutingsModel { model.outingsModel }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            OrganizeGroupHeader(title: title, detail: detail) { actions }
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.1)).frame(height: 1) }
            let originals = all ? group.originals : Array(group.originals.prefix(Self.shown)), works = all ? group.works : Array(group.works.prefix(Self.shown - originals.count))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 3)], spacing: 3) {
                ForEach(originals) { photo in
                    if let url = root?.appendingPathComponent(photo.path) {
                        FileThumbnail(url: url).contextMenu { Button(L("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                    }
                }
                ForEach(works) { work in
                    WorkThumbnail(id: work.photoID).contextMenu {
                        Button(L("查看大图")) { Task { await model.viewPhotos(group.works.map(\.photoID), at: work.photoID) } }
                        Button(L("在 Finder 中显示")) { Task { await model.revealPhoto(work.photoID) } }
                    }
                }
            }
            if group.count > originals.count + works.count {
                Button(L("全部 \(group.count) 张")) { all = true }.buttonStyle(AtlasTintedButtonStyle(symbol: "chevron.down")).padding(.top, 2)
            }
        }
        .padding(.bottom, AtlasStyle.Spacing.large)
        .accessibilityElement(children: .contain).accessibilityIdentifier("unplaced.group." + group.id)
    }
    private var root: URL? { model.selectedPersonID.flatMap(outings.savedRoot) }

    private var title: String {
        guard let date = group.date else { return L("无拍摄时间") }
        guard group.makesOuting, let start = group.start, let end = group.end else { return PhotoTimeline.fullDayTitle(date) }
        return PhotoTimeline.fullDayTitle(date) + " · " + (start == end ? start : start + "–" + end)
    }
    private var detail: String {
        let count = [group.originals.isEmpty ? nil : L("\(group.originals.count) 张"), group.works.isEmpty ? nil : L("成片 \(group.works.count) 张")].compactMap { $0 }.joined(separator: " · ")
        // A place one has been to says most: where they were taken, and what an outing of them will be called. So does the name of their folder.
        if group.makesOuting, let near = UnplacedStatus.shared.near[group.id] { return count + " · " + L("\(shortPlaceName(near.name))附近") }
        if group.makesOuting, let folder = group.spot.folder { return count + " · " + folder }
        // Before there is any outing, no day has one.
        if outings.outings.isEmpty, group.reason == .noOuting { return count }
        return group.date == nil ? count : count + " · " + group.reason.text
    }

    @ViewBuilder private var actions: some View {
        switch group.reason {
        case .noOuting, .away, .undecided:
            // A camera a day or more off has its photos here, not with their outing.
            Button(L("修正时间…")) { dating.toggle() }.buttonStyle(AtlasTintedButtonStyle(symbol: "chevron.down"))
                .atlasFloatingMenu(isPresented: $dating, width: CameraClockEditor.width) {
                    if dating {
                        CameraClockChooser(cameras: CameraTimes.of(group.originals, works: group.works) { photo in root?.appendingPathComponent(photo.path) }, model: model, close: { dating = false }) { camera, shift in
                            dating = false
                            guard let person = model.selectedPersonID else { return }
                            Task { await outings.correctClocks([camera.id], of: group, by: shift, person: person, undoManager: undoManager) }
                        }
                    }
                }
                .accessibilityIdentifier("unplaced.clocks")
            if group.makesOuting {
                Button(L("创建出行")) { Task { await outings.makeOutings(of: [group], undoManager: undoManager) } }.buttonStyle(AtlasTintedButtonStyle(role: .main, symbol: "plus")).disabled(model.isBusy)
                    .atlasTooltip(model.usesEBird ? L("以后导入当天的 eBird 清单时自动合并") : "").accessibilityIdentifier("unplaced.make")
            }
            // Nowhere to put them while there is no outing at all.
            if !outings.outings.isEmpty {
                Button(L("归入…")) { choosing.toggle() }.buttonStyle(AtlasTintedButtonStyle(symbol: "chevron.down"))
                    .atlasFloatingMenu(isPresented: $choosing, width: 360) {
                        OutingChooser(date: group.date, first: group.undecided) { outing in choosing = false; Task { await outings.assign(group, to: outing, undoManager: undoManager) } }.environmentObject(model)
                    }
                    .accessibilityIdentifier("unplaced.assign")
            }
        case .future, .noTime:
            Button(group.reason == .future ? L("修正日期…") : L("补充时间…")) { dating.toggle() }.buttonStyle(AtlasTintedButtonStyle(role: .pending, symbol: "chevron.down"))
                .atlasFloatingMenu(isPresented: $dating, width: nil) {
                    CaptureTimeEditor(group: group) { time in
                        dating = false
                        guard let person = model.selectedPersonID else { return }
                        Task { await outings.correct(group, first: time, person: person, undoManager: undoManager) }
                    }
                }
                .accessibilityIdentifier("unplaced.date")
        }
    }
}

/// A finished photo among the originals, which say their format there.
private struct WorkThumbnail: View {
    let id: UUID
    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay { StoredPhotoImage(photoID: id, fill: true, targetPixelSize: 256).allowsHitTesting(false) }
            .clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo)).contentShape(.rect)
            .overlay(alignment: .bottomLeading) {
                AtlasPhotoTag(on: AtlasStyle.Radius.photo) { Text(L("成片", as: "short")) }
            }
    }
}

/// The member's outings, the nearest days first; one click puts the photos there.
struct OutingChooser: View {
    @EnvironmentObject private var model: AppModel
    /// When the photos were taken, and the outings they could be of.
    let date: String?
    var first: [OutingKey] = []
    let choose: (Outing) -> Void
    @State private var outings: [(outing: Outing, days: Int)]?
    private static let rowHeight = AtlasPopoverStyle.rowHeight + 2

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("归入出行")).font(AtlasStyle.Scale.cardTitle).padding(.horizontal, 8)
            if let outings {
                if outings.isEmpty { Text(L("尚无出行")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.horizontal, 8) }
                else {
                    AtlasScrollingList(rowHeight: Self.rowHeight) {
                        LazyVStack(spacing: 2) {
                            ForEach(outings, id: \.outing.id) { item in
                                SpeciesChoiceRow(title: shortPlaceName(item.outing.placeName), subtitle: nil, trailing: PhotoTimeline.fullDayTitle(item.outing.date) + (item.outing.startTime.map { " · " + $0.prefix(5) } ?? "")) { choose(item.outing) }
                                    // Fixed, so the stack knows its whole height before the rows below are made.
                                    .frame(height: AtlasPopoverStyle.rowHeight)
                            }
                        }
                    }
                    .frame(height: min(300, CGFloat(outings.count) * Self.rowHeight))
                }
            } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: 60) }
        }
        .padding(.vertical, 14).padding(.horizontal, 8).foregroundStyle(AtlasStyle.Palette.ink)
        .task {
            guard let person = model.selectedPersonID, let mine = try? await model.workspace.library().outings(personID: person) else { outings = []; return }
            outings = Self.nearest(mine, to: date, first: Set(first))
        }
    }
    /// The outings it could be of come first, then by how many days lie between.
    static func nearest(_ outings: [Outing], to date: String?, first: Set<OutingKey>) -> [(outing: Outing, days: Int)] {
        let day = date.flatMap(OutingDays.number) ?? 0
        return outings.map { ($0, abs((OutingDays.number($0.date) ?? 0) - day)) }.sorted { (first.contains($0.0.id) ? 0 : 1, $0.1, $1.0.date) < (first.contains($1.0.id) ? 0 : 1, $1.1, $0.0.date) }
    }
}

extension UnplacedPhotos.Group {
    /// Outings of its day it could be of.
    var undecided: [OutingKey] { if case .undecided(let keys) = reason { keys } else { [] } }
}

enum OutingDays {
    /// Days since a fixed one, for how far apart two are.
    static func number(_ day: String) -> Int? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        return Int((date.timeIntervalSince1970 / 86_400).rounded())
    }
}

/// The day and time the first photo was taken; the others follow it.
struct CaptureTimeEditor: View {
    let group: UnplacedPhotos.Group
    let save: (String) -> Void
    @State private var day: String?
    @State private var time = ""
    @FocusState private var typing: Bool

    init(group: UnplacedPhotos.Group, save: @escaping (String) -> Void) {
        self.group = group; self.save = save
        _time = State(initialValue: group.start ?? "")
    }
    private var moment: String? { day.flatMap { day in PhotoEditDraft.clock(time).map { day + "T" + $0 } } }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AtlasDayPicker(selected: day) { day = $0; if time.isEmpty { typing = true } }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(group.count > 1 ? L("首张拍摄时间") : L("拍摄时间")).font(AtlasStyle.Scale.body)
                    Spacer(minLength: 8)
                    SettingsTextField(placeholder: L("时:分"), text: $time, width: 88, monospaced: true) { if let moment { save(moment) } }.focused($typing)
                }
                if group.count > 1 {
                    Text(group.reason == .noTime ? L("其余照片按文件名顺序依次排列") : L("其余照片按相同的时间差修正")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true)
                }
                Button(L("用于 \(group.count) 张")) { if let moment { save(moment) } }.buttonStyle(AtlasButtonStyle(kind: .primary)).disabled(moment == nil)
                    .frame(maxWidth: .infinity, alignment: .trailing).accessibilityIdentifier("unplaced.date.save")
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
        .frame(width: 254).foregroundStyle(AtlasStyle.Palette.ink)
    }
}

/// On the banner of an outing made from photos, beside eBird's: what it was made of, with its place, what eBird lacks of it, and the way
/// to take it back.
struct PhotoOutingBadge: View {
    let outings: OutingsModel
    let made: PhotoMadeOuting
    @Environment(\.undoManager) private var undoManager
    @State private var open = false
    @State private var placing = false
    var body: some View {
        Button { placing = false; open.toggle() } label: { BannerChip(title: L("由照片创建"), opens: true) }
            .buttonStyle(ChecklistBadgeStyle())
            .atlasFloatingMenu(isPresented: $open, width: placing ? PlacePicker.width : 260, onPhoto: !placing) {
                if placing { MadePlacePicker(outings: outings, made: made) { open = false } } else {
                    VStack(alignment: .leading, spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                        AtlasMenuRow(title: made.name.isEmpty ? L("添加地点…") : L("更改地点…")) { placing = true }
                        if let gap = outings.gaps.item(outings.selectedID ?? OutingKey(personID: made.personID, date: made.date, place: "")) {
                            AtlasMenuRow(title: L("不补记到 eBird")) { open = false; Task { await outings.dismissGaps(gap.keys, undoManager: undoManager) } }
                        }
                        AtlasMenuRow(title: L("取消本次出行")) { open = false; Task { await outings.removePhotoOutings([made], undoManager: undoManager) } }
                    }
                    .padding(AtlasPopoverStyle.inset).foregroundStyle(AtlasStyle.Palette.ink)
                }
            }
            .atlasTooltip(L("由照片创建，没有 eBird 清单；以后导入当天的清单时自动合并")).accessibilityIdentifier("outings.fromPhotos")
    }
}

/// On the banner while an outing made from photos has no place.
struct AddPlaceBadge: View {
    let outings: OutingsModel
    let made: PhotoMadeOuting
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: { BannerChip(title: L("添加地点"), opens: true) }
            .buttonStyle(ChecklistBadgeStyle())
            // A panel to search in lies over the page more than over the photo, and looks as it does everywhere else.
            .atlasFloatingMenu(isPresented: $open, width: PlacePicker.width) { MadePlacePicker(outings: outings, made: made) { open = false } }
            .accessibilityIdentifier("outings.place.add")
    }
}
private struct BannerChip: View {
    let title: String
    let opens: Bool
    var body: some View {
        HStack(spacing: 4) { Text(title); if opens { AtlasIcon(symbol: "chevron.down", size: 10) } }
            .font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.ink).padding(.horizontal, 10).frame(height: 24)
            .background(AtlasStyle.Palette.raised, in: .capsule).contentShape(.capsule)
    }
}

/// The place of an outing that is there already.
struct MadePlacePicker: View {
    let outings: OutingsModel
    let made: PhotoMadeOuting
    let close: () -> Void
    @Environment(\.undoManager) private var undoManager
    var body: some View {
        let position = made.isPinned == true ? nil : made.latitude.flatMap { a in made.longitude.map { (a, $0) } }, alike = outings.alike(made).count
        PlacePicker(position: position, current: made.name.isEmpty ? nil : made.chosen, region: made.region, readCity: made.city, known: PhotoPlace.known(from: outings.outings),
                    note: alike > 0 ? L("同一地点的另外 \(alike) 次出行也使用此地点") : nil) { place, better in
            close(); Task { await outings.setPlace(place, better: better, of: made, undoManager: undoManager) }
        } chooseRegion: { code in
            var place = made.chosen; place.region = code; place.city = nil
            Task { await outings.setPlace(place, of: made, undoManager: undoManager) }
        }
    }
}
