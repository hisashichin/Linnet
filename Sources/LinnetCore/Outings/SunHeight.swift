import Foundation

/// How high the sun stood at a place when a checklist began, from its date, local time and coordinates: enough to say whether the sky was
/// night, dawn or noon. Nothing is known of the weather.
public enum SunHeight {
    /// Hours ahead of UTC a local time is taken to be in: the countries a wide zone or a half hour would put wrong by name, else by the
    /// longitude. Summer time is not known and moves the sun by an hour at most.
    public static func zone(longitude: Double, region: String?) -> Double {
        switch region.map({ String($0.prefix(2)).uppercased() }) {
        case "CN", "TW", "HK", "MO", "SG", "MY", "PH": 8
        case "JP", "KR": 9
        case "TH", "VN", "KH", "LA": 7
        case "IN", "LK": 5.5
        case "NP": 5.75
        case "MM": 6.5
        default: (longitude / 15).rounded()
        }
    }
    /// Degrees above the horizon, negative below it; nil without a readable date and time.
    public static func degrees(date: String, time: String, latitude: Double, longitude: Double, region: String? = nil) -> Double? {
        let d = date.split(separator: "-").compactMap { Double($0) }, t = time.split(separator: ":").compactMap { Double($0) }
        guard d.count == 3, t.count >= 2, (1...12).contains(d[1]), (1...31).contains(d[2]), abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        // Days since noon of 1 January 2000, UTC.
        let y = d[1] <= 2 ? d[0] - 1 : d[0], m = d[1] <= 2 ? d[1] + 12 : d[1], century = (y / 100).rounded(.down)
        let julian = (365.25 * (y + 4716)).rounded(.down) + (30.6001 * (m + 1)).rounded(.down) + d[2] + 2 - century + (century / 4).rounded(.down) - 1524.5
        let n = julian - 2_451_545 + (t[0] + t[1] / 60 - zone(longitude: longitude, region: region)) / 24
        let r = Double.pi / 180
        func turn(_ x: Double) -> Double { let rest = x.truncatingRemainder(dividingBy: 360); return rest < 0 ? rest + 360 : rest }
        let mean = turn(280.46 + 0.9856474 * n), g = turn(357.528 + 0.9856003 * n) * r
        let ecliptic = (mean + 1.915 * sin(g) + 0.02 * sin(2 * g)) * r, tilt = 23.439 * r
        let ascension = atan2(cos(tilt) * sin(ecliptic), cos(ecliptic)), declination = asin(sin(tilt) * sin(ecliptic))
        let sidereal = turn((18.697374558 + 24.06570982441908 * n) * 15), hour = (sidereal + longitude) * r - ascension
        return asin(sin(latitude * r) * sin(declination) + cos(latitude * r) * cos(declination) * cos(hour)) / r
    }
}
