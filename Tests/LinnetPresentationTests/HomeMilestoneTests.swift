@testable import LinnetCore
import SwiftUI
import XCTest

final class HomeMilestoneTests: XCTestCase {
    func testMilestonesAreTenTwentyFiveFiftySeventyFiveHundredThenEveryFifty() {
        XCTAssertEqual((0..<9).map(LifeMilestones.value(at:)), [10, 25, 50, 75, 100, 150, 200, 250, 300])
        XCTAssertEqual(LifeMilestones.reached(9), [])
        XCTAssertEqual(LifeMilestones.reached(78), [10, 25, 50, 75])
        XCTAssertEqual(LifeMilestones.reached(100), [10, 25, 50, 75, 100])
        XCTAssertEqual(LifeMilestones.next(after: 0), 10)
        XCTAssertEqual(LifeMilestones.next(after: 78), 100)
        XCTAssertEqual(LifeMilestones.next(after: 100), 150)
        XCTAssertEqual(LifeMilestones.next(after: 299), 300)
    }

    /// The line under the cover's words fills in the photo's time, and stays where it is as it fades.
    @MainActor func testTheLineOfTheCoverFillsInThePhotosTime() throws {
        let line = HomeTurnLine.Line(frame: CGRect(origin: .zero, size: HomeTurnLine.size)); XCTAssertEqual(line.layer?.opacity, 0, "nothing runs yet")
        line.show(.init(began: CACurrentMediaTime(), lasts: HomeStrips.interval))
        let time = try XCTUnwrap(line.fill.animation(forKey: "time") as? CABasicAnimation)
        XCTAssertEqual(time.duration, 7); XCTAssertEqual(time.toValue as? CGFloat, HomeTurnLine.size.width); XCTAssertEqual(line.layer?.opacity, 1)
        line.show(nil); XCTAssertNil(line.fill.animation(forKey: "time")); XCTAssertEqual(line.layer?.opacity, 0)
        XCTAssertNil(line.hitTest(CGPoint(x: 10, y: 1)), "a click there is the cover's")
        // As long everywhere, and under no words does it stand out at the left.
        for language in [InterfaceLanguage.chinese, .english, .japanese] {
            InterfaceLanguage.use(language); defer { InterfaceLanguage.use(.chinese) }
            XCTAssertGreaterThan(NSHostingController(rootView: ReviewCoverLink()).sizeThatFits(in: CGSize(width: 400, height: 60)).width, HomeTurnLine.size.width, "\(language)")
        }
    }

    func testTheCoverSaysANumberOnce() {
        XCTAssertEqual(HomeNumbers.numbers(seen: 60, new: 60, outings: 20).map(\.0), [60, 20], "in the first year every species is new")
        XCTAssertEqual(HomeNumbers.numbers(seen: 531, new: 129, outings: 73).map(\.0), [531, 129, 73])
        // Fewer tiles where the names are long: always for English ones, in a narrow window for Japanese ones too.
        XCTAssertEqual([700, 872, 1079, 1080, 1500].map { HomeTiles.count(width: $0, names: .japanese) }, [4, 6, 6, 8, 8])
        XCTAssertEqual([700, 872, 1500].map { HomeTiles.count(width: $0, names: .english) }, [4, 6, 6]); XCTAssertEqual([700, 872, 1500].map { HomeTiles.count(width: $0, names: .chinese) }, [4, 8, 8])
        XCTAssertEqual(HomeNumbers.numbers(seen: 12, new: 0, outings: 1).map(\.0), [12, 0, 1], "a year begun with birds known already")
        XCTAssertEqual(HomeNumbers.numbers(seen: 0, new: 0, outings: 0).count, 0, "finished photos alone"); XCTAssertEqual(HomeNumbers.numbers(seen: 0, new: 0, outings: 3).map(\.0), [3])
    }

