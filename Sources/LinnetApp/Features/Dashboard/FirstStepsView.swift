import LinnetCore
import SwiftUI

/// How far a member has got with what the app begins with. A step counts as done by what is there, however it came: photos already in the
/// chosen folders tick it too. An outing comes of a checklist or of photos; after that the way is one.
struct FirstStepsState: Equatable {
    var outings = 0
    var species = 0
    var originals = 0
    /// Outings with originals placed in them.
    var placed = 0
    /// Outings whose photos all have their species: one is enough to know how it goes.
    var identified = 0
    /// The newest with photos to identify.
    var next: OutingKey?
    /// The photos in outings that have no species yet.
    var waiting = 0
    var works = 0
    enum Step: Int, CaseIterable { case photos = 1, identify, works }
    /// Nothing at all: the two ways to begin are shown instead of the steps.
    var isBlank: Bool { outings == 0 && originals == 0 && works == 0 }
    func isDone(_ step: Step) -> Bool {
        switch step { case .photos: placed > 0 || next != nil || identified > 0 || originals == 0 && works > 0 && outings > 0; case .identify: identified > 0; case .works: works > 0 }
    }
    /// The one to do now; none once all are done.
    var current: Step? { isThrough ? nil : Step.allCases.first { !isDone($0) } }
    /// An outing is done once it is identified, and finished photos are there. Whoever has only those needs no originals.
    var isThrough: Bool { isDone(.identify) && isDone(.works) }
    /// There are photos and none is of an outing, so there is none to identify: they are put in outings first.
    var needsOutings: Bool { !isDone(.photos) && originals + works > 0 }
    var title: String {
        switch current {
        case .photos: needsOutings ? outings == 0 ? L("接下来，用照片创建出行") : L("接下来，将照片归入出行") : L("接下来，添加拍摄的照片")
        case .identify: L("接下来，鉴定照片中的鸟")
        case .works, nil: L("最后，添加后期完成的成片")
        }
    }
    var subtitle: String {
        switch current {
        case .photos: needsOutings ? L("归入出行后即可鉴定") : L("已有 \(outings.grouped) 次出行 · \(species.grouped) 种")
        // With finished photos there already, it is they that brought this step back, or their originals that are still to be done.
        case .identify: works > 0 && waiting > 0 ? L("尚有 \(waiting) 张照片待鉴定") : L("确认的鸟种计入图鉴")
        case .works, nil: L("暂时没有成片时可以跳过")
        }
    }
    var photosLine: String {
        if isDone(.photos) { return originals > 0 ? L("已归入 \(max(placed, 1).grouped) 次出行 · \(originals.grouped) 张") : L("已添加 \(works) 张") }
        return needsOutings ? L("\((originals + works).grouped) 张，尚未归入出行") : L("按拍摄日期归入出行")
    }
    var identifyLine: String { identified > 0 ? L("已鉴定完 \(identified.grouped) 次出行") : L("自动识别，逐组确认") }
    var worksLine: String { works > 0 ? L("已添加 \(works) 张") : L("后期处理并导出，确认物种后计入图鉴") }
}

