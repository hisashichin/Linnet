import LinnetCore
import SwiftUI

/// A day of the wall as its index knows it, whether its photos are read yet or not.
struct PhotoIndexDay: Equatable {
    let id: String              // "yyyy-MM-dd"
    let count: Int
    /// The photos that stand before it on the wall.
    let before: Int
    var places: [String] = []
    var outings = 0

    /// In the wall's order. `counts` come from the library, by day; photos without a date have no line.
    static func ordered(_ counts: [String: Int], outings: [Outing], oldestFirst: Bool) -> [PhotoIndexDay] {
        let byDay = Dictionary(grouping: outings, by: \.date)
        var before = 0
        return counts.filter { $0.key.count == 10 && $0.value > 0 }.sorted { oldestFirst ? $0.key < $1.key : $0.key > $1.key }.map { day, count in
            defer { before += count }
            let outings = byDay[day] ?? []
            return PhotoIndexDay(id: day, count: count, before: before, places: outings.map { locationNameParts($0.placeName).primary }, outings: outings.listCount)
        }
    }
    /// The days of a wall that is read whole, such as one import's.
    static func read(_ months: [PhotoTimelineMonth]) -> [PhotoIndexDay] {
        var before = 0
        return months.flatMap(\.days).filter { !$0.id.isEmpty }.map { day in
            defer { before += day.photos.count }
            return PhotoIndexDay(id: day.id, count: day.photos.count, before: before, places: day.places, outings: day.outings.isEmpty ? day.places.count : day.outings.listCount)
        }
    }
}

/// A line of the wall's index: a day, or with more days than there is room for a month, a season, half a year or a year.
struct PhotoIndexEntry: Identifiable, Equatable {
    enum Step: CaseIterable {
        case day, month, season, half, year
        /// The same for all the days of one line.
        func key(_ day: String) -> String {
            switch self {
            case .day: day
            case .month: String(day.prefix(7))
            case .season: day.prefix(4) + "/" + String((Self.month(day) - 1) / 3)
            case .half: day.prefix(4) + "/" + String((Self.month(day) - 1) / 6)
            case .year: String(day.prefix(4))
            }
        }
        static func month(_ day: String) -> Int { Int(day.dropFirst(5).prefix(2)) ?? 1 }
    }
    let step: Step
    let id: String
    let days: [PhotoIndexDay]

    /// The finest lines of which no more than `room` are needed.
    static func fitting(_ days: [PhotoIndexDay], room: Int) -> [PhotoIndexEntry] {
        for step in Step.allCases {
            var lines: [PhotoIndexEntry] = [], start = days.startIndex
            for index in days.indices where index + 1 == days.endIndex || step.key(days[index + 1].id) != step.key(days[index].id) {
                lines.append(PhotoIndexEntry(step: step, id: step.key(days[index].id), days: Array(days[start...index]))); start = index + 1
            }
            if lines.count <= room || step == .year { return lines }
        }
        return []
    }

    var title: String {
        let day = days[0].id, year = String(day.prefix(4)), month = Step.month(day)
        switch step {
        case .day: return PhotoTimeline.fullDayTitle(day) + (days[0].places.isEmpty ? "" : " · " + days[0].places.joined(separator: " · "))
        case .month: return PhotoTimeline.monthTitle(String(day.prefix(7)))
        case .season, .half:
            let length = step == .season ? 3 : 6, first = (month - 1) / length * length + 1
            return L("\(year)年\(first)–\(first + length - 1)月")
        case .year: return L("\(year)年")
        }
    }
    var detail: String {
        let outings = days.reduce(0) { $0 + $1.outings }
        return L("\(days.reduce(0) { $0 + $1.count }) 张") + (step != .day && outings > 0 ? L(" · \(outings) 次出行") : "")
    }
    /// Where a click goes on the wall, and how many photos have to be read for it to be there: all before it and a page of its own.
    var target: String { step == .day ? "day-" + days[0].id : Self.monthID(String(days[0].id.prefix(7))) }
    static func monthID(_ key: String) -> String { "month-" + key }
    var reach: Int { days[0].before + 200 }
    func holds(_ visible: Set<String>) -> Bool { visible.contains { step.key($0) == id } }
}