    /// The year came from the atlas alone, so before any species had its number the home page read 0 outings and
    /// 0 finished photos over a cover of that year's photos.
    func testTheYearIsTheLatestWithAnOutingAPhotoOrASpecies() {
        XCTAssertEqual(HomeYear.latest(outingDates: ["2026-11-19", "2025-05-01"], photoYears: [], speciesYears: []), "2026", "no species yet")
        XCTAssertEqual(HomeYear.latest(outingDates: [], photoYears: ["2024"], speciesYears: []), "2024")
        XCTAssertEqual(HomeYear.latest(outingDates: ["2025-12-30"], photoYears: ["2025"], speciesYears: ["2024", "2025"]), "2025",
                       "early in a new year it is still last year until something happens")
        XCTAssertNil(HomeYear.latest(outingDates: [], photoYears: [], speciesYears: []))
        XCTAssertEqual(HomeYear.latest(outingDates: ["2026-11-19"], photoYears: ["2031", "2026"], speciesYears: [], thisYear: 2026), "2026", "a camera's clock set wrong")
        XCTAssertNil(HomeYear.latest(outingDates: [], photoYears: ["2031"], speciesYears: [], thisYear: 2026))
    }

    /// With no originals folder nothing had been read, and the card said the outing was all done.
    func testTheNextStepIsDoneOnlyOnceTheOriginalsWereReadAndEverythingIsIdentified() {
        func state(source: Bool = true, reading: Bool = false, photos: Int = 0, open: Int = 0, outing: Bool = true) -> HomeNextStep {
            HomeNextStep.of(hasOuting: outing, hasOriginalsSource: source, reading: reading, photos: photos, open: open)
        }
        XCTAssertEqual(state(outing: false), .noOuting)
        XCTAssertEqual(state(source: false), .noOriginalsFolder, "not done: nothing could be read")
        XCTAssertTrue(state(source: false).pending)
        XCTAssertEqual(state(reading: true), .reading)
        XCTAssertEqual(state(), .noOriginals)
        XCTAssertFalse(state().pending)
        XCTAssertEqual(state(photos: 12, open: 3), .identify(photos: 3))
        XCTAssertEqual(state(photos: 12), .done, "picking and finished photos may be left out")
        // Finished photos are enough: nothing is said of originals that are not there, and one without a name waits like an original.
        func works(_ count: Int, open: Int, source: Bool = true, photos: Int = 0) -> HomeNextStep { HomeNextStep.of(hasOuting: true, hasOriginalsSource: source, reading: false, photos: photos, open: open, works: count) }
        XCTAssertEqual(works(9, open: 1), .identify(photos: 1)); XCTAssertEqual(works(9, open: 0, source: false), .done); XCTAssertEqual(works(2, open: 1, photos: 5), .identify(photos: 1))
    }

    /// With the disk of the originals away the card still said "尚有 252 张照片待鉴定", and led to a desk without a picture.
    func testWhatWaitsForAFolderThatIsNotThereSaysSo() {
        let away = MissingFolder(kinds: [.originals], path: "/Volumes/Birds/Originals", disk: "Birds"), moved = MissingFolder(kinds: [.originals], path: "/Users/example/Pictures/Originals", disk: nil)
        for state in [HomeNextStep.identify(photos: 252), .unfinished, .noOriginals] {
            XCTAssertEqual(state.waiting(for: away), .missingFolder(away)); XCTAssertEqual(state.waiting(for: nil), state, "as before once the folder is back")
        }
        for state in [HomeNextStep.done, .noOuting, .noOriginalsFolder, .reading] { XCTAssertEqual(state.waiting(for: away), state) }
        XCTAssertTrue(HomeNextStep.missingFolder(away).pending, "the disk is for the person to connect")
        // Finished photos alone can be identified without the originals, but not with their own folder on the same disk.
        let both = MissingFolder(kinds: [.originals, .works], path: away.path, disk: away.disk)
        XCTAssertEqual(HomeNextStep.identify(photos: 3).waiting(for: away, onlyWorks: true), .identify(photos: 3)); XCTAssertEqual(HomeNextStep.identify(photos: 3).waiting(for: both, onlyWorks: true), .missingFolder(both))
        XCTAssertEqual(HomeNextStep.noOriginals.waiting(for: away, onlyWorks: true), .missingFolder(away))
        XCTAssertEqual(HomeNextStep.words(away).full, away.title); XCTAssertEqual(HomeNextStep.words(moved).full, moved.title)
        XCTAssertEqual([HomeNextStep.words(away).short, HomeNextStep.words(moved).short], ["原片未连接", "找不到原片"])
    }

