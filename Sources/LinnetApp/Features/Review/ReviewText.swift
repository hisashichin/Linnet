import LinnetCore
import SwiftUI

/// The review's own ways of saying a day and a comparison.
enum ReviewText {
    /// "6月30日", without the year: the whole of it is about one.
    static func day(_ date: String) -> String {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? L("\(parts[1])月\(parts[2])日") : date
    }
    static func month(_ month: Int) -> String { L("\(month)月", as: "short") }
    /// "2025年同期 30 个" while the year runs, "2025年 30 个" once it is over.
    static func before(_ review: YearReview, _ value: String) -> String {
        // Before a figure there is a space; between two words of Chinese or Japanese there is none.
        beforeTitle(review) + (InterfaceLanguage.current == .english || value.first?.isNumber == true ? " " : "") + value
    }
    static func beforeTitle(_ review: YearReview) -> String { review.through == nil ? year(review.year - 1) : L("\(review.year - 1)年同期") }
    static func year(_ year: Int) -> String { L("\(year)年", as: "year") }
    static func outings(_ n: Int) -> String { L("\(n) 次出行") }
    static func weekday(_ day: String) -> String {
        guard let date = YearReview.date(day) else { return "" }
        let names = [L("星期日"), L("星期一"), L("星期二"), L("星期三"), L("星期四"), L("星期五"), L("星期六")]
        return names[((Int(date.timeIntervalSince1970 / 86400) + 4) % 7 + 7) % 7]
    }
    /// "06:10 – 07:15"; without how long it took, when it began.
    static func hours(_ start: String?, _ minutes: Int?) -> String? {
        guard let start else { return nil }
        let parts = start.split(separator: ":").compactMap { Int($0) }; guard parts.count >= 2 else { return start }
        func clock(_ m: Int) -> String { String(format: "%02d:%02d", m / 60 % 24, m % 60) }
        let from = parts[0] * 60 + parts[1]; return minutes.map { clock(from) + " – " + clock(from + $0) } ?? clock(from)
    }
    /// "12 天", "3 个月", "1.3 年".
    static func while_(_ days: Int) -> String {
        if days < 60 { return L("\(days) 天") }
        if days < 700 { return L("\(Int((Double(days) / 30.44).rounded())) 个月") }
        let years = (Double(days) / 365.25 * 10).rounded() / 10
        return L("\(years == years.rounded() ? String(Int(years)) : String(years)) 年", as: "span")
    }
    /// A day in large figures with what they count beside them, small: "6 月 30 日", and in English "Jun 30".
    static func large(month: Int, day: Int? = nil) -> [ReviewLargeLine.Part] {
        if InterfaceLanguage.current == .english { return day.map { [.init(Self.month(month), large: false), .init("\($0)", large: true)] } ?? [.init(Self.month(month), large: true)] }
        return [.init("\(month)", large: true), .init(L("月", as: "figure"), large: false)] + (day.map { [.init("\($0)", large: true), .init(L("日", as: "figure"), large: false)] } ?? [])
    }
    /// "5 月 2 日 – 5 日" is not needed: a week is told by its first and last day.
    static func days(_ first: String, _ last: String) -> String { first == last ? day(first) : day(first) + " – " + day(last) }
}

/// Figures as large as a page's number, with small words between them.
struct ReviewLargeLine: View {
    struct Part: Equatable { let text: String; let large: Bool; init(_ text: String, large: Bool) { self.text = text; self.large = large } }
    let parts: [Part]
    let size: CGFloat, unit: CGFloat
    var tracking: CGFloat = -0.045
    let x: CGFloat, y: CGFloat
    var body: some View {
        let places = Self.places(parts, size: size, unit: unit, tracking: tracking)
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                ReviewLine(text: part.text, size: part.large ? size : unit, weight: part.large ? .bold : .semibold, tracking: part.large ? tracking * size : 0, x: x + places[i], y: y)
            }
        }
        .allowsHitTesting(false)
    }
    @MainActor static func places(_ parts: [Part], size: CGFloat, unit: CGFloat, tracking: CGFloat) -> [CGFloat] {
        var x: CGFloat = 0
        return parts.enumerated().map { i, part in
            let at = x, ink = ReviewInk.edges(part.text, size: part.large ? size : unit, weight: part.large ? .bold : .semibold, tracking: part.large ? tracking * size : 0)
            x += ink.width + unit * (part.large ? 0.28 : 0.38); return at
        }
    }
}
