import LinnetCore
import SwiftUI

/// Where photos were taken: its region as the map has it, and the place out of those near by, by a search on Apple's map, or as one
/// writes it. One panel wherever an outing is made of photos or is given its place later.
///
/// Every line stands on the menus' two columns: what marks it (the magnifier, a tick, the plus) in the first, its words in the second.
struct PlacePicker: View {
    /// Where the photos were taken, where they know.
    let position: (Double, Double)?
    let current: PhotoPlace?
    /// The region before a place is chosen: read off the position, or said for all photos without one.
    let region: String?
    /// The city, where it was read already.
    var readCity: String? = nil
    /// The member's places so far, the latest first.
    let known: [PhotoPlace]
    /// What to begin the search with: the name of the photos' folder.
    var suggestion: String? = nil
    /// What else takes the place chosen here.
    var note: String? = nil
    /// A place from the map comes under the name the map gave; `better` has the one it has there, and its city, a moment later.
    let choose: (_ place: PhotoPlace, _ better: (@MainActor () async -> PhotoPlace)?) -> Void
    /// The region alone was changed.
    let chooseRegion: (String) -> Void

    static let width: CGFloat = 320
    @State private var text = ""
    @State private var near: Result<[FoundPlace], PlaceFinder.Trouble>?
    @State private var found: Result<PlaceFinder.Results, PlaceFinder.Trouble>?
    /// What `found` answers: until the next answer the one before stays, or the panel would jump with every letter.
    @State private var city: String?
    @State private var showsOthers = false
    @State private var choosingRegion = false
    @State private var said: String?
    @FocusState private var typing: Bool
    @Environment(\.atlasFloatingRoomBelow) private var roomBelow
    /// As many rows as stay under the button with what is around them, seven at most and three at least.
    private var listHeight: CGFloat {
        let row = AtlasPopoverStyle.rowHeight + AtlasChoiceMenuMetrics.rowSpacing
        return min(7 * row, max(3 * row, roomBelow - 4 * row - (note == nil ? 20 : 46)))
    }

    private var query: String { text.trimmingCharacters(in: .whitespaces) }
    /// Of photos that know where they were taken, only what is there: a park of that name in another town would take the outing with it.
    private var been: [PhotoPlace] { Self.been(known, at: position) }
    static func been(_ known: [PhotoPlace], at position: (Double, Double)?) -> [PhotoPlace] {
        guard let position else { return known }
        return known.filter { place in place.latitude.flatMap { a in place.longitude.map { Outing.kilometers(position, (a, $0)) <= 5 } } ?? false }
    }
    private var shownCity: String? { said == nil ? current?.city ?? readCity ?? city : nil }
    private var shownRegion: String? { said ?? current?.region ?? region }
    /// Without a position a search needs somewhere to look: where one was last, or this Mac's country.
    private var scope: String? { shownRegion ?? known.lazy.compactMap(\.region).first ?? Locale.current.region?.identifier }

