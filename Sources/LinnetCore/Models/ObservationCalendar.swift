import Foundation

public struct ObservationCalendarDay: Identifiable, Equatable, Sendable {
    public var id: String { date }
    public let date: String
    public let observationCount: Int
    public let speciesCount: Int
    public let checklistCount: Int
}

public struct ObservationCalendarMonth: Sendable {
    public let month: String
    public let days: [ObservationCalendarDay]
    /// Records outside any valid local day remain visible in the list, never assigned to midnight/today.
    public let unknownDateCount: Int
    public let firstDate: String?
    public let lastDate: String?
    public var observationCount: Int { days.reduce(0) { $0 + $1.observationCount } }
}

/// Gregorian arithmetic only. UTC here is a fixed arithmetic calendar, NOT an inferred observation zone.
public enum JournalLocalDate {
    public static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        value.locale = Locale(identifier: "en_US_POSIX")
        value.firstWeekday = 2
        return value
    }
    static let validSQL = "(length(o.observed_on)=10 AND o.observed_on GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]' AND substr(o.observed_on,1,4) BETWEEN '0001' AND '9999' AND date(o.observed_on,'+0 days')=o.observed_on)"
    public static func date(_ localDay: String) -> Date? {
        let parts = localDay.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), (1...9999).contains(year), let month = Int(parts[1]), let day = Int(parts[2]),
              let value = calendar.date(from: DateComponents(year: year, month: month, day: day)), string(value) == localDay else { return nil }
        return value
    }
    public static func string(_ day: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    public static func monthInterval(_ month: String) -> (start: String, end: String)? {
        guard month.count == 7, let date = date(month + "-01"), let end = calendar.date(byAdding: .month, value: 1, to: date) else { return nil }
        return (string(date), string(end))
    }
}

/// Presentation preserves the source wall clock and numeric offset. An offset is not an IANA zone or DST rule.
public struct ObservationTimePresentation: Equatable, Sendable {
    public let date: String
    public let time: String
    public let zone: String
    public let hasDate: Bool
    public let hasTime: Bool
    public var summary: String { [date, time, zone].joined(separator: " · ") }
    public init(_ fields: ObservationFields) {
        hasDate = JournalLocalDate.date(fields.observedOn) != nil
        date = hasDate ? fields.observedOn : L("日期未知")
        let raw = fields.observedTime?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        hasTime = (parts.count == 2 || parts.count == 3) && parts.allSatisfy { $0.count == 2 && Int($0) != nil }
            && (0...23).contains(Int(parts.first ?? "") ?? -1) && (0...59).contains(Int(parts.dropFirst().first ?? "") ?? -1)
            && (parts.count != 3 || (0...59).contains(Int(parts.last ?? "") ?? -1))
        time = hasTime ? raw : raw.isEmpty ? L("时间未记录") : L("时间格式待核对")
        if let offset = fields.utcOffsetMinutes, (-840...840).contains(offset) {
            let absolute = abs(offset)
            zone = String(format: "UTC%@%02d:%02d", offset < 0 ? "−" : "+", absolute / 60, absolute % 60)
        } else { zone = L("时区未知") }
    }
}
