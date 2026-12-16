import NatureAtlasCore
import SwiftUI

/// The photo page's wall: works newest first, a light title per month and, under it, one section per day with the
/// outing (or outings) of that day. Nothing is stored; the grouping is read from capture dates and the outings.
struct PhotoTimelineDay: Identifiable {
    let id: String              // "yyyy-MM-dd"
    let outings: [Outing]
    let photos: [Photo]
    /// The day's places as shown (the outings' names as eBird writes them); the demonstration data sets them without outings.
    let places: [String]
    init(id: String, outings: [Outing], photos: [Photo], places: [String]? = nil) {
        self.id = id; self.outings = outings; self.photos = photos
        self.places = places ?? outings.map { locationNameParts($0.placeName).primary }
    }
}
struct PhotoTimelineMonth: Identifiable {
    let id: String              // "yyyy-MM"
    let days: [PhotoTimelineDay]
    var count: Int { days.reduce(0) { $0 + $1.photos.count } }
    var outingCount: Int { days.reduce(0) { $0 + $1.places.count } }
}

/// A row of the wall's one flat list: a month's title or a day's section.
enum PhotoWallItem: Identifiable {
    case month(PhotoTimelineMonth)
    case day(PhotoTimelineDay)
    var id: String {
        switch self { case let .month(month): Self.monthID(month.id); case let .day(day): "day-" + day.id }
    }
    static func monthID(_ key: String) -> String { "month-" + key }
    static func items(_ months: [PhotoTimelineMonth]) -> [PhotoWallItem] { months.flatMap { [.month($0)] + $0.days.map { .day($0) } } }
}

enum PhotoTimeline {
    static func captured(_ photo: Photo) -> String? { photo.fields.correctedCaptureLocal ?? photo.fields.captureLocal }

    /// Months and days newest first (oldest first when asked), photos in each day in the order given (the store reads
    /// them in the same order). Photos without a capture date gather at the end under "日期不明" either way.
    static func months(_ photos: [Photo], outings: [Outing], oldestFirst: Bool = false) -> [PhotoTimelineMonth] {
        let byDay = Dictionary(grouping: photos) { photo in captured(photo).map { String($0.prefix(10)) } ?? "" }
        let outingsByDay = Dictionary(grouping: outings, by: \.date)
        let days = byDay.keys.sorted { a, b in a.isEmpty ? false : b.isEmpty ? true : oldestFirst ? a < b : a > b }.map { day in
            PhotoTimelineDay(id: day, outings: outingsByDay[day] ?? [], photos: byDay[day] ?? [])
        }
        var months: [PhotoTimelineMonth] = []
        for day in days {
            let key = day.id.isEmpty ? "" : String(day.id.prefix(7))
            if let last = months.last, last.id == key { months[months.count - 1] = PhotoTimelineMonth(id: key, days: last.days + [day]) }
            else { months.append(PhotoTimelineMonth(id: key, days: [day])) }
        }
        return months
    }

#if DEBUG
    /// Demonstration only (NATURE_ATLAS_DEMO_TIMELINE=1 in a debug build): about forty-five made-up outings across six
    /// years, each showing some of the library's real photos (no photo twice in one day), so the year scale can be seen with many months.
    static func demo(from photos: [Photo]) -> [PhotoTimelineMonth] {
        guard !photos.isEmpty else { return [] }
        var seed: UInt64 = 20261129
        func next(_ bound: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(bound)) }
        let places = ["上野恩賜公園", "昭和記念公園", "東京港野鳥公園", "高尾山", "井の頭恩賜公園", "明治神宮", "多摩川", "代々木公園", "新宿御苑",
                      "Kew Gardens", "Golden Gate Park", "Hyde Park", "台北植物園", "颐和园", "西湖", "玄武湖"]
        var days: Set<String> = []
        while days.count < 46 {
            // More outings in recent years, as a growing hobby would have.
            let year = [2021, 2022, 2023, 2024, 2024, 2025, 2025, 2026, 2026, 2026][next(10)]
            let month = 1 + next(year == 2026 ? 11 : 12), day = 1 + next(28)
            days.insert(String(format: "%04d-%02d-%02d", year, month, day))
        }
        let timeline = days.sorted(by: >).map { day -> PhotoTimelineDay in
            // Distinct photos within a day: the wall identifies a square by its photo.
            var pool = photos, picked: [Photo] = []
            for _ in 0..<min(pool.count, 6 + next(24)) { picked.append(pool.remove(at: next(pool.count))) }
            return PhotoTimelineDay(id: day, outings: [], photos: picked, places: [places[next(places.count)]])
        }
        var months: [PhotoTimelineMonth] = []
        for day in timeline {
            let key = String(day.id.prefix(7))
            if let last = months.last, last.id == key { months[months.count - 1] = PhotoTimelineMonth(id: key, days: last.days + [day]) }
            else { months.append(PhotoTimelineMonth(id: key, days: [day])) }
        }
        return months
    }
    static var demoEnabled: Bool { ProcessInfo.processInfo.environment["NATURE_ATLAS_DEMO_TIMELINE"] == "1" }
