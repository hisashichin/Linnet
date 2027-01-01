import AppKit
import MapKit
import LinnetCore
import SwiftUI

/// 出行's map, eBird style: the world colored by species seen in each country, a country colored by province, then a
/// province on Apple's map with the places themselves. The left column lists the outings of whatever level is shown.
enum OutingsMapLevel: Hashable {
    case world
    case country(String)
    case province(String)
}

/// A province of Natural Earth's admin-1 set (public domain), simplified to about 3 km (see Docs/MAP_DATA.md).
struct ProvinceShape: Decodable, Sendable {
    let code: String
    let country: String
    let name: String
    let nameZh: String
    let rings: [[[Double]]]
}

/// Read once, off the main thread: `preload()` starts it when a library opens. Decoding the shapes on first use took
/// about a third of a second inside 统计's first draw (the province names come from here).
enum ProvinceShapes {
    nonisolated static func preload() { Task.detached(priority: .utility) { _ = byCode } }
    nonisolated static let all: [ProvinceShape] = {
        guard let url = Bundle.main.url(forResource: "world-provinces", withExtension: "json"),
              let data = try? Data(contentsOf: url), let shapes = try? JSONDecoder().decode([ProvinceShape].self, from: data) else { return [] }
        return shapes
    }()
    nonisolated static let byCode: [String: ProvinceShape] = Dictionary(all.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
    static func inCountry(_ code: String) -> [ProvinceShape] { all.filter { $0.country == code } }
    /// The province a position is in; just off its simplified coast, the one whose edge is nearest within some twenty kilometres.
    nonisolated static func code(latitude: Double, longitude: Double) -> String? {
        var nearest: (code: String, distance: Double)?
        let narrow = max(0.1, cos(latitude * .pi / 180))
        for shape in all {
            var inside = false
            for ring in shape.rings where ring.count > 2 {
                var previous = ring[ring.count - 1]
                for point in ring {
                    if (point[1] > latitude) != (previous[1] > latitude), longitude < (previous[0] - point[0]) * (latitude - point[1]) / (previous[1] - point[1]) + point[0] { inside.toggle() }
                    let x = (point[0] - longitude) * narrow, y = point[1] - latitude, distance = x * x + y * y
                    if distance < nearest?.distance ?? 0.04 { nearest = (shape.code, distance) }
                    previous = point
                }
            }
            if inside { return shape.code }
        }
        return nearest?.code
    }
}

/// eBird's region code on each outing, read as a country and a province of the shapes above.
@MainActor enum OutingRegions {
    static func country(_ outing: Outing) -> String? {
        guard let code = outing.regionCode, let first = code.split(separator: "-", omittingEmptySubsequences: false).first, !first.isEmpty else { return nil }
        return String(first)
    }
    /// Nil when eBird gave the country alone (such as "SG-").
    static func province(_ outing: Outing) -> String? {
        guard let code = outing.regionCode, let dash = code.firstIndex(of: "-"), code.index(after: dash) < code.endIndex else { return nil }
        return shapeCode(code)
    }
    /// eBird still uses the old numeric codes for mainland China (CN-34); Natural Earth uses the ISO letters (CN-AH).
    nonisolated static func shapeCode(_ code: String) -> String {
        guard code.hasPrefix("CN-"), let number = Int(code.dropFirst(3)), let letters = china[number] else { return code }
        return "CN-" + letters
    }
    /// The same the other way, for a place found on the map.
    nonisolated static func eBirdCode(shape code: String) -> String {
        guard code.hasPrefix("CN-"), let number = china.first(where: { $0.value == code.dropFirst(3) })?.key else { return code }
        return "CN-\(number)"
    }
    private nonisolated static let china: [Int: String] = [11: "BJ", 12: "TJ", 13: "HE", 14: "SX", 15: "NM", 21: "LN", 22: "JL", 23: "HL", 31: "SH", 32: "JS", 33: "ZJ",
        34: "AH", 35: "FJ", 36: "JX", 37: "SD", 41: "HA", 42: "HB", 43: "HN", 44: "GD", 45: "GX", 46: "HI", 50: "CQ", 51: "SC", 52: "GZ", 53: "YN",
        54: "XZ", 61: "SN", 62: "GS", 63: "QH", 64: "NX", 65: "XJ", 71: "TW", 91: "HK", 92: "MO"]
    nonisolated static func countryName(_ code: String) -> String {
        switch code { case "CN": L("中国大陆"); case "HK": L("香港"); case "MO": L("澳门"); case "TW": L("台湾")
        default: Locale(identifier: InterfaceLanguage.current.rawValue).localizedString(forRegionCode: code) ?? code }
    }
    nonisolated static func provinceName(_ code: String) -> String {
        guard let shape = ProvinceShapes.byCode[code] else { return code }
        switch InterfaceLanguage.current {
        case .chinese: return shape.nameZh.isEmpty ? shape.name : shape.nameZh
        // Known by its code in the Japanese list (Japan, its neighbours and Thailand); elsewhere the English name.
        case .japanese: let name = L(text: code); return name == code ? shape.name : name
        case .english: return shape.name
        }
    }
    /// eBird's code as people say it: 京都府 for JP-12, 新加坡 for SG- (a country alone).
    nonisolated static func name(code: String) -> String {
        let parts = code.split(separator: "-", omittingEmptySubsequences: true)
        return parts.count > 1 ? provinceName(shapeCode(code)) : countryName(parts.first.map(String.init) ?? code)
    }
    static func name(_ level: OutingsMapLevel) -> String {
        switch level { case .world: L("世界"); case .country(let code): countryName(code); case .province(let code): provinceName(code) }
    }
    /// One level up: a province's country, a country's world.
    static func parent(of level: OutingsMapLevel) -> OutingsMapLevel? {
        switch level {
        case .world: nil
        case .country: .world
        case .province(let code): ProvinceShapes.byCode[code].map { .country($0.country) } ?? .country(String(code.prefix { $0 != "-" }))
        }
    }
    static func outings(_ all: [Outing], in level: OutingsMapLevel) -> [Outing] {
        switch level {
        case .world: all
        case .country(let code): all.filter { country($0) == code }
        case .province(let code): all.filter { province($0) == code }
        }
    }
    /// A country is colored by province only when every outing there names a province that has a shape; otherwise its
    /// places are shown straight away. Photos said to be of the country alone change nothing for the rest.
    static func hasProvinces(_ country: String, in all: [Outing]) -> Bool {
        let list = all.filter { self.country($0) == country && !($0.fromPhotos != nil && province($0) == nil) }
        return !list.isEmpty && list.allSatisfy { province($0).map { ProvinceShapes.byCode[$0] != nil } ?? false }
    }
    static func species(_ list: [Outing]) -> Int { Set(list.flatMap { $0.species.filter { $0.uncountedAs == nil }.map(\.id) }).count }
}

// MARK: - The map

struct OutingsMapView: View {
    @ObservedObject var outings: OutingsModel
    let open: (Outing) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let level = outings.mapLevel, list = OutingRegions.outings(outings.shown, in: level)
        // The container keeps the old level on screen while the new one fades in, which is what makes the transition visible.
        ZStack(alignment: .topLeading) {
            Group {
                switch level {
                case .world:
                    OutingsRegionMap(kind: .world, outings: outings.shown, up: nil) { code in go(to: .country(code)) }
                // By all its outings, as `showOnMap` asks: a search that finds none here leaves the country's own map, grey.
                case .country(let code) where OutingRegions.hasProvinces(code, in: outings.outings):
                    OutingsRegionMap(kind: .country(code), outings: outings.shown, up: goUp) { province in go(to: .province(province)) }
                default:
                    OutingsPlaceMap(outings: outings, list: list, level: level, open: open)
                }
            }
            // Levels are drawn in different projections (and the last is Apple's map), so they cannot line up for a true zoom:
            // the next one fades in with a slight growth instead.
            .id(level).transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96)), removal: .opacity))
            if let parent = OutingRegions.parent(of: level) {
                backButton(parent).padding(16).transition(.opacity)
            }
        }
        .background(AtlasStyle.Palette.content)
        .accessibilityElement(children: .contain).accessibilityIdentifier("outings.map")
    }
    private func go(to level: OutingsMapLevel) {
        withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.zoom, reduceMotion: reduceMotion)) { outings.mapPlace = nil; outings.mapLevel = level }
    }
    private func goUp() { if let parent = OutingRegions.parent(of: outings.mapLevel) { go(to: parent) } }
    /// Up one level from right where you are looking: the top-left of the map, Esc, or ⌘↑ (and zooming out past the widest view).
    private func backButton(_ parent: OutingsMapLevel) -> some View {
        // The shared back button, frosted over the map.
        AtlasBackButton(title: OutingRegions.name(parent), floating: true) { go(to: parent) }
        .keyboardShortcut(.cancelAction)
        .background { Button("", action: goUp).keyboardShortcut(.upArrow, modifiers: .command).opacity(0).allowsHitTesting(false) }
        .accessibilityLabel(L("返回\(OutingRegions.name(parent))"))
        .accessibilityIdentifier("outings.map.back")
    }
}

