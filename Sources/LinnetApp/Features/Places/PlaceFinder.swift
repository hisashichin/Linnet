import MapKit
import LinnetCore

/// A place on Apple's map that photos may have been taken at.
struct FoundPlace: Equatable, Identifiable, Sendable {
    /// What it is, in the order they are listed: a shop may be what one looks for, and comes last.
    enum Kind: Int, Sendable { case nature, open, other, shop }
    let name: String
    let latitude: Double
    let longitude: Double
    /// eBird's code of its province.
    var region: String?
    let city: String?
    let kind: Kind
    /// From where the photos were taken.
    var metres: Double?
    var id: String { "\(name)|\(latitude)|\(longitude)" }
}

/// Names of places as people write them and as the map has them, compared and put right. Nothing here asks the map.
enum PlaceNames {
    /// "青空駅付近" is looked for as "青空駅": the map knows places, not what is around them. What was written can be used all the same.
    static func base(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespaces)
        for ending in ["附近", "周边", "周邊", "一带", "一帶", "付近", "周辺", "あたり"] where text.hasSuffix(ending) && text.count > ending.count {
            return String(text.dropLast(ending.count)).trimmingCharacters(in: .whitespaces)
        }
        for start in ["near ", "around "] where text.lowercased().hasPrefix(start) && text.count > start.count { return String(text.dropFirst(start.count)) }
        return text
    }
    /// Without what differs between Japanese, traditional and simplified writing, and without spaces.
    static func plain(_ text: String) -> [Character] {
        let simple = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        return simple.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).filter { !$0.isWhitespace }.map { japanese[$0] ?? $0 }
    }
    /// What only Japanese writes this way, of the characters names of places are made of.
    private static let japanese: [Character: Character] = Dictionary(uniqueKeysWithValues: zip("園駅浜稲沢瀬辺広栄桜竜塩黒関渓滝県図観緑鉄亀湾島嶋崎﨑斎円仏薬芦荘総蔵団児峠両対転楽検銭竈",
                                                                                              "园站滨稻泽濑边广荣樱龙盐黑关溪泷县图观绿铁龟湾岛岛崎崎斋圆佛药芦庄总藏团儿峠两对转乐检钱灶"))
    private static func isHan(_ character: Character) -> Bool { character.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) } }
    /// Whether a place may be the one asked for: most of the characters of a Chinese or Japanese name, or a word's beginning of another.
    static func isClose(_ name: String, to text: String) -> Bool {
        let asked = plain(text), has = plain(name)
        guard !asked.isEmpty else { return false }
        if asked.contains(where: isHan) { let all = Set(has); return asked.count(where: all.contains) * 2 > asked.count }
        return String(has).contains(String(asked))
    }
    static func contains(_ name: String, _ text: String) -> Bool { String(plain(name)).contains(String(plain(text))) }
    /// "月見干潟" and "月見干泻": as long, and one character apart at most.
    static func isSame(_ a: String, _ b: String) -> Bool {
        let a = plain(a), b = plain(b)
        return a == b || a.count > 2 && a.count == b.count && zip(a, b).count(where: { $0 != $1 }) <= 1 && a.contains(where: isHan)
    }
    /// The map in Chinese calls 月見干潟 "月見干泻". Asked in the language of the place for what stands there, it gives the name back; or the
    /// block's number, or a neighbour, which are not it.
    static func local(_ local: String, for name: String) -> String? {
        guard local != name, local.contains(where: isHan), name.contains(where: isHan), !local.contains(where: \.isNumber) || name.contains(where: \.isNumber) else { return nil }
        let a = plain(name), b = plain(local), all = Set(b)
        return a.count == b.count && a.count(where: all.contains) * 2 > a.count ? local : nil
    }
    /// The language places are called in there, where its writing differs from the other languages of the app.
    static func language(of region: String?) -> String? {
        switch region?.prefix(2) { case "JP": "ja"; case "TW", "HK", "MO": "zh-Hant"; case "CN": "zh-Hans"; default: nil }
    }
    /// A gate or a corner of a park is the park: "月見干潟公園 西ゲート".
    static func park(_ name: String) -> String {
        guard let first = name.split(separator: " ").first.map(String.init), ["公園", "公园", "緑地", "绿地"].contains(where: first.hasSuffix) else { return name }
        return first
    }
    /// Apple writes "月見区, 星野市"; from the larger to the smaller it is 星野市月見区.
    static func city(_ text: String) -> String {
        let parts = text.components(separatedBy: ", ")
        return parts.count == 2 && parts.allSatisfy({ $0.contains(where: isHan) }) ? parts[1] + parts[0] : text
    }
    /// "京都府星野市", "Hoshino, Chiba": the province and the city in it, the one alone where the other says the same.
    static func area(_ region: String?, _ city: String?, province: (String) -> String) -> String? {
        let wide = region.map(province), city = city.flatMap { $0.isEmpty ? nil : $0 }
        guard let wide else { return city }
        guard let city, plain(city) != plain(wide), !plain(wide).starts(with: plain(city)) else { return wide }
        if plain(city).starts(with: plain(wide)) { return city }
        // A city kept while the app spoke Chinese or Japanese is left out once it speaks English: "Tokyo国立市" is neither.
        if city.contains(where: isHan) { return wide.contains(where: isHan) ? wide + city : wide }
        return wide.contains(where: isHan) ? wide + " " + city : city + ", " + wide
    }
    /// The same place once, in the order to list them: what may be meant first, by its kind, then by how near it is.
    static func sorted(_ places: [FoundPlace], for text: String? = nil) -> [FoundPlace] {
        var kept: [FoundPlace] = []
        for place in places.sorted(by: { ($0.kind.rawValue, $0.metres ?? 0) < ($1.kind.rawValue, $1.metres ?? 0) }) {
            if kept.contains(where: { isSame($0.name, place.name) && Outing.kilometers(($0.latitude, $0.longitude), (place.latitude, place.longitude)) <= 1 }) { continue }
            kept.append(place)
        }
        guard let text else { return kept.sorted { $0.metres ?? 0 < $1.metres ?? 0 } }
        func whole(_ place: FoundPlace) -> Int { plain(place.name) == plain(text) ? 0 : contains(place.name, text) ? 1 : 2 }
        return kept.sorted { ($0.kind.rawValue, whole($0), $0.metres ?? 0) < ($1.kind.rawValue, whole($1), $1.metres ?? 0) }
    }
}

