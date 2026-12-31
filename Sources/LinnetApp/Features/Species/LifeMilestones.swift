import Foundation

/// Round numbers along a life list: 10, 25, 50, 75, 100, then every 50. The species that reached one is simply the one
/// with that permanent number, and the day is its first-seen date, so past milestones need nothing stored.
enum LifeMilestones {
    static func value(at index: Int) -> Int { index < 5 ? [10, 25, 50, 75, 100][index] : 100 + (index - 4) * 50 }
    /// The milestones at or below a count, in order.
    static func reached(_ count: Int) -> [Int] {
        var result: [Int] = [], index = 0
        while value(at: index) <= count { result.append(value(at: index)); index += 1 }
        return result
    }
    /// The first milestone above a count.
    static func next(after count: Int) -> Int { value(at: reached(count).count) }

    struct Reached {
        let count: Int
        let card: LifeDexCardRecord
        /// "yyyy-MM-dd"; nil when the species has no dated evidence.
        var date: String? { card.firstDate.map { String($0.prefix(10)) } }
    }
    /// Each milestone reached, with the species numbered at it for this member. A species that does not count yet has no number and brings none nearer.
    static func reached(in cards: [LifeDexCardRecord], personID: UUID?) -> [Reached] {
        guard let personID else { return [] }
        let numbered = Dictionary(cards.compactMap { card in card.number(personID: personID).map { ($0, card) } }, uniquingKeysWith: { first, _ in first })
        return reached(numbered.count).compactMap { n in numbered[n].map { Reached(count: n, card: $0) } }
    }
    /// The latest milestone when it was reached within a week of today ("yyyy-MM-dd").
    static func recent(_ reached: [Reached], today: String, days: Int = 7) -> Reached? {
        guard let last = reached.last, let date = last.date, let from = day.date(from: date), let to = day.date(from: today) else { return nil }
        let elapsed = Calendar(identifier: .gregorian).dateComponents([.day], from: from, to: to).day ?? .max
        return (0..<days).contains(elapsed) ? last : nil
    }
    static let day: DateFormatter = {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
}