    var body: some View {
        Group {
            if choosingRegion {
                PlaceRegionList(selected: shownRegion, known: known.compactMap(\.region), back: L("地点")) { choosingRegion = false; typing = true } choose: { code in
                    said = code; city = nil; found = nil; choosingRegion = false; typing = true; chooseRegion(code)
                }
            } else { page }
        }
        .foregroundStyle(AtlasStyle.Palette.ink)
        .task {
            if let position {
                if current?.city == nil, readCity == nil { city = await PlaceFinder.shared.city(position.0, position.1) }
                near = await Self.answer { try await PlaceFinder.shared.nearby(position.0, position.1) }
            }
        }
        .task(id: query + "|" + (position == nil ? scope ?? "" : "")) {
            guard !query.isEmpty else { found = nil; showsOthers = false; return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let result = await Self.answer { try await PlaceFinder.shared.search(query, near: position, region: position == nil ? scope : nil) }
            if !Task.isCancelled { found = result; showsOthers = false }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("place.picker")
    }
    private static func answer<Value>(_ ask: () async throws -> Value) async -> Result<Value, PlaceFinder.Trouble> {
        do { return .success(try await ask()) } catch { return .failure(error as? PlaceFinder.Trouble ?? .unreachable) }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: AtlasChoiceMenuMetrics.rowSpacing) {
            PlaceSearchField(prompt: L("搜索地点"), text: $text, typing: $typing) { submit() }
            AtlasMenuRow(title: L("国家和地区")) { choosingRegion = true } trailing: {
                HStack(spacing: 6) {
                    Text(OutingRegions.area(shownRegion, shownCity) ?? L("未选择")).font(AtlasStyle.Scale.body).lineLimit(1)
                        .foregroundStyle(shownRegion == nil ? AtlasStyle.Palette.faint : AtlasStyle.Palette.soft)
                    AtlasIcon(symbol: "chevron.right", size: 12).foregroundStyle(AtlasStyle.Palette.faint)
                }
            }
            .accessibilityIdentifier("place.region")
            if query.isEmpty { suggestions } else { results }
            if let note { PlaceWords(note).padding(.bottom, 4) }
        }
        .padding(AtlasPopoverStyle.inset)
        .onAppear { if text.isEmpty { text = current.flatMap { $0.name.isEmpty ? nil : $0.name } ?? suggestion ?? "" }; typing = true }
    }

    // MARK: Before anything is typed

    @ViewBuilder private var suggestions: some View {
        let been = been
        if !been.isEmpty { PlaceHairline(); PlaceTitle(L("去过的地点")); ForEach(been.prefix(5), id: \.self) { row($0) } }
        if position != nil {
            switch near {
            case nil: PlaceHairline(); waiting
            case .success(let places):
                let others = places.filter { place in !been.contains { PlaceNames.isSame($0.name, place.name) } }
                if !others.isEmpty { PlaceHairline(); PlaceTitle(L("附近的地点")); ForEach(others) { row($0) } }
            case .failure(let trouble): PlaceHairline(); PlaceWords(Self.words(trouble))
            }
        }
    }

    // MARK: A search

    @ViewBuilder private var results: some View {
        let base = PlaceNames.base(query), been = been.filter { PlaceNames.contains($0.name, base) }.prefix(5)
        PlaceHairline()
        switch found {
        case nil:
            ForEach(been, id: \.self) { row($0) }
            if been.isEmpty { waiting }
        case .success(let all):
            let close = all.close.filter { place in !been.contains { PlaceNames.isSame($0.name, place.name) } }
            if been.isEmpty, close.isEmpty, all.others.isEmpty { PlaceWords(L("Apple 地图中没有此地点")) } else {
                AtlasMenuList(limit: listHeight) {
                    VStack(alignment: .leading, spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                        ForEach(been, id: \.self) { row($0) }
                        ForEach(close) { row($0) }
                        if !all.others.isEmpty {
                            if been.isEmpty, close.isEmpty { PlaceWords(L("Apple 地图中没有此地点")) }
                            AtlasMenuRow(title: L("其他结果 \(all.others.count) 个"), secondary: true) { showsOthers.toggle() } trailing: { AtlasIcon(symbol: showsOthers ? "chevron.up" : "chevron.down", size: 12).foregroundStyle(AtlasStyle.Palette.faint) }
                                .accessibilityIdentifier("place.others")
                            if showsOthers { ForEach(all.others) { row($0) } }
                        }
                    }
                }
            }
        case .failure(let trouble):
            ForEach(been, id: \.self) { row($0) }
            PlaceWords(Self.words(trouble))
        }
        // Apart from what was found: this is no place on the map, but the words as they stand.
        PlaceHairline()
        PlaceOwnRow(title: L("使用“\(query)”")) { useOwn() }
    }
    static func words(_ trouble: PlaceFinder.Trouble) -> String {
        switch trouble { case .offline: L("已设为离线使用，无法查询 Apple 地图"); case .unreachable: L("无法连接 Apple 地图") }
    }
    private var waiting: some View { ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: AtlasPopoverStyle.rowHeight) }

