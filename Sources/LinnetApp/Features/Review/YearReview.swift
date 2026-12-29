import Foundation
import LinnetCore

/// A member's year, worked out from what the library already holds: outings, the life list and finished photos. Nothing of it is
/// stored, so a checklist corrected or a photo named later is right in it the next time it is opened.
struct YearReview: Equatable, Sendable {
    /// One species of the life list, as the review needs it.
    struct Entry: Equatable, Sendable { let taxonID: UUID; let number: Int; let firstDate: String? }

    /// Monday to Sunday, with any outing: one feather of the tail.
    struct Week: Equatable, Sendable, Identifiable {
        var id: String { first }
        /// The first and the last day of it with an outing.
        var first: String, last: String
        var outings = 0, species = 0, new = 0
        var places: [String] = []
    }
    struct Totals: Equatable, Sendable {
        var outings = 0
        /// Nil when fewer than half of the checklists say how long they took: their sum would be about something else.
        var hours: Int?
        var species = 0, new = 0, works = 0, places = 0
    }
    struct Place: Equatable, Sendable, Identifiable {
        let id: String
        let name: String
        let latitude: Double, longitude: Double
        let region: String?, regionCode: String?
        /// On how many days, and how many species in all.
        var days = 0, species = 0
        var first: String, last: String
    }
    struct Seen: Equatable, Sendable {
        let taxonID: UUID
        let first: String
        let place: String
        let days: Int
        /// The months it was seen in, a bit each, January the first.
        let months: Int
        /// Its number when this is the year it was first seen.
        let number: Int?
    }
    struct Month: Equatable, Sendable {
        var outings = 0, species = 0, new = 0, works = 0
        var best: UUID?
        var bestTaxon: UUID?
        /// Whether anything at all was recorded.
        var isEmpty: Bool { outings == 0 && works == 0 }
    }
    struct Milestone: Equatable, Sendable, Identifiable {
        var id: Int { count }
        let count: Int
        let taxonID: UUID
        let date: String
        let place: String?
        /// The one before it and how many days lie between; nil for the first.
        let previous: Int?, days: Int?
    }
    struct Day: Equatable, Sendable {
        struct Bird: Equatable, Sendable { let taxonID: UUID; let number: Int; let outing: Int; let isNew: Bool }
        struct Trip: Equatable, Sendable { let start: String?; let minutes: Int?; let place: String; let regionCode: String? }
        let date: String
        /// No day brought three new species: then it is the day with the most species.
        let isMostSeen: Bool
        /// The first day of the life list.
        let isFirst: Bool
        let seen: Int
        let birds: [Bird]
        let trips: [Trip]
        var new: Int { birds.filter(\.isNew).count }
    }

    let year: Int
    /// The day it goes up to while the year is not over; nil once it is.
    let through: String?
    let weeks: [Week]
    let totals: Totals
    /// The year before, up to the same day; nil when nothing was recorded then.
    let before: Totals?
    /// In the order they were first visited.
    let places: [Place]
    /// Which place each outing went to, in order.
    let visits: [Int]
    /// In the order they were first seen this year.
    let seen: [Seen]
    let months: [Month]
    let milestones: [Milestone]
    let day: Day?
    /// How many species the life list has at the end of it.
    let lifeCount: Int
    /// New species and outings on each day of the year, for the ring of days.
    let newByDay: [Int]
    let speciesByDay: [Int]
    let outingsByDay: [Int]

    static let leastWeeks = 3
    /// Two feathers make no tail.
    var isWorthShowing: Bool { weeks.count >= Self.leastWeeks }
    /// Whether a year can be looked back on: every one that is over, and the one that is ending from 1 December.
    static func canLookBack(on year: Int, today: String) -> Bool { Int(today.prefix(4)).map { year < $0 } == true || season(today) == year }
    /// The year the home page looks back on: from 1 December to 31 January, the year that is ending or has just ended; nil the
    /// rest of the year ("yyyy-MM-dd").
    static func season(_ today: String) -> Int? {
        let parts = today.prefix(7).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return parts[1] == 12 ? parts[0] : parts[1] == 1 ? parts[0] - 1 : nil
    }
    var isFirstYear: Bool { before == nil && totals.new == totals.species }
    /// The month the page of months stops at: the last with a photo.
    var openingMonth: Int { months.lastIndex { $0.best != nil } ?? months.lastIndex { !$0.isEmpty } ?? 0 }
}

