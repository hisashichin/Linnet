import Foundation

struct PhotoCaptureSummary {
    let lens: String?
    let parameters: String
    let hasGPS: Bool
    /// The camera as the file names it (TIFF Model), the exposure as separate values for a row, and where it was taken.
    let camera: String?
    let exposure: [String]
    let latitude: Double?
    let longitude: Double?
    init(json: String) {
        let raw = json.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let exif = raw["{Exif}"] as? [String: Any] ?? [:]
        let auxiliary = raw["{ExifAux}"] as? [String: Any] ?? [:]
        lens = (exif["LensModel"] as? String) ?? (auxiliary["LensModel"] as? String)
        func number(_ key: String) -> Double? {
            guard let value = exif[key] as? NSNumber, value.doubleValue.isFinite, value.doubleValue > 0 else { return nil }
            return value.doubleValue
        }
        // No thousands separator: a shutter reads "1/2000 s", not "1/2,000 s".
        func decimal(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }
        var values: [String] = []
        if let focal = number("FocalLength") { values.append(decimal(focal) + " mm") }
        if let aperture = number("FNumber") { values.append("ƒ/" + decimal(aperture)) }
        if let exposure = number("ExposureTime") {
            values.append(exposure < 1 ? "1/" + decimal((1 / exposure).rounded()) + " s" : decimal(exposure) + " s")
        }
        if let iso = (exif["ISOSpeedRatings"] as? [NSNumber])?.first, iso.doubleValue.isFinite, iso.doubleValue > 0 { values.append("ISO " + decimal(iso.doubleValue)) }
        parameters = values.joined(separator: " · ")
        let gps = raw["{GPS}"] as? [String: Any]
        hasGPS = gps?["Latitude"] != nil && gps?["Longitude"] != nil
        camera = ((raw["{TIFF}"] as? [String: Any])?["Model"] as? String)?.trimmingCharacters(in: .whitespaces)
        // ISO first, as cameras and Photos show it.
        var row: [String] = []
        if let iso = (exif["ISOSpeedRatings"] as? [NSNumber])?.first, iso.doubleValue.isFinite, iso.doubleValue > 0 { row.append("ISO " + decimal(iso.doubleValue)) }
        if let focal = number("FocalLength") { row.append(decimal(focal) + " mm") }
        if let aperture = number("FNumber") { row.append("ƒ" + decimal(aperture)) }
        if let exposure = number("ExposureTime") { row.append(exposure < 1 ? "1/" + decimal((1 / exposure).rounded()) + " s" : decimal(exposure) + " s") }
        exposure = row
        func coordinate(_ key: String, _ negative: String) -> Double? {
            guard let value = (gps?[key] as? NSNumber)?.doubleValue, value.isFinite else { return nil }
            return (gps?[key + "Ref"] as? String) == negative ? -value : value
        }
        latitude = coordinate("Latitude", "S"); longitude = coordinate("Longitude", "W")
    }
}
