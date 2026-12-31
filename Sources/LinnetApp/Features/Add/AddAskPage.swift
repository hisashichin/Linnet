import LinnetCore
import SwiftUI

/// What needs the person, one thing on a screen: what it is about at the left, the answers at the right, the likeliest first.
/// One can always be left for later, and the one before gone back to.
struct AddAskPage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var asking = AddAsking.shared
    @ObservedObject private var unplaced = UnplacedStatus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        AddFrame(centred: asking.isReady && asking.step == nil) {
            if !asking.isReady || asking.person != model.selectedPersonID {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 120)
            } else if let step = asking.step {
                head(step).padding(.bottom, 24)
                AddAskOne(step: step).id(step.id).transition(.opacity)
            } else { done }
        }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.turn, reduceMotion: reduceMotion), value: asking.step?.id)
        .task(id: model.selectedPersonID) { if asking.person != model.selectedPersonID { await asking.begin(asking.first, in: model) } else { await asking.resume(in: model) } }
        .onChange(of: asking.isReady && asking.step == nil) { _, through in if through { Task { await asking.tellTheRest(of: model) } } }
        .onDisappear { let model = model; Task { await AddAsking.shared.tellTheRest(of: model) } }
        .accessibilityElement(children: .contain).accessibilityIdentifier("add.asking")
    }

    private func head(_ step: AddAsking.Step) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L("第 \(asking.index + 1) 件，共 \(asking.total) 件")).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).accessibilityIdentifier("add.asking.place")
                Spacer(minLength: 8)
                Button(L("上一件")) { asking.previous() }.buttonStyle(.addPill()).disabled(asking.index == 0 || asking.working != nil).accessibilityIdentifier("add.asking.previous")
                Button(L("以列表查看")) { model.openOrganize(step.ask.kind == .photos ? .unplacedPhotos : .mappings) }.buttonStyle(.addPill(symbol: "arrow.right")).disabled(asking.working != nil).accessibilityIdentifier("add.asking.list")
            }
            GeometryReader { proxy in
                Capsule().fill(AtlasStyle.Palette.ink.opacity(0.1)).overlay(alignment: .leading) {
                    Capsule().fill(AtlasStyle.Palette.blue).frame(width: proxy.size.width * CGFloat(asking.index + 1) / CGFloat(max(1, asking.total)))
                }
            }
            .frame(height: 4).accessibilityHidden(true)
        }
    }

    private var done: some View {
        VStack(spacing: 0) {
            AtlasIcon(symbol: "checkmark.circle", size: 36).foregroundStyle(AtlasStyle.Palette.blue).padding(.bottom, 12)
            AddTitle(title: asking.left == 0 ? L("全部确认完毕") : L("已确认 \(asking.settled) 件"), subtitle: asking.left == 0 ? "" : L("\(asking.left) 件留待以后"), centred: true)
            HStack(spacing: 12) {
                if !asking.steps.isEmpty { Button(L("上一件")) { asking.previous() }.buttonStyle(AddActionStyle()).accessibilityIdentifier("add.asking.previous") }
                Button(L("完成")) { model.leaveOrganizePage() }.buttonStyle(AddActionStyle(main: true)).keyboardShortcut(.defaultAction).accessibilityIdentifier("add.asking.done")
            }
            .padding(.top, 24)
        }
        .frame(maxWidth: .infinity)
    }
}