#endif

    /// The toolbar's size (small, medium, large) is how many squares a row holds: nine, seven or five. Only on a narrow
    /// window, where that many would shrink below a usable size (72, 96 or 140 points), does a row hold fewer, and
    /// never under four.
    static let counts = [9, 7, 5]
    static let minimumSides: [CGFloat] = [72, 96, 140]
    static let minimumColumns = 4
    static func columns(size: Int, width: CGFloat) -> Int {
        let index = min(counts.count - 1, max(0, size))
        let fitting = Int((width + 4) / (minimumSides[index] + 4))
        return max(minimumColumns, min(counts[index], fitting))
    }
    /// Where an arrow key goes from a photo on the wall, which lays out each day as a grid of its own (a day's last row
    /// is often short): left and right walk the photos in the order shown, across days; up and down go to the square
    /// straight above or below, into the previous or next day's nearest row where the day ends, and to a row's last
    /// square when that row is shorter. At the wall's ends the photo stays.
    static func neighbor(of id: UUID, in days: [[UUID]], columns: Int, key: KeyEquivalent) -> UUID {
        let columns = max(1, columns)
        guard let d = days.firstIndex(where: { $0.contains(id) }), let i = days[d].firstIndex(of: id) else { return id }
        switch key {
        case .leftArrow, .rightArrow:
            let flat = days.flatMap { $0 }
            guard let at = flat.firstIndex(of: id) else { return id }
            return flat[min(max(at + (key == .leftArrow ? -1 : 1), 0), flat.count - 1)]
        case .downArrow:
            let row = i / columns, column = i % columns
            if (row + 1) * columns < days[d].count { return days[d][min((row + 1) * columns + column, days[d].count - 1)] }
            guard let next = days[(d + 1)...].first(where: { !$0.isEmpty }) else { return id }
            return next[min(column, next.count - 1)]
        case .upArrow:
            let row = i / columns, column = i % columns
            if row > 0 { return days[d][(row - 1) * columns + column] }
            guard let previous = days[..<d].last(where: { !$0.isEmpty }) else { return id }
            return previous[min((previous.count - 1) / columns * columns + column, previous.count - 1)]
        default: return id
        }
    }
    /// The index on the left only helps once there are a few days to move between.
    static let indexDays = 3

    static func monthTitle(_ key: String) -> String {
        guard key.count == 7, let month = Int(key.suffix(2)) else { return "日期不明" }
        return "\(key.prefix(4))年\(month)月"
    }
    /// "11月18日": a day without its weekday, for captions where room is short.
    static func shortDayTitle(_ key: String) -> String {
        guard key.count == 10, let month = Int(key.dropFirst(5).prefix(2)), let day = Int(key.suffix(2)) else { return "日期不明" }
        return "\(month)月\(day)日"
    }
    static func dayTitle(_ key: String) -> String {
        guard key.count == 10, let month = Int(key.dropFirst(5).prefix(2)), let day = Int(key.suffix(2)) else { return "日期不明" }
        return "\(month)月\(day)日" + weekday(key)
    }
    /// "2024年10月3日 · 周四": with the year, for the index that spans years and the inspector. Built from the parts, not
    /// by spacing out 年 月 日 in the short title (which also split 周日 into 周 日).
    static func fullDayTitle(_ key: String) -> String {
        guard key.count == 10, let month = Int(key.dropFirst(5).prefix(2)), let day = Int(key.suffix(2)) else { return dayTitle(key) }
        return "\(key.prefix(4))年\(month)月\(day)日" + weekday(key)
    }
    /// " · 周四", or nothing when the date cannot be read.
    private static func weekday(_ key: String) -> String {
        LifeMilestones.day.date(from: key).map { " · " + weekdayFormatter.string(from: $0) } ?? ""
    }
    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "EEE"; return f
    }()
}