extension YearReview {
    private static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }()
    static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) : nil
    }
    static func days(from a: String, to b: String) -> Int? {
        guard let a = date(a), let b = date(b) else { return nil }
        return calendar.dateComponents([.day], from: a, to: b).day
    }
    /// 0 for the first of January.
    static func dayOfYear(_ day: String) -> Int { days(from: day.prefix(4) + "-01-01", to: day) ?? 0 }
    static func dayCount(_ year: Int) -> Int { (days(from: "\(year)-01-01", to: "\(year + 1)-01-01") ?? 365) }
    /// Month and day of a day of the year, counted from 0.
    static func monthDay(_ index: Int, year: Int) -> (month: Int, day: Int) {
        guard let start = date("\(year)-01-01"), let day = calendar.date(byAdding: .day, value: index, to: start) else { return (1, 1) }
        let parts = calendar.dateComponents([.month, .day], from: day)
        return (parts.month ?? 1, parts.day ?? 1)
    }
    static func monthLengths(_ year: Int) -> [Int] { [31, dayCount(year) - 337, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31] }
    private static func monday(_ day: String) -> Date? {
        date(day).flatMap { calendar.date(byAdding: .day, value: -((calendar.component(.weekday, from: $0) + 5) % 7), to: $0) }
    }

    /// - Parameters:
    ///   - outings: the member's, any order, any year.
    ///   - entries: their life list.
    ///   - works: their finished photos of this year and the one before.
    ///   - today: "yyyy-MM-dd".
    static func make(year: Int, outings all: [Outing], entries: [Entry], works: [ReviewWork], today: String, region: (Outing) -> String? = { $0.regionCode }) -> YearReview {
        let prefix = String(format: "%04d", year), current = today.hasPrefix(prefix)
        // Records dated later than today are a clock or a typing mistake; they do not belong to a year gone by.
        let outings = all.filter { $0.date.hasPrefix(prefix) && (!current || $0.date <= today) }
            .sorted { ($0.date, $0.startTime ?? "", $0.placeName) < ($1.date, $1.startTime ?? "", $1.placeName) }
        let listed = Dictionary(entries.map { ($0.taxonID, $0) }, uniquingKeysWith: { a, _ in a })
        func species(_ outing: Outing) -> Set<UUID> { Set(outing.species.compactMap { $0.uncountedAs == nil ? $0.taxonID : nil }.filter { listed[$0] != nil }) }
        let own = outings.map(species)
        let firsts = entries.filter { $0.firstDate?.hasPrefix(prefix) == true && (!current || String($0.firstDate!.prefix(10)) <= today) }.sorted { $0.number < $1.number }
        let firstDay = Dictionary(firsts.map { ($0.taxonID, String($0.firstDate!.prefix(10))) }, uniquingKeysWith: { a, _ in a })
        let shots = works.filter { $0.day.hasPrefix(prefix) && (!current || $0.day <= today) }

        // Weeks.
        var weeks: [Date: (week: Week, species: Set<UUID>)] = [:]
        for (outing, birds) in zip(outings, own) {
            guard let key = monday(outing.date) else { continue }
            var item = weeks[key] ?? (Week(first: outing.date, last: outing.date), [])
            item.week.last = outing.date; item.week.outings += outing.listCount; item.species.formUnion(birds)
            if !item.week.places.contains(outing.placeName) { item.week.places.append(outing.placeName) }
            weeks[key] = item
        }
        for day in firstDay.values { if let key = monday(day) { weeks[key]?.week.new += 1 } }
        let feathers = weeks.sorted { $0.key < $1.key }.map { item in var week = item.value.week; week.species = item.value.species.count; return week }

        // Places: one for each eBird location; those without a position cannot be put on the earth, but still count.
        var places: [Place] = [], at: [String: Int] = [:], birdsAt: [String: Set<UUID>] = [:], daysAt: [String: Set<String>] = [:], visits: [Int] = [], unplaced = Set<String>()
        for (outing, birds) in zip(outings, own) {
            guard let latitude = outing.latitude, let longitude = outing.longitude else { unplaced.insert(outing.id.place); continue }
            let key = outing.id.place
            if at[key] == nil {
                at[key] = places.count
                places.append(Place(id: key, name: outing.placeName, latitude: latitude, longitude: longitude, region: region(outing), regionCode: outing.regionCode, first: outing.date, last: outing.date))
            }
            let index = at[key]!
            birdsAt[key, default: []].formUnion(birds); daysAt[key, default: []].insert(outing.date)
            places[index].last = outing.date; places[index].days = daysAt[key]!.count; places[index].species = birdsAt[key]!.count
            visits.append(index)
        }

        // Species: on the year's checklists, or first known from a photo taken in it.
        var first: [UUID: (day: String, place: String)] = [:], days: [UUID: Set<String>] = [:], order: [UUID] = []
        for (outing, birds) in zip(outings, own) {
            for bird in birds.sorted(by: { listed[$0]!.number < listed[$1]!.number }) {
                if first[bird] == nil { first[bird] = (outing.date, outing.placeName); order.append(bird) }
                days[bird, default: []].insert(outing.date)
            }
        }
        for entry in firsts where first[entry.taxonID] == nil { first[entry.taxonID] = (firstDay[entry.taxonID]!, ""); order.append(entry.taxonID); days[entry.taxonID] = [firstDay[entry.taxonID]!] }
        let seen = order.map { bird in
            Seen(taxonID: bird, first: first[bird]!.day, place: first[bird]!.place, days: days[bird]!.count,
                 months: days[bird]!.reduce(0) { $0 | 1 << max(0, (Int($1.dropFirst(5).prefix(2)) ?? 1) - 1) }, number: firstDay[bird] == nil ? nil : listed[bird]!.number)
        }.enumerated().sorted { ($0.element.first, $0.offset) < ($1.element.first, $1.offset) }.map(\.element)

        // Months.
        var months = Array(repeating: Month(), count: 12), monthBirds = Array(repeating: Set<UUID>(), count: 12)
        func month(_ day: String) -> Int { min(11, max(0, (Int(day.dropFirst(5).prefix(2)) ?? 1) - 1)) }
        for (outing, birds) in zip(outings, own) { months[month(outing.date)].outings += outing.listCount; monthBirds[month(outing.date)].formUnion(birds) }
        for (bird, day) in firstDay { months[month(day)].new += 1; monthBirds[month(day)].insert(bird) }
        for i in 0..<12 { months[i].species = monthBirds[i].count }
        choosePhotos(shots, into: &months, month: month)

        let totals = totals(outings: outings, species: seen.count, new: firsts.count, works: shots.count, places: places.count + unplaced.subtracting(at.keys).count)

        // The year before, to the same day while this one runs.
        let last = String(format: "%04d", year - 1), until = current ? last + today.dropFirst(4) : last + "-12-31"
        let past = all.filter { $0.date.hasPrefix(last) && $0.date <= until }, pastFirsts = entries.filter { ($0.firstDate?.hasPrefix(last) ?? false) && String($0.firstDate!.prefix(10)) <= until }
        let pastShots = works.filter { $0.day.hasPrefix(last) && $0.day <= until }
        let pastBirds = past.reduce(into: Set(pastFirsts.map(\.taxonID))) { $0.formUnion(species($1)) }
        let before = past.isEmpty && pastFirsts.isEmpty ? nil : Self.totals(outings: past, species: pastBirds.count, new: pastFirsts.count, works: pastShots.count, places: Set(past.map(\.id.place)).count)

        // Milestones reached in it.
        let numbered = Dictionary(entries.map { ($0.number, $0) }, uniquingKeysWith: { a, _ in a }), reached = LifeMilestones.reached(entries.count)
        let milestones: [Milestone] = reached.enumerated().compactMap { (index: Int, count: Int) -> Milestone? in
            guard let entry = numbered[count], let day = entry.firstDate.map({ String($0.prefix(10)) }), day.hasPrefix(prefix), !current || day <= today else { return nil }
            let previous = index > 0 ? reached[index - 1] : nil, from = previous.flatMap { numbered[$0]?.firstDate }.map { String($0.prefix(10)) }
            let place = zip(outings, own).first { $0.0.date == day && $0.1.contains(entry.taxonID) }?.0.placeName
            return Milestone(count: count, taxonID: entry.taxonID, date: day, place: place, previous: previous, days: from.flatMap { Self.days(from: $0, to: day) })
        }

        // The days.
        let length = dayCount(year)
        var newByDay = Array(repeating: 0, count: length), outingsByDay = newByDay, birdsByDay: [String: Set<UUID>] = [:]
        for day in firstDay.values { newByDay[min(length - 1, dayOfYear(day))] += 1 }
        for (outing, birds) in zip(outings, own) { outingsByDay[min(length - 1, dayOfYear(outing.date))] += outing.listCount; birdsByDay[outing.date, default: []].formUnion(birds) }
        for (bird, day) in firstDay { birdsByDay[day, default: []].insert(bird) }
        var speciesByDay = Array(repeating: 0, count: length)
        for (day, birds) in birdsByDay { speciesByDay[min(length - 1, dayOfYear(day))] = birds.count }

        return YearReview(year: year, through: current && !today.hasSuffix("12-31") ? today : nil, weeks: feathers, totals: totals, before: before, places: places, visits: visits, seen: seen, months: months,
                          milestones: milestones, day: bestDay(firstDay: firstDay, birdsByDay: birdsByDay, outings: outings, own: own, listed: listed),
                          lifeCount: entries.filter { !($0.firstDate.map { String($0.prefix(4)) > prefix } ?? false) }.count,
                          newByDay: newByDay, speciesByDay: speciesByDay, outingsByDay: outingsByDay)
    }

    private static func totals(outings: [Outing], species: Int, new: Int, works: Int, places: Int) -> Totals {
        let lists = outings.flatMap(\.checklists), timed = lists.compactMap(\.durationMinutes).filter { $0 > 0 && $0.isFinite }
        let minutes = timed.reduce(0) { $0 + min($1, 24 * 60) }
        return Totals(outings: outings.listCount, hours: timed.isEmpty || timed.count * 2 < lists.count ? nil : Int((minutes / 60).rounded()), species: species, new: new, works: works, places: places)
    }

    /// One photo for each month: featured before stars before the rest, a named bird before none, and where several are as good, a
    /// species no other month shows.
    private static func choosePhotos(_ shots: [ReviewWork], into months: inout [Month], month: (String) -> Int) {
        func rank(_ work: ReviewWork) -> Int { (work.isFeatured ? 100 : 0) + work.rating * 10 + (work.taxonIDs.isEmpty ? 0 : 5) + ((work.aspect ?? 1.5) >= 1 ? 1 : 0) }
        let groups = Dictionary(grouping: shots) { month($0.day) }
        var used = Set<UUID>()
        // The months with the fewest to choose from choose first.
        for (index, group) in groups.sorted(by: { ($0.value.count, $0.key) < ($1.value.count, $1.key) }) {
            months[index].works = group.count
            let ordered = group.sorted { (rank($0), $0.day, $0.id.uuidString) > (rank($1), $1.day, $1.id.uuidString) }
            guard let top = ordered.first else { continue }
            let equal = ordered.prefix { rank($0) == rank(top) }, chosen = equal.first { $0.taxonIDs.first.map { !used.contains($0) } ?? false } ?? top
            months[index].best = chosen.id; months[index].bestTaxon = chosen.taxonIDs.first
            if let bird = chosen.taxonIDs.first { used.insert(bird) }
        }
    }

    private static func bestDay(firstDay: [UUID: String], birdsByDay: [String: Set<UUID>], outings: [Outing], own: [Set<UUID>], listed: [UUID: Entry]) -> Day? {
        guard !birdsByDay.isEmpty else { return nil }
        let new = Dictionary(grouping: firstDay.keys) { firstDay[$0]! }.mapValues(\.count), most = new.values.max() ?? 0, isMostSeen = most < 3
        // As many new on two days: the one with more species seen; as many again: the earlier.
        guard let date = birdsByDay.keys.max(by: { a, b in
            let left = (isMostSeen ? 0 : new[a] ?? 0, birdsByDay[a]!.count), right = (isMostSeen ? 0 : new[b] ?? 0, birdsByDay[b]!.count)
            return left != right ? left < right : a > b
        }) else { return nil }
        let trips = zip(outings, own).filter { $0.0.date == date }
        let birds = birdsByDay[date]!.filter { isMostSeen || firstDay[$0] == date }.map { bird in
            Day.Bird(taxonID: bird, number: listed[bird]!.number, outing: trips.firstIndex { $0.1.contains(bird) } ?? 0, isNew: firstDay[bird] == date)
        }.sorted { ($0.outing, $0.number) < ($1.outing, $1.number) }
        return Day(date: date, isMostSeen: isMostSeen, isFirst: birds.contains { $0.number == 1 && $0.isNew }, seen: birdsByDay[date]!.count, birds: birds, trips: trips.map { trip in
            let minutes = trip.0.checklists.compactMap(\.durationMinutes).filter { $0.isFinite }.reduce(0, +)
            return Day.Trip(start: trip.0.startTime.map { String($0.prefix(5)) }, minutes: minutes > 0 ? Int(minutes.rounded()) : nil, place: trip.0.placeName, regionCode: trip.0.regionCode)
        })
    }
}
