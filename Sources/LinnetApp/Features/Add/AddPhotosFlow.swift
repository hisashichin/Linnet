import LinnetCore
import SwiftUI

/// Photos on their way in: which kind they are, where nothing in the files says it; where each day's go; the copy; and what
/// to do with them next.
struct AddPhotosFlow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var copy = PhotoCopyStatus.shared
    var body: some View {
        Group {
            // Over a batch that waits or is through as well: given up, these leave that one to look at.
            if copy.reading != nil, !copy.readsAgain {
                AddFrame(centred: true) {
                    AddTitle(title: L("正在读取所选照片…"), centred: true)
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 24)
                    // A card that was never emptied may hold thousands added long ago, each read beside its copy.
                    Text(copy.compared.map(Self.comparing) ?? " ").font(AtlasStyle.Scale.body).monospacedDigit()
                        .foregroundStyle(AtlasStyle.Palette.soft).frame(maxWidth: .infinity).padding(.top, 16)
                    Button(L("取消")) { model.cancelPhotoReading() }.buttonStyle(AddActionStyle()).frame(maxWidth: .infinity).padding(.top, 24).accessibilityIdentifier("photoCopy.reading.cancel")
                }
            } else if let pending = copy.pending {
                if let run = copy.run {
                    if run.finished { AddPhotosDone(pending: pending, run: run) } else { progress(pending, run) }
                } else if pending.asksKind { AddWhichKind(pending: pending) } else { AddPhotosCheck(pending: pending).id(pending.id) }
            } else { Color.clear.onAppear { model.organizeSection = nil } }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.photoCopy")
    }

    private func progress(_ pending: PhotoCopyStatus.Pending, _ run: PhotoCopyStatus.Run) -> some View {
        let count = copy.days?.count ?? pending.photoCount
        return AddFrame(centred: true) {
            AddTitle(title: L("正在添加 \(count) 张照片"), subtitle: pending.isFromCard ? L("完成前请勿拔出存储卡") : "", centred: true)
            AddMiddle { VStack(spacing: 12) {
                AddProgress(share: run.sorting ? 1 : Double(run.progress?.bytesDone ?? 0) / Double(max(1, run.progress?.bytesTotal ?? 1)))
                Text(run.sorting ? L("正在归入出行…") : run.progress.map(Self.amount) ?? L("准备中…")).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
            } }
            .padding(.top, AddMetrics.lead)
            Button(L("停止")) { model.stopPhotoCopy() }.buttonStyle(AddActionStyle()).disabled(run.sorting).frame(maxWidth: .infinity).padding(.top, 24).accessibilityIdentifier("photoCopy.stop")
        }
    }
    static func comparing(_ compared: PhotoCopyStatus.Compared) -> String { L("比对已有的照片 · \(compared.done.grouped) / \(compared.total.grouped)") }
    /// "118 / 430 · 3.2 GB / 11.6 GB"
    static func amount(_ progress: OriginalsCopyProgress) -> String {
        "\(progress.done.grouped) / \(progress.total.grouped) · " + WorksFolderText.bytes(progress.bytesDone) + " / " + WorksFolderText.bytes(progress.bytesTotal)
    }
}

extension AddPhotosFlow {
    /// Shots that take a number because their name is another shot's in the originals folder (a RAW and its JPEG count once).
    nonisolated static func renamedShots(_ plan: OriginalsCopyPlan) -> Int {
        Set(plan.items.filter { $0.name != $0.source.lastPathComponent }.map { $0.folder + "/" + ($0.name as NSString).deletingPathExtension.lowercased() }).count
    }
}

