import LinnetCore
import SwiftUI

/// 名称与来源: the atlas's species on the left, searchable; on the right the chosen one's names in one table, the language
/// a column of its own — written once for the names of one language — each with where it came from and when, the one in
/// use marked 当前, another to be used instead. Under it the hand-run check against GBIF and Catalogue of Life.
struct TaxonomyNamesView: View {
    /// What the species are called throughout; watched, as eBird's names in a language just chosen come after the list.
    @ObservedObject var names: LifeDexBrowserModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SpeciesNamePreference.key) private var preference = SpeciesNamePreference.automatic
    @State private var taxa: [Taxon] = []
    @State private var selectedID: UUID?
    @State private var options: [TaxonomyNameOption] = []
    /// The species whose names `options` hold: the title and the table change together once the new names are read,
    /// so switching species never shows an empty table or another species' names under the new title.
    @State private var shownID: UUID?
    @State private var error: String?
    /// The language whose own name is being typed, and the text.
    @State private var customLanguage: String?
    @State private var customText = ""
    @State private var busy = false
    @State private var search = ""
    private var selected: Taxon? { taxa.first { $0.id == selectedID } }
    private func name(_ taxon: Taxon) -> String { names.names(taxon, preference: preference).primary }
    private var shown: [Taxon] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? taxa : taxa.filter { TaxonSearch.matches($0.fields, query) || PinyinName.found(query, in: name($0)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("名称与来源")).font(AtlasStyle.Scale.section).accessibilityAddTraits(.isHeader)
                Text(L("可选用其他来源的名称；没有官方名称时可自定义")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            HStack(spacing: 0) {
                speciesList.frame(width: 236)
                Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.07)).frame(width: 1)
                ScrollView { detail.padding(.horizontal, 24).padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .frame(maxHeight: .infinity)
            Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.07)).frame(height: 1)
            HStack { SettingsDoneFooter(disabled: busy) { dismiss() } }.padding(.horizontal, 24).frame(height: 60)
        }
        .frame(width: 820, height: 620)
        .background(AtlasStyle.Palette.content)
        .foregroundStyle(AtlasStyle.Palette.ink)
        // The list at once, and in its order again when eBird's names, which may come from the network, are there.
        .task {
            await loadTaxa(); await app.prepareSpeciesNames(preference)
            let first = taxa.first?.id; taxa = sorted(taxa)
            // Nobody has chosen one yet: the one on top again. A name being typed stays with its species.
            if selectedID == first, customLanguage == nil { selectedID = taxa.first?.id }
        }
        .task(id: selectedID) { await loadNames() }
        .interactiveDismissDisabled(busy)
        .atlasLetsAppQuit()
    }

    private var speciesList: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                AtlasIcon(symbol: "magnifyingglass", size: 12).foregroundStyle(AtlasStyle.Palette.faint)
                TextField(L("搜索物种"), text: $search).textFieldStyle(.plain).font(AtlasStyle.Scale.body)
            }
            .padding(.horizontal, 9).frame(height: 28)
            .background(AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.control))
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(shown) { taxon in
                        Button { selectedID = taxon.id } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name(taxon)).font(AtlasStyle.Scale.body).lineLimit(1)
                                Text(taxon.fields.scientificName).font(AtlasStyle.Scale.supporting.italic()).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }
                        .buttonStyle(AtlasButtonStyle(selected: taxon.id == selectedID, kind: .row))
                        .accessibilityIdentifier("taxonomy.names.species." + taxon.id.uuidString)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
    }

    @ViewBuilder private var detail: some View {
        if let selected = taxa.first(where: { $0.id == (shownID ?? selectedID) }) {
            VStack(alignment: .leading, spacing: SettingsMetrics.groupGap) {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name(selected)).font(AtlasStyle.Scale.date)
                        Text.run([Text(selected.fields.scientificName).italic(), selected.fields.lineage.family.map { Text($0) }].compactMap { $0 }, separator: " · ")
                            .font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
                    }
                    Spacer(minLength: 8)
                }
                SettingsGroup(note: L("学名与分类以 eBird 为准，不可修改。")) {
                    let groups = Self.grouped(options)
                    ForEach(Array(groups.enumerated()), id: \.element.language) { index, group in
                        if index > 0 { SettingsDivider() }
                        ForEach(Array(group.options.enumerated()), id: \.element.id) { row, option in
                            if row > 0 { SettingsDivider() }
                            nameRow(option, showsLanguage: row == 0)
                        }
                        // One's own name only where eBird has none in this language: an official name is not overridden by hand.
                        if Self.editable.contains(group.language), !group.options.contains(where: { !Self.isCustom($0) }) {
                            if !group.options.isEmpty { SettingsDivider() }
                            customRow(group.language, showsLanguage: group.options.isEmpty)
                        }
                    }
                }
                if let error { SettingsError(text: error) }
            }
            .padding(.top, 2)
        } else {
            Text(taxa.isEmpty ? L("图鉴中尚无物种。") : L("选择一个物种")).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft).padding(.top, 40)
        }
    }

    /// One name: the language (once per language), the name with its source and date, and 当前 or the way to use it.
    private func nameRow(_ option: TaxonomyNameOption, showsLanguage: Bool) -> some View {
        HStack(spacing: 14) {
            Text(showsLanguage ? Self.languageTitle(option.language) : "").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(option.name).font(AtlasStyle.Scale.body).textSelection(.enabled)
                Text(sourceSummary(option)).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if option.isPreferred {
                Text(L("当前")).font(AtlasStyle.Scale.label.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.blue)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(AtlasStyle.Palette.blue.opacity(0.14), in: .rect(cornerRadius: AtlasStyle.Radius.tag))
            } else if ["zh-Hans", "ja", "en"].contains(option.language) {
                Button(L("使用此名称")) { Task { await prefer(option) } }.buttonStyle(SettingsButtonStyle()).disabled(busy)
            }
        }
        .padding(.horizontal, SettingsMetrics.rowInset).padding(.vertical, 8).frame(minHeight: 46)
    }

    static func sortLocale(_ language: NameLanguage) -> Locale {
        switch language { case .chinese: Locale(identifier: "zh-Hans"); case .japanese: Locale(identifier: "ja"); case .english: Locale(identifier: "en") }
    }
    static func languageTitle(_ code: String) -> String {
        ["zh-Hans": "中文", "zh-Hant": L("繁体中文"), "ja": "日本語", "en": "English"][code] ?? code
    }
    /// The same languages as the interface calls them, for a sentence.
    static func languageName(_ code: String) -> String { ["zh-Hans": L("中文"), "ja": L("日文"), "en": L("英文")][code] ?? languageTitle(code) }
    static let editable = ["zh-Hans", "ja", "en"]
    static func isCustom(_ option: TaxonomyNameOption) -> Bool { option.source.lowercased().contains("manual") }
    /// Chinese, Japanese and English always (each can take a name of one's own), then any other language that has names;
    /// within a language the name in use first.
    static func grouped(_ options: [TaxonomyNameOption]) -> [(language: String, options: [TaxonomyNameOption])] {
        let others = Set(options.map(\.language)).subtracting(editable).sorted()
        return (editable + others).compactMap { language in
            let list = options.enumerated().filter { $0.element.language == language }
                .sorted { ($0.element.isPreferred ? 0 : 1, $0.offset) < ($1.element.isPreferred ? 0 : 1, $1.offset) }.map(\.element)
            return list.isEmpty && !editable.contains(language) ? nil : (language, list)
        }
    }

    /// The last line of a language: "＋ 自定义名称…", which opens a field in place to type one's own name.
    @ViewBuilder private func customRow(_ language: String, showsLanguage: Bool) -> some View {
        HStack(spacing: 14) {
            Text(showsLanguage ? Self.languageTitle(language) : "").font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
                .frame(width: 64, alignment: .leading)
            if customLanguage == language {
                SettingsTextField(placeholder: L("输入\(Self.languageName(language))名称"), text: $customText, width: 240) { saveCustom(language) }
                Spacer(minLength: 8)
                Button(L("取消")) { customLanguage = nil; customText = "" }.buttonStyle(SettingsButtonStyle())
                Button(L("保存")) { saveCustom(language) }.buttonStyle(SettingsButtonStyle(prominent: true))
                    .disabled(customText.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            } else {
                Button { customLanguage = language; customText = "" } label: {
                    HStack(spacing: 6) { AtlasIcon(symbol: "plus", size: 12); Text(L("自定义名称…")) }
                        .font(AtlasStyle.Scale.supporting.weight(.medium)).foregroundStyle(AtlasStyle.Palette.blue).atlasTextHover()
                }
                .buttonStyle(.plain).disabled(busy)
                .accessibilityIdentifier("taxonomy.names.custom." + language)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, SettingsMetrics.rowInset).frame(minHeight: 44)
    }

    private func saveCustom(_ language: String) {
        guard let id = selectedID, !busy else { return }
        let text = customText
        busy = true; error = nil
        Task {
            do {
                try await app.workspace.library().setCustomTaxonomyName(taxonID: id, language: language, name: text)
                customLanguage = nil; customText = ""
            } catch { self.error = app.describe(error) }
            busy = false
            await app.refresh(); await loadTaxa(); await loadNames()
        }
    }
    /// "eBird API · 12月4日", "自定义".
    private func sourceSummary(_ option: TaxonomyNameOption) -> String {
        let parts = option.source.split(separator: "|").map(String.init)
        let origin: String
        if parts.count >= 2, parts[0] == "taxonomy" {
            origin = parts[1] == TaxonomyProvider.ebird.rawValue ? "eBird API" : (TaxonomyProvider(rawValue: parts[1])?.title ?? parts[1])
        } else if option.source.lowercased().contains("manual") { origin = L("自定义") }
        else { origin = sourceLabel(option.source) }
        guard let stamp = option.fetchedAt, let date = Self.date(stamp) else { return origin }
        return origin + " · " + OutingText.full(date)
    }
    static func date(_ stamp: String) -> Date? {
        let full = ISO8601DateFormatter(); full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return full.date(from: stamp) ?? ISO8601DateFormatter().date(from: stamp)
    }
    private func sourceLabel(_ source: String) -> String {
        let parts = source.split(separator: "|").map(String.init)
        guard parts.count >= 4, parts[0] == "taxonomy" else { return source }
        return (TaxonomyProvider(rawValue: parts[1])?.title ?? parts[1]) + " · " + parts[3] + " · ID " + parts[2]
    }
    private func loadTaxa() async {
        do {
            let store = try await app.workspace.library(), targets = try await store.taxonomySyncTargets()
            let ids = Set(targets.compactMap(\.taxonID))
            taxa = sorted(try await store.taxa(limit: 10_000).filter { ids.contains($0.id) })
            if !taxa.contains(where: { $0.id == selectedID }) { selectedID = taxa.first?.id }
        } catch { self.error = app.describe(error) }
    }
    /// In the order of the language the names are shown in: pinyin for Chinese, kana order for Japanese.
    private func sorted(_ taxa: [Taxon]) -> [Taxon] {
        let locale = Self.sortLocale(preference.language())
        return taxa.map { (name: name($0), taxon: $0) }.sorted { $0.name.compare($1.name, options: [.caseInsensitive, .numeric], range: nil, locale: locale) == .orderedAscending }.map(\.taxon)
    }
    private func loadNames() async {
        guard let id = selectedID else { options = []; shownID = nil; return }
        do {
            let values = try await app.workspace.library().taxonomyNameOptions(taxonID: id); guard selectedID == id else { return }
            if shownID != id { customLanguage = nil; customText = "" }
            options = values; shownID = id
        }
        catch { self.error = app.describe(error) }
    }
    private func prefer(_ option: TaxonomyNameOption) async {
        guard !app.isBusy else { return }; busy = true; app.isSyncingTaxonomy = true; error = nil
        do { try await app.workspace.library().preferTaxonomyName(id: option.id) }
        catch { self.error = app.describe(error) }
        busy = false; app.isSyncingTaxonomy = false
        await app.refresh(); await loadTaxa(); await loadNames()
    }
}
