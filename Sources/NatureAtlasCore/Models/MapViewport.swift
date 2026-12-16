import Foundation

public struct MapCoordinateBounds: Sendable {
    public let longitude: Double
    public let latitude: Double
    public let longitudeSpan: Double
    public let latitudeSpan: Double

    /// Find the shortest longitude interval, including observations across the date line.
    public static func enclosing(_ coordinates: [(longitude: Double, latitude: Double)]) -> Self? {
        let valid = coordinates.filter { $0.longitude.isFinite && $0.latitude.isFinite && (-90...90).contains($0.latitude) }
        guard let first = valid.first else { return nil }
        let longitudes = valid.map { MapViewport.wrap($0.longitude) }.sorted()
        var largestGap = -1.0; var start = first.longitude
        for index in longitudes.indices {
            let next = index + 1 < longitudes.count ? longitudes[index + 1] : longitudes[0] + 360
            if next - longitudes[index] > largestGap { largestGap = next - longitudes[index]; start = next }
        }
        let south = valid.map(\.latitude).min()!; let north = valid.map(\.latitude).max()!
        let span = max(0, 360 - largestGap)
        return Self(longitude: MapViewport.wrap(start + span / 2), latitude: (south + north) / 2,
                    longitudeSpan: max(0.04, span), latitudeSpan: max(0.04, north - south))
    }
}

/// Equirectangular camera in degrees, with an undistorted 2:1 world and wrapped longitude.
public struct MapViewport: Equatable, Sendable {
    public private(set) var longitude: Double = 0
    public private(set) var latitude: Double = 0
    public private(set) var zoom: Double = 1
    public init() {}

    public func worldWidth(width: Double, height: Double) -> Double { max(1, min(width, height * 2)) * zoom }
    public func project(longitude lon: Double, latitude lat: Double, width: Double, height: Double) -> (x: Double, y: Double) {
        let scale = worldWidth(width: width, height: height) / 360
        return (width / 2 + Self.wrap(lon - longitude) * scale, height / 2 - (lat - latitude) * scale)
    }
    public mutating func pan(x: Double, y: Double, width: Double, height: Double) {
        let scale = worldWidth(width: width, height: height) / 360
        longitude = Self.wrap(longitude - x / scale)
        latitude = min(90, max(-90, latitude + y / scale))
    }
    public mutating func magnify(by factor: Double, atX x: Double, y: Double, width: Double, height: Double) {
        guard factor.isFinite, factor > 0 else { return }
        let oldScale = worldWidth(width: width, height: height) / 360
        let lon = longitude + (x - width / 2) / oldScale
        let lat = latitude - (y - height / 2) / oldScale
        zoom = min(2048, max(1, zoom * factor))
        let scale = worldWidth(width: width, height: height) / 360
        longitude = Self.wrap(lon - (x - width / 2) / scale)
        latitude = min(90, max(-90, lat + (y - height / 2) / scale))
    }
    public mutating func focus(longitude: Double, latitude: Double, longitudeSpan: Double, latitudeSpan: Double, width: Double, height: Double) {
        self.longitude = Self.wrap(longitude); self.latitude = min(90, max(-90, latitude))
        let base = max(1, min(width, height * 2))
        zoom = min(2048, max(1, min(width * 360 / max(0.01, longitudeSpan), height * 360 / max(0.01, latitudeSpan)) / base * 0.8))
    }
    public static func wrap(_ degrees: Double) -> Double {
        let value = (degrees + 180).truncatingRemainder(dividingBy: 360)
        return (value < 0 ? value + 360 : value) - 180
    }
}