    private func row(_ place: PhotoPlace) -> some View {
        AtlasMenuRow(title: SpeciesText.place(locationNameParts(place.name).primary), selected: place.name == current?.name) { pick(place) } trailing: { trailing(distance(place.latitude, place.longitude) ?? OutingRegions.area(place.region, place.city) ?? "") }
            .accessibilityIdentifier("place.known")
    }
    private func row(_ place: FoundPlace) -> some View {
        AtlasMenuRow(title: place.name, selected: false) { pick(place) } trailing: { trailing(place.metres.map(Self.distance) ?? OutingRegions.area(place.region, place.city) ?? "") }
            .accessibilityIdentifier("place.found")
    }
    private func trailing(_ text: String) -> some View {
        Text(text).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).truncationMode(.head)
    }
    private func distance(_ latitude: Double?, _ longitude: Double?) -> String? {
        guard let position, let latitude, let longitude else { return nil }
        return Self.distance(Outing.kilometers(position, (latitude, longitude)) * 1000)
    }
    static func distance(_ metres: Double) -> String { metres < 950 ? L("\(max(10, Int((metres / 10).rounded()) * 10)) 米") : L("\(String(format: "%.1f", metres / 1000)) 公里") }

    // MARK: Choosing

    private func pick(_ place: PhotoPlace) { choose(place, nil) }
    private func pick(_ place: FoundPlace) {
        let region = position == nil ? place.region ?? scope : shownRegion
        choose(PhotoPlace(name: place.name, latitude: place.latitude, longitude: place.longitude, region: region, city: position == nil ? place.city : shownCity)) { [position] in
            await PlaceFinder.shared.settled(place, region: region, near: position)
        }
    }
    private func useOwn() {
        // The words changed, the place did not: where a name from the map was put right, its position stays.
        let same = current.flatMap { PlaceNames.base(query) == $0.name || PlaceNames.contains(query, $0.name) ? $0 : nil }
        choose(PhotoPlace(name: query, latitude: same?.latitude, longitude: same?.longitude, region: shownRegion ?? (position == nil ? scope : nil), city: shownCity), nil)
    }
    /// Return takes the place of just that name, else the words themselves.
    private func submit() {
        guard !query.isEmpty else { return }
        if let place = been.first(where: { PlaceNames.plain($0.name) == PlaceNames.plain(query) }) { pick(place) }
        else if case .success(let all) = found, let place = all.close.first(where: { PlaceNames.plain($0.name) == PlaceNames.plain(query) }) { pick(place) }
        else { useOwn() }
    }
}

/// Countries, then a country's provinces: those one has been to first.
struct PlaceRegionList: View {
    let selected: String?
    let known: [String]
    /// Where the way back leads; nil where the list is all there is.
    let back: String?
    let leave: () -> Void
    let choose: (String) -> Void
    @State private var country: String?
    @State private var text = ""
    @FocusState private var typing: Bool

    static let codes: [String] = Array(Set(ProvinceShapes.all.map(\.country)).union(WorldRegions.all.map(\.code)).filter { $0.count == 2 && $0.allSatisfy(\.isLetter) && OutingRegions.countryName($0) != $0 })
    private struct Option: Identifiable { let id: String, name: String }
    private func options(_ codes: [String], name: (String) -> String) -> [Option] {
        codes.map { Option(id: $0, name: name($0)) }.filter { !$0.name.isEmpty }.sorted { $0.name.compare($1.name, locale: Locale(identifier: InterfaceLanguage.current.rawValue)) == .orderedAscending }
    }
    var body: some View {
        let all = country.map { code in options(ProvinceShapes.inCountry(code).map { OutingRegions.eBirdCode(shape: $0.code) }) { OutingRegions.name(code: $0) } } ?? options(Self.codes, name: OutingRegions.countryName)
        let been = Set(known.map { country == nil ? String($0.prefix(2)) : $0 } + (country == nil ? [Locale.current.region?.identifier, selected.map { String($0.prefix(2)) }] : [selected]).compactMap { $0 })
        let first = text.isEmpty ? all.filter { been.contains($0.id) } : [], rest = all.filter { text.isEmpty ? !been.contains($0.id) : PlaceNames.contains($0.name, text) }
        VStack(alignment: .leading, spacing: AtlasChoiceMenuMetrics.rowSpacing) {
            if country != nil || back != nil {
                Button { if country != nil { country = nil; text = "" } else { leave() } } label: {
                    HStack(spacing: 3) { AtlasIcon(symbol: "chevron.left", size: 12); Text(country == nil ? back ?? "" : L("国家和地区")) }
                        .font(AtlasStyle.Scale.supporting.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.blue).padding(.horizontal, 8).frame(height: 24).contentShape(.rect)
                }
                .buttonStyle(AtlasButtonStyle(kind: .row, radius: AtlasPopoverStyle.rowRadius)).accessibilityIdentifier("place.region.back")
            }
            PlaceSearchField(prompt: country == nil ? L("搜索国家和地区") : L("搜索\(country.map(OutingRegions.countryName) ?? "")的地区"), text: $text, typing: $typing) { if let only = rest.first, text.isEmpty == false { take(only.id) } }
            if let country, text.isEmpty { AtlasMenuRow(title: L("仅选\(OutingRegions.countryName(country))"), selected: selected == country) { choose(country) }.accessibilityIdentifier("place.region.whole"); PlaceHairline() }
            AtlasMenuList(limit: 300) {
                VStack(alignment: .leading, spacing: AtlasChoiceMenuMetrics.rowSpacing) {
                    ForEach(first) { row($0) }
                    if !first.isEmpty, !rest.isEmpty { PlaceHairline() }
                    LazyVStack(spacing: AtlasChoiceMenuMetrics.rowSpacing) { ForEach(rest) { row($0) } }
                    if first.isEmpty, rest.isEmpty { PlaceWords(L("没有匹配的地区")) }
                }
            }
        }
        .padding(AtlasPopoverStyle.inset).foregroundStyle(AtlasStyle.Palette.ink).onAppear { typing = true }
    }
    private func row(_ option: Option) -> some View {
        AtlasMenuRow(title: option.name, selected: country == nil ? selected?.prefix(2) == option.id[...] : selected == option.id) { take(option.id) } trailing: {
            if country == nil, hasProvinces(option.id) { AtlasIcon(symbol: "chevron.right", size: 12).foregroundStyle(AtlasStyle.Palette.faint) }
        }
        .accessibilityIdentifier("place.region." + option.id)
    }
    private func hasProvinces(_ code: String) -> Bool { ProvinceShapes.inCountry(code).count > 1 }
    private func take(_ code: String) { if country == nil, hasProvinces(code) { country = code; text = "" } else { choose(code) } }
}