/// At the top of the left column in map mode: where the map is (each level clickable) and its three numbers, right above
/// the outings it lists. A long path wraps between levels, never inside a name.
struct OutingsMapHeader: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var outings: OutingsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let level = outings.mapLevel, list = OutingRegions.outings(outings.shown, in: level)
        var parents: [OutingsMapLevel] = []
        switch level {
        case .world: break
        case .country: parents = [.world]
        case .province(let code): parents = [.world] + [ProvinceShapes.byCode[code].map { .country($0.country) }].compactMap { $0 }
        }
        let province: Bool = { if case .province = level { true } else { false } }()
        // A small title card: the level's name large, then its numbers in columns.
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                // The level's name, and for a province its country in gray beside it, or under it when both do not fit
                // on one line. Going up is the map's own back button (and Esc, ⌘↑); the names here are not links.
                let title = Text(OutingRegions.name(level)).font(AtlasStyle.Scale.metric)
                if let country = province ? parents.last.map(OutingRegions.name) : nil {
                    let place = Text(country).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.soft)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { title.lineLimit(1); place.lineLimit(1) }.fixedSize()
                        VStack(alignment: .leading, spacing: 2) {
                            title.lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            place.lineLimit(1).truncationMode(.middle)
                        }
                    }
                } else {
                    title.lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(alignment: .top, spacing: 0) {
                let complete = list.reduce(0) { $0 + $1.completeChecklistCount }
                stat(OutingRegions.species(list), L("种"))
                stat(list.listCount, L("次出行", as: list.listCount == 1 ? "one" : nil))
                if model.usesEBird { stat(complete, L("份完整清单", as: complete == 1 ? "one" : nil)) }
            }
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Edge to edge and lighter than the month rules, so the header reads as its own block above the list.
        .overlay(alignment: .bottom) { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1) }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion), value: level)
    }
    private func stat(_ value: Int, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: "\(value)").font(AtlasStyle.Scale.date).monospacedDigit().contentTransition(.numericText(value: Double(value)))
            Text(unit).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Colored regions (world and country)