/// JPEG and HEIF a camera wrote, on their own: to identify, or finished already. Asked in words that need no knowing of the app.
private struct AddWhichKind: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var copy = PhotoCopyStatus.shared
    @Environment(\.addIsLow) private var low
    let pending: PhotoCopyStatus.Pending
    var body: some View {
        AddFrame(centred: true) {
            AddTitle(title: L("这 \(pending.looseCount) 张照片是哪一种？"), subtitle: L("无法自动分辨"), centred: true)
            AddColumns {
                kind(true, .original, L("相机直接拍的"), L("尚未处理，用来鉴定和挑选"))
                kind(false, .work, L("处理后导出的"), L("已经完成，归入照片页"))
            }
            .padding(.top, AddMetrics.lead)
            Button(L("取消")) { copy.pending = nil; model.leaveBatch() }.buttonStyle(AddActionStyle()).frame(maxWidth: .infinity).padding(.top, 24)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("add.whichKind")
    }
    private func kind(_ originals: Bool, _ picture: LinnetPicture.Kind, _ title: String, _ detail: String) -> some View {
        Button { copy.pending?.looseAsOriginals = originals; copy.pending?.asksKind = false } label: {
            VStack(alignment: .leading, spacing: 0) {
                LinnetPicture(kind: picture, radius: 0).frame(height: 210).frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(AtlasStyle.Scale.cardTitle).foregroundStyle(AtlasStyle.Palette.ink)
                    Text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true)
                }
                .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(AtlasStyle.Palette.card).clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
            .atlasHover(radius: AtlasStyle.Radius.card).contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        }
        .buttonStyle(.plain).accessibilityIdentifier(originals ? "photoCopy.loose.originals" : "photoCopy.loose.works")
    }
}