    /// An outing with folders chosen for it does not wait for the originals folder.
    func testTheOriginalsOfAnOutingAreInTheFoldersChosenForIt() {
        let root = URL(fileURLWithPath: "/Volumes/Birds/Originals", isDirectory: true), trip = OutingFolder(path: "/Users/example/Pictures/Trip", onlyOutingDate: false)
        XCTAssertEqual(HomeNextStep.folders(root: root, chosen: []).map(\.url.path), ["/Volumes/Birds/Originals"])
        XCTAssertEqual(HomeNextStep.folders(root: root, chosen: [trip]).map(\.url.path), ["/Users/example/Pictures/Trip"])
        XCTAssertTrue(HomeNextStep.folders(root: nil, chosen: []).isEmpty, "finished photos alone wait for no folder")
        XCTAssertTrue(MissingFolder.among(HomeNextStep.folders(root: root, chosen: [trip]), exists: { $0 == trip.path }).isEmpty)
        let works = URL(fileURLWithPath: "/Volumes/Birds/Works", isDirectory: true)
        XCTAssertEqual(MissingFolder.among(HomeNextStep.folders(root: root, chosen: [], works: works), exists: { _ in false }).map(\.kinds), [[.originals, .works]], "on one disk")
        XCTAssertFalse(MissingFolder.among(HomeNextStep.folders(root: root, chosen: [], works: works), exists: { $0 != works.path }).contains(where: \.holdsOriginals), "the works alone are not said")
    }
}