private final class RegionGeometry {
    /// `box` holds the largest piece of its land.
    struct Region { let code: String; let path: Path; let label: CGPoint; let box: CGRect }
    let regions: [Region]
    let bounds: CGRect
    /// The outline of the whole world in the world projection: drawing is clipped to it, so land repeated across the seam stays inside.
    let clip: Path?
    init(regions: [Region], bounds: CGRect, clip: Path? = nil) { self.regions = regions; self.bounds = bounds; self.clip = clip }
    /// The world is centred on the Pacific (150°E), as on the maps used in East Asia.
    nonisolated static let centralMeridian = 150.0

    @MainActor private static var cache: [String: RegionGeometry] = [:]
    @MainActor static func world() -> RegionGeometry {
        if let hit = cache["world"] { return hit }
        // Longitudes are taken relative to the central meridian and kept continuous along each ring; a ring that runs over
        // the seam is drawn a second time on the other side, and the outline clip trims both copies.
        let shapes = WorldRegions.all.map { region -> (String, [[[Double]]], [[[Double]]]) in
            var primary: [[[Double]]] = [], extra: [[[Double]]] = []
            for ring in region.polygons.compactMap(\.first) {
                var previous: Double?, shifted: [[Double]] = []
                for point in ring where point.count >= 2 {
                    var lon = point[0] - centralMeridian
                    if let previous { while lon - previous > 180 { lon -= 360 }; while lon - previous < -180 { lon += 360 } }
                    else { while lon >= 180 { lon -= 360 }; while lon < -180 { lon += 360 } }
                    previous = lon; shifted.append([lon, point[1]])
                }
                primary.append(shifted)
                let lons = shifted.map { $0[0] }
                if (lons.min() ?? 0) < -180 { extra.append(shifted.map { [$0[0] + 360, $0[1]] }) }
                if (lons.max() ?? 0) > 180 { extra.append(shifted.map { [$0[0] - 360, $0[1]] }) }
            }
            return (region.code, primary, extra)
        }
        var outline = Path()
        let edge = stride(from: -90.0, through: 90.0, by: 2).map { naturalEarth(180, $0) } + stride(from: 90.0, through: -90.0, by: -2).map { naturalEarth(-180, $0) }
        outline.addLines(edge); outline.closeSubpath()
        let built = build(shapes, project: naturalEarth)
        let value = RegionGeometry(regions: built.regions, bounds: outline.boundingRect, clip: outline)
        cache["world"] = value; return value
    }
    @MainActor static func country(_ code: String) -> RegionGeometry {
        if let hit = cache[code] { return hit }
        let value = build(ProvinceShapes.inCountry(code).map { ($0.code, $0.rings, []) }, project: mercator)
        cache[code] = value; return value
    }
    /// Projected once; the fit to the view is a transform. The fit leaves out far, small islands so the land stays large.
    private static func build(_ shapes: [(String, [[[Double]]], [[[Double]]])], project: (Double, Double) -> CGPoint) -> RegionGeometry {
        var regions: [Region] = [], rings: [(points: [CGPoint], area: CGFloat)] = []
        for (code, list, extra) in shapes {
            var path = Path(), largest: (points: [CGPoint], area: CGFloat) = ([], 0)
            for ring in extra {
                let points = ring.compactMap { $0.count >= 2 ? project($0[0], $0[1]) : nil }
                guard points.count > 2 else { continue }
                path.move(to: points[0]); points.dropFirst().forEach { path.addLine(to: $0) }; path.closeSubpath()
            }
            for ring in list {
                let points = ring.compactMap { $0.count >= 2 ? project($0[0], $0[1]) : nil }
                guard points.count > 2 else { continue }
                path.move(to: points[0]); points.dropFirst().forEach { path.addLine(to: $0) }; path.closeSubpath()
                let area = abs(zip(points, points.dropFirst() + [points[0]]).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }) / 2
                rings.append((points, area))
                if area > largest.area { largest = (points, area) }
            }
            let box = Path { $0.addLines(largest.points) }.boundingRect
            regions.append(Region(code: code, path: path, label: CGPoint(x: box.midX, y: box.midY), box: box))
        }
        let biggest = rings.map(\.area).max() ?? 0
        let fit = rings.filter { $0.area >= biggest * 0.02 }.reduce(CGRect.null) { box, ring in box.union(Path { $0.addLines(ring.points) }.boundingRect) }
        return RegionGeometry(regions: regions, bounds: fit.isNull ? CGRect(x: 0, y: 0, width: 1, height: 1) : fit)
    }
    /// The Natural Earth projection (Šavrič et al.): the familiar world shape eBird's map also uses, without Equal Earth's squeeze.
    nonisolated static func naturalEarth(_ lon: Double, _ lat: Double) -> CGPoint {
        let phi = lat * .pi / 180, lambda = lon * .pi / 180, p2 = phi * phi, p4 = p2 * p2
        let x = lambda * (0.870700 - 0.131979 * p2 - 0.013791 * p4 + 0.003971 * p4 * p4 * p2 - 0.001529 * p4 * p4 * p4)
        let y = phi * (1.007226 + 0.015085 * p2 - 0.044475 * p4 * p2 + 0.028874 * p4 * p4 - 0.005916 * p4 * p4 * p2)
        return CGPoint(x: x, y: -y)
    }
    nonisolated static func mercator(_ lon: Double, _ lat: Double) -> CGPoint {
        CGPoint(x: lon * .pi / 180, y: -log(tan(.pi / 4 + max(-85, min(85, lat)) * .pi / 360)))
    }
    func transform(in size: CGSize, inset: UIInset) -> CGAffineTransform {
        let width = max(1, size.width - inset.left - inset.right), height = max(1, size.height - inset.top - inset.bottom)
        let scale = min(width / bounds.width, height / bounds.height)
        let x = inset.left + (width - bounds.width * scale) / 2 - bounds.minX * scale
        let y = inset.top + (height - bounds.height * scale) / 2 - bounds.minY * scale
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y)
    }
    struct UIInset { let top, left, bottom, right: CGFloat }
}

