import NatureAtlasCore
import SwiftUI

/// One source name: its scientific name, where it came from and what the table said; it opens in place to be mapped.
struct TaxonMappingRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    let mapping: TaxonSourceMapping
    let check: NameCheck?
    /// Whether the official table has been checked, so a name it did not mention can be told apart from one not yet checked.
    let checked: Bool
    @Binding var expanded: UUID?
    let onConfirmed: () -> Void
    private var isExpanded: Bool { expanded == mapping.id }
    private var fields: TaxonMappingFields { mapping.fields }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.unfold, reduceMotion: reduceMotion)) { expanded = isExpanded ? nil : mapping.id }
            } label: { header }
                .buttonStyle(AtlasButtonStyle(selected: isExpanded, kind: .row))
                .padding(.horizontal, 4)
                .accessibilityIdentifier("mapping.row." + mapping.id.uuidString)
            AtlasDrawer(open: isExpanded) {
                TaxonMappingEditor(mapping: mapping, check: check) {
                    withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.unfold, reduceMotion: reduceMotion)) { expanded = nil }
                } onConfirmed: { onConfirmed() }
                .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 10)
            }
        }
    }

    private var header: some View {
        HStack(spacing: AtlasStyle.Spacing.small) {
            VStack(alignment: .leading, spacing: 2) {
                Text(fields.originalScientificName).italic().font(AtlasStyle.Scale.body.weight(.medium)).lineLimit(1)
                Text(subtitle).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                if let reason, fields.status != .confirmed {
                    Text(reason).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.amberText).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
            AtlasIcon(symbol: "chevron.right", size: 10).foregroundStyle(AtlasStyle.Palette.faint)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
        }
        .padding(.horizontal, 10).padding(.vertical, 8).contentShape(.rect)
    }

    /// Why a person has to decide: what the table said, or that it had nothing to check.
    private var reason: String? {
        if let check { return check.automatic ? nil : check.reason.map(NameCheckIndex.title) }
        return checked ? L("没有相应记录，未核对") : nil
    }

    /// Whether the species a name points to reads differently from the name itself (another common or scientific name).
    static func differs(_ taxon: TaxonFields, from source: TaxonMappingFields) -> Bool {
        // A file's names are in whichever language its owner has on eBird, not the one shown here.
        let known = [taxon.chineseName, taxon.japaneseName, taxon.englishName].compactMap { $0 }.filter { !$0.isEmpty }
        let sameScientific = taxon.scientificName.caseInsensitiveCompare(source.originalScientificName) == .orderedSame
        let sameCommon = source.originalCommonName.map { name in known.contains { name == $0 || name.hasPrefix($0 + " ") || name.hasPrefix($0 + "（") } } ?? false
        return !(sameScientific && (sameCommon || source.originalCommonName == nil))
    }

    private var subtitle: String {
        // Every name comes from eBird now; another source would be named.
        [fields.originalCommonName, fields.source == .ebird ? nil : fields.source.rawValue,
         TaxonRank.guess(fields.originalScientificName) == .subspecies ? L("亚种级") : nil]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private var trailing: some View {
        if fields.status == .confirmed {
            // Confirmed is what the whole list is; only a species named otherwise than the source name is worth saying.
            if let taxon = model.mappingTaxa.first(where: { $0.id == fields.taxonID }),
               TaxonMappingRow.differs(taxon.fields, from: fields) {
                Text(L("对应 \(model.personalLifeDex.names(taxon, preference: preference).primary)"))
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
            }
        } else if let check {
            AtlasStatusChip(check.automatic ? L("可自动确认") : L("需人工确认"), tone: check.automatic ? .done : .attention)
        } else if checked {
            AtlasStatusChip(L("需人工确认"), tone: .attention)
        } else if !isExpanded {
            Text(L("对照")).font(AtlasStyle.Scale.body.weight(.medium)).foregroundStyle(AtlasStyle.Palette.blue)
        }
    }
}

/// Which species a name is: a suggestion, a species found by name, or a new one; a confirmed name needs a reason to change.
private struct TaxonMappingEditor: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    let mapping: TaxonSourceMapping
    let check: NameCheck?
    let close: () -> Void
    let onConfirmed: () -> Void

    enum Choice: Hashable { case existing(UUID), create }
    @State private var choice: Choice?
    @State private var search = ""
    @State private var scientificName = ""
    @State private var rank = TaxonRank.species
    @State private var reason = ""
    @State private var usage = 0
    @State private var error: String?
    private var corrects: Bool { mapping.fields.status == .confirmed }
    private static let ranks: [TaxonRank] = [.species, .subspecies, .genus, .family, .order, .unknown]

    /// Species the table or the name itself points to, plus the one a confirmed name points to now.
    private var suggestions: [Taxon] {
        let names = Set((check?.candidates ?? []) + [mapping.fields.originalScientificName]).map { $0.lowercased() }
        let ids = Set([check?.existingTaxonID, mapping.fields.taxonID].compactMap { $0 })
        return model.mappingTaxa.filter { ids.contains($0.id) || names.contains($0.fields.scientificName.lowercased()) }
    }
    private var results: [Taxon] {
        let shown = Set(suggestions.map(\.id))
        return TaxonSearch.matches(model.mappingTaxa, search).filter { !shown.contains($0.id) }
    }
    private var trimmedName: String { scientificName.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canConfirm: Bool {
        guard !model.isBusy, let choice else { return false }
        if corrects, reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if case .existing(let id) = choice, corrects, id == mapping.fields.taxonID { return false }
        return choice != .create || !trimmedName.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasStyle.Spacing.small) {
            Text(L("对应到")).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.soft)
            HStack(spacing: 6) {
                AtlasIcon(symbol: "magnifyingglass", size: 12).foregroundStyle(AtlasStyle.Palette.faint)
                TextField(L("搜索物种名称"), text: $search).textFieldStyle(.plain).font(AtlasStyle.Scale.body)
                    .accessibilityIdentifier("mapping.search")
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasControlMetrics.cornerRadius))
            VStack(alignment: .leading, spacing: 2) {
                ForEach(suggestions, id: \.id) { option(.existing($0.id), taxon: $0, note: note(for: $0)) }
                ForEach(results, id: \.id) { option(.existing($0.id), taxon: $0, note: nil) }
                option(.create, title: newTitle, detail: nil, note: L("按学名新建"))
                if choice == .create {
                    HStack(spacing: AtlasStyle.Spacing.xs) {
                        TextField(L("学名"), text: $scientificName).textFieldStyle(.plain).font(AtlasStyle.Scale.body.italic())
                            .padding(.horizontal, 8).frame(height: 26)
                            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasControlMetrics.cornerRadius))
                            .accessibilityIdentifier("mapping.new.name")
                        RankChoice(rank: $rank, ranks: Self.ranks)
                    }.padding(.leading, 30)
                    Text(L("属级及以上、未确定的名称不计入种数。")).font(AtlasStyle.Scale.supporting)
                        .foregroundStyle(AtlasStyle.Palette.soft).padding(.leading, 30)
                }
            }
            if corrects {
                Text(L("更正后，\(usage) 条记录将改为所选物种并重新计入图鉴。"))
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true)
                TextField(L("更正原因"), text: $reason).textFieldStyle(.plain).font(AtlasStyle.Scale.body)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasControlMetrics.cornerRadius))
                    .accessibilityIdentifier("mapping.reason")
            }
            if let error { Text(error).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).textSelection(.enabled) }
            HStack(spacing: AtlasStyle.Spacing.xs) {
                Spacer()
                Button(L("取消")) { close() }.buttonStyle(AtlasButtonStyle(kind: .secondary)).keyboardShortcut(.cancelAction)
                Button(corrects ? L("更正") : L("确认")) { confirm() }
                    .buttonStyle(AtlasButtonStyle(kind: .primary)).keyboardShortcut(.defaultAction).disabled(!canConfirm)
                    .accessibilityIdentifier("mapping.confirm")
            }
        }
        .padding(14)
        .background(AtlasStyle.Palette.content, in: .rect(cornerRadius: AtlasStyle.Radius.card - 4))
        .onAppear(perform: prepare)
        .task { if corrects { usage = (try? await model.workspace.library().taxonMappingUsage(id: mapping.id)) ?? 0 } }
    }

    private var newTitle: String {
        TaxonRank.guess(mapping.fields.originalScientificName) == .subspecies ? L("按亚种新建") : L("新建物种")
    }
    private func note(for taxon: Taxon) -> String {
        if taxon.id == mapping.fields.taxonID { return L("当前对应") }
        if check?.candidates.contains(where: { $0.caseInsensitiveCompare(taxon.fields.scientificName) == .orderedSame }) == true { return L("eBird 分类表的建议") }
        return L("学名一致")
    }

    private func option(_ value: Choice, taxon: Taxon, note: String?) -> some View {
        option(value, title: model.personalLifeDex.names(taxon, preference: preference).primary, detail: taxon.fields.scientificName, note: note)
    }
    private func option(_ value: Choice, title: String, detail: String?, note: String?) -> some View {
        Button { choice = value } label: {
            HStack(spacing: AtlasStyle.Spacing.xs) {
                RadioMark(on: choice == value)
                Text(title).font(AtlasStyle.Scale.body)
                if let detail, detail != title {
                    Text(detail).italic().font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                }
                Spacer(minLength: 8)
                if let note { Text(note).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.faint) }
            }
            .padding(.horizontal, 8).frame(height: 30).contentShape(.rect)
        }
        .buttonStyle(AtlasButtonStyle(selected: choice == value, kind: .row))
        .accessibilityAddTraits(choice == value ? .isSelected : [])
    }

    private func prepare() {
        let official = check?.candidates.first { candidate in
            !model.mappingTaxa.contains { $0.fields.scientificName.caseInsensitiveCompare(candidate) == .orderedSame }
        }
        scientificName = official ?? mapping.fields.originalScientificName
        rank = TaxonRank.guess(scientificName)
        if corrects, let current = mapping.fields.taxonID { choice = .existing(current) }
        else if suggestions.count == 1, let only = suggestions.first { choice = .existing(only.id) }
        else if model.mappingTaxa.isEmpty { choice = .create }
    }

    private func confirm() {
        guard canConfirm, let choice else { return }
        error = nil
        Task {
            do {
                var existing: UUID?, created: TaxonFields?
                switch choice {
                case .existing(let id): existing = id
                case .create:
                    var value = TaxonFields(scientificName: trimmedName); value.rank = rank; value.classificationSource = "manual CSV mapping"
                    created = value
                }
                if corrects { _ = try await model.correctMapping(mapping, existingTaxonID: existing, newTaxon: created, reason: reason) }
                else { try await model.confirmMapping(mapping, existingTaxonID: existing, newTaxon: created) }
                close(); onConfirmed()
            } catch { self.error = model.describe(error) }
        }
    }
}

