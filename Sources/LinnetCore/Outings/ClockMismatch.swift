import Foundation

/// An outing whose photos and checklist tell the same hours apart: a camera left on another time zone, or a checklist entered
/// with the wrong time. Which of the two is wrong is the person's to say; `suspect` is what a phone among the photos points to.
///
/// Only said when little else explains it. Photos are often taken before a list is begun or after it is ended, so a camera's
/// photos have to cover most of the list's length, some of them have to lie outside it, and exactly one shift by whole hours
/// (or, failing that, one of three hours or more by half hours) has to bring them all inside. (Three real outings, 5,138 photos: all
/// inside, covering 89, 94 and 99 % of their lists.) A bird noted in passing has no length to compare with.
public struct ClockMismatch: Equatable, Sendable {
    public enum Suspect: Sendable { case camera, checklist }
    /// Those off by as much, the one with the most photos first.
    public let cameras: [CameraTimes]
    /// What brings the photos to the checklist, in seconds.
    public let shift: Int
    public let checklist: String
    /// The checklist's, "11:46".
    public let start: String
    public let end: String
    public let suspect: Suspect?
    /// The phone it was told by, when that is not one of `cameras`, and how many photos it took.
    public let phone: CameraTimes?

    static let slack = 10 * 60, fewest = 5, cover = 0.7

    /// `outing`'s photos at the time they are shown with. Finished photos without an original here are not told apart from the
    /// checklist: their time may have been put right before they were exported. Those from a phone only count as its word.
    public static func find(in outing: Outing, originals: [OriginalPhoto], works: [OutingWork] = [], url: (OriginalPhoto) -> URL? = { _ in nil }) -> ClockMismatch? {
        guard outing.fromPhotos == nil, !originals.isEmpty, !outing.checklists.isEmpty, outing.checklists.allSatisfy({ $0.startTime != nil && ($0.durationMinutes ?? 0) >= 15 }),
              let midnight = CaptureClock.seconds(outing.date + "T00:00:00"), let from = outing.timeWindows.map(\.lowerBound).min(), let to = outing.timeWindows.map(\.upperBound).max() else { return nil }
        let list = (midnight + from * 60)...(midnight + to * 60)
        var times: [String: [Int]] = [:]
        for photo in originals { if let at = photo.capturedAt.flatMap(CaptureClock.seconds) { times[CameraTimes.key(photo.camera), default: []].append(at) } }
        let cameras = CameraTimes.of(originals, url: url)
        var groups: [[CameraTimes]] = [], shifts: [Int] = []
        for camera in cameras {
            guard let already = camera.shift, let shift = shift(of: (times[camera.id] ?? []).sorted(), to: list) else { continue }
            if let index = groups.indices.first(where: { shifts[$0] == shift && groups[$0][0].shift == already }) { groups[index].append(camera) } else { groups.append([camera]); shifts.append(shift) }
        }
        guard let index = groups.indices.max(by: { (groups[$0].reduce(0) { $0 + $1.count }, $1) < (groups[$1].reduce(0) { $0 + $1.count }, $0) }) else { return nil }
        let group = groups[index], ids = Set(group.map(\.id)), off = group.flatMap { times[$0.id] ?? [] }
        var suspect: Suspect? = group.contains { CameraIdentity.isPhone($0.model) } ? .checklist : nil, phone: CameraTimes?
        let byPhone = originals.filter { CameraIdentity.isPhone($0.camera ?? "") }, worksByPhone = works.filter { CameraIdentity.isPhone($0.camera ?? "") }
        if suspect == nil, let other = CameraTimes.of(byPhone, works: worksByPhone).first(where: { !ids.contains($0.id) }), let first = off.min(), let last = off.max() {
            let its = (byPhone.map { ($0.camera, $0.capturedAt) } + worksByPhone.map { ($0.camera, $0.capturedAt) }).compactMap { camera, time in CameraTimes.key(camera) == other.id ? time.flatMap(CaptureClock.seconds) : nil }
            // A phone sets itself. Where the list and the camera's photos overlap it agrees with both, and says nothing.
            let withList = its.allSatisfy(around(list).contains), withCamera = its.allSatisfy(around(first...last).contains)
            if withList != withCamera { suspect = withList ? .camera : .checklist; phone = other }
        }
        func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60 % 24, minutes % 60) }
        return ClockMismatch(cameras: group, shift: shifts[index], checklist: outing.id.checklist, start: clock(from), end: clock(to), suspect: suspect, phone: phone)
    }

    private static func around(_ range: ClosedRange<Int>) -> ClosedRange<Int> { (range.lowerBound - slack)...(range.upperBound + slack) }
    /// `times` in order.
    static func shift(of times: [Int], to list: ClosedRange<Int>) -> Int? {
        // One stray shot in fifty is let pass: the car park, the way home.
        let stray = times.count / 50, range = around(list)
        guard times.count >= fewest, Double(times[times.count - 1 - stray] - times[stray]) >= cover * Double(list.upperBound - list.lowerBound) else { return nil }
        func outside(_ shift: Int) -> Int { times.reduce(0) { $0 + (range.contains($1 + shift) ? 0 : 1) } }
        guard outside(0) * 10 >= times.count, outside(0) > stray else { return nil }
        func only(_ halves: some Sequence<Int>) -> (found: Bool, shift: Int?) {
            let fits = halves.map { $0 * 1800 }.filter { outside($0) <= stray }
            return (!fits.isEmpty, fits.count == 1 ? fits[0] : nil)
        }
        let whole = only(stride(from: -28, through: 28, by: 2).filter { $0 != 0 })
        return whole.found ? whole.shift : only(stride(from: -27, through: 27, by: 2).filter { abs($0) >= 6 }).shift
    }
}

/// Outings a member said to leave alone, by their checklist; kept in `library_metadata` with the library.
extension LibraryStore {
    private static func mismatchKey(_ person: UUID) -> String { "outing.clock.dismissed.v1." + person.uuidString }
    public func dismissedClockMismatches(personID: UUID) throws -> Set<String> { try keptSet(Self.mismatchKey(personID)) }
    public func setDismissedClockMismatches(_ checklists: Set<String>, personID: UUID) throws { try keepSet(checklists, Self.mismatchKey(personID)) }

    func keptSet(_ key: String) throws -> Set<String> {
        guard let row = try connection().query("SELECT value FROM library_metadata WHERE key=?", [.text(key)]).first else { return [] }
        return Set((try? JSONDecoder().decode([String].self, from: Data(row.string("value").utf8))) ?? [])
    }
    func keepSet(_ values: Set<String>, _ key: String) throws {
        let db = try connection()
        guard !values.isEmpty else { try db.execute("DELETE FROM library_metadata WHERE key=?", [.text(key)]); return }
        try db.execute("INSERT INTO library_metadata(key,value) VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [.text(key), .text(try ImportCanonical.json(values.sorted()))])
    }
}
