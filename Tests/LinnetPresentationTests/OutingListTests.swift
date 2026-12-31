@testable import LinnetCore
import XCTest

/// What 出行's left column and the left rail's list say where there is little room, or nothing to say it of.
@MainActor final class OutingListTests: XCTestCase {
    private let person: Person = {
        let now = Date()
        return Person(id: UUID(), displayName: "Hana Tori", photographerCode: "HT", isActive: true, metadata: RecordMetadata(createdAt: now, updatedAt: now, revision: 1, originDeviceID: UUID(), deletedAt: nil))
    }()
    private func outing(_ date: String, region: String? = nil) -> Outing {
        Outing(id: OutingKey(personID: person.id, date: date, place: "park"), person: person, placeName: "park", latitude: nil, longitude: nil, regionCode: region, checklists: [], species: [])
    }

    /// After an outing is identified the desk goes on with the nearest earlier one that is not, and with none earlier the newest.
    func testIdentifyingGoesOnWithTheNextOutingThatWaits() {
        let outings = ["2026-10-05", "2026-10-04", "2026-10-03", "2026-10-02", "2026-10-01"].map { outing($0) }
        func next(_ open: Int, _ left: [Int]) -> String? { OutingsModel.unfinished(after: outings[open].id, in: outings, unfinished: Set(left.map { outings[$0].id }))?.date }
        XCTAssertEqual(next(1, [0, 3, 4]), "2026-10-02"); XCTAssertEqual(next(3, [0, 2]), "2026-10-05", "none earlier: the newest")
        XCTAssertNil(next(2, [2]), "itself is no other"); XCTAssertNil(next(0, []))
    }

    /// The photos go first, whole; the bird looked for and what eBird lacks stand in every wording, and no number is ever cut.
    func testARowGivesUpWholePartsBeforeWhatWasAskedFor() {
        func wordings(start: String? = nil, lists: String? = nil, asked: [String]) -> [String] {
            OutingRowLine.wordings(start: start, lists: lists, species: "24 species", photos: "430 originals", asked: asked, more: "…").map { $0.joined(separator: " · ") }
        }
        XCTAssertEqual(OutingRowLine.wordings(start: "11:57", lists: nil, species: "15 species", photos: "16 finished photos", briefPhotos: "16 finished", asked: [], more: "…").map { $0.joined(separator: " · ") },
                       ["11:57 · 15 species · 16 finished photos", "11:57 · 15 species · 16 finished", "11:57 · 15 species", "15 species"], "their number is said in fewer words before it is left out")
        XCTAssertEqual(wordings(asked: ["Common Kingfisher"]), ["24 species · 430 originals · Common Kingfisher", "24 species · Common Kingfisher", "Common Kingfisher"])
        XCTAssertEqual(wordings(start: "08:46", lists: "3 checklists", asked: ["1 missing"]),
                       ["08:46 · 3 checklists · 24 species · 430 originals · 1 missing", "08:46 · 3 checklists · 24 species · 1 missing", "08:46 · 24 species · 1 missing", "24 species · 1 missing", "1 missing"])
        XCTAssertEqual(wordings(lists: "3 checklists", asked: ["Gray Heron", "Purple Heron", "Great Egret"]).dropFirst(2),
                       ["24 species · Gray Heron · Purple Heron · Great Egret", "24 species · Gray Heron · Purple Heron · …", "24 species · Gray Heron · …", "Gray Heron · …"], "as many as there is room for, the first in any case")
        XCTAssertEqual(wordings(start: "08:46", asked: []), ["08:46 · 24 species · 430 originals", "08:46 · 24 species", "24 species"]); XCTAssertEqual(wordings(asked: []), ["24 species · 430 originals", "24 species"])
    }

    /// 月历 turned to a month by hand goes to where the results are, stays where it has some, and waits while there are none at all.
    func testTheCalendarGoesToAMonthWithResults() {
        let found = [outing("2026-11-19"), outing("2026-11-02")]
        XCTAssertNil(OutingCalendar.month("2026-03", holding: found), "the month of the outing opened for the search")
        XCTAssertEqual(OutingCalendar.month("2026-11", holding: found), "2026-11"); XCTAssertEqual(OutingCalendar.month("2026-03", holding: []), "2026-03"); XCTAssertNil(OutingCalendar.month(nil, holding: found))
    }

    /// The photos an outing's processing is through with are counted of all of them, whatever it is doing.
    func testProcessingIsCountedOfTheWholeOuting() {
        // 430 photos, 178 read before: this run reads the other 252.
        XCTAssertEqual(OutingProgress.processed(total: 430, unread: 252, unrated: 0, run: (done: 1, of: 252)), 179); XCTAssertEqual(OutingProgress.processed(total: 430, unread: 245, unrated: 90, run: nil), 185, "paused")
        // Read, 222 of them wait for their stars.
        XCTAssertEqual(OutingProgress.processed(total: 430, unread: 0, unrated: 222, run: (done: 70, of: 222)), 278); XCTAssertEqual(OutingProgress.processed(total: 430, unread: 0, unrated: 152, run: nil), 278, "paused")
        XCTAssertEqual(OutingProgress.processed(total: 430, unread: 0, unrated: 0, run: nil), 430)
    }

    func testAFinishedTaskSaysWhereItWasAndKeepsTheWordsOfItsButton() {
        let item = BackgroundActivityItem(id: "outing", title: "识别与自动评星", detail: "正在识别 · 2026年12月11日 · 青空市--月見湿地公園", short: ("正在识别 · 2026年12月11日 · 月見湿地公園", "青空市--月見湿地公園"),
                                          done: 179, total: 430, unit: "张", stage: true, action: ("暂停处理", "", .plain, nil, {}), open: {})
        let done = item.finishing
        XCTAssertEqual(done.detail, "2026年12月11日 · 青空市--月見湿地公園"); XCTAssertEqual(done.short?.detail, "2026年12月11日 · 月見湿地公園"); XCTAssertEqual(done.short?.place, "青空市--月見湿地公園")
        XCTAssertEqual(done.done, 430); XCTAssertEqual(done.total, 430); XCTAssertNil(done.action); XCTAssertNotNil(done.open); XCTAssertEqual(done.openTitle, "打开出行")
        // The copy of photos into their folders leads to 添加, which shows it.
        let status = PhotoCopyStatus.shared, model = AppModel(); status.run = .init(progress: OriginalsCopyProgress(done: 3, total: 12, bytesDone: 30, bytesTotal: 120, current: "A.NEF")); defer { status.run = nil }
        let copy = BackgroundActivityTracker.current(model: model, outings: model.outingsModel).first { $0.id == "photo-copy" }
        XCTAssertEqual(copy?.openTitle, "查看"); XCTAssertNotNil(copy?.open); XCTAssertEqual(copy?.finishing.openTitle, "查看")
    }
}