/// Where the photos go, by the day they were taken. All is set already; what is not right can be changed.
private struct AddPhotosCheck: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var copy = PhotoCopyStatus.shared
    let pending: PhotoCopyStatus.Pending
    /// 更多选项, nil while nobody opened or closed it: open by itself where a clock is wrong.
    @State private var options: Bool?

    private var p: PhotoCopyStatus.Pending { pending }
    private var originalsRoot: URL? { model.originalsFolder(p.personID) }
    private var worksRoot: URL? { model.worksFolder(p.personID) }
    private var lacksOriginals: Bool { !p.originals.isEmpty && originalsRoot == nil }
    private var lacksWorks: Bool { p.worksCount > 0 && worksRoot == nil }
    private var isEmpty: Bool { p.total == 0 && p.sidecars.isEmpty }
    private var opened: Bool { options ?? (copy.days?.days.contains(where: \.clockIsOff) == true) }

    var body: some View {
        AddFrame(centred: isEmpty) {
            AddTitle(title: title, subtitle: subtitle, centred: isEmpty)
            notes
            // Read once more for a folder just chosen, where they go is not known until that is done.
            if let days = copy.days, !copy.readsAgain {
                let small = days.days.count > 3
                LazyVStack(spacing: small ? 8 : 16) {
                    ForEach(days.days) { day in AddDayCard(day: day, outings: days.outings, choice: choice(day), small: small) }
                }
            } else if p.total > 0 {
                VStack(spacing: 16) {
                    ProgressView().controlSize(.small)
                    if let compared = copy.compared { Text(AddPhotosFlow.comparing(compared)).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft) }
                }
                .frame(maxWidth: .infinity).padding(.top, 40)
            }
            leftOut
        } footer: {
            VStack(spacing: 0) {
                AtlasDrawer(open: opened && !isEmpty) { AddPhotosOptions(pending: p, days: copy.days?.days ?? []).padding(.bottom, 16) }
                HStack(spacing: 12) {
                    if !isEmpty, !p.onlySidecars {
                        Button { options = !opened } label: { Text(opened ? L("收起选项") : L("更多选项")) }.buttonStyle(.addPill(symbol: opened ? "chevron.down" : "chevron.up")).accessibilityIdentifier("add.options")
                    }
                    Spacer(minLength: 0)
                    if isEmpty { Button(L("返回")) { leave() }.buttonStyle(AddActionStyle()) } else {
                        Button(L("取消")) { leave() }.buttonStyle(AddActionStyle()).accessibilityIdentifier("photoCopy.cancel")
                        Button(p.onlySidecars ? L("补全 \(p.amount)") : L("添加 \(count) 张"), action: go).buttonStyle(AddActionStyle(main: true))
                            .disabled(copy.replans || copy.reading != nil || copy.days == nil && p.total > 0).accessibilityIdentifier("photoCopy.copy")
                    }
                }
            }
        }
        // Again once a member's outings change, or the answer to what the loose ones are.
        .task(id: "\(p.id)|\(p.looseAsOriginals)|\(model.archiveDisplayRevision)") { await model.sortPendingDays() }
    }

    private var count: Int { copy.days?.count ?? p.photoCount }
    private var title: String {
        if p.onlySidecars { return L("补全 \(p.amount)") }
        if isEmpty { return L("此 \(p.alreadyIn) 张照片均已添加过") }
        let days = copy.days?.days.filter { $0.date != nil }.count ?? 1, works = p.worksCount > 0 && p.originals.items.isEmpty
        if days > 1 { return works ? L("\(count) 张成片，拍摄于 \(days) 天") : L("\(count) 张照片，拍摄于 \(days) 天") }
        return works ? L("\(count) 张成片", as: "title") : L("\(count) 张照片", as: "title")
    }
    private var subtitle: String {
        if p.onlySidecars { return L("与相应原片存放在一起") }
        if isEmpty { return "" }
        if p.moves { return PhotoCopyStatus.moveNote(p.places, moving: true, present: p.alreadyIn) }
        let folder = p.worksCount == 0 ? L("原片文件夹", as: "inline") : p.originals.items.isEmpty ? L("成片文件夹", as: "inline") : L("照片文件夹", as: "inline")
        return p.isFromCard ? L("确认后复制到\(folder)，存储卡上的照片保留") : L("确认后复制到\(folder)，原来的照片保留")
    }

    @ViewBuilder private var notes: some View {
        AddNotes {
            if lacksOriginals { missing(L("原片文件夹"), chooseOriginals) }
            if lacksWorks { missing(L("成片文件夹"), chooseWorks) }
            if let days = copy.days { AddRegionNote(spots: days.days.filter { ((p.choices[$0.id] ?? $0.preset) == .create) }.flatMap(\.spots)) }
            if !p.originals.items.isEmpty, let originalsRoot, let room = OriginalsCopier.available(at: originalsRoot), room < p.originals.bytes {
                ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber,
                           text: L("原片文件夹所在磁盘剩余 \(WorksFolderText.bytes(room))，不足以存放全部照片（\(WorksFolderText.bytes(p.originals.bytes))）。")) { EmptyView() }
            }
        }
    }
    private func missing(_ what: String, _ choose: @escaping () -> Void) -> some View {
        ImportNote(icon: "folder", tint: AtlasStyle.Palette.amber, text: L("尚未设置\(what)")) {
            Button(L("选择文件夹…"), action: choose).buttonStyle(AtlasTintedButtonStyle(role: .pending))
        }
    }
    private func chooseOriginals() { Task { await model.chooseOriginalsFolder(for: p.personID); await model.refreshPendingCopy() } }
    private func chooseWorks() { Task { await model.chooseWorksFolder(for: p.personID, scan: false); await model.refreshPendingCopy() } }

    /// What is not added, and why: a card with only these left must not look as if all of it were safe.
    @ViewBuilder private var leftOut: some View {
        let known = isEmpty ? 0 : p.alreadyIn, others = p.sorted.others, renamed = AddPhotosFlow.renamedShots(p.originals)
        let quiet = [renamed > 0 ? L("\(renamed) 张与已有照片同名但内容不同，加编号") : nil, known > 0 ? L("另有 \(known) 张已添加过") : nil,
                     p.withoutRaw > 0 ? L("\(p.withoutRaw) 个 JPEG、HEIF 未添加，RAW 已在原片文件夹中") : nil, p.skippedEdited > 0 ? L("\(p.skippedEdited) 张经过软件处理或不含相机信息，不作为原片添加") : nil,
                     p.skippedRaws > 0 ? L("\(p.skippedRaws) 个 RAW 不作为成片添加") : nil,
                     others > 0 ? L("\(others) 个其他文件（\(p.sorted.otherKinds.prefix(4).joined(separator: L("、")))）已忽略") : nil].compactMap { $0 }
        VStack(alignment: .leading, spacing: 4) {
            if let left = PhotoCopyStatus.leftOut(p.sorted) {
                ImportNote(icon: "info.circle", tint: AtlasStyle.Palette.amber, text: L("\(left) 无法添加，请另行保存。") + "\n" + Self.names(p.sorted.leftOut)) { EmptyView() }
            }
            if !quiet.isEmpty { Text(quiet.joined(separator: " · ")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: isEmpty ? .center : .leading).padding(.top, 16)
    }
    /// The first dozen by name.
    static func names(_ files: [URL]) -> String {
        files.prefix(12).map(\.lastPathComponent).joined(separator: L("、")) + (files.count > 12 ? L(" 等 \(files.count) 个") : "")
    }

    private func choice(_ day: AddedDay) -> Binding<AddedDay.Choice> {
        Binding { copy.pending?.choices[day.id] ?? day.preset } set: { copy.pending?.choices[day.id] = $0 }
    }
    private func leave() { copy.pending = nil; model.leaveBatch() }
    private func go() { if lacksOriginals { chooseOriginals() } else if lacksWorks { chooseWorks() } else { model.startPendingCopy() } }
}

/// One day of the photos to be added: some of them, when they were taken, and the outing they go to.
struct AddDayCard: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.addIsLow) private var low
    let day: AddedDay
    let outings: [OutingKey: Outing]
    @Binding var choice: AddedDay.Choice
    /// Among many: a line of its own, with a strip of pictures.
    let small: Bool
    @State private var changing = false
    @State private var picking = false

    var body: some View {
        AddBeside(count: small ? 1 : 2, inset: small ? AddMetrics.smallInset : AddMetrics.inset) {
            AddMosaic(files: day.files).frame(height: small ? 76 : low ? 136 : 172)
            VStack(alignment: .leading, spacing: 0) {
                Text(day.date.map { OutingText.dated(OutingText.full($0), OutingText.weekday($0)) } ?? L("无拍摄时间")).font(small ? AtlasStyle.Scale.cardTitle : AtlasStyle.Scale.date)
                Text(amount).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 2)
                VStack(alignment: .leading, spacing: small ? 2 : 6) {
                    if let place { AddDayLine(icon: "mappin", tint: AtlasStyle.Palette.blue) { Text(place).font(AtlasStyle.Scale.body.weight(.medium)).lineLimit(1) } control: { EmptyView() } }
                    if choice == .create { ForEach(day.spots) { AddSpotLine(spot: $0, amongSeveral: day.spots.count > 1) } }
                    ForEach(fates) { fate in
                        AddDayLine(icon: fate.settled ? "checkmark.circle" : "questionmark.circle", tint: fate.settled ? AtlasStyle.Palette.blue : AtlasStyle.Palette.amberText) {
                            Text(fate.text).font(AtlasStyle.Scale.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        } control: { if fate.changes { change } }
                    }
                }
                .padding(.top, small ? 4 : 12)
            }
            .monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(small ? AddMetrics.smallInset : AddMetrics.inset).background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .accessibilityElement(children: .contain).accessibilityIdentifier("add.day")
    }

    private var change: some View {
        Button(L("更改")) { picking = false; changing.toggle() }.buttonStyle(AtlasTintedButtonStyle(symbol: "chevron.down"))
            .atlasFloatingMenu(isPresented: $changing, width: picking ? 360 : 280) {
                if picking {
                    OutingChooser(date: day.date) { outing in changing = false; choice = .outing(outing.id) }.environmentObject(model)
                } else {
                    VStack(spacing: 0) {
                        if day.makesOuting { row(L("创建一次新出行"), .create) }
                        ForEach(day.outings, id: \.self) { key in if let outing = outings[key] { row(L("归入 \(name(outing))"), .outing(key)) } }
                        // One chosen from the whole list stands here too, ticked.
                        if case .outing(let key) = choice, !day.outings.contains(key), let outing = outings[key] { row(L("归入 \(name(outing))"), choice) }
                        if !outings.isEmpty { AtlasMenuRow(title: L("归入其他出行…")) { picking = true } }
                        row(L("暂不归入"), .later)
                    }
                    .padding(AtlasPopoverStyle.inset)
                }
            }
            .accessibilityIdentifier("add.day.change")
    }
    private func row(_ title: String, _ value: AddedDay.Choice) -> some View { AtlasMenuRow(title: title, selected: choice == value) { choice = value; changing = false } }

    private func name(_ outing: Outing) -> String {
        let shares = outings.values.filter { $0.date == outing.date }.count > 1
        return OutingText.when(outing, sharesDay: shares) + " · " + shortPlaceName(outing.placeName)
    }
    /// The places of the day's outings they go to.
    private var place: String? {
        let names = day.placed.compactMap { outings[$0.outing].map { shortPlaceName($0.placeName) } }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return names.isEmpty ? nil : names.joined(separator: L("、"))
    }
    private var amount: String {
        var parts = [L("\(day.count) 张")]
        if day.works > 0, day.works < day.count { parts.append(L("其中成片 \(day.works) 张")) }
        if let start = day.start, let end = day.end { parts.append(start == end ? start : start + "–" + end) }
        return parts.joined(separator: " · ")
    }

    struct Fate: Identifiable { let text: String; let settled: Bool; let changes: Bool; var id: String { text } }
    private var fates: [Fate] { Self.fates(day, choice, outings, usesEBird: model.usesEBird) { name($0) } }
    /// What becomes of a day's photos, in a sentence, or in two where only some find their outing by themselves.
    static func fates(_ day: AddedDay, _ choice: AddedDay.Choice, _ outings: [OutingKey: Outing], usesEBird: Bool = true, name: (Outing) -> String) -> [Fate] {
        var fates: [Fate] = []
        if day.placed.count == 1 { fates.append(Fate(text: outings[day.placed[0].outing]?.fromPhotos == nil ? L("归入当天的 eBird 清单") : L("归入当天的出行"), settled: true, changes: false)) }
        else if day.placed.count > 1 { fates.append(Fate(text: L("按拍摄时间归入当天的 \(day.placed.count) 次出行"), settled: true, changes: false)) }
        guard day.left > 0 else { return fates }
        let all = day.placed.isEmpty, left = day.left, isAway = day.away > 0
        switch choice {
        case .create where day.outings.isEmpty:
            // Someone without checklists has none on any day: that says nothing. Two places of one day are an outing each.
            let several = day.spots.count
            fates.append(Fate(text: several > 1 ? usesEBird ? L("当天没有清单，创建 \(several) 次新出行") : L("创建 \(several) 次新出行") : usesEBird ? L("当天没有清单，创建一次新出行") : L("创建一次新出行"), settled: true, changes: true))
        case .create: fates.append(Fate(text: all ? L("离当天的出行较远，单独创建一次出行") : L("其中 \(left) 张离当天的出行较远，单独创建一次出行"), settled: true, changes: true))
        case .outing(let key):
            let target = outings[key].map(name) ?? ""
            fates.append(Fate(text: all ? L("归入 \(target)", as: "fate") : L("其中 \(left) 张归入 \(target)"), settled: true, changes: true))
        case .later:
            let text = day.date == nil ? L("照片中没有拍摄时间，稍后确认")
                : day.clockIsOff ? L("相机日期晚于今天，请先修正相机时间") : day.isFuture ? L("相机日期晚于今天，稍后确认")
                : day.outings.isEmpty ? L("暂不归入，稍后确认")
                : isAway ? all ? L("离当天的出行较远，稍后确认") : L("其中 \(left) 张离当天的出行较远，稍后确认")
                : all ? L("当天有 \(day.outings.count) 次出行，无法确定属于哪一次，稍后确认") : L("其中 \(left) 张无法确定属于哪一次出行，稍后确认")
            fates.append(Fate(text: text, settled: false, changes: !day.clockIsOff))
        }
        return fates
    }
}