/// The colored regions under an animatable camera: SwiftUI interpolates zoom and pan frame by frame, so the zoom buttons
/// and double-click glide instead of jump.
private struct RegionCanvas: View, Animatable {
    var zoom: CGFloat
    var pan: CGSize
    let fit: CGAffineTransform
    let regions: [RegionGeometry.Region]
    var clip: Path? = nil
    let hovered: String?
    let fill: (String) -> Color
    let edge: Color
    let highlight: Color
    nonisolated var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(zoom, AnimatablePair(pan.width, pan.height)) }
        set { zoom = newValue.first; pan = CGSize(width: newValue.second.first, height: newValue.second.second) }
    }
    var body: some View {
        let transform = fit.concatenating(CGAffineTransform(scaleX: zoom, y: zoom)).concatenating(CGAffineTransform(translationX: pan.width, y: pan.height))
        Canvas { context, _ in
            context.concatenate(transform)
            if let clip { context.clip(to: clip) }
            let hair = 0.6 / transform.a
            for region in regions {
                context.fill(region.path, with: .color(fill(region.code)))
                context.stroke(region.path, with: .color(edge), lineWidth: hair)
            }
            // The region under the pointer lightens a little and gets a thin, soft edge.
            if let hovered, let region = regions.first(where: { $0.code == hovered }) {
                context.fill(region.path, with: .color(highlight))
                context.stroke(region.path, with: .color(AtlasStyle.Palette.ink.opacity(0.45)), lineWidth: 1 / transform.a)
            }
        }
    }
}

private struct OutingsRegionMap: View {
    enum Kind: Equatable { case world, country(String) }
    let kind: Kind
    let outings: [Outing]
    /// Zooming out past the widest view goes up a level (nil on the world).
    let up: (() -> Void)?
    let pick: (String) -> Void
    @State private var hovered: String?
    @State private var pointer: CGPoint?
    /// The user's zoom (1 = fitted) and pan on top of the fit; reset when the level changes (the view is recreated).
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var dragStart: CGSize?
    @State private var pinchStart: CGFloat?
    @State private var wheel: Any?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var geometry: RegionGeometry {
        switch kind { case .world: RegionGeometry.world(); case .country(let code): RegionGeometry.country(code) }
    }
    /// Species and outings per region at this level.
    private var values: [String: (species: Int, outings: Int)] {
        let groups = Dictionary(grouping: outings) { outing -> String? in
            switch kind {
            case .world: OutingRegions.country(outing)
            case .country(let code): OutingRegions.country(outing) == code ? OutingRegions.province(outing) : nil
            }
        }
        var result: [String: (Int, Int)] = [:]
        for (key, list) in groups { if let key { result[key] = (OutingRegions.species(list), list.listCount) } }
        return result
    }
    private func name(_ code: String) -> String { kind == .world ? OutingRegions.countryName(code) : OutingRegions.provinceName(code) }
    private func view(_ fit: CGAffineTransform) -> CGAffineTransform {
        fit.concatenating(CGAffineTransform(scaleX: zoom, y: zoom)).concatenating(CGAffineTransform(translationX: pan.width, y: pan.height))
    }
    /// Zooms about a point on screen, keeping that point still.
    private func zoom(to value: CGFloat, around point: CGPoint) {
        let next = min(16, max(1, value)), ratio = next / zoom
        pan = CGSize(width: point.x - (point.x - pan.width) * ratio, height: point.y - (point.y - pan.height) * ratio)
        zoom = next
        if next == 1 { pan = .zero }
        clampPan()
    }
    /// The map cannot be dragged away: the middle of the view always stays over the land being shown.
    private func clampPan() {
        guard let limits = panLimits else { return }
        pan = CGSize(width: min(limits.maxX, max(limits.minX, pan.width)), height: min(limits.maxY, max(limits.minY, pan.height)))
    }
    /// The view's size and fit, kept so zooming and dragging can work out the limits at the current zoom.
    @State private var layout: (size: CGSize, fit: CGAffineTransform, bounds: CGRect)?
    private var panLimits: CGRect? {
        guard let layout else { return nil }
        let content = layout.bounds.applying(layout.fit).applying(CGAffineTransform(scaleX: zoom, y: zoom))
        return CGRect(x: layout.size.width / 2 - content.maxX, y: layout.size.height / 2 - content.maxY, width: content.width, height: content.height)
    }

