import NatureAtlasCore
import SwiftUI

/// The days of a month as "yyyy-MM-dd", for the calendars: weeks start on Monday, no time zone is involved.
enum CalendarMonth {
    private static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.firstWeekday = 2; c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }()
    static var weekdays: [String] { [L("一"), L("二"), L("三"), L("四"), L("五"), L("六"), L("日")] }
    static var today: String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    private static func first(_ month: String) -> Date? {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        return parts.count == 2 ? calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)) : nil
    }
    /// The month's days, with blanks before the first so that each stands under its weekday.
    static func cells(_ month: String) -> [String?] {
        guard let first = first(month), let range = calendar.range(of: .day, in: .month, for: first) else { return [] }
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: lead) + range.map { String(format: "%@-%02d", month, $0) }
    }
    static func shifted(_ month: String, by offset: Int) -> String {
        guard let first = first(month), let moved = calendar.date(byAdding: .month, value: offset, to: first) else { return month }
        let parts = calendar.dateComponents([.year, .month], from: moved)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }
}

/// A month to pick one day from, in the app's floating menu: the outings calendar without its outings. Days still to come
/// cannot be picked; the month's name opens the years and months.
struct AtlasDayPicker: View {
    let selected: String?
    let pick: (String) -> Void
    @State private var month: String
    @State private var choosing = false
    private let today = CalendarMonth.today
    private var latest: String { String(today.prefix(7)) }

    init(selected: String?, pick: @escaping (String) -> Void) {
        self.selected = selected; self.pick = pick
        _month = State(initialValue: String((selected ?? CalendarMonth.today).prefix(7)))
    }

    var body: some View {
        VStack(spacing: 8) {
            if choosing {
                MonthChooser(shown: month, latest: latest, earliest: "1990-01") { month = $0; choosing = false }.padding(-14)
            } else {
                HStack {
                    arrow("chevron.left", L("上个月"), enabled: true) { month = CalendarMonth.shifted(month, by: -1) }
                    Spacer()
                    Button { choosing = true } label: {
                        HStack(spacing: 4) { Text(OutingText.month(month)).monospacedDigit(); AtlasIcon(symbol: "chevron.down", size: 10) }
                            .font(AtlasStyle.Scale.body.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3).atlasHover(radius: AtlasStyle.Radius.thumbnail).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityLabel(L("选择年月，当前 ") + OutingText.month(month))
                    Spacer()
                    arrow("chevron.right", L("下个月"), enabled: month < latest) { month = CalendarMonth.shifted(month, by: 1) }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 2), count: 7), spacing: 2) {
                    ForEach(Array(CalendarMonth.weekdays.enumerated()), id: \.offset) { _, name in
                        Text(name).font(.system(size: 10.5)).foregroundStyle(AtlasStyle.Palette.faint).frame(height: 18)
                    }
                    ForEach(Array(CalendarMonth.cells(month).enumerated()), id: \.offset) { _, date in
                        if let date { day(date) } else { Color.clear.frame(height: 28) }
                    }
                }
                // Six weeks' room, so the menu keeps its height from month to month.
                .frame(height: 18 + 6 * 30, alignment: .top)
            }
        }
        .foregroundStyle(AtlasStyle.Palette.ink)
        .padding(14).frame(width: 254)
        .accessibilityElement(children: .contain).accessibilityIdentifier("day.picker")
    }

    private func day(_ date: String) -> some View {
        let picked = date == selected, future = date > today
        return Button { pick(date) } label: {
            Text(OutingText.dayNumber(date)).font(AtlasStyle.Scale.body.weight(picked ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(picked ? AtlasStyle.Palette.blue : future ? AtlasStyle.Palette.faint : AtlasStyle.Palette.ink)
                .frame(width: 30, height: 28)
                .background(picked ? AtlasStyle.Palette.selectedFill : .clear, in: .rect(cornerRadius: AtlasStyle.Radius.control))
                .atlasHover(enabled: !future && !picked).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(future).accessibilityLabel(OutingText.full(date)).accessibilityAddTraits(picked ? .isSelected : [])
    }
    private func arrow(_ symbol: String, _ name: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { AtlasIcon(symbol: symbol, size: 12).frame(width: 28, height: 24).atlasHover(radius: AtlasStyle.Radius.thumbnail, enabled: enabled).contentShape(.rect) }
            .buttonStyle(.plain).foregroundStyle(AtlasStyle.Palette.soft).disabled(!enabled).opacity(enabled ? 1 : 0.3).accessibilityLabel(name)
    }
}

/// A day in a settings row, in a field's fill; pressed, it opens the calendar.
struct SettingsDayField: View {
    let day: String?
    let placeholder: String
    /// The one thing the window asks for and does not have yet: a blue edge.
    var wanted = false
    let pick: (String) -> Void
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            Text(day.map { OutingText.full($0) } ?? placeholder).font(AtlasStyle.Scale.body).monospacedDigit().lineLimit(1)
                .foregroundStyle(day == nil ? AtlasStyle.Palette.faint : AtlasStyle.Palette.ink)
                .padding(.horizontal, 10).frame(height: 28)
                .background(AtlasStyle.Palette.ink.opacity(0.06), in: .rect(cornerRadius: AtlasStyle.Radius.control))
                .overlay { if wanted { RoundedRectangle(cornerRadius: AtlasStyle.Radius.control).strokeBorder(AtlasStyle.Palette.blue, lineWidth: 1.5) } }
                .atlasHover().contentShape(.rect)
        }
        .buttonStyle(.plain)
        .atlasFloatingMenu(isPresented: $open, width: nil) { AtlasDayPicker(selected: day) { pick($0); open = false } }
        .accessibilityLabel(L("拍摄日期，") + (day.map { OutingText.full($0) } ?? placeholder)).accessibilityIdentifier("photo.capture.day")
    }
}
