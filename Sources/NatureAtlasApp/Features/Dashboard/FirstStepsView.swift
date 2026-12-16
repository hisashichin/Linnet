import NatureAtlasCore
import SwiftUI

/// How far a member has got with the three steps the app begins with. A step counts as done by what is there, however it
/// came: photos already in the chosen folders tick it too.
struct FirstStepsState: Equatable {
    var outings = 0
    var species = 0
    /// The latest outing, shown as the first card's picture once there is one.
    var latest: Outing?
    var originals = 0
    /// Outings with originals placed in them.
    var placed = 0
    var works = 0
    enum Step: Int, CaseIterable { case checklists = 1, originals, works }
    func isDone(_ step: Step) -> Bool {
        switch step { case .checklists: outings > 0; case .originals: originals > 0; case .works: works > 0 }
    }
    /// The one to do now; none once all are done.
    var current: Step? { Step.allCases.first { !isDone($0) } }
    var title: String {
        switch current { case .checklists: "从一份 eBird 清单开始"; case .originals: "接下来，添加拍到的原片"; case .works, nil: "最后，添加修好的成片" }
    }
    var subtitle: String {
        switch current {
        case .checklists: "完成三步后，图鉴中就有自己拍的鸟"
        case .originals: "已有 \(outings.formatted(.number.grouping(.never))) 次出行 · \(species.formatted(.number.grouping(.never))) 种" + (works > 0 ? "" : "，尚无照片")
        case .works, nil: "完成后，首页将显示每年的照片和新增物种"
        }
    }
    var originalsLine: String {
        guard originals > 0 else { return "从存储卡或文件夹添加，归入当天出行" }
        return placed > 0 ? "已归入 \(placed.formatted(.number.grouping(.never))) 次出行 · \(originals.formatted(.number.grouping(.never))) 张" : "\(originals.formatted(.number.grouping(.never))) 张，尚未归入出行"
    }
}