/// The cover's strips: which photos stand in it, in what order they open, and how wide they are on the way.
@MainActor final class HomeStripsTests: XCTestCase {
    private let person = UUID()
    private let made = RecordMetadata(createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0), revision: 1, originDeviceID: UUID(), deletedAt: nil)
    private func record<F: Codable & Equatable & Sendable>(_ fields: F) -> ArchiveRecord<F> { ArchiveRecord(id: UUID(), fields: fields, metadata: made) }
    private func photo(_ taken: String) -> Photo {
        var fields = PhotoFields(originalFilename: "a.jpg", storedFilename: "a.jpg", relativePath: "Photos/a.jpg", sha256: String(repeating: "a", count: 64)); fields.captureLocal = taken; fields.photographerPersonID = person
        return record(fields)
    }
    private func outing(_ date: String, _ start: String, _ list: String) -> Outing {
        let who = Person(id: person, displayName: "Hana Tori", photographerCode: "HT", isActive: true, metadata: made)
        return Outing(id: OutingKey(personID: person, date: date, place: "Reed Lake", checklist: list), person: who, placeName: "Reed Lake", latitude: 35, longitude: 139, regionCode: "JP-12",
                      checklists: [OutingChecklist(id: UUID(), submissionID: list, startTime: start, durationMinutes: 60, distanceKilometers: 1, isComplete: true)], species: [])
    }

    /// Only outings with a finished photo have a strip, each its best photo of a named species, earliest first.
    func testAnOutingWithAFinishedPhotoHasAStrip() {
        let days = (1...6).map { "2026-0\($0)-10" }, outings = days.map { outing($0, "08:00", "S" + $0) } + [outing("2026-07-10", "08:00", "S7")]
        let heron = record(TaxonFields(scientificName: "Ardea fictiva")), kite = record(TaxonFields(scientificName: "Milvus fictivus"))
        // Best first: the best of the first day is unnamed, its second a heron.
        let view = photo("2026-01-10T08:10:00"), best = photo("2026-01-10T08:20:00"), rest = days.dropFirst().reversed().map { photo($0 + "T08:30:00") }, more = photo("2026-03-10T08:40:00")
        let photos = [view, best] + rest + [more], names = Dictionary(uniqueKeysWithValues: ([best] + rest).map { ($0.id, heron) } + [(more.id, kite)])
        let strips = HomeStrips.made(photos: photos, names: names, outings: outings, links: [:])
        XCTAssertEqual(strips.map { String($0.taken.prefix(10)) }, days, "the seventh outing has no finished photo")
        XCTAssertEqual(strips.first?.photo.id, best.id); XCTAssertFalse(strips.contains { $0.photo.id == more.id })
        XCTAssertEqual(strips.map { $0.outing?.checklist }, days.map { "S" + $0 })
        XCTAssertEqual(HomeStrips.made(photos: [], names: [:], outings: outings, links: [:]), [], "the cover is then the map")
    }
    /// A beginner's cover: one outing, but other good photos of it have strips too, one of each species.
    func testWithFewOutingsOtherPhotosStandBesideThem() {
        let day = outing("2026-05-01", "08:00", "S1"), species = (0..<7).map { record(TaxonFields(scientificName: "Avis fictiva\($0)")) }
        let photos = (0..<8).map { photo("2026-05-01T08:\(10 + $0):00") }
        // The first two are of one species.
        let names = Dictionary(uniqueKeysWithValues: photos.enumerated().map { ($1.id, species[max(0, $0 - 1)]) })
        let strips = HomeStrips.made(photos: photos, names: names, outings: [day], links: [:])
        XCTAssertEqual(strips.map(\.photo.id), [0, 2, 3, 4, 5].map { photos[$0].id })
    }
    /// The latest first, then from the year's beginning on; other ones the next day.
    func testTheTurnsGoFromTheLatestAndThenFromLeftToRight() {
        let strips = (0..<20).map { i in HomeStrip(photo: photo("2026-01-01T08:00:00"), taxon: record(TaxonFields(scientificName: "Avis fictiva\(i)")), outing: nil, taken: String(format: "2026-01-%02d", i + 1), rank: (i * 7) % 20) }
        let one = HomeStrips.today(strips, day: 0, review: false), two = HomeStrips.today(strips, day: 1, review: false)
        XCTAssertEqual(one.first, 19); XCTAssertEqual(Array(one.dropFirst()), one.dropFirst().sorted()); XCTAssertEqual(Set(one).count, 5)
        XCTAssertEqual(two.first, 19); XCTAssertTrue(Set(one.dropFirst()).isDisjoint(with: two.dropFirst()))
        XCTAssertEqual(Set((0..<5).flatMap { HomeStrips.today(strips, day: $0, review: false) }).count, 20, "in five days all of them")
        var open = 19, seen = [19]; for _ in 0..<5 { open = HomeStrips.next(after: open, in: one, review: nil)!; seen.append(open) }
        XCTAssertEqual(seen, one + [19])
        // The year in review opens first and stands behind the last.
        let four = HomeStrips.today(strips, day: 0, review: true); XCTAssertEqual(four.count, 4); XCTAssertEqual(four, four.sorted())
        XCTAssertEqual(HomeStrips.next(after: 20, in: four, review: 20), four[0]); XCTAssertEqual(HomeStrips.next(after: four[3], in: four, review: 20), 20)
        XCTAssertNil(HomeStrips.next(after: 0, in: [0], review: nil), "a single photo stays")
        XCTAssertGreaterThan(HomeStrips.next(after: 1, in: one, review: nil)!, 1, "from one that was opened by hand it goes on to the right")
    }
    func testTheStripsFillTheCoverAtEveryMoment() {
        let size = CGSize(width: 1164, height: 425)
        for (count, review) in [(1, false), (1, true), (2, false), (5, true), (59, false), (59, true), (320, false)] {
            let layout = HomeStripLayout(size: size, ratios: (0..<count).map { $0 % 3 == 1 ? 0.67 : 1.5 }, hasReview: review), n = layout.count
            for (a, b) in [(0, n - 1), (n - 1, 0), (n / 2, 0)] { for e in stride(from: 0.0, through: 1, by: 0.1) {
                let motion = HomeStripMotion(from: layout.only(a), to: b, began: 0, kind: .turn)
                for at in [nil, 0, n / 2] as [Int?] {
                    let spans = layout.spans(open: motion.open(e), point: (0..<n).map { $0 == at && $0 != b ? 1.0 : 0 }, main: b)
                    XCTAssertEqual(spans.last!.end, size.width, accuracy: 0.01, "\(count) \(review) \(a)→\(b) \(e)"); XCTAssertTrue(spans.allSatisfy { $0.width >= 0 })
                }
            } }
        }
        let many = HomeStripLayout(size: size, ratios: Array(repeating: 1.5, count: 59) + [0.67], hasReview: false)
        XCTAssertEqual(many.open(0), 638, "a photo shows whole: as wide as it is at this height"); XCTAssertEqual(many.open(59), 285, "an upright one too")
        XCTAssertEqual(many.gap, 1); XCTAssertEqual(HomeStripLayout(size: size, ratios: Array(repeating: 1.5, count: 400), hasReview: false).gap, 0)
        XCTAssertFalse(many.showsClosed); XCTAssertTrue(HomeStripLayout(size: size, ratios: Array(repeating: 1.5, count: 5), hasReview: true).showsClosed)
    }
    /// With any number of strips, whichever is open, and the pointer going over the cover both ways: the strip that answers is the one under the
    /// pointer, and no other closed one is as wide. (With five of them the one beside it had grown more than the one pointed at.)
    func testTheStripUnderThePointerAnswersAndIsTheWidest() {
        for size in [CGSize(width: 872, height: 300), CGSize(width: 1164, height: 425), CGSize(width: 1600, height: 640)] { for count in [2, 3, 4, 5, 6, 7, 9, 12, 16, 20, 30, 59, 150] { for review in [false, true] {
            let layout = HomeStripLayout(size: size, ratios: (0..<count).map { $0 % 4 == 2 ? 0.67 : 1.5 }, hasReview: review), n = layout.count
            for main in Set([0, 1, n / 2, n - 2, n - 1]) {
                let open = layout.only(main), rest = layout.spans(open: open)
                for path in [Array(stride(from: 1.0, to: size.width - 1, by: 3)), stride(from: 1.0, to: size.width - 1, by: 3).reversed()] {
                    var now: Int?
                    for x in path {
                        now = layout.strip(at: x, open: open, main: main, now: now); let i = now!
                        let seen = layout.spans(open: open, point: i == main ? layout.only(n) : layout.only(i), main: main), what = "\(size.width) \(count) \(review) open \(main) at \(x) → \(i)"
                        XCTAssertTrue(seen[i].x - layout.gap - 0.01 <= x && x <= seen[i].end + layout.gap + 0.01, what)
                        guard i != main else { continue }
                        XCTAssertGreaterThan(seen[i].width, rest[i].width + 1, what)
                        if i < count { for j in 0..<count where j != i && j != main { XCTAssertLessThan(seen[j].width, seen[i].width, what) } }
                        XCTAssertGreaterThan(seen[main].width, rest[main].width * 0.74, what)
                    }
                }
            }
        } } }
    }
    func testAStripOpensFromWhereItIs() {
        let layout = HomeStripLayout(size: CGSize(width: 1000, height: 400), ratios: [1.5, 1.5, 1.5], hasReview: false)
        let first = HomeStripMotion.at(0, of: 3).turned(to: 1, at: 10, kind: .turn), half = first.part(at: 10.5)
        let other = first.turned(to: 2, at: 10.5, kind: .asked)
        XCTAssertEqual(other.open(other.part(at: 10.5)), first.open(half)); XCTAssertEqual(other.open(1), [0, 0, 1]); XCTAssertEqual(other.from.reduce(0, +), 1, accuracy: 0.0001)
        XCTAssertEqual(layout.spans(open: other.open(0)).map(\.x), layout.spans(open: first.open(half)).map(\.x))
        XCTAssertTrue(first.isOver(at: 11.2)); XCTAssertEqual(HomeStripMotion.at(0, of: 3).turned(to: 1, at: 5, kind: .still).part(at: 5), 1, "with less motion it is there at once")
    }
}