/// Species names for photos, read when a photo is first hovered and kept for the session.
@MainActor final class PhotoNameCache: ObservableObject {
    @Published private(set) var names: [UUID: String] = [:]
    private var requested: Set<UUID> = []
    func request(_ id: UUID, model: AppModel) {
        guard requested.insert(id).inserted else { return }
        Task {
            guard let detail = try? await model.workspace.library().photoDetail(id: id) else { return }
            let preference = SpeciesNamePreference(rawValue: UserDefaults.standard.string(forKey: SpeciesNamePreference.key) ?? "") ?? .automatic
            names[id] = detail.taxa.first.map { model.personalLifeDex.names($0.taxon, preference: preference).primary } ?? (detail.isNonBird ? "非鸟类" : "未标物种")
        }
    }
}

/// What VoiceOver says of a photo: its species and day ("白鹭，2026年11月19日"), never the file name. Until the species is
/// read it says only that it is a photo.
enum PhotoSpokenName {
    static func text(_ photo: Photo, name: String?) -> String {
        let name = name.flatMap { $0.isEmpty ? nil : $0 } ?? "照片"
        guard let day = PhotoTimeline.captured(photo)?.prefix(10), day.count == 10 else { return name + "，日期不明" }
        return name + "，" + OutingText.full(String(day))
    }
}

/// One square on the wall: the middle square of the photo as composed (no subject cropping here); under the pointer it lightens, takes a thin white edge and
/// names the species at its foot; selected, a thick blue ring.
struct PhotoTimelineCell<Menu: View>: View {
    let photo: Photo
    let selected: Bool
    let name: String?
    let hover: (Bool) -> Void
    let select: () -> Void
    let open: () -> Void
    /// A second line under the name on hover (the species page shows the date above and the place here).
    var detail: String? = nil
    /// Chosen in place (the wall) or opened at a click (the species page): see `AtlasPhotoButtonStyle`.
    var press: AtlasPhotoButtonStyle.Kind = .choose
    /// The species VoiceOver says when the square does not show it (`name` is what it shows under the pointer).
    var spoken: String? = nil
    @ViewBuilder let menu: () -> Menu
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var fade: Animation? { AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion) }
    var body: some View {
        GeometryReader { proxy in
            Button(action: select) {
                StoredPhotoImage(photoID: photo.id, fill: true, targetPixelSize: Int(ceil(proxy.size.width * (NSScreen.main?.backingScaleFactor ?? 2))))
                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                    .background(AtlasStyle.Palette.card)
                    // The hover fade reaches only the brightness, the name and the white edge, and only their
                    // brightness and opacity: never where the square sits. (Laid over the whole square, it also animated
                    // the square's place, so when the wall relaid itself in the same moment, choosing a photo while the
                    // inspector showed its empty state, the squares under the pointer flew into place.) Each layer
                    // carries its own fade: a fade scoped around the square does not reach into its overlays.
                    .animation(fade) { $0.brightness(hovered ? 0.05 : 0) }
                    .overlay(alignment: .bottomLeading) {
                        // Always there, so a name that arrives while the pointer is already on the photo fades in too.
                        ZStack(alignment: .bottomLeading) {
                            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(name ?? " ").font(AtlasStyle.Scale.supporting.weight(.semibold)).lineLimit(1)
                                if let detail { Text(detail).font(AtlasStyle.Scale.supporting).opacity(0.85).lineLimit(1).truncationMode(.tail) }
                            }
                            .foregroundStyle(.white).padding(7)
                        }
                        .animation(fade) { $0.opacity(hovered && name != nil ? 1 : 0) }
                        .allowsHitTesting(false)
                    }
                    .clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo))
                    .overlay {
                        RoundedRectangle(cornerRadius: AtlasStyle.Radius.photo).strokeBorder(.white.opacity(0.5), lineWidth: 1.5)
                            .animation(fade) { $0.opacity(hovered && !selected ? 1 : 0) }
                            .allowsHitTesting(false)
                    }
                    .overlay {
                        if selected { RoundedRectangle(cornerRadius: AtlasStyle.Radius.photo).strokeBorder(AtlasStyle.Palette.blue, lineWidth: 3).allowsHitTesting(false) }
                    }
                    .contentShape(.rect)
            }
            .buttonStyle(AtlasPhotoButtonStyle(kind: press))
        }
        .aspectRatio(1, contentMode: .fit)
        .onHover { inside in hovered = inside; hover(inside) }
        .contextMenu { menu() }
        .accessibilityAction(named: "查看大图", open)
        .accessibilityLabel(PhotoSpokenName.text(photo, name: spoken ?? name))
        .accessibilityIdentifier("photo." + photo.id.uuidString)
        .accessibilityValue(selected ? "已选择" : "未选择")
    }
}