/// One thing: its picture over two columns, the question and its answers over the other two.
private struct AddAskOne: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var asking = AddAsking.shared
    @ObservedObject private var unplaced = UnplacedStatus.shared
    @Environment(\.addIsLow) private var low
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    let step: AddAsking.Step
    /// A photo of each outing among the answers.
    @State private var pictures: [OutingKey: AddPicture] = [:]
    /// Those without one are known.
    @State private var looked = false
    /// The second click of a double one falls on the thing that comes next, in the same place: for a moment it answers nothing.
    @State private var listens = false
    /// The answer that leads to a choice of its own, while that is open.
    @State private var open: AddAnswer.Act?
    private var names: OutingNames { OutingNames(preference: preference, common: model.outingsModel.commonNames) }

    var body: some View {
        let answers = answers
        AddBeside(count: 2, inset: 0, top: true) {
            picture.frame(height: low ? 290 : 346).clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
            VStack(alignment: .leading, spacing: 0) {
                question.font(AtlasStyle.Scale.date).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                ForEach(lines, id: \.self) { line($0).font(AtlasStyle.Scale.body).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 4) }
                VStack(spacing: low ? 6 : 8) { ForEach(answers) { row($0) } }.padding(.top, low ? 12 : 16)
                if let error = asking.error { ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.red, text: error) { EmptyView() }.padding(.top, 8) }
                HStack(spacing: 8) {
                    Button(step.answer == nil ? L("以后再说") : L("下一件")) { goOn() }.buttonStyle(AddActionStyle()).accessibilityIdentifier("add.asking.later")
                    if let all { Button(all.title) { Task { await all.run() } }.buttonStyle(AddActionStyle()).accessibilityIdentifier("add.asking.all") }
                    if asking.working == AddAsking.many { ProgressView().controlSize(.small) }
                }
                .disabled(busy).padding(.top, low ? 12 : 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading).allowsHitTesting(listens)
        }
        .task { try? await Task.sleep(for: .milliseconds(350)); listens = true }
        .task(id: step.id) { if step.ask.kind == .names { await asking.check(in: model) } }
        .task(id: answers.map(\.id)) {
            let keys = answers.compactMap { if case .outing(let key) = $0.act { key } else { nil } }
            if !keys.isEmpty { pictures = await model.outingsModel.pictures(of: keys, in: model); looked = true }
        }
        .task(id: preference) { _ = model.outingsModel.installedModel(); await model.outingsModel.loadNames(preference.language()) }
    }
    private var busy: Bool { asking.working != nil || model.isBusy }
    /// Left for later: the next, or back where one came from when nothing was answered and nothing is left to show.
    private func goOn() {
        asking.next()
        if asking.step == nil, asking.settled == 0 { model.leaveOrganizePage() }
    }

    // MARK: What is asked

    @ViewBuilder private var picture: some View {
        switch step.ask {
        case .photos(let group):
            let files = group.originals.isEmpty ? AddMosaic.picks(group.works, 4).map { AddPicture.work($0.photoID) }
                : AddMosaic.picks(group.originals, 4).compactMap { photo in (root?.appendingPathComponent(photo.path)).map(AddPicture.file) }
            VStack(spacing: 4) {
                AddPictureView(picture: files.first, pixels: 900)
                if files.count == 2 { AddPictureView(picture: files[1], pixels: 900) }
                else if files.count > 2 { HStack(spacing: 4) { ForEach(files.dropFirst(), id: \.self) { AddPictureView(picture: $0, pixels: 300) } }.frame(height: low ? 72 : 86) }
            }
        case .name(let mapping): sheet(mapping)
        }
    }
    private var root: URL? { model.selectedPersonID.flatMap(model.outingsModel.savedRoot) }
    /// The latest checklist the name is on, it standing out among the others.
    private func sheet(_ mapping: TaxonSourceMapping) -> some View {
        func isIt(_ species: OutingSpecies) -> Bool { species.scientificName.caseInsensitiveCompare(mapping.fields.originalScientificName) == .orderedSame }
        let outing = asking.outings.first { $0.fromPhotos == nil && $0.species.contains(where: isIt) }, all = outing?.species ?? []
        let place = all.firstIndex(where: isIt) ?? 0, from = max(0, min(place - 3, all.count - 8))
        let rows = all.isEmpty ? AddSheet.blankRows : all[from..<min(all.count, from + 8)].map { species in
            (name: isIt(species) ? Text(species.originalName).bold() : AtlasTypesetting.text(names.species(species)).foregroundStyle(AtlasStyle.Palette.soft), count: species.countText)
        }
        return AddSheet(title: outing.map { AtlasTypesetting.text(shortPlaceName($0.placeName), region: $0.regionCode) } ?? Text(mapping.fields.originalScientificName),
                        subtitle: outing.map { OutingText.dated(OutingText.full($0.date), OutingText.weekday($0.date)) } ?? "", rows: rows)
    }
    private var question: Text {
        switch step.ask {
        case .photos(let group):
            step.ask.asksDay ? Text(group.count == 1 ? L("这张照片是哪一天拍的？") : L("这 \(group.count) 张照片是哪一天拍的？"))
                : Text(group.count == 1 ? L("这张照片属于哪一次出行？") : L("这 \(group.count) 张照片属于哪一次出行？"))
        case .name(let mapping): Text(L("“\(mapping.fields.originalScientificName)”是哪种鸟？"))
        }
    }
    /// What stands on one line where there is room, else a line for each: broken by itself, the second left a word or two behind.
    private func line(_ parts: [String]) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(parts.joined(separator: " · ")).lineLimit(1).fixedSize()
            VStack(alignment: .leading, spacing: 4) { ForEach(parts, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) } }
        }
    }
    private var lines: [[String]] {
        switch step.ask {
        case .photos(let group):
            guard let date = group.date else { return [[L("照片中没有拍摄时间")]] }
            if group.reason == .future { return [[L("相机记录的日期是 \(OutingText.full(date))，晚于今天")]] }
            let span = group.start.map { start in group.end.map { $0 == start ? start : start + "–" + $0 } ?? start }
            return [[OutingText.dated(OutingText.full(date), OutingText.weekday(date)), span].compactMap { $0 }, [group.reason.text.prefix(1).uppercased() + group.reason.text.dropFirst()]]
        case .name(let mapping):
            let check = asking.checks.flatMap { NameCheckIndex.check($0, mapping.fields) }, common = mapping.fields.originalCommonName.flatMap { $0.isEmpty ? nil : L("清单中写作“\($0)”") }
            // What the table has against it comes a moment later, on the same line: nothing under it moves.
            let against = check.flatMap { $0.automatic ? nil : $0.reason }.map(NameCheckIndex.title)
            return [[common, against].compactMap { $0 }, [L("对照前相应记录不计入图鉴")]].filter { !$0.isEmpty }
        }
    }

    // MARK: The answers

    private var answers: [AddAnswer] {
        switch step.ask {
        case .photos(let group): AddAnswer.of(group, outings: asking.outings, near: step.near, likely: step.likely ?? unplaced.likely)
        case .name(let mapping):
            AddAnswer.of(mapping, check: asking.checks.flatMap { NameCheckIndex.check($0, mapping.fields) }, taxa: asking.taxa, labels: model.outingsModel.labels) { called($0) }
        }
    }
    private func called(_ choice: PhotoAssociationPicker.Choice) -> String { PhotoAssociationPicker.name(choice, names: names, labels: model.outingsModel.labels) }
    /// The same answer for all there are of its kind.
    private var all: (title: String, run: () async -> Void)? {
        switch step.ask {
        case .photos(let group):
            let many = asking.makeable.count
            return step.answer == nil && group.makesOuting && many > 1 ? (L("全部创建为出行（\(many) 次）"), { await asking.makeAll(in: model) }) : nil
        case .name: return step.answer == nil && asking.automatic > 1 ? (L("按分类表确认 \(asking.automatic) 个"), { await asking.nameAll(in: model) }) : nil
        }
    }

    private func row(_ answer: AddAnswer) -> some View {
        let chosen = step.answer == answer.id, detail = chosen ? step.said ?? answer.detail : answer.detail
        return Button { choose(answer) } label: {
            HStack(spacing: 12) {
                if case .outing(let key) = answer.act { Group { if pictures[key] == nil, looked { AddSheetMark() } else { AddPictureView(picture: pictures[key], pixels: 160) } }.frame(width: 44, height: 36).clipShape(.rect(cornerRadius: AtlasStyle.Radius.thumbnail)) }
                VStack(alignment: .leading, spacing: 2) {
                    AtlasTypesetting.text(answer.title).font(AtlasStyle.Scale.body.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.ink)
                    if !detail.isEmpty { AtlasTypesetting.text(detail).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
                }
                .monospacedDigit().lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if asking.working == answer.id { ProgressView().controlSize(.small) } else if chosen { AtlasIcon(symbol: "checkmark.circle", size: 15).foregroundStyle(AtlasStyle.Palette.blue) }
            }
            .padding(.horizontal, AddMetrics.inset).frame(height: low ? 46 : 52).contentShape(.rect)
        }
        .buttonStyle(AddAnswerStyle(leads: chosen || step.answer == nil && answer.isBest)).disabled(busy)
        .atlasFloatingMenu(isPresented: Binding { open == answer.act } set: { if !$0, open == answer.act { open = nil } }, width: width(answer.act)) { menu(answer) }
        .accessibilityAddTraits(chosen ? .isSelected : []).accessibilityIdentifier("add.answer." + answer.id)
    }
    private func choose(_ answer: AddAnswer) {
        if open != answer.act { open = nil }
        switch answer.act {
        case .outing(let key): if let outing = asking.outings.first(where: { $0.id == key }) { Task { await asking.put(answer.id, into: outing, in: model) } }
        case .make: Task { await asking.make(answer.id, in: model) }
        case .species(let choice): Task { await asking.name(answer.id, as: choice, called: answer.title, in: model) }
        case .other, .day, .clock, .search: open = open == answer.act ? nil : answer.act
        }
    }
    private func width(_ act: AddAnswer.Act) -> CGFloat? { switch act { case .other, .search: 360; case .clock: CameraClockEditor.width; default: nil } }
    @ViewBuilder private func menu(_ answer: AddAnswer) -> some View {
        switch (answer.act, step.ask.group) {
        case (.other, let group?): OutingChooser(date: group.date, first: group.undecided) { outing in open = nil; Task { await asking.put(answer.id, into: outing, in: model) } }.environmentObject(model)
        case (.day, let group?): CaptureTimeEditor(group: group) { time in open = nil; Task { await asking.date(time, in: model) } }
        case (.clock, let group?):
            CameraClockChooser(cameras: CameraTimes.of(group.originals, works: group.works) { photo in root?.appendingPathComponent(photo.path) }, model: model, close: { open = nil }) { camera, shift in
                open = nil; Task { await asking.shift(camera.id, by: shift, in: model) }
            }
        case (.search, _): AddSpeciesSearch(taxa: asking.taxa, labels: model.outingsModel.labels, names: names) { choice in open = nil; Task { await asking.name(answer.id, as: choice, called: called(choice), in: model) } }
        default: EmptyView()
        }
    }
}