extension OutingRegions {
    /// The province and city an outing was in, as one reads them.
    nonisolated static func area(_ region: String?, _ city: String?) -> String? { PlaceNames.area(region, city) { name(code: $0) } }
}

/// Asks Apple's map where photos were taken. Only a position or what was typed is sent, never a photo; with 离线使用 on, nothing is.
@MainActor final class PlaceFinder {
    static let shared = PlaceFinder()
    enum Trouble: Error { case offline, unreachable }
    struct Results: Equatable { var close: [FoundPlace] = [], others: [FoundPlace] = [] }
    /// 离线使用 in 设置, read before each question: it may just have been turned on.
    var offline: () async -> Bool = { false }
    private let enabled = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
    private func isOffline() async -> Bool { if !enabled { return true }; return await offline() }
    private var cities: [String: String] = [:], around: [String: [FoundPlace]] = [:], answers: [String: Results] = [:]
    private var locale: Locale { Locale(identifier: InterfaceLanguage.current.rawValue) }

    private static let nature: [MKPointOfInterestCategory] = [.park, .nationalPark, .beach, .campground, .marina, .hiking, .zoo]
    private static let open: [MKPointOfInterestCategory] = [.publicTransport, .university, .school, .museum, .library, .landmark, .castle, .fortress, .nationalMonument, .aquarium, .planetarium, .stadium, .golf, .fairground, .airport, .fishing, .kayaking, .rvPark, .surfing, .swimming]
    private static let shops: Set<MKPointOfInterestCategory> = [.store, .foodMarket, .restaurant, .cafe, .bakery, .brewery, .winery, .distillery, .nightlife, .hotel, .atm, .bank, .gasStation, .evCharger, .carRental, .automotiveRepair, .parking, .pharmacy, .beauty, .spa, .laundry, .restroom, .fitnessCenter]
    private static func key(_ a: Double, _ b: Double) -> String { String(format: "%.3f,%.3f", a, b) }