    /// A province somebody has been to that lies too far out for the country's map (冲绳 in Japan's), in a small frame of its own.
    private struct Inset: Identifiable { let region: RegionGeometry.Region; let frame: CGRect; var id: String { region.code } }
    private static let insetSide: CGFloat = 112
    /// Down one side of the map, in the corner where they cover the least land; the most species first, as many as there is
    /// room for.
    private func insets(_ geometry: RegionGeometry, _ values: [String: (species: Int, outings: Int)], fit: CGAffineTransform, in size: CGSize) -> [Inset] {
        guard kind != .world else { return [] }
        let view = CGRect(origin: .zero, size: size), side = Self.insetSide, gap = AtlasStyle.Spacing.xs
        // The corners' own controls: the way back above, the scale and the zoom buttons below.
        let top: CGFloat = 60, bottom: CGFloat = 62, room = Int((size.height - top - bottom + gap) / (side + gap))
        let away = geometry.regions.filter { region in
            let box = region.box.applying(fit)
            return values[region.code] != nil && !view.contains(CGPoint(x: box.midX, y: box.midY))
        }.sorted { (values[$0.code]?.species ?? 0, $1.code) > (values[$1.code]?.species ?? 0, $0.code) }.prefix(max(0, room))
        guard !away.isEmpty else { return [] }
        let height = CGFloat(away.count) * (side + gap) - gap, land = geometry.regions.map { $0.box.applying(fit) }
        let places = [16, size.width - 16 - side].flatMap { x in [top, size.height - bottom - height].map { CGPoint(x: x, y: $0) } }
        func covered(_ place: CGPoint) -> CGFloat {
            let frame = CGRect(x: place.x, y: place.y, width: side, height: height)
            return land.reduce(0) { sum, box in let common = box.intersection(frame); return common.isNull ? sum : sum + common.width * common.height }
        }
        var best = places[0], least = covered(best)
        for place in places.dropFirst() { let area = covered(place); if area < least { best = place; least = area } }
        return away.enumerated().map { Inset(region: $1, frame: CGRect(x: best.x, y: best.y + CGFloat($0) * (side + gap), width: side, height: side)) }
    }
    private func insetView(_ inset: Inset, value: (species: Int, outings: Int)?, color: Color) -> some View {
        let region = inset.region, lit = hovered == region.code
        return ZStack(alignment: .bottomLeading) {
            Canvas { context, size in
                let place = CGRect(x: 12, y: 12, width: size.width - 24, height: size.height - 44), scale = min(place.width / max(region.box.width, 1e-9), place.height / max(region.box.height, 1e-9))
                context.concatenate(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: place.midX - region.box.midX * scale, ty: place.midY - region.box.midY * scale))
                context.fill(region.path, with: .color(color))
                if lit {
                    context.fill(region.path, with: .color(.white.opacity(scheme == .dark ? 0.1 : 0.18)))
                    context.stroke(region.path, with: .color(AtlasStyle.Palette.ink.opacity(0.45)), lineWidth: 1 / scale)
                }
            }
            Text(name(region.code)).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1).padding(.horizontal, 9).padding(.bottom, 8)
        }
        .background(AtlasStyle.Palette.content)
        .clipShape(.rect(cornerRadius: AtlasStyle.Radius.control))
        .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.control).strokeBorder(AtlasStyle.Palette.ink.opacity(lit ? 0.3 : 0.16), lineWidth: 1) }
        .frame(width: inset.frame.width, height: inset.frame.height)
        .offset(x: inset.frame.minX, y: inset.frame.minY)
        // Pointing and clicking are the map's, like every other province.
        .allowsHitTesting(false)
        .accessibilityElement().accessibilityLabel(name(region.code) + L("，") + (value.map { L("\($0.species) 种 · \($0.outings) 次出行") } ?? L("无观鸟记录")))
        .accessibilityAddTraits(.isButton).accessibilityAction { pick(region.code) }.accessibilityIdentifier("outings.map.inset." + region.code)
    }

    var body: some View {
        let values = values, geometry = geometry, top = values.values.map(\.species).max() ?? 1
        let empty = AtlasStyle.Palette.ink.opacity(scheme == .dark ? 0.1 : 0.12), edge = AtlasStyle.Palette.content
        GeometryReader { proxy in
            let fit = geometry.transform(in: proxy.size, inset: .init(top: 40, left: 32, bottom: 60, right: 32)), transform = view(fit)
            let insets = insets(geometry, values, fit: fit, in: proxy.size)
            let fill = { (code: String) -> Color in values[code].map { AtlasStyle.Palette.blue.opacity(0.28 + 0.72 * Double($0.species) / Double(max(top, 1))) } ?? empty }
            let hit = { (point: CGPoint) -> String? in insets.first { $0.frame.contains(point) }?.region.code ?? hit(point, transform: transform, in: geometry) }
            ZStack(alignment: .topLeading) {
                // Drawn in map units under one camera, so panning and zooming only move the camera.
                RegionCanvas(zoom: zoom, pan: pan, fit: fit, regions: geometry.regions, clip: geometry.clip, hovered: hovered,
                             fill: fill, edge: edge, highlight: .white.opacity(scheme == .dark ? 0.1 : 0.18))
                ForEach(insets) { inset in insetView(inset, value: values[inset.region.code], color: fill(inset.region.code)) }
                // Only the region under the pointer is named, next to the pointer.
                if let code = hovered, let pointer {
                    let value = values[code]
                    label(name(code), value.map { L("\($0.species) 种 · \($0.outings) 次出行") } ?? L("无观鸟记录"), visited: value != nil)
                        .position(x: pointer.x, y: pointer.y - 38).allowsHitTesting(false)
                        .transition(.opacity).id(code)
                }
                if top > 0 { legend(top).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading) }
                zoomButtons(center: CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2))
                    .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            .contentShape(.rect)
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    pointer = point
                    let code = hit(point)
                    if code != hovered { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion)) { hovered = code } }
                case .ended: pointer = nil; withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion)) { hovered = nil }
                }
            }
            .onTapGesture(count: 2) { point in
                guard !insets.contains(where: { $0.frame.contains(point) }) else { return }
                withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.zoom, reduceMotion: reduceMotion)) { zoom(to: zoom * 2, around: point) }
            }
            .onTapGesture { point in
                if let code = hit(point), values[code] != nil { pick(code) }
            }
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { value in
                    let start = dragStart ?? pan; dragStart = start
                    pan = CGSize(width: start.width + value.translation.width, height: start.height + value.translation.height)
                    clampPan()
                }
                .onEnded { _ in dragStart = nil })
            .simultaneousGesture(MagnifyGesture()
                .onChanged { value in
                    let start = pinchStart ?? zoom; pinchStart = start
                    zoom(to: start * value.magnification, around: value.startLocation)
                }
                .onEnded { value in
                    // Pinching in further while already at the widest view goes up a level.
                    if let start = pinchStart, start <= 1, value.magnification < 0.8, let up { up() }
                    pinchStart = nil
                })
            .onAppear { installWheel() }
            .onChange(of: proxy.size, initial: true) { _, size in layout = (size, geometry.transform(in: size, inset: .init(top: 40, left: 32, bottom: 60, right: 32)), geometry.bounds) }
            .onDisappear { if let wheel { NSEvent.removeMonitor(wheel) }; wheel = nil }
        }
    }
    /// Two-finger scrolling pans like Apple's maps; a mouse wheel zooms about the pointer.
    private func installWheel() {
        guard wheel == nil else { return }
        wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let precise = event.hasPreciseScrollingDeltas, dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
            // Only while the pointer is over this map; elsewhere the event goes on as usual.
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let pointer else { return false }
                if precise { pan = CGSize(width: pan.width + dx, height: pan.height + dy); clampPan() }
                else if dy < 0, zoom <= 1, let up { up() }
                else if dy != 0 { zoom(to: zoom * (dy > 0 ? 1.15 : 1 / 1.15), around: pointer) }
                return true
            }
            return handled ? nil : event
        }
    }

    private func zoomButtons(center: CGPoint) -> some View {
        VStack(spacing: 0) {
            zoomButton("plus", L("放大"), enabled: zoom < 16) { zoom(to: zoom * 1.6, around: center) }
            Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.1)).frame(width: 18, height: 1)
            zoomButton("minus", L("缩小"), enabled: zoom > 1) { zoom(to: zoom / 1.6, around: center) }
        }
        // The pointer's plate sits 2 in from the edge, its corners concentric with the surface's (8 − 2).
        .padding(2)
        .modifier(AtlasFloatingSurface(radius: 8))
    }
    /// At the closest or widest zoom the button grays out and stops reacting.
    private func zoomButton(_ symbol: String, _ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.zoom, reduceMotion: reduceMotion)) { action() } } label: {
            AtlasIcon(symbol: symbol, size: 12).foregroundStyle(AtlasStyle.Palette.soft)
                .frame(width: 30, height: 28).atlasHover(radius: AtlasStyle.Radius.thumbnail, enabled: enabled).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.35).atlasTooltip(title).accessibilityLabel(title)
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: enabled)
    }
    private func hit(_ point: CGPoint, transform: CGAffineTransform, in geometry: RegionGeometry) -> String? {
        let local = point.applying(transform.inverted())
        if let clip = geometry.clip, !clip.contains(local) { return nil }
        return geometry.regions.first { $0.path.contains(local) }?.code
    }
    /// Name on the first line, the numbers on the second; a place you can open has a blue arrow.
    private func label(_ name: String, _ value: String, visited: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(AtlasStyle.Scale.cardTitle.weight(.semibold))
                Text(value).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
            }
            if visited { AtlasIcon(symbol: "arrow.right", size: 12).foregroundStyle(AtlasStyle.Palette.blue) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .modifier(AtlasFloatingSurface(radius: AtlasStyle.Radius.card))
        .fixedSize()
    }
    private func legend(_ top: Int) -> some View {
        HStack(spacing: 8) {
            Text(L("种数")).foregroundStyle(AtlasStyle.Palette.soft)
            Text("1").foregroundStyle(AtlasStyle.Palette.soft)
            LinearGradient(colors: [AtlasStyle.Palette.blue.opacity(0.28), AtlasStyle.Palette.blue], startPoint: .leading, endPoint: .trailing)
                .frame(width: 110, height: 8).clipShape(.capsule)
            Text(verbatim: "\(top)").foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
        }
        .font(AtlasStyle.Scale.label).padding(.horizontal, 12).frame(height: 30)
        .modifier(AtlasFloatingSurface(radius: 8))
    }
}

