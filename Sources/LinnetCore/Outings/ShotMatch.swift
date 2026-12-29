import Foundation

/// A camera's wall clock as the app keeps it, "yyyy-MM-ddTHH:mm:ss": how far two are apart, and one moved by as much. No
/// time zone comes into it.
public enum CaptureClock {
    /// Seconds since 1970-01-01T00:00:00 on that clock; nil for anything else.
    public static func seconds(_ text: String) -> Int? {
        // Read where it lies: years of originals are asked for it.
        var text = text
        return text.withUTF8(seconds)
    }
    private static func seconds(_ digits: UnsafeBufferPointer<UInt8>) -> Int? {
        guard digits.count >= 19, digits[4] == 45, digits[7] == 45, digits[10] == 84, digits[13] == 58, digits[16] == 58 else { return nil }
        var sound = true
        func number(_ from: Int, _ count: Int) -> Int {
            var value = 0
            for index in from..<from + count { let digit = Int(digits[index]) - 48; if digit < 0 || digit > 9 { sound = false }; value = value * 10 + digit }
            return value
        }
        let y = number(0, 4), m = number(5, 2), d = number(8, 2), h = number(11, 2), minute = number(14, 2), s = number(17, 2)
        guard sound, m >= 1, m <= 12, d >= 1, d <= 31, h < 24, minute < 60, s < 60 else { return nil }
        // Days from 1970 in the Gregorian calendar, counted in years that begin in March.
        let year = m <= 2 ? y - 1 : y, era = (year >= 0 ? year : year - 399) / 400, ofEra = year - era * 400
        let ofYear = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        return (era * 146_097 + ofEra * 365 + ofEra / 4 - ofEra / 100 + ofYear - 719_468) * 86_400 + h * 3600 + minute * 60 + s
    }
    public static func text(_ seconds: Int) -> String {
        let days = Int((Double(seconds) / 86_400).rounded(.down)), rest = seconds - days * 86_400
        let z = days + 719_468, era = (z >= 0 ? z : z - 146_096) / 146_097, ofEra = z - era * 146_097
        let year = (ofEra - ofEra / 1460 + ofEra / 36_524 - ofEra / 146_096) / 365, ofYear = ofEra - (365 * year + year / 4 - year / 100)
        let mp = (5 * ofYear + 2) / 153, d = ofYear - (153 * mp + 2) / 5 + 1, m = mp < 10 ? mp + 3 : mp - 9
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d", year + era * 400 + (m <= 2 ? 1 : 0), m, d, rest / 3600, rest / 60 % 60, rest % 60)
    }
    public static func moved(_ text: String, by seconds: Int) -> String? { self.seconds(text).map { self.text($0 + seconds) } }
}

/// Which original a finished photo was made from. A shot is known by its name and by what its camera's clock said at that
/// moment, whatever was put right since: an original corrected here has exports that still say the camera's time, and some
/// that say the corrected one.
///
/// An export whose clock was put right in Lightroom, while the original still says the old time, agrees on neither. It is told
/// by its name, its camera and the same part of a second, no more than about a day away (a wrong time zone or day), and only
/// when a single original answers to all of that.
enum ShotMatch {
    static let farthest = 26 * 3600
    /// Models differ by the spaces a camera pads them with.
    static func camera(_ model: String?) -> String? {
        let name = model?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))).lowercased()
        return name?.isEmpty == false ? name : nil
    }
    /// `original` times: the camera's and the corrected one. The two are known already to share their camera and fraction.
    static func isNear(_ work: String, _ original: [String?]) -> Bool {
        guard let at = CaptureClock.seconds(work) else { return false }
        return original.contains { time in time.flatMap(CaptureClock.seconds).map { abs($0 - at) <= farthest } ?? false }
    }
}