/// The home page of a member who has just begun: the assistant's three pictures again, now as steps. It gives way to the
/// usual page once all three are done; the other pages are there all along.
struct FirstStepsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var outings: OutingsModel
    let finished: () -> Void
    /// Kept between visits, so coming back does not begin from the first step again.
    private static var remembered: (key: String, state: FirstStepsState)?
    @State private var read: (key: String, state: FirstStepsState)? = Self.remembered
    @State private var importing = false
    @State private var problem: String?
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic

    private var key: String { (model.snapshot?.manifest.libraryID.uuidString ?? "") + "|" + (model.selectedPersonID?.uuidString ?? "") }
    private var state: FirstStepsState? { read?.key == key ? read?.state : nil }

    var body: some View {
        Group {
            if let state { page(state) } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: preference) { await model.prepareSpeciesNames(preference) }
        .task(id: "\(key)|\(model.archiveDisplayRevision)|\(model.originalsRevision)|\(model.photoTotal)|\(model.isBusy)|\(model.isEnrichingAfterImport)") { await load() }
        .onChange(of: key) { _, _ in problem = nil }
        .accessibilityElement(children: .contain).accessibilityIdentifier("home.firstSteps")
    }

    private func page(_ state: FirstStepsState) -> some View {
        VStack(spacing: 0) {
            Text(state.title).font(AtlasStyle.Scale.pageTitle).accessibilityAddTraits(.isHeader)
            Text(state.subtitle).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 8)
            HStack(alignment: .top, spacing: AtlasStyle.cardGap) {
                card(.checklists, state, "eBird 清单", line: problem ?? state.latest.map { "最近一次：" + day($0) } ?? "收到 eBird 的邮件后，导入下载的文件", failed: problem != nil) {
                    if let latest = state.latest { checklist(latest) } else { BlankChecklist() }
                } actions: {
                    if state.isDone(.checklists) { visit("查看出行") }
                    else {
                        action(importing ? "正在导入…" : "导入 eBird 清单", current: true) { Task { await importDownload() } }.disabled(importing)
                        Button("申请下载") { NSWorkspace.shared.open(AppModel.ebirdDownloadPage) }
                            .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.ink, symbol: "arrow.up.right", height: 24))
                    }
                }
                card(.originals, state, "原片", line: state.originalsLine) { HeronPicture(kind: .original, marked: true, radius: AtlasStyle.Radius.control) } actions: {
                    if state.isDone(.originals) { visit("查看出行") }
                    else { action("添加原片", current: state.current == .originals) { Task { await model.chooseOriginalsToAdd() } } }
                }
                card(.works, state, "成片", line: "修好或直出的照片，确认物种后计入图鉴") { HeronPicture(kind: .work, radius: AtlasStyle.Radius.control) } actions: {
                    action("添加成片", current: state.current == .works) { Task { await model.chooseWorksToAdd() } }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 900).padding(.top, 24)
        }
        .padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func card(_ step: FirstStepsState.Step, _ state: FirstStepsState, _ title: String, line: String, failed: Bool = false,
                      @ViewBuilder picture: () -> some View, @ViewBuilder actions: () -> some View) -> some View {
        let done = state.isDone(step), current = state.current == step
        return VStack(alignment: .leading, spacing: 0) {
            // A step still ahead is drawn in grey.
            picture().frame(height: 150).frame(maxWidth: .infinity).grayscale(done || current ? 0 : 1).opacity(done || current ? 1 : 0.5)
            HStack(spacing: 8) {
                if done { AtlasIcon(symbol: "checkmark.circle", size: 22).foregroundStyle(AtlasStyle.Palette.blue) } else { StepNumber(number: step.rawValue, current: current) }
                Text(title).font(AtlasStyle.Scale.cardTitle)
            }
            .padding(.top, 12).padding(.horizontal, 2)
            Text(line).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(failed ? AtlasStyle.Palette.red : AtlasStyle.Palette.soft)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8).padding(.bottom, 12).padding(.horizontal, 2)
            Spacer(minLength: 0)
            HStack(spacing: 6) { actions() }.padding(.horizontal, 2).padding(.bottom, 2)
        }
        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card + 1.5).strokeBorder(AtlasStyle.Palette.blue.opacity(0.55), lineWidth: 1.5).padding(-1.5).opacity(current ? 1 : 0).allowsHitTesting(false) }
        .accessibilityElement(children: .contain).accessibilityLabel(title + (done ? "，已完成" : current ? "，当前一步" : "")).accessibilityIdentifier("home.step.\(step.rawValue)")
    }
    private func action(_ title: String, current: Bool, perform: @escaping () -> Void) -> some View {
        Button(title, action: perform).buttonStyle(AtlasTintedButtonStyle(tint: current ? AtlasStyle.Palette.blue : AtlasStyle.Palette.ink, height: 24))
            .disabled(model.holdsPageActions)
    }
    private func visit(_ title: String) -> some View {
        Button(title) { model.navigate(to: .outings) }.buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.ink, height: 24)).disabled(!model.allowsNavigation && model.tourStep == nil)
    }
    private func day(_ outing: Outing) -> String { OutingText.full(outing.date) }
    private func checklist(_ outing: Outing) -> some View {
        // The commonest few, as a checklist is remembered.
        let birds = outing.species.enumerated().sorted { ($0.element.count ?? 0, -$0.offset) > ($1.element.count ?? 0, -$1.offset) }.prefix(4).map { _, species -> (name: Text, count: String) in
            (AtlasTypesetting.text(model.speciesName(scientific: species.scientificName, fileName: species.originalName, preference: preference)), species.countText)
        }
        return ChecklistPicture(place: AtlasTypesetting.text(locationNameParts(outing.placeName).primary, region: outing.regionCode),
                                day: day(outing) + " · \(outing.species.count) 种", birds: birds, radius: AtlasStyle.Radius.control)
    }

    // MARK: Reading

    private func load() async {
        guard !model.isBusy || model.isEnrichingAfterImport, let person = model.selectedPersonID, let library = model.snapshot?.manifest.libraryID else { return }
        let key = key
        await outings.load(model, detail: false)
        guard !Task.isCancelled, key == self.key else { return }
        var next = FirstStepsState()
        next.outings = outings.outings.count
        next.latest = outings.outings.max { $0.date < $1.date }
        next.species = Set(outings.outings.flatMap(\.species).compactMap { DownloadSummary.species($0.scientificName) }).count
        if let store = try? await model.workspace.library() {
            var filter = PhotoBrowseFilter(); filter.mediaRole = .personal; filter.personID = person
            next.works = ((try? await store.photoCountsByCaptureYear(filter)) ?? [:]).values.reduce(0, +)
        }
        // What is known already first: looking through a large folder for the first time takes a while.
        if state == nil || next.current != state?.current { set(next, key) }
        (next.originals, next.placed) = await outings.originalsHeld(by: person)
        guard !Task.isCancelled, key == self.key else { return }
        set(next, key)
        if next.current == nil { FirstSteps.finish(library, person); finished() }
    }
    private func set(_ next: FirstStepsState, _ key: String) {
        var next = next
        // Until the folder is read, the originals keep what was known.
        if next.originals == 0, let known = state { next.originals = known.originals; next.placed = known.placed }
        read = (key, next); Self.remembered = (key, next)
    }

    /// The first download is written at once; anything that needs looking at goes to 整理's check page.
    private func importDownload() async {
        guard let person = model.currentPerspectivePerson, !importing else { return }
        let panel = AppModel.ebirdDownloadPanel(for: model.perspectivePeople.count > 1 ? person.displayName : nil)
        guard await panel.begin() == .OK, let url = panel.url else { return }
        importing = true; problem = nil
        defer { importing = false }
        do {
            let file = try await Task.detached(priority: .userInitiated) { try ObservationCSVImporter.read(url) }.value
            let summary = DownloadSummary(file)
            if summary.problems > 0, file.format == .ebirdMyData { await model.prepareObservationCSV(url); return }
            if let refusal = SetupModel.refusal(file, summary) { problem = refusal; return }
            _ = try await model.importFirstDownload(file, for: person) { _ in }
            await model.refresh()
            // The card turns to the latest outing now; the names go on being fetched behind it.
            importing = false
            await model.enrichImportedTaxonomyIfEnabled()
        } catch { problem = model.describe(error) }
    }
}

/// The first card before there is a checklist: its lines, empty.
private struct BlankChecklist: View {
    var body: some View {
        ChecklistLines(rows: 4, radius: AtlasStyle.Radius.control) {
            VStack(alignment: .leading, spacing: 8) { line(104, 8, 0.16); line(68, 8, 0.16) }.padding(.vertical, 5)
        } row: { index in
            HStack { line([76, 56, 66, 60][index], 7, 0.1); Spacer(minLength: 0); line(14, 7, 0.1) }
        }
    }
    private func line(_ width: CGFloat, _ height: CGFloat, _ strength: Double) -> some View {
        Capsule().fill(AtlasStyle.Palette.ink.opacity(strength)).frame(width: width, height: height)
    }
}