// MARK: - Places on Apple's map (a province, or a country without province shapes)

private struct MapPlace: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let outings: [Outing]
    var latest: Outing { outings.max { $0.date < $1.date }! }
    var complete: Bool { outings.contains(where: \.isComplete) }
}
private struct PlaceCluster: Identifiable {
    let places: [MapPlace]
    var id: String { places.map(\.id).sorted().joined(separator: "|") }
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: places.map(\.coordinate.latitude).reduce(0, +) / Double(places.count),
                               longitude: places.map(\.coordinate.longitude).reduce(0, +) / Double(places.count))
    }
    var count: Int { places.reduce(0) { $0 + $1.outings.listCount } }
}

private struct OutingsPlaceMap: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var outings: OutingsModel
    let list: [Outing]
    let level: OutingsMapLevel
    let open: (Outing) -> Void
    @AppStorage("outings.map.satellite") private var satellite = false
    @State private var position = MapCameraPosition.automatic
    @State private var span = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var places: [MapPlace] {
        Dictionary(grouping: list.filter { $0.latitude != nil && $0.longitude != nil }, by: \.id.place).map { key, group in
            let first = group.first!
            return MapPlace(id: key, coordinate: CLLocationCoordinate2D(latitude: first.latitude!, longitude: first.longitude!), outings: group)
        }
    }
    /// Places closer than about a twenty-fifth of the view merge into one numbered circle.
    private func clusters(_ places: [MapPlace]) -> [PlaceCluster] {
        let radius = span / 25
        var result: [[MapPlace]] = []
        for place in places.sorted(by: { $0.id < $1.id }) {
            if let index = result.firstIndex(where: { group in group.contains { abs($0.coordinate.latitude - place.coordinate.latitude) < radius && abs($0.coordinate.longitude - place.coordinate.longitude) < radius * 1.4 } }) {
                result[index].append(place)
            } else { result.append([place]) }
        }
        return result.map(PlaceCluster.init)
    }
    private var outline: [[CLLocationCoordinate2D]] {
        guard case .province(let code) = level, let shape = ProvinceShapes.byCode[code] else { return [] }
        return shape.rings.map { $0.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) } }
    }
    /// Apple's map stays around the province (or country) shown: its centre cannot leave the area, and it cannot zoom out far past it.
    private func cameraBounds(_ places: [MapPlace]) -> MapCameraBounds? {
        let coordinates = outline.flatMap { $0 } + places.map(\.coordinate)
        guard !coordinates.isEmpty else { return nil }
        let rect = coordinates.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize(width: 1, height: 1))) }
        let pad = max(rect.width, rect.height) * 0.3 + 5_000
        let area = rect.insetBy(dx: -pad, dy: -pad)
        let meters = max(area.width, area.height) * MKMetersPerMapPointAtLatitude(MKMapPoint(x: area.midX, y: area.midY).coordinate.latitude)
        return MapCameraBounds(centerCoordinateBounds: area, minimumDistance: 200, maximumDistance: max(20_000, meters * 2.5))
    }
    private func fit(_ coordinates: [CLLocationCoordinate2D]) -> MapCameraPosition {
        guard !coordinates.isEmpty else { return .automatic }
        let rect = coordinates.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize(width: 1, height: 1))) }
        let pad = max(rect.width, rect.height) * 0.2 + 2_000
        return .rect(rect.insetBy(dx: -pad, dy: -pad))
    }

    /// The places visited, with room around them, and never closer than about 15 km across.
    private func fitPlaces(_ coordinates: [CLLocationCoordinate2D]) -> MapCameraPosition {
        var rect = coordinates.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize(width: 1, height: 1))) }
        let least = 15_000 * MKMapPointsPerMeterAtLatitude(MKMapPoint(x: rect.midX, y: rect.midY).coordinate.latitude)
        if rect.width < least { rect = rect.insetBy(dx: -(least - rect.width) / 2, dy: 0) }
        if rect.height < least { rect = rect.insetBy(dx: 0, dy: -(least - rect.height) / 2) }
        let pad = max(rect.width, rect.height) * 0.25
        return .rect(rect.insetBy(dx: -pad, dy: -pad))
    }

    var body: some View {
        let places = places, selected = places.first { $0.id == outings.mapPlace }
        Map(position: $position, bounds: cameraBounds(places)) {
            ForEach(Array(outline.enumerated()), id: \.offset) { _, ring in
                MapPolygon(coordinates: ring)
                    .foregroundStyle(AtlasStyle.Palette.blue.opacity(0.06))
                    .stroke(AtlasStyle.Palette.ink.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
            ForEach(clusters(places)) { cluster in
                Annotation("", coordinate: cluster.coordinate, anchor: .center) {
                    dot(cluster, selected: cluster.places.count == 1 && cluster.places[0].id == outings.mapPlace)
                }.annotationTitles(.hidden)
            }
            if let selected {
                Annotation("", coordinate: selected.coordinate, anchor: .top) {
                    // Clicks on the card stay on the card instead of reaching the map and closing it.
                    // Map annotations do not inherit the app's environment, so it is handed over explicitly.
                    PlaceCard(outings: outings, place: selected, open: open).environmentObject(model).onTapGesture {}.padding(.top, 20)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                }.annotationTitles(.hidden)
            }
        }
        // The standard map is muted so the places stand out from it.
        .mapStyle(satellite ? .hybrid(elevation: .flat, pointsOfInterest: .excludingAll) : .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        // A click on the map itself (not on a place or the card) closes the card.
        .onTapGesture { if outings.mapPlace != nil { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion)) { outings.mapPlace = nil } } }
        .mapControls { MapZoomStepper() }
        .onMapCameraChange(frequency: .onEnd) { span = $0.region.span.latitudeDelta }
        // Arriving from the list on one place shows its surroundings (about 10 km), not the street it stands on.
        .onAppear {
            if let selected { position = .region(MKCoordinateRegion(center: selected.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.14))) }
            // Framed on the places visited, not the whole province: Tokyo's islands are mostly sea.
            else if !places.isEmpty { position = fitPlaces(places.map(\.coordinate)) }
            else { position = fit(outline.flatMap { $0 }) }
        }
        .onChange(of: outings.mapPlace) { _, id in
            guard let place = places.first(where: { $0.id == id }) else { return }
            withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.zoom, reduceMotion: reduceMotion)) {
                position = .region(MKCoordinateRegion(center: place.coordinate, span: MKCoordinateSpan(latitudeDelta: max(0.06, min(span, 0.25)), longitudeDelta: max(0.06, min(span, 0.25)) * 1.4)))
            }
        }
        .overlay(alignment: .topTrailing) {
            AtlasSegmentedControl(items: [(false, L("地图")), (true, L("卫星"))], selection: $satellite) { $0 ? "outings.map.satellite" : "outings.map.standard" }
                .fixedSize().padding(4).modifier(AtlasFloatingSurface(radius: AtlasControlMetrics.segmentRadius + 4)).padding(16)
        }
    }

    /// One place: blue when one of its checklists is complete, gray otherwise; a merged circle shows how many outings it holds.
    @ViewBuilder private func dot(_ cluster: PlaceCluster, selected: Bool) -> some View {
        if cluster.places.count == 1 {
            // A white ring with a thin dark rim and a soft shadow reads on any map, light, dark or satellite.
            let place = cluster.places[0], color = place.complete ? AtlasStyle.Palette.blue : Color(white: 0.62)
            ZStack {
                if selected { Circle().fill(color.opacity(0.35)).frame(width: 40, height: 40) }
                Circle().fill(color).frame(width: selected ? 20 : 17, height: selected ? 20 : 17)
                    .overlay { Circle().strokeBorder(.white, lineWidth: 2.5) }
                    .overlay { Circle().strokeBorder(.black.opacity(0.35), lineWidth: 0.5) }
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
            }
            .modifier(MapHover())
            .frame(width: 40, height: 40).contentShape(.circle)
            .onTapGesture { withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.change, reduceMotion: reduceMotion)) { outings.mapPlace = selected ? nil : place.id } }
            .atlasTooltip(locationNameParts(place.latest.placeName).primary)
            .accessibilityLabel(place.latest.placeName).accessibilityAddTraits(.isButton)
        } else {
            Text(verbatim: cluster.count.grouped).font(AtlasStyle.Scale.body.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(Color(white: 0.42), in: .circle)
                .overlay { Circle().strokeBorder(.white, lineWidth: 2.5) }
                .overlay { Circle().strokeBorder(.black.opacity(0.35), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                .modifier(MapHover())
                .contentShape(.circle)
                .onTapGesture {
                    withAnimation(AtlasStyle.Motion.curve(AtlasStyle.Motion.zoom, reduceMotion: reduceMotion)) { position = fit(cluster.places.map(\.coordinate)) }
                }
                .atlasTooltip(L("\(cluster.places.count) 个地点 · \(cluster.count) 次出行"))
                .accessibilityLabel(L("\(cluster.places.count) 个地点")).accessibilityAddTraits(.isButton)
        }
    }
}

/// Places on the map grow a little under the pointer, so it is clear they can be clicked.
private struct MapHover: ViewModifier {
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.scaleEffect(hovered ? 1.18 : 1).brightness(hovered ? 0.08 : 0)
            .onHover { hovered = $0 }
            .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
    }
}

