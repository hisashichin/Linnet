import NatureAtlasCore
import SwiftUI

/// 名称待对照: the official name table on top, then the names, each opening in place to say which species it is.
struct TaxonMappingView: View {
    @EnvironmentObject private var model: AppModel
    @State private var plan: TaxonomyMatchPlan?
    @State private var expanded: UUID?
    @State private var showsConfirmed = false
    @Environment(\.atlasPageInset) private var pageInset
    private static let top = "mapping.top"

    var body: some View {
        // The same names the left column counts: waiting, and carried by an observation in the library.
        let waiting = Set(model.inboxCategory == .pendingMappings ? model.inboxEntries.compactMap(\.mappingID) : [])
        let pending = model.mappings.filter { $0.fields.status != .confirmed && waiting.contains($0.id) }
        let confirmed = model.mappings.filter { $0.fields.status == .confirmed }
        let checks = plan.map { NameCheckIndex.build(NameCheckIndex.rows($0)) }
        let tally = checks.map { NameCheckIndex.tally(pending.map(\.fields), $0) }
        let pendingCount = model.inboxCategory == .pendingMappings ? model.inboxTotal : pending.count
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        // The title row every page of 整理 starts with: the count and what it means on the line under it.
                        ImportTitleRow(title: "名称待对照", subtitle: "\(pendingCount) 个待对照 · 对照前，这些记录不计入图鉴") { EmptyView() }
                        // Only while names wait (or a check is under way): with nothing to check the card has nothing to do.
                        if pendingCount > 0 || plan != nil { OfficialNameCard(plan: $plan, tally: tally).padding(.bottom, AtlasStyle.Spacing.small) }
                        Section {
                            // The lists swap at once: only the switch's plate slides, nothing else moves.
                            Group {
                                names(showsConfirmed ? confirmed : pending, checks: checks)
                                footer
                            }.transaction { $0.animation = nil }
                        } header: {
                            // Waiting or confirmed, one at a time; pinned, so it stays in reach however far the list scrolls.
                            AtlasSegmentedControl(items: [(false, "待对照 \(pendingCount)"), (true, "已确认 \(confirmed.count)")],
                                                  selection: $showsConfirmed) { $0 ? "mapping.show.confirmed" : "mapping.show.pending" }
                                .fixedSize()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, AtlasStyle.Spacing.xs)
                                .background(AtlasStyle.Palette.content)
                        }
                    }
                    .padding(.horizontal, pageInset).padding(.top, 20).padding(.bottom, AtlasStyle.Spacing.medium)
                    // The page's own top, margin included: scrolling here leaves the page exactly as it opened.
                    .id(Self.top)
                }
                // The other list is usually much shorter: start it from the top, or the page is left scrolled past its end.
                .onChange(of: showsConfirmed) { _, _ in
                    var still = Transaction(); still.disablesAnimations = true
                    withTransaction(still) { expanded = nil; proxy.scrollTo(Self.top, anchor: .top) }
                }
                .onChange(of: expanded) { _, id in
                    guard let id else { return }
                    withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: false)) { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.08)) }
                }
            }
        }
        .task { await model.reloadMappings() }
        .task(id: model.requestedMappingID) {
            guard let id = model.requestedMappingID else { return }
            model.requestedMappingID = nil
            showsConfirmed = model.mappings.first(where: { $0.id == id })?.fields.status == .confirmed
            expanded = id
        }
    }

    @ViewBuilder private func names(_ shown: [TaxonSourceMapping], checks: [String: NameCheck]?) -> some View {
        if shown.isEmpty {
            VStack(spacing: AtlasStyle.Spacing.xs) {
                AtlasIcon(symbol: "checkmark.circle", size: 22).foregroundStyle(AtlasStyle.Palette.faint)
                Text(showsConfirmed ? "尚无已确认的名称" : model.mappings.isEmpty ? "尚无来源名称" : "名称均已对照").font(AtlasStyle.Scale.cardTitle.weight(.semibold))
                Text(showsConfirmed ? "确认对应的物种后，名称将列于此处，可展开更正。" : "导入 eBird 清单后，无法直接对应到物种的名称将列于此处。")
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            .frame(maxWidth: .infinity).padding(.vertical, AtlasStyle.Spacing.large)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, mapping in
                    if index > 0 { Divider().padding(.leading, 14) }
                    TaxonMappingRow(mapping: mapping, check: checks.flatMap { NameCheckIndex.check($0, mapping.fields) },
                                    checked: checks != nil, expanded: $expanded, onConfirmed: recheck)
                        .id(mapping.id)
                }
            }
            .padding(.vertical, 4)
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
            .accessibilityElement(children: .contain).accessibilityIdentifier("mapping.names")
        }
    }

    @ViewBuilder private var footer: some View {
        if model.mappingHasMore || (!showsConfirmed && model.inboxEntries.count < model.inboxTotal) {
            Button("载入更多名称") { Task { await model.reloadMappings(loadMore: model.mappingHasMore); await model.reloadInbox(loadMore: true) } }
                .buttonStyle(AtlasButtonStyle(kind: .secondary)).padding(.top, AtlasStyle.Spacing.medium)
        }
    }

    /// A name confirmed by hand leaves the list, and changes what the table can confirm, so an open check is run again.
    private func recheck() {
        Task {
            await model.reloadInbox()
            if plan != nil { plan = try? await model.workspace.library().previewInstalledEBirdMatch() }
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
            "release_not_installed": "来自本机未保存的名称表版本",
            "concept_changed_since_release": "官方分类已拆分或合并",
            "renamed_since_release": "官方学名已变更",
            "name_not_found": "名称表中没有此学名",
            "source_id_not_found": "名称表中没有此物种代码",
            "not_species_level": "不是种级名称",
            "taxonomic_order_conflict": "官方序号不一致",
            "missing_corroboration": "缺少官方序号，无法核对",
            "source_version_conflict": "来源分类版本不同",
            "human_rejected_mapping": "此前已被否定",
            "local_taxon_conflict": "与库中物种资料不一致",
            "existing_observation_taxon_conflict": "观察已对应到其他物种",
            "multiple_local_concept_targets": "库中有多个物种对应同一分类",
            "local_concept_name_change": "库中物种名称与官方不同",
            "local_concept_conflict": "库中物种已对应其他分类",
            "reference_concept_changed": "官方分类概念已变更",
            "mapping_conflict": "与已有对照不一致",
            "multiple_local_taxa": "库中有多个同名物种",
            "existing_mapping_target_conflict": "已有对照指向其他物种",
        ][reason] ?? "需人工核对"
    }
}

extension TaxonRank {
    var chineseTitle: String {
        switch self {
        case .kingdom: "界"
        case .phylum: "门"
        case .class: "纲"
        case .order: "目"
        case .family: "科"
        case .genus: "属"
        case .species: "种"
        case .subspecies: "亚种"
        case .unknown: "未确定"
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
