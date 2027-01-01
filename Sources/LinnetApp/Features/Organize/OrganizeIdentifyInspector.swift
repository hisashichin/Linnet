import AppKit
import LinnetCore
import SwiftUI

/// 整理's inspector for 待鉴定成片: where a work is named. The photo with its day and place, then what the built-in model
/// sees in it (the day's checklist species first), 非鸟类, and a search over every species with the day's checklist under it.
/// With several works chosen the same choices name all of them; the model's suggestions, which belong to one photo, step
/// aside. Naming or marking a work moves the selection on to the next one still waiting.
struct OrganizeIdentifyPane: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        let chosen = model.activeSelectedPhotoIDs.count
        ScrollView {
            if chosen > 0, let id = model.activeSelectedPhotoID ?? model.activePhotos.first(where: { model.activeSelectedPhotoIDs.contains($0.id) })?.id,
               let photo = model.activePhotos.first(where: { $0.id == id }) {
                OrganizeIdentifyInspector(photo: photo, chosen: chosen)
            } else if !model.activePhotos.isEmpty {
                AtlasInspectorEmpty(icon: "photo", title: L("未选择照片"), message: L("单击一张照片，在此指定物种\n按住 ⌘ 或 ⇧ 可多选，一并指定"))
                    .containerRelativeFrame(.vertical)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("organize.identify")
    }
}

/// One species on the day's checklist, merged over that day's outings.
struct OrganizeDaySpecies: Identifiable, Equatable {
    let id: String
    let name: String
    let scientificName: String
    let taxonID: UUID?
    let ebirdCode: String?

    /// The species of these outings, each once, in eBird's order, which each outing's own have already: one the outings
    /// before it lack goes in after its neighbour there.
    static func merge(_ outings: [Outing], name: (OutingSpecies) -> String) -> [OrganizeDaySpecies] {
        var order: [String] = [], merged: [String: OrganizeDaySpecies] = [:]
        for outing in outings {
            var next = 0
            // A name eBird counts as no species ("Anas sp.") is none to choose.
            for species in outing.species where species.uncountedAs == nil {
                let key = species.ebirdCode ?? species.scientificName.lowercased()
                if let known = merged[key] {
                    if known.taxonID == nil, species.taxonID != nil {
                        merged[key] = OrganizeDaySpecies(id: key, name: known.name, scientificName: known.scientificName, taxonID: species.taxonID, ebirdCode: known.ebirdCode)
                    }
                    next = (order.firstIndex(of: key) ?? next) + 1
                } else {
                    order.insert(key, at: next); next += 1
                    merged[key] = OrganizeDaySpecies(id: key, name: name(species), scientificName: species.scientificName, taxonID: species.taxonID, ebirdCode: species.ebirdCode)
                }
            }
        }
        return order.compactMap { merged[$0] }
    }
}

/// What the model said about one work, kept while 整理 is open so going back to a photo does not read it again.
enum OrganizeReading: Equatable {
    case reading
    case done(BirdIdentification)
    case noModel
    case failed
}

