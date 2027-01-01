import AppKit
import LinnetCore
import SwiftUI

/// The rail's page for bringing things in. It opens on two ways in and what was added lately; a batch on its way in takes the
/// whole page, one screen after another; what is left to look at, and all that ever came in, are pages behind it.
struct AddPage: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SpeciesNamePreference.key) private var namePreference = SpeciesNamePreference.automatic
    @State private var targeted = false
    var body: some View {
        Group {
            switch model.organizeSection {
            case nil: AddHome()
            case .photos: AddPhotosFlow().environmentObject(model.outingsModel)
            case .csv: AddChecklistFlow()
            case .questions: AddAskPage().modifier(AddBehind())
            case .records: AddRecords().modifier(AddBehind())
            case .csvBatch(let id): AddChecklistRecord(id: id).id(id).modifier(AddBehind())
            case .photoCopy, .worksArrival, .jpegBatch: if let section = model.organizeSection { AddPhotosRecord(section: section).id(section).modifier(AddBehind()) }
            // Named in the inspector beside them; the photos take the keys, Esc among them.
            case .unidentified: PhotoLibraryView(isInbox: true)
            case .mappings: TaxonMappingView().modifier(AddHeld()).modifier(AddBehind())
            case .importIssues, .sourceConflicts: OrganizeEntryList().modifier(AddHeld()).modifier(AddBehind())
            case .unplacedPhotos: UnplacedPhotosView().modifier(AddHeld()).modifier(AddBehind())
            case .missingWorks: MissingWorksView().modifier(AddHeld()).modifier(AddBehind())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: AtlasStyle.Radius.card, style: .continuous)
                    .strokeBorder(AtlasStyle.Palette.blue, lineWidth: 2)
                    .background(AtlasStyle.Palette.blue.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.card))
                    .padding(6).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.isBusy else { return false }
            guard let drop = OrganizeSection.drop(urls) else {
                // Refused: say why, rather than letting the files slide back with no word.
                let csv = urls.contains { ["csv", "zip"].contains($0.pathExtension.lowercased()) }
                PhotoCopyStatus.shared.show(csv && urls.count > 1 ? L("请将 eBird 清单和照片分开拖入，每次导入一份清单文件。") : L("仅支持 eBird 导出的 CSV、照片和照片文件夹。"))
                return false
            }
            switch drop {
            case .csv(let url): Task { await model.prepareObservationCSV(url) }
            case .photos(let urls): Task { await model.offerPhotoCopy(urls, kind: .dropped) }
            }
            return true
        } isTargeted: { targeted = $0 && !model.isBusy }
        .accessibilityElement(children: .contain).accessibilityIdentifier("page.add")
        .task(id: "\(model.organizeSection.map { "\($0)" } ?? "")|\(model.selectedPersonID?.uuidString ?? "")|\(namePreference.rawValue)") { await model.reloadInbox() }
        .task(id: model.selectedPersonID) { await model.reloadWorksFolderInfo() }
        .task(id: "\(model.selectedPersonID?.uuidString ?? "")|\(model.archiveDisplayRevision)|\(model.csvBatches.map(\.id))") { await model.reloadImportedChecklists() }
        .task(id: "\(model.selectedPersonID?.uuidString ?? "")|\(model.archiveDisplayRevision)|\(model.originalsRevision)") { await model.outingsModel.readUnplaced(model) }
    }
}

/// One thing only the person can settle: how much of it, why, and the page it is dealt with on.
struct AddQuestion: Equatable, Identifiable {
    let section: OrganizeSection
    let title: String
    /// The same among the others in a line.
    let phrase: String
    let detail: String
    /// How many things to ask it comes to, one after another (`AddAsking`); 0 for what has a page of its own.
    var asks = 0
    var id: OrganizeSection { section }