/// The selected place: a photo from its latest outing when there is one, its name, how often you went, and a way in.
private struct PlaceCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var outings: OutingsModel
    let place: MapPlace
    let open: (Outing) -> Void
    @State private var photoID: UUID?

    var body: some View {
        let latest = place.latest, name = locationNameParts(latest.placeName)
        VStack(alignment: .leading, spacing: 0) {
            if let photoID { StoredPhotoImage(photoID: photoID, fill: true).frame(width: 280, height: 150).clipped() }
            VStack(alignment: .leading, spacing: 6) {
                Text(name.primary).font(AtlasStyle.Scale.cardTitle.weight(.semibold)).lineLimit(1).placeTypesetting(latest)
                if let english = name.secondary { Text(english).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).typeset(english).lineLimit(1) }
                Text(L("到访 \(place.outings.listCount) 次 · \(OutingRegions.species(place.outings)) 种 · 最近 \(OutingText.day(latest.date))"))
                    .font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
                HStack(spacing: 8) {
                    AtlasStatusChip(latest.fromPhotos != nil ? L("照片") : latest.isComplete ? L("完整") : L("不完整"), tone: latest.isComplete ? .done : .neutral)
                    Spacer()
                    Button(L("打开出行")) { open(latest) }.buttonStyle(AtlasTintedButtonStyle(symbol: "arrow.right")).accessibilityIdentifier("outings.map.open")
                }.padding(.top, 2)
            }.padding(12)
        }
        .frame(width: 280)
        .modifier(AtlasFloatingSurface(radius: AtlasStyle.Radius.card))
        .clipShape(.rect(cornerRadius: AtlasStyle.Radius.card))
        .task(id: latest.id) { photoID = await work(for: latest) }
    }
    /// The day's first finished photo that belongs to this outing, by the rule every page uses (`OutingsModel.outing(of:)`).
    private func work(for outing: Outing) async -> UUID? {
        guard let store = try? await model.workspace.library(),
              let works = try? await store.outingWorks(personID: outing.id.personID, date: outing.date), !works.isEmpty,
              let photos = try? await store.photos(ids: Set(works.map(\.photoID))) else { return nil }
        let taken = Dictionary(works.map { ($0.photoID, $0.capturedAt ?? "") }, uniquingKeysWith: { a, _ in a })
        return photos.sorted { (taken[$0.id] ?? "", $0.id.uuidString) < (taken[$1.id] ?? "", $1.id.uuidString) }
            .first { outings.outing(of: $0).outing?.id == outing.id }?.id
    }
}