/// 更多选项: how the photos come in, where to, and the cameras' clocks.
private struct AddPhotosOptions: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var copy = PhotoCopyStatus.shared
    let pending: PhotoCopyStatus.Pending
    let days: [AddedDay]
    /// Days that are made outings of their own unless said otherwise.
    private var bare: [AddedDay] { days.filter { $0.preset == .create } }
    var body: some View {
        let p = pending
        ScrollView {
            AddOptionCard {
                if p.total > 0 {
                    AddOptionRow(title: L("原来的照片"), ruled: false) { Text(PhotoCopyStatus.moveNote(p.places, moving: p.moves, present: p.alreadyIn)).lineLimit(2) } control: {
                        AtlasSegmentedControl(items: [(false, L("保留", as: "source")), (true, L("移走", as: "source"))], selection: Binding(get: { p.moves }, set: { copy.choose(moving: $0) })) { $0 ? "photoCopy.way.move" : "photoCopy.way.copy" }
                            .fixedSize().disabled(!p.canMove)
                    }
                }
                if !p.originals.items.isEmpty { folder(p.worksCount > 0 ? L("原片存入") : L("存入"), model.originalsFolder(p.personID)) { await model.chooseOriginalsFolder(for: p.personID) } }
                if p.worksCount > 0 { folder(p.originals.items.isEmpty ? L("存入") : L("成片存入"), model.worksFolder(p.personID)) { await model.chooseWorksFolder(for: p.personID, scan: false) } }
                if bare.count > 1 {
                    AddOptionRow(title: model.usesEBird ? L("没有清单的日子") : L("没有出行的日子")) { Text(L("共 \(bare.count) 天")) } control: {
                        AtlasSegmentedControl(items: [(true, L("创建出行")), (false, L("暂不归入"))], selection: Binding(get: { bare.contains { (p.choices[$0.id] ?? $0.preset) == .create } }, set: { make in
                            for day in bare { copy.pending?.choices[day.id] = make ? .create : .later }
                        })) { $0 ? "add.bare.create" : "add.bare.later" }.fixedSize()
                    }
                }
                if p.kind == .dropped, !p.sorted.cameraPictures.isEmpty, p.sorted.originals.isEmpty {
                    AddOptionRow(title: L("照片种类")) { Text(verbatim: "") } control: {
                        AtlasSegmentedControl(items: [(true, L("相机直接拍的")), (false, L("处理后导出的"))], selection: Binding(get: { p.looseAsOriginals }, set: { copy.pending?.looseAsOriginals = $0 })) { $0 ? "add.kind.originals" : "add.kind.works" }.fixedSize()
                    }
                }
                if !p.originals.items.isEmpty { ForEach(p.cameras) { CaptureClockRow(camera: $0, title: $0.id == p.cameras.first?.id ? L("拍摄时间") : "", ruled: p.total > 0 || $0.id != p.cameras.first?.id) } }
            }
        }
        .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("add.optionsPanel")
    }
    private func folder(_ title: String, _ url: URL?, choose: @escaping () async -> Void) -> some View {
        AddOptionRow(title: title) { Text(url.map(WorksFolderText.path) ?? L("未设置")).lineLimit(1).truncationMode(.middle) } control: {
            Button(url == nil ? L("选择文件夹…") : L("更改…")) { Task { await choose(); await model.refreshPendingCopy() } }.buttonStyle(AtlasTintedButtonStyle())
        }
    }
}