/// The home page of a member who has just begun: the assistant's pictures again, now as steps. It gives way to the
/// usual page once an outing is identified and finished photos are there or left out; the other pages are there all along.
struct FirstStepsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var outings: OutingsModel
    let finished: () -> Void
    /// Kept between visits, so coming back does not begin from the first step again.
    private static var remembered: (key: String, state: FirstStepsState)?
    @State private var read: (key: String, state: FirstStepsState)? = Self.remembered

    private var key: String { (model.snapshot?.manifest.libraryID.uuidString ?? "") + "|" + (model.selectedPersonID?.uuidString ?? "") }
    private var state: FirstStepsState? { read?.key == key ? read?.state : nil }

    var body: some View {
        Group {
            if let state { if state.isBlank { HomeBegin() } else { page(state) } } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: "\(key)|\(model.archiveDisplayRevision)|\(model.originalsRevision)|\(outings.originalsSeen)|\(model.photoTotal)|\(model.isBusy)|\(model.isEnrichingAfterImport)") { await load() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("home.firstSteps")
    }

    private func page(_ state: FirstStepsState) -> some View {
        VStack(spacing: 0) {
            Text(state.title).font(AtlasStyle.Scale.pageTitle).accessibilityAddTraits(.isHeader)
            // The buttons that add photos wait for the names meanwhile: it says so, as 图鉴 and 统计 do.
            Text(model.isEnrichingAfterImport ? L("正在取得物种名称与分类…") : state.subtitle).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 8)
            // As wide as the two cards it began with, on the same edges.
            HStack(alignment: .top, spacing: AddMetrics.gutter) {
                card(.photos, state, L("照片"), line: state.photosLine) { LinnetPicture(kind: .original, marked: true, radius: AtlasStyle.Radius.control) } actions: {
                    if state.isDone(.photos) { visit(L("查看出行", as: "all")) }
                    else if state.needsOutings { action(state.outings == 0 ? L("创建出行") : L("归入出行"), current: state.current == .photos) { model.openUnplacedPhotos() } }
                    else { action(L("添加照片"), current: state.current == .photos) { Task { await model.choosePhotosToAdd() } } }
                }
                card(.identify, state, L("鉴定照片"), line: state.identifyLine) { NamedLinnet() } actions: {
                    if state.isDone(.identify) { visit(L("查看出行", as: "all")) }
                    else {
                        action(L("开始鉴定"), current: state.current == .identify) {
                            guard let next = state.next else { return }
                            model.outingRequest = .desk(next); model.navigate(to: .outings)
                        }.disabled(state.next == nil)
                    }
                }
                card(.works, state, L("成片"), line: state.worksLine) { LinnetPicture(kind: .work, radius: AtlasStyle.Radius.control) } actions: {
                    action(L("添加成片"), current: state.current == .works) { Task { await model.chooseWorksToAdd() } }
                }
            }
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: AddMetrics.width).padding(.top, 24)
            Button(L("跳过")) { end() }.buttonStyle(AtlasTintedButtonStyle(height: 24)).padding(.top, 16).accessibilityIdentifier("home.step.skip")
        }
        .padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func card(_ step: FirstStepsState.Step, _ state: FirstStepsState, _ title: String, line: String,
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
            Text(line).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8).padding(.bottom, 12).padding(.horizontal, 2)
            Spacer(minLength: 0)
            // One under the other where a card is too narrow for both.
            ViewThatFits(in: .horizontal) { HStack(spacing: 6) { actions() }; VStack(alignment: .leading, spacing: 6) { actions() } }.padding(.horizontal, 2).padding(.bottom, 2)
        }
        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card + 1.5).strokeBorder(AtlasStyle.Palette.blue.opacity(0.55), lineWidth: 1.5).padding(-1.5).opacity(current ? 1 : 0).allowsHitTesting(false) }
        .accessibilityElement(children: .contain).accessibilityLabel(title + (done ? L("，已完成") : current ? L("，当前一步") : "")).accessibilityIdentifier("home.step.\(step.rawValue)")
    }
    private func action(_ title: String, current: Bool, perform: @escaping () -> Void) -> some View {
        Button(title, action: perform).buttonStyle(AtlasTintedButtonStyle(role: current ? .main : .plain, height: 24))
            .disabled(model.holdsPageActions)
    }
    private func visit(_ title: String) -> some View {
        Button(title) { model.navigate(to: .outings) }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right", height: 24)).disabled(!model.allowsNavigation && model.tourStep == nil)
    }

    // MARK: Reading

    private func load() async {
        guard !model.isBusy || model.isEnrichingAfterImport, let person = model.selectedPersonID, model.snapshot != nil else { return }
        let key = key
        await outings.load(model, detail: false)
        guard !Task.isCancelled, key == self.key else { return }
        var next = FirstStepsState()
        next.outings = outings.outings.listCount
        next.species = Set(outings.outings.flatMap(\.species).compactMap { WrittenSpecies.of($0.scientificName) }).count
        if let store = try? await model.workspace.library() {
            var filter = PhotoBrowseFilter(); filter.mediaRole = .personal; filter.personID = person
            next.works = ((try? await store.photoCountsByCaptureYear(filter)) ?? [:]).values.reduce(0, +)
        }
        // What is known already first: looking through a large folder for the first time takes a while.
        if state == nil || next.current != state?.current { set(next, key) }
        let held = await outings.held(by: person)
        next.originals = held.originals; next.placed = held.placed; next.identified = held.identified; next.next = held.next; next.waiting = held.waiting
        guard !Task.isCancelled, key == self.key else { return }
        set(next, key)
        if next.isThrough { end() }
        // For the page its button opens, which until it had read them said that every photo was in an outing.
        else if next.needsOutings { await outings.readUnplaced(model, writes: false) }
    }
    private func end() {
        guard let person = model.selectedPersonID, let library = model.snapshot?.manifest.libraryID else { return }
        FirstSteps.finish(library, person); finished()
    }
    private func set(_ next: FirstStepsState, _ key: String) {
        var next = next
        // Until the folder is read, the originals keep what was known.
        if next.originals == 0, let known = state { next.originals = known.originals; next.placed = known.placed; next.identified = known.identified; next.next = known.next; next.waiting = known.waiting }
        read = (key, next); Self.remembered = (key, next)
    }
}

/// The bird close by, with its name on it as on an identified photo.
struct NamedLinnet: View {
    var radius = AtlasStyle.Radius.control
    var body: some View {
        LinnetPicture(kind: .original, crop: LinnetPicture.close, radius: radius).overlay(alignment: .bottomLeading) {
            AtlasPhotoTag { HStack(spacing: 4) { AtlasIcon(symbol: "checkmark.circle", size: 12); Text(SampleChecklist.current.birds[0]) } }
        }
        .accessibilityHidden(true)
    }
}

/// The home page before there is anything: the same two cards as on 添加, in the same order.
struct HomeBegin: View {
    var body: some View {
        VStack(spacing: 0) {
            Text(L("从一次出行开始")).font(AtlasStyle.Scale.pageTitle).accessibilityAddTraits(.isHeader)
            Text(L("由照片或 eBird 清单创建，以后可随时补上另一种")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 8)
            AddWays(big: true, outings: []).frame(maxWidth: AddMetrics.width).padding(.top, 24)
        }
        .padding(.horizontal, AddMetrics.margin).frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain).accessibilityIdentifier("home.begin")
    }
}

/// The same for a member who left the first steps, or never had them: once photos are there, what is to be done with them.
struct HomeBlank: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var unplaced = UnplacedStatus.shared
    @State private var isRead = false
    var body: some View {
        Group { if !isRead { Color.clear } else if unplaced.found.count > 0 { NothingYet(title: L("尚无出行"), symbol: "house") } else { HomeBegin() } }
            .task(id: "\(model.selectedPersonID?.uuidString ?? "")|\(model.originalsRevision)") {
                guard model.selectedPersonID != nil else { return }
                await model.outingsModel.readUnplaced(model, writes: false); if !Task.isCancelled { isRead = true }
            }
    }
}
