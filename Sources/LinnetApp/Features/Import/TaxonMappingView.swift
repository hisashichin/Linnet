import LinnetCore
import SwiftUI

/// 名称待对照: the official name table on top, then the names, each opening in place to say which species it is.
struct TaxonMappingView: View {
    @EnvironmentObject private var model: AppModel
    @State private var plan: TaxonomyMatchPlan?
    /// What the table says of the names, read when the first of them is opened: its answers are those of 逐件确认.
    @State private var hints: [String: NameCheck]?
    /// The names were read since the page opened.
    @State private var isRead = false
    /// eBird's species and their names were.
    @State private var hasNames = false
    @State private var expanded: UUID?
    @State private var showsConfirmed = false
    /// What eBird's own rules settled: forms counted as their species, and names counted as none.
    @State private var settled: (counted: [EBirdCountedForm], uncounted: [EBirdUncountedEntry]) = ([], [])
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    private var names: OutingNames { OutingNames(preference: preference, common: model.outingsModel.commonNames) }
    @Environment(\.atlasPageInset) private var pageInset
    private static let top = "mapping.top"

    var body: some View {
        // The same names the left column counts: waiting, and carried by an observation in the library.
        let waiting = Set(model.inboxCategory == .pendingMappings ? model.inboxEntries.compactMap(\.mappingID) : [])
        let pending = model.mappings.filter { $0.fields.status != .confirmed && waiting.contains($0.id) }
        let confirmed = model.mappings.filter { $0.fields.status == .confirmed }
        let checks = plan.map { NameCheckIndex.build(NameCheckIndex.rows($0)) }
        let tally = checks.map { NameCheckIndex.tally(pending.map(\.fields), $0) }
        // While the list is being read, the number the left column already has: 0 would read as "all matched".
        let listed = model.inboxCategory == .pendingMappings ? model.inboxTotal : pending.count
        let pendingCount = listed == 0 && model.isBrowsingInbox ? model.organizeCounts[.pendingMappings] ?? 0 : listed
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        // The title row every page of 整理 starts with: the count and what it means on the line under it.
                        ImportTitleRow(title: L("名称待对照"), subtitle: pendingCount > 0 ? L("对照前，相应记录不计入图鉴") : "") { EmptyView() }
                        // Only while names wait (or a check is under way): with nothing to check the card has nothing to do.
                        if pendingCount > 0 || plan != nil { OfficialNameCard(plan: $plan, tally: tally).padding(.top, 8).padding(.bottom, AtlasStyle.Spacing.small) }
                        Section {
                            // The lists swap at once: only the switch's plate slides, nothing else moves.
                            Group {
                                if showsConfirmed || pendingCount > 0 || settled.counted.isEmpty && settled.uncounted.isEmpty {
                                    names(showsConfirmed ? confirmed : pending, reading: !showsConfirmed && pendingCount > 0, checks: checks)
                                }
                                if !showsConfirmed { settledNames(below: pendingCount > 0) }
                                footer
                            }.transaction(value: showsConfirmed) { $0.animation = nil }
                        } header: {
                            // Waiting or confirmed, one at a time; pinned, so it stays in reach however far the list scrolls.
                            AtlasSegmentedControl(items: [(false, L("待对照 \(pendingCount)")), (true, L("已确认 \(confirmed.count)"))],
                                                  selection: Binding { showsConfirmed } set: { showsConfirmed = $0; expanded = nil }) { $0 ? "mapping.show.confirmed" : "mapping.show.pending" }
                                .fixedSize()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, AtlasStyle.Spacing.xs)
                                .background(AtlasStyle.Palette.content)
                        }
                    }
                    .padding(.horizontal, pageInset).padding(.top, ImportPageMetrics.top).padding(.bottom, AtlasStyle.Spacing.medium)
                    // The page's own top, margin included: scrolling here leaves the page exactly as it opened.
                    .id(Self.top)
                }
                // The other list is usually much shorter: start it from the top, or the page is left scrolled past its end.
                .onChange(of: showsConfirmed) { _, _ in
                    var still = Transaction(); still.disablesAnimations = true
                    withTransaction(still) { proxy.scrollTo(Self.top, anchor: .top) }
                }
                .onChange(of: expanded) { _, id in
                    guard let id else { return }
                    withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.unfold, reduceMotion: false)) { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.08)) }
                }
            }
        }
        .task { await model.reloadMappings(); isRead = true }
        .task(id: preference) { _ = model.outingsModel.installedModel(); await model.outingsModel.loadNames(preference.language()); hasNames = true }
        .task(id: expanded == nil) {
            guard expanded != nil, hints == nil, plan == nil, let found = try? await model.workspace.library().previewInstalledEBirdMatch(), !Task.isCancelled else { return }
            hints = NameCheckIndex.build(NameCheckIndex.rows(found))
        }
        .task(id: "\(model.archiveDisplayRevision)|\(model.inboxTotal)|\(model.selectedPersonID?.uuidString ?? "")") {
            if let found = try? await model.workspace.library().namesSettledByEBird(personID: model.selectedPersonID), !Task.isCancelled { settled = found }
        }
        // One the page was opened for: found among all of them, shown in its list, opened.
        .task(id: "\(isRead)|\(model.requestedMappingID?.uuidString ?? "")") {
            guard isRead, let id = model.requestedMappingID else { return }
            var read = -1
            while !model.mappings.contains(where: { $0.id == id }), model.mappingHasMore, model.mappings.count > read, !Task.isCancelled { read = model.mappings.count; await model.reloadMappings(loadMore: true) }
            showsConfirmed = model.mappings.first { $0.id == id }?.fields.status == .confirmed; expanded = nil
            // Once the other list stands there, with its top in sight.
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            expanded = id; model.requestedMappingID = nil
        }
    }

    /// `reading`: names wait but none is here yet — still being read, or being matched after an import — which is not "all matched".
    @ViewBuilder private func names(_ shown: [TaxonSourceMapping], reading: Bool, checks: [String: NameCheck]?) -> some View {
        if shown.isEmpty, reading {
            ProgressView(model.isSyncingTaxonomy ? L("正在取得物种名称与分类…") : L("正在读取…")).controlSize(.small)
                .frame(maxWidth: .infinity).padding(.vertical, AtlasStyle.Spacing.large)
                .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        } else if shown.isEmpty {
            VStack(spacing: AtlasStyle.Spacing.xs) {
                AtlasIcon(symbol: "checkmark.circle", size: 22).foregroundStyle(AtlasStyle.Palette.faint)
                Text(showsConfirmed ? L("尚无已确认的名称") : model.mappings.isEmpty ? L("尚无待对照的名称") : L("名称均已对照")).font(AtlasStyle.Scale.cardTitle.weight(.semibold))
                Text(showsConfirmed ? L("确认后的名称列于此处，可更正。") : L("无法直接对应到物种的清单名称将列于此处。"))
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            .frame(maxWidth: .infinity).padding(.vertical, AtlasStyle.Spacing.large)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, mapping in
                    if index > 0 { Divider().padding(.leading, AddMetrics.inset).padding(.trailing, AddMetrics.inset) }
                    TaxonMappingRow(mapping: mapping, check: checks.flatMap { NameCheckIndex.check($0, mapping.fields) }, hint: hints.flatMap { NameCheckIndex.check($0, mapping.fields) },
                                    names: names, labels: hasNames ? model.outingsModel.labels : [], checked: checks != nil, expanded: $expanded, onConfirmed: recheck)
                        .id(mapping.id)
                }
            }
            .padding(.vertical, 4)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            .accessibilityElement(children: .contain).accessibilityIdentifier("mapping.names")
        }
    }

    /// Forms counted as their species, then the names that count as none: nothing to do about either.
    @ViewBuilder private func settledNames(below others: Bool) -> some View {
        if !settled.counted.isEmpty {
            settledSection(L("自动计入"), settled.counted.count, first: !others) {
                ForEach(settled.counted) { form in
                    settledRow(form.scientificName, form.commonName, line: form.id != settled.counted.last?.id) {
                        Text.run([Text(L("计入")).foregroundColor(AtlasStyle.Palette.soft), AtlasTypesetting.text(names.taxon(form.species))], separator: " ")
                    }
                }
            }
        }
        if !settled.uncounted.isEmpty {
            settledSection(L("不计入种数"), settled.uncounted.count, first: !others && settled.counted.isEmpty) {
                ForEach(settled.uncounted) { entry in
                    settledRow(entry.scientificName, entry.commonName, line: entry.id != settled.uncounted.last?.id) { Text(entry.kind.title).foregroundStyle(AtlasStyle.Palette.soft) }
                }
            }
        }
    }
    private func settledSection(_ title: String, _ count: Int, first: Bool, @ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(AtlasStyle.Scale.body.weight(.semibold))
                Text(verbatim: count.grouped).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { rows() }.padding(.vertical, 4).background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        }
        .padding(.top, first ? 0 : AtlasStyle.Spacing.large)
    }
    private func settledRow(_ name: String, _ common: String?, line: Bool, @ViewBuilder _ trailing: () -> some View) -> some View {
        HStack(spacing: AtlasStyle.Spacing.small) {
            VStack(alignment: .leading, spacing: 2) {
                AtlasTypesetting.text(name).italic().font(AtlasStyle.Scale.body.weight(.medium)).lineLimit(1)
                if let common, !common.isEmpty { AtlasTypesetting.text(common).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
            }
            Spacer(minLength: 8)
            trailing().font(AtlasStyle.Scale.body).lineLimit(1)
        }
        .padding(.horizontal, AddMetrics.inset).padding(.vertical, 8)
        .overlay(alignment: .bottom) { if line { Divider().padding(.leading, AddMetrics.inset).padding(.trailing, AddMetrics.inset) } }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var footer: some View {
        if model.mappingHasMore || (!showsConfirmed && model.inboxEntries.count < model.inboxTotal) {
            Button(L("载入更多名称")) { Task { await model.reloadMappings(loadMore: model.mappingHasMore); await model.reloadInbox(loadMore: true) } }
                .buttonStyle(.addPill()).padding(.top, AtlasStyle.Spacing.medium)
        }
    }

    /// A name confirmed by hand leaves the list, and changes what the table can confirm, so an open check is run again.
    private func recheck() {
        Task {
            hints = nil; await model.reloadInbox()
            if plan != nil { plan = try? await model.workspace.library().previewInstalledEBirdMatch() }
        }
    }
}

extension EBirdUncountedName {
    /// Why eBird counts it as no species.
    var title: String {
        switch self {
        case .spuh: L("未定到种")
        case .slash: L("多种之一")
        case .hybrid: L("杂交")
        case .domestic: L("家养型")
        case .form: L("未描述的形态")
        }
    }
}

/// What the official table said about one source name, gathered over every observation that carries it.
struct NameCheck: Equatable {
    var automatic: Bool
    var reason: String?
    /// Official scientific names the table offers for it.
    var candidates: [String]
    var existingTaxonID: UUID?
}

enum NameCheckIndex {
    struct Row: Equatable {
        var scientificName: String?
        var sourceID: String?
        var automatic: Bool
        var reason: String
        var candidates: [String]
        var existingTaxonID: UUID?
    }

    static func rows(_ plan: TaxonomyMatchPlan) -> [Row] {
        plan.rows.map { Row(scientificName: $0.originalScientificName, sourceID: $0.originalTaxonID, automatic: $0.decision == .automatic,
                            reason: $0.reason, candidates: $0.candidates.map(\.scientificName), existingTaxonID: $0.existingTaxonID) }
    }

    private static func idKey(_ id: String?) -> String? {
        guard let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return "id:" + id.lowercased()
    }
    private static func nameKey(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return "name:" + name.lowercased()
    }

    /// One entry per source ID and per scientific name; a name is automatic only when every observation of it is.
    static func build(_ rows: [Row]) -> [String: NameCheck] {
        var index: [String: NameCheck] = [:]
        for row in rows {
            for key in [idKey(row.sourceID), nameKey(row.scientificName)].compactMap({ $0 }) {
                var check = index[key] ?? NameCheck(automatic: true, reason: nil, candidates: [], existingTaxonID: nil)
                check.automatic = check.automatic && row.automatic
                if !row.automatic, check.reason == nil { check.reason = row.reason }
                for candidate in row.candidates where !check.candidates.contains(candidate) { check.candidates.append(candidate) }
                check.existingTaxonID = check.existingTaxonID ?? row.existingTaxonID
                index[key] = check
            }
        }
        return index
    }

    /// A name is found by its source ID first, then by its scientific name.
    static func check(_ index: [String: NameCheck], _ fields: TaxonMappingFields) -> NameCheck? {
        idKey(fields.sourceTaxonID).flatMap { index[$0] } ?? nameKey(fields.originalScientificName).flatMap { index[$0] }
    }

    /// How many of these names the table can confirm, and how many are left to a person — a name it said nothing about included.
    static func tally(_ names: [TaxonMappingFields], _ index: [String: NameCheck]) -> (automatic: Int, review: Int) {
        names.reduce(into: (0, 0)) { result, fields in
            if check(index, fields)?.automatic == true { result.0 += 1 } else { result.1 += 1 }
        }
    }

    static func title(_ reason: String) -> String {
        [
            "release_not_installed": L("名称来自其他版本的分类表"),
            "concept_changed_since_release": L("eBird 已拆分或合并此物种"),
            "renamed_since_release": L("eBird 已更改此学名"),
            "name_not_found": L("分类表中没有此学名"),
            "source_id_not_found": L("分类表中没有此物种代码"),
            "not_species_level": L("名称未确定到种"),
            "taxonomic_order_conflict": L("与分类表中的序号不一致"),
            "missing_corroboration": L("清单中缺少分类序号，无法核对"),
            "source_version_conflict": L("分类表版本不同"),
            "human_rejected_mapping": L("此前已否定此对应"),
            "local_taxon_conflict": L("与资料库中的物种不一致"),
            "existing_observation_taxon_conflict": L("相应记录已对应到其他物种"),
            "multiple_local_concept_targets": L("资料库中有多个物种可对应"),
            "local_concept_name_change": L("资料库中的名称与 eBird 不同"),
            "local_concept_conflict": L("资料库中的物种已对应其他分类"),
            "reference_concept_changed": L("eBird 已调整此物种的分类"),
            "mapping_conflict": L("与已有的对照不一致"),
            "multiple_local_taxa": L("资料库中有多个同名物种"),
            "existing_mapping_target_conflict": L("已对照到其他物种"),
        ][reason] ?? L("需人工确认")
    }
}

extension TaxonRank {
    var chineseTitle: String {
        switch self {
        case .kingdom: L("界")
        case .phylum: L("门")
        case .class: L("纲")
        case .order: L("目")
        case .family: L("科")
        case .genus: L("属")
        case .species: L("种", as: "rank")
        case .subspecies: L("亚种")
        case .unknown: L("未确定")
        }
    }

    /// A trinomial is a subspecies, a binomial a species; anything else is left for a person to say.
    static func guess(_ scientificName: String) -> TaxonRank {
        switch scientificName.split(whereSeparator: \.isWhitespace).count {
        case 2: .species
        case 3: .subspecies
        default: .unknown
        }
    }
}