/// An answer: a card that is clicked, the one that leads outlined in blue.
private struct AddAnswerStyle: ButtonStyle {
    let leads: Bool
    func makeBody(configuration: Configuration) -> some View { Plate(configuration: configuration, leads: leads) }
    private struct Plate: View {
        let configuration: ButtonStyleConfiguration
        let leads: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: AtlasStyle.Radius.card, style: .continuous)
            configuration.label
                .background { ZStack { shape.fill(AtlasStyle.Palette.card); shape.fill(AtlasStyle.Palette.ink.opacity(configuration.isPressed ? AtlasStyle.Fill.press : hovered && enabled ? AtlasStyle.Fill.rest : 0)) } }
                .overlay { if leads { shape.strokeBorder(AtlasStyle.Palette.blue, lineWidth: 1.5) } }
                .contentShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                .atlasToolbarHover { hovered = $0 }
                .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        }
    }
}

/// Every species there is, by any of its names.
private struct AddSpeciesSearch: View {
    let taxa: [Taxon]
    let labels: [BirdSpeciesLabel]
    let names: OutingNames
    let choose: (PhotoAssociationPicker.Choice) -> Void
    @State private var search = ""
    @FocusState private var searching: Bool
    var body: some View {
        let found = PhotoAssociationPicker.choices(taxa, labels: labels, names: names, search: search)
        VStack(alignment: .leading, spacing: 10) {
            SpeciesSearchField(text: $search) { if let first = found.first { choose(first) } }.focused($searching).accessibilityIdentifier("add.species.search")
            if found.isEmpty, !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(L("无匹配的物种。")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            } else if !found.isEmpty {
                AtlasScrollingList(count: found.count, unit: L("种")) {
                    VStack(spacing: 2) {
                        ForEach(found) { choice in
                            SpeciesChoiceRow(title: PhotoAssociationPicker.name(choice, names: names, labels: labels), subtitle: choice.scientificName) { choose(choice) }.accessibilityIdentifier("add.species." + choice.id)
                        }
                    }
                }
                .frame(height: min(236, CGFloat(found.count) * 42)).padding(.horizontal, -8)
            }
        }
        .padding(AtlasPopoverStyle.contentInset).foregroundStyle(AtlasStyle.Palette.ink)
        .onAppear { searching = true }
    }
}