    /// Those there are, the most pressing first: photos, then the names and the checklists.
    static func all(counts: [InboxCategory: Int], unplaced: UnplacedPhotos, missing: Int) -> [AddQuestion] {
        func some(_ count: Int, _ question: @autoclosure () -> AddQuestion) -> AddQuestion? { count > 0 ? question() : nil }
        let loose = unplaced.waitingCount, names = counts[.pendingMappings] ?? 0, imports = counts[.importIssues] ?? 0, conflicts = counts[.sourceConflicts] ?? 0
        return [some(loose, .init(section: .unplacedPhotos, title: L("\(loose) 张照片未归入出行", as: "title"), phrase: L("\(loose) 张照片未归入出行"), detail: why(unplaced), asks: AddAsk.photos(unplaced).count)),
                some(missing, .init(section: .missingWorks, title: L("\(missing) 张成片缺失", as: "title"), phrase: L("\(missing) 张成片缺失"), detail: L("成片文件夹中找不到文件"))),
                some(names, .init(section: .mappings, title: L("\(names) 个清单名称待对照", as: "title"), phrase: L("\(names) 个清单名称待对照"), detail: L("对照前相应记录不计入图鉴"), asks: names)),
                some(imports, .init(section: .importIssues, title: L("\(imports) 次导入未完成", as: "title"), phrase: L("\(imports) 次导入未完成"), detail: "")),
                some(conflicts, .init(section: .sourceConflicts, title: L("\(conflicts) 条记录与清单不一致", as: "title"), phrase: L("\(conflicts) 条记录与清单不一致"), detail: ""))].compactMap { $0 }
    }
    /// The day and the reason of the first photos, and how many more days there are.
    private static func why(_ unplaced: UnplacedPhotos) -> String {
        let groups = unplaced.groups.filter { $0.waiting > 0 }
        guard let first = groups.first else { return "" }
        let reason = first.date.map { OutingText.full($0) + " · " } ?? ""
        return reason + first.reason.text + (groups.count > 1 ? L(" · 共 \(groups.count) 组") : "")
    }
}
extension UnplacedPhotos.Reason {
    /// Why they went to no outing.
    var text: String {
        switch self {
        case .noOuting: L("当天没有出行")
        case .away: L("拍摄地点不在当天的出行附近")
        case .undecided(let keys): L("当天有 \(keys.count) 次出行，无法判断所属出行")
        case .future: L("日期在将来")
        case .noTime: L("无拍摄时间", as: "detail")
        }
    }
}

/// What waits for the person, on the page 添加 opens on: what can be asked one thing after another in one line, and what has
/// a page of its own under it. One of those leads there at once, several open in place.
private struct AddQuestions: View {
    @EnvironmentObject private var model: AppModel
    let questions: [AddQuestion]
    /// As it was left: back from one of them, the others are still listed.
    @State private var open = AddQuestions.wasOpen
    @MainActor private static var wasOpen = false
    /// A photo of what each is about.
    @State private var pictures: [OrganizeSection: AddPicture] = [:]
    var body: some View {
        let asked = questions.filter { $0.asks > 0 }, others = questions.filter { $0.asks == 0 }
        if !questions.isEmpty {
            VStack(spacing: 0) {
                if !asked.isEmpty { ask(asked) }
                if !asked.isEmpty, !others.isEmpty { line.padding(.horizontal, 16) }
                if !others.isEmpty { look(others, beside: !asked.isEmpty) }
            }
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card)).clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
            .task(id: others) { await find(others) }
        }
    }
    private var line: some View { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1) }
    private func ask(_ asked: [AddQuestion]) -> some View {
        let count = asked.reduce(0) { $0 + $1.asks }
        return AddStrip(title: count == 1 ? asked[0].title : L("\(count) 件事需要确认"), detail: count == 1 ? asked[0].detail : asked.map(\.phrase).joined(separator: " · "), waits: true) { EmptyView() } actions: {
            Button(count == 1 ? L("确认") : L("逐件确认")) { model.askQuestions() }.buttonStyle(.addPill(.pending, symbol: "arrow.right")).disabled(model.isBusy).accessibilityIdentifier("add.questions.ask")
        }
    }
    @ViewBuilder private func look(_ others: [AddQuestion], beside: Bool) -> some View {
        if others.count == 1, let only = others.first {
            AddStrip(title: only.title, detail: only.detail, waits: true) { EmptyView() } actions: {
                Button(L("查看")) { model.dealWith(only.section) }.buttonStyle(.addPill(.pending, symbol: "arrow.right")).disabled(model.isBusy).accessibilityIdentifier("add.questions")
            }
        } else {
            AddStrip(title: beside ? L("另有 \(others.count) 件事") : L("\(others.count) 件事需要确认"), detail: open ? "" : others.map(\.phrase).joined(separator: " · "), waits: true) { EmptyView() } actions: {
                Button(open ? L("收起") : L("查看")) { open.toggle(); Self.wasOpen = open }.buttonStyle(.addPill(.pending, symbol: open ? "chevron.up" : "chevron.down")).accessibilityIdentifier("add.questions")
            }
            AtlasDrawer(open: open) {
                VStack(spacing: 0) {
                    ForEach(others) { question in
                        Button { model.dealWith(question.section) } label: {
                            AddRow(detail: question.detail) {
                                if let picture = pictures[question.section] { AddPictureView(picture: picture, pixels: 160) } else { AddSheetMark() }
                            } title: { Text(question.title) } trailing: { AtlasIcon(symbol: "chevron.right", size: 10).foregroundStyle(AtlasStyle.Palette.faint) }
                        }
                        .buttonStyle(AtlasButtonStyle(kind: .row)).disabled(model.isBusy).accessibilityIdentifier("add.question.\(question.section)")
                        .overlay(alignment: .top) { line.padding(.leading, question.id == others.first?.id ? 0 : AddMetrics.words).padding(.trailing, question.id == others.first?.id ? 0 : AddMetrics.inset) }
                    }
                }
            }
        }
    }
    private func find(_ others: [AddQuestion]) async {
        var found: [OrganizeSection: AddPicture] = [:]
        found[.missingWorks] = (WorksFolderStatus.shared.missing.first ?? WorksFolderStatus.shared.held.first).map { .work($0.id) }
        if !Task.isCancelled { pictures = found }
    }
}