// MARK: Parts

private enum PlaceColumns {
    /// Where the words of a menu's rows begin.
    @MainActor static var words: CGFloat { AtlasChoiceMenuMetrics.rowInset + AtlasChoiceMenuMetrics.checkmarkWidth + AtlasChoiceMenuMetrics.columnSpacing }
}
private struct PlaceSearchField: View {
    let prompt: String
    @Binding var text: String
    var typing: FocusState<Bool>.Binding
    let submit: () -> Void
    var body: some View {
        HStack(spacing: AtlasChoiceMenuMetrics.columnSpacing) {
            AtlasIcon(symbol: "magnifyingglass", size: 12).foregroundStyle(AtlasStyle.Palette.faint).frame(width: AtlasChoiceMenuMetrics.checkmarkWidth)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(AtlasStyle.Scale.body).focused(typing).onSubmit(submit).accessibilityIdentifier("place.search")
            if !text.isEmpty { AtlasCloseButton(title: L("清除", as: "search"), size: 18) { text = "" } }
        }
        .padding(.horizontal, AtlasChoiceMenuMetrics.rowInset).frame(height: AtlasPopoverStyle.rowHeight)
        .background(AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasPopoverStyle.rowRadius)).padding(.bottom, 2)
    }
}
private struct PlaceHairline: View {
    var body: some View { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.1)).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 3) }
}
private struct PlaceTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(AtlasStyle.Scale.label.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.soft).padding(.leading, PlaceColumns.words).padding(.top, 4).padding(.bottom, 2) }
}
/// A line to read, under the rows' words.
private struct PlaceWords: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).fixedSize(horizontal: false, vertical: true)
            .padding(.leading, PlaceColumns.words).padding(.trailing, AtlasChoiceMenuMetrics.rowInset).padding(.vertical, 6)
    }
}
private struct PlaceOwnRow: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: AtlasChoiceMenuMetrics.columnSpacing) {
                AtlasIcon(symbol: "plus", size: 12).frame(width: AtlasChoiceMenuMetrics.checkmarkWidth)
                Text(title).font(.system(size: AtlasChoiceMenuMetrics.fontSize)).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(AtlasStyle.Palette.blue).padding(.horizontal, AtlasChoiceMenuMetrics.rowInset).frame(height: AtlasPopoverStyle.rowHeight).contentShape(.rect)
        }
        .buttonStyle(AtlasButtonStyle(kind: .row, radius: AtlasPopoverStyle.rowRadius)).accessibilityLabel(title).accessibilityIdentifier("place.own")
    }
}
