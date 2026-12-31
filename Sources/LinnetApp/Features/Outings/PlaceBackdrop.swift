import LinnetCore
import SwiftUI

/// What stands where a photo would be when there is none (the home cover, and an outing's banner until Apple's map of the
/// place is there, `PlaceMapBanner`): the places on a map drawn from the bundled country and province shapes, the same
/// ones as the outing map. It needs no network and is there at once; the provinces visited are tinted and each place has a dot. The map is framed a little right of the
/// middle, because the title and numbers sit over the lower left.
struct PlaceBackdrop: View {
    let places: [CGPoint]
    let provinces: Set<String>
    /// Framed by the places alone. A province may reach far beyond them: Tokyo's islands lie a thousand kilometres out at sea.
    var framesPlaces = false

    /// Nil when the outings give neither a place nor a province, so the caller keeps its plain ground.
    static func of(_ outings: [Outing]) -> PlaceBackdrop? {
        var seen = Set<String>(), places: [CGPoint] = []
        for outing in outings {
            guard let latitude = outing.latitude, let longitude = outing.longitude,
                  seen.insert(String(format: "%.3f,%.3f", latitude, longitude)).inserted else { continue }
            places.append(PlaceMapShapes.project(longitude, latitude))
        }
        let provinces = Set(outings.compactMap { OutingRegions.province($0) }).filter { ProvinceShapes.byCode[$0] != nil }
        return places.isEmpty && provinces.isEmpty ? nil : PlaceBackdrop(places: places, provinces: provinces)
    }

    private static let water = AtlasStyle.Palette.adaptive(dark: 0x171B20, light: 0xDCE5EE)
    private static let land = AtlasStyle.Palette.adaptive(dark: 0x2B2B2B, light: 0xFAFAFA)

    var body: some View {
        let shapes = PlaceMapShapes.shared
        let countries = Set(provinces.compactMap { ProvinceShapes.byCode[$0]?.country })
        let regions = countries.sorted().flatMap { shapes.provinces(in: $0) }
        let focus = regions.filter { provinces.contains($0.code) }.reduce(CGRect.null) { $0.union($1.box) }
        let target = places.reduce(framesPlaces && !places.isEmpty ? .null : focus) { $0.union(CGRect(origin: $1, size: .zero)) }
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Self.water))
            guard !target.isNull, size.width > 0, size.height > 0 else { return }
            // At least about a degree across, so one small city does not fill the banner with three outlines.
            let span = max(target.width, target.height) * 0.15 + (framesPlaces ? 0.03 : 0.02)
            let frame = target.insetBy(dx: -span, dy: -span)
            let scale = min(size.width * 0.8 / frame.width, size.height * 0.85 / frame.height)
            let transform = CGAffineTransform(translationX: size.width * 0.6, y: size.height * 0.45)
                .scaledBy(x: scale, y: scale).translatedBy(x: -frame.midX, y: -frame.midY)
            let visible = CGRect(origin: .zero, size: size)
            let edge = AtlasStyle.Palette.ink.opacity(0.16)
            // Where its provinces are drawn a country's own outline is left out: the two sets are simplified differently,
            // and drawn over each other every coast had a second line beside it.
            let drawn = countries.filter { shapes.provincesCover($0) }
            for country in shapes.world where !drawn.contains(country.code) && country.box.applying(transform).intersects(visible) {
                let path = country.path.applying(transform)
                context.fill(path, with: .color(Self.land))
                context.stroke(path, with: .color(edge), lineWidth: 0.7)
            }
            for region in regions where region.box.applying(transform).intersects(visible) {
                let path = region.path.applying(transform)
                if drawn.contains(where: { region.code.hasPrefix($0 + "-") }) { context.fill(path, with: .color(Self.land)) }
                if provinces.contains(region.code) { context.fill(path, with: .color(AtlasStyle.Palette.blue.opacity(0.18))) }
                context.stroke(path, with: .color(edge), lineWidth: 0.7)
            }
            for place in places {
                let point = place.applying(transform), radius: CGFloat = 5.5
                let dot = Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
                context.fill(dot, with: .color(AtlasStyle.Palette.blue))
                context.stroke(dot, with: .color(.white), lineWidth: 2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The country and province outlines in Mercator, projected once and kept: a frame only moves and scales them.
@MainActor final class PlaceMapShapes {
    struct Shape { let code: String; let path: Path; let box: CGRect; let area: CGFloat }
    static let shared = PlaceMapShapes()
    private let regions: () -> [WorldRegion], parts: (String) -> [ProvinceShape]
    init(regions: @escaping () -> [WorldRegion] = { WorldRegions.all }, provinces: @escaping (String) -> [ProvinceShape] = ProvinceShapes.inCountry) {
        self.regions = regions; parts = provinces
    }
    nonisolated static func project(_ lon: Double, _ lat: Double) -> CGPoint {
        CGPoint(x: lon * .pi / 180, y: -log(tan(.pi / 4 + max(-85, min(85, lat)) * .pi / 360)))
    }
    private static func shape(_ code: String, _ rings: [[[Double]]]) -> Shape {
        var path = Path(), area: CGFloat = 0
        for ring in rings {
            let points = ring.compactMap { $0.count >= 2 ? project($0[0], $0[1]) : nil }
            guard points.count > 2 else { continue }
            area += abs(zip(points, points.dropFirst() + [points[0]]).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }) / 2
            path.move(to: points[0]); points.dropFirst().forEach { path.addLine(to: $0) }; path.closeSubpath()
        }
        return Shape(code: code, path: path, box: path.boundingRect, area: area)
    }
    lazy var world: [Shape] = regions().map { Self.shape($0.code, $0.polygons.compactMap(\.first)) }
    private var byCountry: [String: [Shape]] = [:]
    func provinces(in country: String) -> [Shape] {
        if let hit = byCountry[country] { return hit }
        let value = parts(country).map { Self.shape($0.code, $0.rings) }
        byCountry[country] = value
        return value
    }
    /// Whether a country's provinces make up its land. Those of some small island states do not: the smallest were left
    /// out of the set, and without the country's own shape there would be holes.
    func provincesCover(_ country: String) -> Bool {
        let whole = world.filter { $0.code == country }.reduce(0) { $0 + $1.area }
        return whole > 0 && provinces(in: country).reduce(0) { $0 + $1.area } >= whole * 0.9
    }
}
