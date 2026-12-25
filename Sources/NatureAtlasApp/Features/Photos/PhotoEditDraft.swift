import Foundation
import NatureAtlasCore

/// 编辑照片 while it is being filled in: every field starts at what the photos have, and only what ends up different is
/// saved. For several photos a field they do not share starts empty ("多个值") and stays as it is on each unless given.
struct PhotoEditDraft {
    struct Field<Value: Equatable & Sendable> {
        /// What all the photos have; nil when they differ.
        let shared: Value?
        var value: Value?
        init(_ values: [Value]) {
            shared = values.first.flatMap { first in values.allSatisfy { $0 == first } ? first : nil }
            value = shared
        }
        /// They differ, and nothing has been given for all of them.
        var differs: Bool { value == nil }
        var change: FieldChange<Value> { value.flatMap { $0 == shared ? nil : .set($0) } ?? .unchanged }
    }
    struct Moment: Equatable { var local: String?; var zone: Int64? }
    enum Capture: Equatable { case unchanged, incomplete, set(String, Int64?), fromFile }

    var rating: Field<Int64?>
    var featured: Field<Bool>
    var title: Field<String>
    var description: Field<String>
    var camera: Field<UUID?>
    var member: Field<UUID?>
    var removedTaxa = Set<UUID>()
    var removedObservations = Set<UUID>()

    /// The time now in use (a corrected one before the file's) and the one in the file.
    let shownMoment: Moment?
    let fileMoment: Moment?
    let isCorrected: Bool
    /// Opened to settle the time: saving the one there is confirms it, where elsewhere it would be no change.
    let confirmsCapture: Bool
    private(set) var day: String?
    private(set) var time = ""
    private(set) var zone: Int64?
    /// Back to the time in each photo's file.
    private(set) var usesFileTime = false

    init(photos: [Photo], confirmsCapture: Bool = false, hereMinutes: Int64 = Int64(TimeZone.current.secondsFromGMT() / 60)) {
        let fields = photos.map(\.fields)
        rating = Field(fields.map(\.rating)); featured = Field(fields.map(\.isFeatured))
        title = Field(fields.map(\.title)); description = Field(fields.map(\.description))
        camera = Field(fields.map(\.cameraDeviceID)); member = Field(fields.map(\.photographerPersonID))
        let file = Field(fields.map { Moment(local: $0.captureLocal, zone: $0.utcOffsetMinutes) }).shared
        let shown = Field(fields.map { $0.correctedCaptureLocal == nil ? Moment(local: $0.captureLocal, zone: $0.utcOffsetMinutes) : Moment(local: $0.correctedCaptureLocal, zone: $0.correctedOffsetMinutes) }).shared
        fileMoment = file; shownMoment = shown; self.confirmsCapture = confirmsCapture
        isCorrected = fields.contains { $0.correctedCaptureLocal != nil }
        if let shown, shown.local != nil { take(shown) } else {
            // No time, or not one they share: the zone to go with one that is given is, until said otherwise, this Mac's.
            zone = Field(fields.map { $0.correctedCaptureLocal == nil ? $0.utcOffsetMinutes : $0.correctedOffsetMinutes }).shared.flatMap { $0 } ?? hereMinutes
        }
    }
    private mutating func take(_ moment: Moment) {
        day = moment.local.map { String($0.prefix(10)) }; time = moment.local.map { String($0.dropFirst(11)) } ?? ""; zone = moment.zone
    }

    mutating func setDay(_ value: String) { day = value; usesFileTime = false }
    mutating func setTime(_ value: String) { guard value != time else { return }; time = value; usesFileTime = false }
    mutating func setZone(_ value: Int64?) { zone = value; usesFileTime = false }
    mutating func restoreFileTime() {
        usesFileTime = true
        if let fileMoment { take(fileMoment) } else { day = nil; time = "" }
    }

    var capture: Capture {
        if usesFileTime { return .fromFile }
        if day == nil, time.trimmingCharacters(in: .whitespaces).isEmpty { return .unchanged }
        guard let day, let clock = Self.clock(time) else { return .incomplete }
        let given = Moment(local: day + "T" + clock, zone: zone)
        if confirmsCapture, !isCorrected { return .set(day + "T" + clock, zone) }
        if given == shownMoment { return .unchanged }
        // Typed back to what the file says: no correction is left to keep.
        if isCorrected, !confirmsCapture, given == fileMoment { return .fromFile }
        return .set(day + "T" + clock, zone)
    }

    /// "16:01", "9:05:30", "1601" and a full-width colon, as "HH:mm:ss"; nil for anything that is no time of day.
    static func clock(_ text: String) -> String? {
        let plain = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "：", with: ":")
        var parts = plain.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 1, plain.count == 4 || plain.count == 6 {
            parts = stride(from: 0, to: plain.count, by: 2).map { String(plain.dropFirst($0).prefix(2)) }
        }
        guard (2...3).contains(parts.count), parts.allSatisfy({ (1...2).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isNumber } }), parts.dropFirst().allSatisfy({ $0.count == 2 }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        guard numbers[0] < 24, numbers.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }
        return String(format: "%02d:%02d:%02d", numbers[0], numbers[1], numbers.count == 3 ? numbers[2] : 0)
    }

    var edit: PhotoEdit {
        var edit = PhotoEdit()
        edit.rating = rating.change; edit.featured = featured.change
        edit.title = title.change; edit.description = description.change
        edit.cameraDeviceID = camera.change
        if case .set(let person?) = member.change { edit.photographerID = .set(person) }
        switch capture {
        case .unchanged, .incomplete: break
        case let .set(local, zone): edit.correctedCaptureLocal = .set(local); edit.correctedOffsetMinutes = .set(zone)
        case .fromFile: edit.correctedCaptureLocal = .set(nil); edit.correctedOffsetMinutes = .set(nil)
        }
        edit.taxa = removedTaxa.sorted { $0.uuidString < $1.uuidString }.map { .remove($0) }
        edit.removeObservations = removedObservations
        return edit
    }
    var canSave: Bool { capture != .incomplete && !edit.isEmpty }
}

/// The time zones to choose from. A place is named only where the clock never changes and the offset is that place's own
/// all year: +2 is Egypt, and Germany in summer.
enum CaptureZone {
    static let choices: [Int64?] = [nil] + [-600, -540, -480, -420, -360, -300, -240, -210, -180, -120, -60, 0, 60, 120, 180, 210, 240, 270, 300, 330, 345, 360, 390, 420, 480, 525, 540, 570, 600, 630, 660, 720, 765, 780, 840].map { Int64?.some($0) }
    static func offset(_ minutes: Int64) -> String {
        let size = abs(minutes)
        return "UTC" + (minutes < 0 ? "−" : "+") + String(size / 60) + (size % 60 == 0 ? "" : String(format: ":%02d", size % 60))
    }
    static func place(_ minutes: Int64) -> String? {
        switch minutes {
        case 330: L("印度")
        case 345: L("尼泊尔")
        case 390: L("缅甸")
        case 420: L("泰国、越南")
        case 480: L("中国")
        case 540: L("日本、韩国")
        default: nil
        }
    }
    static func title(_ minutes: Int64?) -> String {
        guard let minutes else { return L("未记录") }
        return place(minutes).map { L("\($0)（\(offset(minutes))）", as: "zone") } ?? offset(minutes)
    }
}