struct OrganizeIdentifyInspector: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.undoManager) private var undoManager
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    let photo: Photo
    let chosen: Int
    @State private var readings: [UUID: OrganizeReading] = [:]
    @State private var taxa: [Taxon] = []
    @State private var search = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var detailsShown = false
    @State private var working = false
    @State private var error: String?
    /// eBird's table is being fetched before the first species can be named.
    @State private var fetching = false
    /// The work as the library has it, for its species: a work already named (the list keeps it until 整理 is left) shows
    /// its name, not 未标物种.
    @State private var detail: PhotoDetail?

    private var several: Bool { chosen > 1 }
    private var names: OutingNames { OutingNames(preference: preference, common: model.outingsModel.commonNames) }
    private var captured: String? { photo.fields.correctedCaptureLocal ?? photo.fields.captureLocal }
    private var aspect: CGFloat {
        guard let w = photo.fields.pixelWidth, let h = photo.fields.pixelHeight, w > 0, h > 0 else { return 1.5 }
        return CGFloat(w) / CGFloat(h)
    }
    private var chosenPhotos: [Photo] { model.activePhotos.filter { model.activeSelectedPhotoIDs.contains($0.id) } }
    /// The outings these works could belong to: the one each was taken on, or every one that day when that cannot be told.
    private var outings: [Outing] {
        var seen = Set<OutingKey>(), result: [Outing] = []
        for item in (several ? chosenPhotos : [photo]) {
            for outing in model.outingsModel.outing(of: item).candidates where seen.insert(outing.id).inserted { result.append(outing) }
        }
        return result
    }
    private var daySpecies: [OrganizeDaySpecies] { OrganizeDaySpecies.merge(outings) { names.species($0) } }
    private var reading: OrganizeReading? { readings[photo.id] }
    private var identification: BirdIdentification? { if case .done(let value) = reading { value } else { nil } }
    private var suggestions: [BirdCandidate] { Array((identification?.candidates ?? []).prefix(3)) }
    private var probablyNotBird: Bool { identification.map(Self.doubtsBird) ?? false }

    /// Another animal, or hardly a bird and no species near likely: a helicopter or a landscape reads this way.
    static func doubtsBird(_ identification: BirdIdentification) -> Bool {
        if case .probablyNotBird = identification.presence { return true }
        return identification.birdConfidence < 0.05 && (identification.candidates.first?.score ?? 0) < 0.1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            if !several { suggestionSection }
            nonBirdButton
            hairline
            searchAndChecklist
            if !several {
                hairline
                details
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(AtlasStyle.Palette.ink)
        .disabled(working || model.isBusy)
        .task { await loadTaxa() }
        .task(id: preference) { await model.outingsModel.loadNames(preference.language()) }
        .task(id: photo.id) {
            guard !several else { return }
            await identify(photo)
            // The work the selection moves on to is read now, so its suggestions are there when it opens.
            if let next = Self.next(after: [photo.id], in: model.activePhotos.map(\.id)), let upcoming = model.activePhotos.first(where: { $0.id == next }) {
                await identify(upcoming)
            }
        }
        .task(id: photo.id.uuidString + ":" + String(photo.metadata.revision) + ":" + model.archiveDisplayRevision.uuidString) {
            let value = try? await model.workspace.library().photoDetail(id: photo.id)
            if value?.photo.id == photo.id { detail = value }
        }
        .onChange(of: photo.id) { _, _ in search = ""; error = nil }
        // 1–3 name the work as a suggestion, 0 marks it 非鸟类 — as on the outings desk. Typing in any field is left alone.
        .background(SpeciesDigitKeys { digit in
            if digit == 0 { markNonBird(); return true }
            guard !several, !probablyNotBird, digit <= suggestions.count else { return false }
            assign(label: suggestions[digit - 1].label); return true
        })
    }

    // MARK: The photo, or the count

    @ViewBuilder private var header: some View {
        if several {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("已选 \(chosen) 张照片")).font(AtlasStyle.Scale.section).monospacedDigit()
                Text(L("所选物种将用于全部所选照片")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            StoredPhotoImage(photoID: photo.id, fill: true, targetPixelSize: 900)
                .aspectRatio(aspect, contentMode: .fit)
                .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
                .frame(maxWidth: .infinity, maxHeight: 240)
            VStack(alignment: .leading, spacing: 4) {
                // Until the work is read, 未标物种 (what most works here are), not the last work's name.
                PhotoSpeciesTitle(detail: detail?.photo.id == photo.id ? detail : nil, hints: false, unreadAsUnnamed: true)
                Text(PhotoWorkInspector.longDate(captured)).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                if let place = placeLine {
                    place.font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(2)
                }
            }
        }
    }
    /// The place as eBird names it, set in its own language; the name already holds the city, so no province follows.
    private var placeLine: Text? {
        switch model.outingsModel.outing(of: photo) {
        case .one(let outing):
            return AtlasTypesetting.text(locationNameParts(outing.placeName).primary, region: outing.regionCode)
        case .several(let list):
            return Text.run(list.map { AtlasTypesetting.text(locationNameParts($0.placeName).primary, region: $0.regionCode) }, separator: L(" 或 "))
        case .none: return nil
        }
    }

    // MARK: What the model sees

    private var suggestionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SpeciesSectionTitle(text: L("识别建议"))
            switch reading {
            case .none, .reading?:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("正在识别…")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                }
                .frame(height: 36)
            case .noModel?:
                note(model.usesEBird ? L("未安装识鸟模型，请搜索物种或从当天清单中选择。") : L("未安装识鸟模型，请搜索物种。"))
            case .failed?:
                note(model.usesEBird ? L("无法读取此照片，请搜索物种或从当天清单中选择。") : L("无法读取此照片，请搜索物种。"))
            case .done?:
                if probablyNotBird {
                    // In place of the suggestions: the model's doubt, with 非鸟类 just under it.
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        AtlasIcon(symbol: "exclamationmark.triangle", size: 12).foregroundStyle(AtlasStyle.Palette.amberText)
                        Text(L("画面中可能没有鸟。可标为非鸟类，或搜索物种。"))
                            .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(AtlasStyle.Palette.amber.opacity(0.12), in: .rect(cornerRadius: AtlasStyle.Radius.control))
                } else if suggestions.isEmpty {
                    note(model.usesEBird ? L("无可用的建议，请搜索物种或从当天清单中选择。") : L("无可用的建议，请搜索物种。"))
                } else {
                    VStack(spacing: 2) {
                        ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, candidate in suggestionRow(index + 1, candidate) }
                    }
                    .padding(.horizontal, -8)
                }
            }
        }
    }

    private func suggestionRow(_ number: Int, _ candidate: BirdCandidate) -> some View {
        SpeciesSuggestionRow(number: number, candidate: candidate, title: labelName(candidate.label)) { assign(label: candidate.label) }
            .accessibilityIdentifier("organize.identify.suggestion.\(number)")
    }

    /// Plain while the model sees a bird; amber and filled when it doubts there is one.
    private var nonBirdButton: some View {
        Button { markNonBird() } label: {
            HStack(spacing: 8) {
                SpeciesKeycap(key: "0")
                Text(several ? L("全部标为非鸟类") : L("标为非鸟类")).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(AtlasStyle.Scale.body.weight(probablyNotBird ? .semibold : .regular))
            .foregroundStyle(probablyNotBird ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.ink)
            .padding(.horizontal, 8).frame(height: 32).frame(maxWidth: .infinity, alignment: .leading)
            .background(probablyNotBird ? AtlasStyle.Palette.amber.opacity(0.14) : AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasStyle.Radius.control))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).atlasHover()
        .accessibilityIdentifier("organize.identify.nonBird")
    }

    // MARK: Anything else

    private var searchAndChecklist: some View {
        VStack(alignment: .leading, spacing: 8) {
            SpeciesSearchField(text: $search) { submitSearch() }.accessibilityIdentifier("organize.identify.search")
            if fetching { Text(L("正在取得 eBird 分类表…")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft) }
            if let error {
                Text(error).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).fixedSize(horizontal: false, vertical: true)
            }
            if !search.trimmingCharacters(in: .whitespaces).isEmpty {
                searchResults
            } else {
                checklist
            }
        }
    }

    @ViewBuilder private var searchResults: some View {
        let labels = labelResults, library = labels.isEmpty ? libraryResults : []
        if labels.isEmpty && library.isEmpty {
            note(L("无匹配的物种。"))
        } else {
            VStack(spacing: 2) {
                ForEach(labels, id: \.ebirdCode) { label in
                    choiceRow(title: labelName(label), subtitle: label.scientificName, id: "label." + label.ebirdCode) { assign(label: label) }
                }
                ForEach(library, id: \.id) { taxon in
                    choiceRow(title: names.taxon(taxon.fields), subtitle: taxon.fields.scientificName, id: "taxon." + taxon.id.uuidString) {
                        assign(taxonID: taxon.id)
                    }
                }
            }
            .padding(.horizontal, -8)
        }
    }

    @ViewBuilder private var checklist: some View {
        let items = daySpecies
        VStack(alignment: .leading, spacing: 6) {
            SpeciesSectionTitle(text: model.usesEBird ? L("当天清单") : L("当天出行"), count: items.isEmpty ? nil : L("\(items.count) 种"))
            if items.isEmpty {
                note(outings.isEmpty ? L("当天无出行记录，请搜索物种。") : model.usesEBird ? L("当天清单无物种记录，请搜索物种。") : L("当天尚无已确认的物种，请搜索物种。"))
            } else {
                VStack(spacing: 2) {
                    ForEach(items) { item in
                        let label = item.ebirdCode.flatMap { code in model.outingsModel.labels.first { $0.ebirdCode == code } }
                        let usable = item.taxonID != nil || label != nil
                        choiceRow(title: item.name, subtitle: nil, id: "day." + item.id) {
                            if let id = item.taxonID { assign(taxonID: id) } else if let label { assign(label: label) }
                        }
                        .disabled(!usable)
                        .opacity(usable ? 1 : 0.45)
                        .atlasTooltip(usable ? "" : L("此名称尚未对照到物种，请先在“名称待对照”中确认"))
                    }
                }
                .padding(.horizontal, -8)
            }
        }
    }

    // MARK: Rarely needed

    private var camera: String? {
        model.snapshot?.cameras.first { $0.id == photo.fields.cameraDeviceID }?.displayName ?? PhotoCaptureSummary(json: photo.fields.exifJSON).camera
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.unfold, reduceMotion: reduceMotion)) { detailsShown.toggle() } } label: {
                HStack(spacing: 6) {
                    AtlasIcon(symbol: "chevron.right", size: 10).rotationEffect(.degrees(detailsShown ? 90 : 0))
                        .foregroundStyle(AtlasStyle.Palette.faint)
                    Text(L("拍摄参数")).font(AtlasStyle.Scale.supporting.weight(.medium)).foregroundStyle(AtlasStyle.Palette.soft)
                    Spacer(minLength: 6)
                    if !detailsShown, let camera {
                        Text(camera).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.faint).lineLimit(1)
                    }
                }
                .atlasTextHover()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("organize.identify.details")
            AtlasDrawer(open: detailsShown, gap: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    PhotoCameraCard(photo: photo)
                    Button { Task { await model.revealPhoto(photo.id) } } label: {
                        HStack(spacing: 6) { AtlasIcon(symbol: "folder", size: 12); Text(L("在 Finder 中显示")).lineLimit(1) }
                            .font(AtlasStyle.Scale.supporting.weight(.medium)).foregroundStyle(AtlasStyle.Palette.soft)
                            .frame(maxWidth: .infinity).frame(height: 32)
                            .background(AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasStyle.Radius.control)).contentShape(.rect)
                    }
                    .buttonStyle(.plain).atlasHover()
                }
            }
        }
    }

    // MARK: Pieces

    private func note(_ text: String) -> some View {
        Text(text).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true)
    }
    /// The hairline between the inspector's parts, run to its edges.
    private var hairline: some View { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.horizontal, -20) }
    private func choiceRow(title: String, subtitle: String?, id: String, action: @escaping () -> Void) -> some View {
        SpeciesChoiceRow(title: title, subtitle: subtitle, action: action).accessibilityIdentifier("organize.identify.choice." + id)
    }

    // MARK: Names

    /// The library's name when the species is already there, else eBird's name in the chosen language.
    private func labelName(_ label: BirdSpeciesLabel) -> String {
        if let taxon = libraryTaxon(scientific: label.scientificName) {
            let fields = taxon.fields
            let local = switch preference.language() { case .chinese: fields.chineseName; case .japanese: fields.japaneseName; case .english: fields.englishName }
            if local?.isEmpty == false { return names.taxon(fields) }
        }
        return names.label(label)
    }
    private func libraryTaxon(scientific: String) -> Taxon? {
        let key = scientific.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return taxa.first { $0.fields.scientificName.lowercased() == key }
    }
    private var labelResults: [BirdSpeciesLabel] { names.search(search, labels: model.outingsModel.labels) }
    private var libraryResults: [Taxon] { TaxonSearch.matches(taxa, search) }

    // MARK: Actions

    private func loadTaxa() async {
        guard taxa.isEmpty else { return }
        do { taxa = try await model.workspace.library().taxa(limit: 10_000) } catch { self.error = model.describe(error) }
    }

    private func identify(_ photo: Photo) async {
        guard readings[photo.id] == nil else { return }
        readings[photo.id] = .reading
        let day = OrganizeDaySpecies.merge(model.outingsModel.outing(of: photo).candidates) { $0.originalName }
        // Left for another try when choosing a different photo cut this one short.
        guard let url = try? await model.workspace.library().originalPhotoURL(id: photo.id) else { readings[photo.id] = Task.isCancelled ? nil : .failed; return }
        let belongs = model.outingsModel.outing(of: photo)
        let result = await model.outingsModel.identifyWork(url, outing: belongs.outing ?? belongs.candidates.first, recorded: Set(day.compactMap(\.ebirdCode)))
        readings[photo.id] = result.map { .done($0) } ?? (Task.isCancelled ? nil : model.outingsModel.canIdentify ? .failed : .noModel)
    }

    private func submitSearch() {
        if let first = labelResults.first { assign(label: first) } else if let first = libraryResults.first { assign(taxonID: first.id) }
    }

    /// A model class keeps the library identity the day's checklist or the library already gives it; otherwise it is resolved
    /// by its eBird code as the outings desk does.
    private func assign(label: BirdSpeciesLabel) {
        if let id = daySpecies.first(where: { $0.ebirdCode == label.ebirdCode })?.taxonID ?? libraryTaxon(scientific: label.scientificName)?.id {
            assign(taxonID: id); return
        }
        run { let id = try await model.withEBirdReference(fetching: { fetching = true }) { try await model.workspace.library().birdTaxon(for: label) }; try await name(id) }
    }
    private func assign(taxonID: UUID) { run { try await name(taxonID) } }

    private func name(_ taxonID: UUID) async throws {
        let ids = model.activeSelectedPhotoIDs, next = Self.next(after: ids, in: model.activePhotos.map(\.id))
        try await model.associateSelectedPhotos(taxonID: taxonID, status: .confirmed, undoManager: undoManager, ids: ids)
        if taxa.contains(where: { $0.id == taxonID }) == false { taxa = (try? await model.workspace.library().taxa(limit: 10_000)) ?? taxa }
        advance(to: next)
    }
    private func markNonBird() {
        let ids = model.activeSelectedPhotoIDs, next = Self.next(after: ids, in: model.activePhotos.map(\.id))
        guard !ids.isEmpty else { return }
        run {
            await model.markPhotosNonBird(ids, undoManager: undoManager)
            if let message = model.photoError { throw PhotoEditingError.invalid(message) }
            advance(to: next)
        }
    }
    private func run(_ operation: @escaping () async throws -> Void) {
        guard !working, !model.isBusy, !model.activeSelectedPhotoIDs.isEmpty else { return }
        working = true; error = nil
        Task {
            do { try await operation(); search = "" } catch { self.error = model.describe(error) }
            working = false; fetching = false
        }
    }
    private func advance(to next: UUID?) {
        guard let next, model.activePhotos.contains(where: { $0.id == next }) else { return }
        model.selectPhoto(next, extending: false, range: false)
    }

    /// The work to look at once these are named: the first after the last of them still waiting, else the nearest before.
    static func next(after chosen: Set<UUID>, in order: [UUID]) -> UUID? {
        guard let last = order.lastIndex(where: chosen.contains) else { return nil }
        if let after = order[(last + 1)...].first(where: { !chosen.contains($0) }) { return after }
        return order[..<last].last(where: { !chosen.contains($0) })
    }
}

/// Finding a library species by what a person types.
enum TaxonSearch {
    /// A species is found by any of its names: Chinese, Japanese, English or scientific.
    static func matches(_ fields: TaxonFields, _ search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return !query.isEmpty && [fields.chineseName, fields.japaneseName, fields.englishName, fields.scientificName]
            .contains { PinyinName.found(query, in: $0) }
    }
    static let limit = 8
    static func matches(_ taxa: [Taxon], _ search: String) -> [Taxon] {
        Array(taxa.lazy.filter { matches($0.fields, search) }.prefix(limit))
    }
}