/// What 添加 opens on.
private struct AddHome: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var copies = PhotoCopyStatus.shared
    @ObservedObject private var works = WorksFolderStatus.shared
    @ObservedObject private var unplaced = UnplacedStatus.shared
    /// The shown member's outings, newest first; nil until read.
    @State private var outings: [Outing]?

    @ObservedObject private var cards = CardWatch.shared
    /// Without the room a note keeps under it: the stack here has its own.
    private func note(_ text: String) -> some View {
        ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.amber, text: text) { EmptyView() }.padding(.bottom, -AtlasStyle.Spacing.small)
    }

    var body: some View {
        let timeline = OrganizeTimeline(model: model, works: works, copies: copies), latest = timeline.newest(4)
        // What 出行 or the home page read already, until this page has read them again: another checklist flashed there first.
        let known = outings ?? (model.outingsModel.loadedPerson == model.selectedPersonID ? model.outingsModel.outings : nil)
        // An import that was given up brought nothing: the page is as it was before it.
        let blank = known?.isEmpty == true && timeline.entries.allSatisfy { $0.outcome == .cancelled }
        AddFrame(centred: blank) {
            AddTitle(title: L("拖入照片或清单"), subtitle: L("可拖到此页任意位置，种类自动分辨"), centred: true)
            AddNotes(spacing: 16, after: 16) {
                if let refusal = model.csvRefusal { note(refusal.text).accessibilityIdentifier("import.csv.refusal") }
                if cards.wasRefused { note(L("没有读取存储卡的权限。可点“选择照片…”选取存储卡，或在系统设置的“隐私与安全性 › 文件与文件夹”中允许。")).accessibilityIdentifier("add.card.refusal") }
                AddUnderway()
            }
            AddWays(big: blank, outings: known)
            if blank {
                Text(L("没有 eBird 清单时，只添加照片即可")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
                    .frame(maxWidth: .infinity).padding(.top, 16)
            }
            AddQuestions(questions: AddQuestion.all(counts: model.organizeCounts, unplaced: unplaced.found, missing: works.summaries.values.reduce(0) { $0 + $1.missing } + works.held.count)).padding(.top, 16)
            if !latest.isEmpty, !blank { AddRecent(entries: latest, outings: known ?? []).padding(.top, 24) }
        }
        .atlasRemembersScroll(page: "add", context: "home")
        .onDisappear { cards.wasRefused = false }
        .task(id: "\(model.selectedPersonID?.uuidString ?? "")|\(model.archiveDisplayRevision)") {
            guard let person = model.selectedPersonID, let found = try? await model.workspace.library().outings(personID: person), !Task.isCancelled else { return }
            outings = found
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("add.home")
    }
}

/// A batch chosen before and not finished with, on the page one came back to.
private struct AddUnderway: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var copy = PhotoCopyStatus.shared
    @ObservedObject private var cards = CardWatch.shared
    var body: some View {
        VStack(spacing: 12) {
            // One batch at a time: while another waits or is being added, the card does.
            if copy.isFree { ForEach(cards.cards) { AddCardStrip(card: $0) } }
            if let kind = copy.reading, !copy.readsAgain {
                AddStrip(title: L("正在读取所选照片…"), detail: "") { ProgressView().controlSize(.small) } actions: {
                    Button(L("取消")) { model.cancelPhotoReading() }.buttonStyle(.addPill())
                    goOn(L("查看"), .photos(kind))
                }
            } else if let pending = copy.pending {
                let count = copy.days?.count ?? pending.photoCount
                if let run = copy.run {
                    AddStrip(title: run.finished ? run.failures.isEmpty ? L("\(count) 张照片已添加") : L("\(run.failures.count) 张照片未能添加") : L("正在添加 \(count) 张照片"),
                             detail: run.finished ? run.summary : run.progress.map(AddPhotosFlow.amount) ?? "", waits: !run.failures.isEmpty) { EmptyView() } actions: { goOn(L("查看"), .photos(pending.kind)) }
                } else {
                    AddStrip(title: L("\(count) 张照片等待添加"), detail: "", waits: true) { EmptyView() } actions: {
                        Button(L("取消")) { copy.pending = nil }.buttonStyle(.addPill())
                        goOn(L("继续"), .photos(pending.kind))
                    }
                }
            }
            if model.csvFile != nil || model.isImportingCSV {
                AddStrip(title: model.isImportingCSV ? L("正在导入清单…") : L("eBird 清单等待导入"), detail: model.csvFile?.filename ?? "", waits: !model.isImportingCSV) { EmptyView() } actions: {
                    if !model.isImportingCSV { Button(L("取消")) { model.clearCSVPreview() }.buttonStyle(.addPill()).disabled(model.isBusy) }
                    goOn(model.isImportingCSV ? L("查看") : L("继续"), .csv)
                }
            }
        }
        // What is new on a card, after photos were added and for another member.
        .task(id: "\(copy.completed)|\(model.selectedPersonID?.uuidString ?? "")|\(model.originalsRevision)") { await cards.look(in: model, counts: true) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("add.underway")
    }
    private func goOn(_ title: String, _ section: OrganizeSection) -> some View {
        Button(title) { model.openOrganize(section) }.buttonStyle(.addPill(symbol: "arrow.right"))
    }
}

/// The two ways in, side by side: what one has in one's hands, pictured.
struct AddWays: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.addIsLow) private var low
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    let big: Bool
    /// Newest first; nil until read.
    let outings: [Outing]?
    var body: some View {
        // Where the words and the buttons of one do not fit on one line, the buttons go under them on both.
        ViewThatFits(in: .horizontal) { ways(stacked: false); ways(stacked: true) }
            .task(id: preference) { await model.prepareSpeciesNames(preference) }
    }
    private func ways(stacked: Bool) -> some View {
        AddColumns {
            card(stacked, L("照片"), L("存储卡、文件夹，或选好的几张"), L("选择照片"), choosePhotos) {
                LinnetPicture(kind: .original, radius: 0)
            } buttons: {
                Button(L("选择照片…"), action: choosePhotos).buttonStyle(.addPill(.main)).accessibilityIdentifier("add.photos")
            }
            card(stacked, L("eBird 清单"), model.csvBatches.first { $0.status == "completed" }.map { L("上次导入 \(ImportStatus.day($0.createdAt))") } ?? L("申请后由邮件寄来"), L("选择清单文件"), chooseChecklist) {
                sheet
            } buttons: {
                Button(L("申请下载")) { NSWorkspace.shared.open(AppModel.ebirdDownloadPage) }.buttonStyle(.addPill(symbol: "arrow.up.right")).accessibilityIdentifier("add.checklist.request")
                Button(L("选择文件…"), action: chooseChecklist).buttonStyle(.addPill(.main)).accessibilityIdentifier("add.checklist")
            }
        }
    }
    private func choosePhotos() { Task { await model.choosePhotosToAdd() } }
    private func chooseChecklist() { Task { await model.chooseObservationCSV() } }

    private func card(_ stacked: Bool, _ title: String, _ detail: String, _ action: String, _ perform: @escaping () -> Void, @ViewBuilder picture: () -> some View, @ViewBuilder buttons: () -> some View) -> some View {
        let words = VStack(alignment: .leading, spacing: 2) {
            Text(title).font(AtlasStyle.Scale.cardTitle).lineLimit(1).fixedSize()
            Text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
        }
        let actions = HStack(spacing: 8) { buttons() }
        return VStack(alignment: .leading, spacing: 0) {
            Button(action: perform) { picture().frame(height: big ? low ? 170 : 210 : low ? 108 : 140).frame(maxWidth: .infinity).clipped().contentShape(.rect).atlasPhotoHover(radius: 0) }
                .buttonStyle(AtlasPhotoButtonStyle(kind: .open)).accessibilityLabel(action)
            Group {
                if stacked { VStack(alignment: .leading, spacing: 10) { words.lineLimit(2).fixedSize(horizontal: false, vertical: true); actions }.frame(maxWidth: .infinity, alignment: .leading) }
                else { HStack(spacing: 0) { words.lineLimit(1).fixedSize(); Spacer(minLength: 10); actions } }
            }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AtlasStyle.Palette.card).clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        .disabled(model.isBusy).accessibilityElement(children: .contain)
    }
    /// One's own latest checklist; before there is one, the assistant's.
    private var sheet: AddSheet {
        guard let outings else { return AddSheet(title: Text(verbatim: " "), subtitle: " ", rows: AddSheet.blankRows) }
        guard let latest = Outing.latestComplete(outings.filter { !$0.checklists.isEmpty }) else {
            let sample = SampleChecklist.current
            return AddSheet(title: AtlasTypesetting.text(sample.place), subtitle: sample.day, rows: zip(sample.birds, SampleChecklist.counts).map { (AtlasTypesetting.text($0), String($1)) })
        }
        let birds = latest.species.enumerated().sorted { ($0.element.count ?? 0, -$0.offset) > ($1.element.count ?? 0, -$1.offset) }.prefix(5).map { _, species in
            (name: AtlasTypesetting.text(model.speciesName(scientific: species.scientificName, fileName: species.originalName, preference: preference)), count: species.countText)
        }
        return AddSheet(title: AtlasTypesetting.text(shortPlaceName(latest.placeName), region: latest.regionCode), subtitle: OutingText.full(latest.date) + L(" · \(latest.speciesCount) 种"), rows: birds)
    }
}