private struct AddStopShape: ViewModifier {
    let height: CGFloat?
    func body(content: Content) -> some View { if let height { content.frame(height: height) } else { content.aspectRatio(3 / 2, contentMode: .fit) } }
}

/// They are in: where they went, each with the way to identify it.
private struct AddPhotosDone: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var outings: OutingsModel
    @ObservedObject private var copy = PhotoCopyStatus.shared
    @Environment(\.addIsLow) private var low
    let pending: PhotoCopyStatus.Pending
    let run: PhotoCopyStatus.Run
    /// Read again when something was changed meanwhile.
    @State private var latest: AddedWhereabouts?
    private var found: AddedWhereabouts? { latest ?? run.found }

    var body: some View {
        let stops = found?.stops ?? []
        Group {
            if run.failures.isEmpty {
                AddFrame(centred: true) {
                    if run.record != nil {
                        AtlasIcon(symbol: "checkmark.circle", size: 36).foregroundStyle(AtlasStyle.Palette.blue).frame(maxWidth: .infinity).padding(.bottom, 12)
                    }
                    AddTitle(title: title, subtitle: subtitle, centred: true)
                    if stops.count > 1 { came(stops) } else { AddMiddle { VStack(spacing: 0) { came(stops) } } }
                    leave(stops).frame(maxWidth: .infinity).padding(.top, 24)
                }
            } else {
                // As the check page is: the names may be many, and what to do about them stays in sight.
                AddFrame {
                    AddTitle(title: title, subtitle: subtitle)
                    came(stops)
                } footer: {
                    HStack(spacing: 12) {
                        Spacer(minLength: 0)
                        leave(stops)
                        Button(L("重试")) { Task { await model.retryFailedCopy() } }.buttonStyle(AddActionStyle(main: true)).accessibilityIdentifier("photoCopy.retry")
                    }
                }
            }
        }
        .task(id: "\(run.record?.id.uuidString ?? "")|\(outings.originalsSeen)|\(model.archiveDisplayRevision)") {
            guard let record = run.record else { return }
            if let read = await outings.whereabouts(of: AddedPhotos(record), in: model, fresh: true), !Task.isCancelled { latest = read }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("add.done")
    }

    private func leave(_ stops: [AddedWhereabouts.Stop]) -> some View {
        Button(stops.contains(where: \.waits) ? L("以后再鉴定") : L("完成")) { model.showAddPage() }.buttonStyle(AddActionStyle()).accessibilityIdentifier("photoCopy.done")
    }

    /// What went wrong, what was left, where they went and what is still to be told: as wide as the pictures, one of which
    /// stands over the two columns in the middle. Beside photos that failed, the others take a line for each outing.
    @ViewBuilder private func came(_ stops: [AddedWhereabouts.Stop]) -> some View {
        let strip = (found?.elsewhere ?? 0) > 0, left = PhotoCopyStatus.leftOut(pending.sorted)
        AddNotes(lead: stops.isEmpty && !strip && left == nil && run.failures.isEmpty ? 0 : AddMetrics.lead, after: stops.isEmpty && !strip ? -12 : 4) {
            if !run.failures.isEmpty { PhotoCopyFailures(failures: run.failures, moving: run.moving) }
            if let left {
                ImportNote(icon: "info.circle", tint: AtlasStyle.Palette.amber, text: L("另有 \(left) 未添加，请另行保存。", as: "note")) { EmptyView() }
            }
        }
        if stops.count > 4 || !run.failures.isEmpty, !stops.isEmpty { list(stops) } else if !stops.isEmpty { cards(stops) }
        if let found, strip {
            AddStrip(title: L("\(found.elsewhere) 张未归入出行", as: "title"), detail: "", waits: true) { EmptyView() } actions: {
                Button(L("逐件确认")) { model.askQuestions() }.buttonStyle(.addPill(.pending, symbol: "arrow.right"))
            }
            .padding(.top, stops.isEmpty ? 0 : 16)
        }
    }

    private var title: String {
        if !run.failures.isEmpty { return L("\(run.failures.count) 张照片未能添加") }
        guard let record = run.record else { return run.stopped ? L("已停止，未添加照片") : run.summary }
        let count = record.originalPhotos + record.works.count
        if run.stopped { return L("已停止，添加了 \(count) 张") }
        return record.originals.isEmpty ? L("\(count) 张成片已添加") : L("\(count) 张照片已添加")
    }
    private var subtitle: String {
        guard run.failures.isEmpty else { return run.summary }
        guard let record = run.record else { return "" }
        let card = pending.isFromCard && !run.stopped && PhotoCopyStatus.leftOut(pending.sorted) == nil ? L("存储卡可以取出。") : ""
        if !record.originals.isEmpty { return card + (found.map { $0.stops.contains(where: \.waits) } ?? true ? L("接下来鉴定照片中的鸟") : "") }
        let unnamed = found?.stops.reduce(0) { $0 + $1.unnamed } ?? 0, named = record.works.count - unnamed - (found?.elsewhere ?? 0) - (found?.nonBirds ?? 0)
        guard unnamed > 0 else { return card }
        return card + (named > 0 ? L("\(named) 张已有鸟名，\(unnamed) 张待鉴定") : L("接下来鉴定照片中的鸟"))
    }

    /// Up to four: a picture for each.
    private func cards(_ stops: [AddedWhereabouts.Stop]) -> some View {
        let one = stops.count == 1
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AddMetrics.gutter), count: one ? 1 : 2), spacing: AddMetrics.gutter) {
            ForEach(stops) { stop in
                Button { go(stop) } label: {
                    // One or two as the camera has them, 3 by 2.
                    Color.clear.frame(maxWidth: .infinity).modifier(AddStopShape(height: stops.count > 2 ? low ? 196 : 208 : nil)).overlay { AddPictureView(picture: stop.cover, pixels: 1100) }
                        .overlay { LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.72), location: 1)], startPoint: .top, endPoint: .bottom) }
                        .overlay(alignment: .bottom) {
                            HStack(alignment: .bottom, spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(shortPlaceName(stop.outing.placeName)).font(AtlasStyle.Scale.date).lineLimit(1)
                                    Text(line(stop)).font(AtlasStyle.Scale.supporting).opacity(0.85).lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                HStack(spacing: 6) { Text(action(stop)); AtlasIcon(symbol: "arrow.right", size: 10) }
                                    .font(AtlasStyle.Scale.supporting.weight(.semibold)).fixedSize().padding(.horizontal, 12).frame(height: 24)
                                    // Only what comes next is blue: a finished photo's outing is there to look at.
                                    .background(stop.waits ? AtlasStyle.Palette.blue : .white.opacity(0.22), in: .capsule)
                            }
                            .foregroundStyle(.white).monospacedDigit().padding(16)
                        }
                        .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card)).atlasPhotoHover(radius: AtlasStyle.Radius.card).contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                }
                .buttonStyle(AtlasPhotoButtonStyle(kind: .open)).accessibilityLabel(shortPlaceName(stop.outing.placeName) + L("，") + line(stop) + L("，") + action(stop)).accessibilityIdentifier("add.stop")
            }
        }
    }
    /// More: a line for each.
    private func list(_ stops: [AddedWhereabouts.Stop]) -> some View {
        AddRows(items: stops, words: AddMetrics.words) { stop in
            Button { go(stop) } label: {
                AddRow(detail: line(stop)) { AddPictureView(picture: stop.cover, pixels: 160) } title: { Text(shortPlaceName(stop.outing.placeName)) } trailing: {
                    HStack(spacing: 5) { Text(action(stop)); AtlasIcon(symbol: "arrow.right", size: 10) }.font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.blue).fixedSize()
                }
            }
            .buttonStyle(.addRow).accessibilityIdentifier("add.stop")
        }
    }
    private func action(_ stop: AddedWhereabouts.Stop) -> String { stop.waits ? L("开始鉴定") : L("查看出行") }
    private func line(_ stop: AddedWhereabouts.Stop) -> String {
        let busy = outings.selectedID == stop.id && outings.isProcessing
        return OutingText.full(stop.outing.date) + " · " + L("\(stop.count) 张") + (busy ? " · " + (outings.identifying ? L("正在识别") : L("正在自动评星")) : "")
    }
    private func go(_ stop: AddedWhereabouts.Stop) {
        copy.clearFinished(); model.organizeSection = nil
        if stop.waits { model.outingRequest = .desk(stop.id); model.navigate(to: .outings) } else { model.openOuting(stop.id) }
    }
}