    private func item(_ item: MKMapItem, isLand: Bool = false, from here: (Double, Double)?) -> FoundPlace? {
        guard let name = item.name, !name.isEmpty else { return nil }
        let at = item.location.coordinate, category = item.pointOfInterestCategory
        let kind: FoundPlace.Kind = category.map { Self.nature.contains($0) ? .nature : Self.open.contains($0) ? .open : Self.shops.contains($0) ? .shop : .other } ?? (isLand ? .nature : .other)
        return FoundPlace(name: kind == .nature ? PlaceNames.park(name) : name, latitude: at.latitude, longitude: at.longitude, city: item.addressRepresentations?.cityName.map(PlaceNames.city), kind: kind,
                          metres: here.map { item.location.distance(from: CLLocation(latitude: $0.0, longitude: $0.1)) })
    }
    private func lookUp(_ latitude: Double, _ longitude: Double, in locale: Locale) async throws -> MKMapItem? {
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: latitude, longitude: longitude)) else { return nil }
        request.preferredLocale = locale
        return try await Self.none(nil) { try await request.mapItems.first }
    }
    /// Nothing found is an answer; anything else went wrong on the way.
    private static func none<Value>(_ nothing: Value, _ ask: () async throws -> Value) async throws -> Value {
        do { return try await ask() } catch let error as MKError where error.code == .placemarkNotFound { return nothing } catch is CancellationError { throw CancellationError() } catch { throw Trouble.unreachable }
    }

    /// The city of a position, once for each.
    func city(_ latitude: Double, _ longitude: Double) async -> String? {
        let key = Self.key(latitude, longitude)
        if let known = cities[key] { return known.isEmpty ? nil : known }
        guard await !isOffline(), let found = try? await lookUp(latitude, longitude, in: locale) else { return nil }
        let city = found.addressRepresentations?.cityName.map(PlaceNames.city) ?? ""
        cities[key] = city; return city.isEmpty ? nil : city
    }
    /// The parks nearest to where photos were taken, without playgrounds.
    func nearby(_ latitude: Double, _ longitude: Double) async throws -> [FoundPlace] {
        let key = Self.key(latitude, longitude), here = (latitude, longitude)
        if let known = around[key] { return known }
        guard await !isOffline() else { throw Trouble.offline }
        var found: [FoundPlace] = []
        // What the position itself is called comes with them, where it is a place and not an address.
        if let here = try await lookUp(latitude, longitude, in: locale), here.pointOfInterestCategory.map(Self.nature.contains) ?? true, let place = item(here, isLand: true, from: (latitude, longitude)), !place.name.contains(where: \.isNumber) { found.append(place) }
        let request = MKLocalPointsOfInterestRequest(center: .init(latitude: latitude, longitude: longitude), radius: 2000)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: Self.nature)
        found += try await Self.none([]) { try await MKLocalSearch(request: request).start().mapItems.compactMap { item($0, from: here) } }
        let sorted = Array(PlaceNames.sorted(found.filter { place in !["児童", "こども", "ちびっこ", "遊び場", "儿童"].contains { place.name.contains($0) } }).prefix(5))
        around[key] = sorted; return sorted
    }
    /// Places of this name: around the photos, or in a country or province where they have no position.
    func search(_ text: String, near here: (Double, Double)?, region: String?) async throws -> Results {
        let base = PlaceNames.base(text), key = base + "|" + (here.map { Self.key($0.0, $0.1) } ?? region ?? "")
        if let known = answers[key] { return known }
        guard await !isOffline() else { throw Trouble.offline }
        let bounds = here.map { MKCoordinateRegion(center: .init(latitude: $0.0, longitude: $0.1), latitudinalMeters: 60_000, longitudinalMeters: 60_000) } ?? region.flatMap(Self.bounds)
        // A request brings a handful, which shops of the name can fill: parks, then stations and the like, then anything, each for itself.
        async let land = ask(base, bounds, land: true, only: [], from: here)
        async let nature = ask(base, bounds, land: false, only: Self.nature, from: here)
        async let open = ask(base, bounds, land: false, only: Self.open, from: here)
        async let any = ask(base, bounds, land: false, only: [], from: here)
        var found = try await land + nature + open + any
        if here == nil { found = await Self.placed(found) }
        let sorted = PlaceNames.sorted(found, for: base)
        func isHere(_ place: FoundPlace) -> Bool { here != nil || region == nil || place.region == nil || place.region == region || place.region!.hasPrefix(region! + "-") }
        let results = Results(close: sorted.filter { PlaceNames.isClose($0.name, to: base) && isHere($0) }, others: sorted.filter { !(PlaceNames.isClose($0.name, to: base) && isHere($0)) })
        answers[key] = results; return results
    }
    private func ask(_ text: String, _ bounds: MKCoordinateRegion?, land: Bool, only kinds: [MKPointOfInterestCategory], from here: (Double, Double)?) async throws -> [FoundPlace] {
        let request = MKLocalSearch.Request(); request.naturalLanguageQuery = text; request.resultTypes = land ? .physicalFeature : .pointOfInterest
        if let bounds { request.region = bounds; request.regionPriority = .required }
        if !kinds.isEmpty { request.pointOfInterestFilter = MKPointOfInterestFilter(including: kinds) }
        return try await Self.none([]) { try await MKLocalSearch(request: request).start().mapItems.compactMap { item($0, isLand: land, from: here) } }
    }
    private nonisolated static func placed(_ places: [FoundPlace]) async -> [FoundPlace] {
        await Task.detached(priority: .userInitiated) { places.map { var place = $0; place.region = ProvinceShapes.code(latitude: $0.latitude, longitude: $0.longitude); return place } }.value
            .map { var place = $0; place.region = place.region.map(OutingRegions.eBirdCode(shape:)); return place }
    }
    /// A chosen place as an outing keeps it: under the name it has there, with its city in the app's language.
    func settled(_ place: FoundPlace, region: String?, near here: (Double, Double)?) async -> PhotoPlace {
        let region = region ?? place.region, at = here ?? (place.latitude, place.longitude)
        async let city = city(at.0, at.1)
        var name = place.name
        if let language = PlaceNames.language(of: region), language != InterfaceLanguage.current.rawValue, await !isOffline(),
           let local = (try? await lookUp(place.latitude, place.longitude, in: Locale(identifier: language)))?.name, let own = PlaceNames.local(local, for: name) { name = own }
        return PhotoPlace(name: name, latitude: place.latitude, longitude: place.longitude, region: region, city: await city ?? place.city)
    }
    private static func bounds(of region: String) -> MKCoordinateRegion? {
        let code = OutingRegions.shapeCode(region), shapes = code.contains("-") ? ProvinceShapes.byCode[code].map { [$0] } ?? [] : ProvinceShapes.inCountry(code)
        let points = shapes.lazy.flatMap(\.rings).joined()
        var x = (1000.0, -1000.0), y = (1000.0, -1000.0)
        for point in points { x = (min(x.0, point[0]), max(x.1, point[0])); y = (min(y.0, point[1]), max(y.1, point[1])) }
        guard x.0 <= x.1 else { return nil }
        return MKCoordinateRegion(center: .init(latitude: (y.0 + y.1) / 2, longitude: (x.0 + x.1) / 2), span: .init(latitudeDelta: max(0.2, y.1 - y.0), longitudeDelta: max(0.2, min(360, x.1 - x.0))))
    }
}