/// A drawn radio mark, so the choice reads as one of several without an icon asset.
private struct RadioMark: View {
    let on: Bool
    var body: some View {
        Circle().strokeBorder(on ? AtlasStyle.Palette.blue : AtlasStyle.Palette.faint, lineWidth: on ? 4 : 1.2)
            .frame(width: 13, height: 13)
    }
}

/// The rank of a new species: a soft plate as tall as the name beside it, opening the app's menu of ranks.
private struct RankChoice: View {
    @Binding var rank: TaxonRank
    let ranks: [TaxonRank]
    @State private var presented = false
    var body: some View {
        Button { presented.toggle() } label: {
            HStack(spacing: 6) {
                Text(rank.chineseTitle).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.ink)
                Spacer(minLength: 4)
                AtlasIcon(symbol: "chevron.down", size: 10).foregroundStyle(AtlasStyle.Palette.faint)
            }
            .padding(.horizontal, 10).frame(width: 96, height: 26)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasControlMetrics.cornerRadius))
            .atlasHover(enabled: true)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .atlasFloatingMenu(isPresented: $presented, width: 160) {
            VStack(spacing: 0) {
                ForEach(ranks, id: \.self) { item in
                    AtlasMenuRow(title: item.chineseTitle, selected: item == rank) { rank = item; presented = false }
                }
            }.padding(AtlasPopoverStyle.inset)
        }
        .accessibilityLabel(L("等级，") + rank.chineseTitle).accessibilityIdentifier("mapping.new.rank")
    }
}