/// The last few things that came in, by their pictures, with the way to all of them.
private struct AddRecent: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var copies = PhotoCopyStatus.shared
    @Environment(\.addIsLow) private var low
    let entries: [OrganizeImportEntry]
    let outings: [Outing]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("最近添加")).font(AtlasStyle.Scale.cardTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { model.openOrganize(.records) } label: {
                    HStack(spacing: 4) { Text(L("全部记录")); AtlasIcon(symbol: "chevron.right", size: 10) }.font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).atlasTextHover()
                }
                .buttonStyle(.plain).accessibilityIdentifier("add.records")
            }
            HStack(alignment: .top, spacing: AddMetrics.gutter) {
                ForEach(entries) { tile($0) }
                // Fewer than four keep the width they have among four.
                ForEach(entries.count..<4, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
            }
        }
    }
    private func tile(_ entry: OrganizeImportEntry) -> some View {
        let words = AddRecordWords(entry, checklists: model.importedChecklists[entry.id] ?? [], record: copies.records.first { $0.id == entry.id }, outings: outings)
        return Button { model.openOrganize(entry.section) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: low ? 96 : 118).frame(maxWidth: .infinity).overlay { picture(entry, words.title) }.clipped()
                    .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card)).atlasPhotoHover(radius: AtlasStyle.Radius.card)
                Text(words.title).font(AtlasStyle.Scale.body.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.ink).lineLimit(1).padding(.top, 8)
                Text(words.detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).padding(.top, 2)
            }
            .monospacedDigit().contentShape(.rect)
        }
        .buttonStyle(AtlasPhotoButtonStyle(kind: .open)).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine).accessibilityIdentifier("add.recent")
    }
    @ViewBuilder private func picture(_ entry: OrganizeImportEntry, _ title: String) -> some View {
        if entry.kind == .csv { AddSheet(title: Text(ImportStatus.day(entry.stamp)), subtitle: title, rows: AddSheet.blankRows, small: true) } else { AddRecordPicture(entry: entry, pixels: 440) }
    }
}