/// The wall's index on the left, like a chat's message index: one short line per day with photos, newest at the top.
/// At rest the days on screen are bright. Under the pointer only the line pointed at is bright and clearly longest, three
/// on each side step down in length, all easing as the pointer moves; a card beside it says the day, place and count,
/// and a click goes there. With more days than fit, one line per month instead.
struct PhotoTimelineTicks: View {
    struct Entry: Identifiable {
        let id: String          // the wall item to scroll to
        let key: String         // day "yyyy-MM-dd" or month "yyyy-MM"
        let title: String
        let detail: String
    }
    let months: [PhotoTimelineMonth]
    /// Days whose section is on screen.
    let visible: Set<String>
    let go: (String) -> Void
    @State private var hovered: Int?
    /// Where the pointer is on the index, for the tapering swell around it.
    @State private var pointerY: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Proportions: rows about 7 points apart, the whole index at most two fifths of the wall's height (rows
    /// close up to 4 points before it falls back to one line per month).
    private static let row: CGFloat = 7, minimumRow: CGFloat = 4, share: CGFloat = 0.4
    /// Line lengths: all short at rest; pointing, the line under the pointer is clearly longest and
    /// three on each side step down to the rest.
    private static let rest: CGFloat = 6, pointed: CGFloat = 18, steps: [CGFloat] = [12, 9.5, 7.5]
    private func length(_ index: Int) -> CGFloat {
        guard let hovered else { return Self.rest }
        let distance = abs(index - hovered)
        return distance == 0 ? Self.pointed : distance <= Self.steps.count ? Self.steps[distance - 1] : Self.rest
    }

    private func entries(fitting height: CGFloat) -> [Entry] {
        let days = months.flatMap(\.days).filter { !$0.id.isEmpty }
        if CGFloat(days.count) * Self.minimumRow <= height {
            return days.map { day in
                Entry(id: "day-" + day.id, key: day.id, title: PhotoTimeline.fullDayTitle(day.id) + (day.places.isEmpty ? "" : " · " + day.places.joined(separator: " · ")),
                      detail: "\(day.photos.count) 张")
            }
        }
        return months.filter { !$0.id.isEmpty }.map { month in
            Entry(id: PhotoWallItem.monthID(month.id), key: month.id, title: PhotoTimeline.monthTitle(month.id),
                  detail: "\(month.count) 张" + (month.outingCount > 0 ? " · \(month.outingCount) 次出行" : ""))
        }
    }
    private func lit(_ entry: Entry) -> Bool { entry.key.count == 10 ? visible.contains(entry.key) : visible.contains { $0.hasPrefix(entry.key) } }

    var body: some View {
        GeometryReader { proxy in
            let entries = entries(fitting: proxy.size.height * Self.share)
            let row = min(Self.row, proxy.size.height * Self.share / CGFloat(max(1, entries.count)))
            let top = (proxy.size.height - row * CGFloat(entries.count)) / 2
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        // At rest the days on screen are bright; pointing, only the line pointed at is, and its
                        // neighbours lengthen and lighten a little.
                        let near = hovered.map { abs(index - $0) <= Self.steps.count } ?? false
                        let on = hovered.map { $0 == index } ?? lit(entry)
                        Capsule().fill(AtlasStyle.Palette.ink.opacity(on ? 1 : near ? 0.45 : 0.28))
                            .frame(width: length(index), height: 2)
                            .frame(width: 24, height: row, alignment: .leading)
                    }
                }
                .padding(.top, top)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
                if let hovered, entries.indices.contains(hovered) {
                    let entry = entries[hovered]
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title).font(AtlasStyle.Scale.body.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.ink).lineLimit(1)
                        Text(entry.detail).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .fixedSize()
                    .background(AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasStyle.Radius.card))
                    .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.card).strokeBorder(AtlasStyle.Palette.ink.opacity(0.08)) }
                    .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
                    .offset(x: 30, y: min(max(0, top + row * (CGFloat(hovered) + 0.5) - 26), proxy.size.height - 52))
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .offset(x: -6)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(.rect)
            // The card only fades in and out. Moving from day to day it follows the pointer at once: animated, its new
            // text appeared straight away while the frame around it was still sliding and resizing from the last day,
            // so on a quick sweep the words sat off centre in a box that lagged behind.
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered != nil)
            .onContinuousHover { phase in
                guard case .active(let location) = phase, location.x <= 30 else { hovered = nil; pointerY = nil; return }
                let index = Int(((location.y - top) / row).rounded(.down))
                hovered = entries.indices.contains(index) ? index : nil
                pointerY = hovered == nil ? nil : location.y
            }
            .onTapGesture { if let hovered, entries.indices.contains(hovered) { go(entries[hovered].id) } }
        }
        .accessibilityElement().accessibilityLabel("出行索引").accessibilityIdentifier("photos.index")
    }
}

