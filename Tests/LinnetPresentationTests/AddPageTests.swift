@testable import LinnetCore
import SwiftUI
import XCTest

/// What 添加 says of photos and checklists on their way in.
final class AddPageTests: XCTestCase {
    private let person = Person(id: UUID(uuidString: "10000000-0000-4000-8000-000000000001")!, displayName: "TEST", photographerCode: "T", isActive: true,
                                metadata: RecordMetadata(createdAt: .distantPast, updatedAt: .distantPast, revision: 1, originDeviceID: UUID(), deletedAt: nil))
    private func outing(_ place: String, _ date: String) -> Outing {
        Outing(id: OutingKey(personID: person.id, date: date, place: place, checklist: "S" + place), person: person, placeName: place, latitude: nil, longitude: nil, regionCode: nil,
               checklists: [OutingChecklist(id: UUID(), submissionID: "S" + place, startTime: "08:00", durationMinutes: 60, distanceKilometers: nil)], species: [])
    }
    private func day(_ date: String?, _ count: Int, placed: [AddedDay.Placed] = [], outings: [OutingKey] = [], away: Int = 0, future: Bool = false, off: Bool = false) -> AddedDay {
        AddedDay(date: date, files: (0..<count).map { URL(fileURLWithPath: "/card/\($0).NEF") }, works: 0, start: nil, end: nil, placed: placed, outings: outings, away: away, isFuture: future, clockIsOff: off)
    }

    @MainActor func testADaysCardSaysWhatBecomesOfItsPhotos() {
        let park = outing("公园", "2026-12-11"), pier = outing("码头", "2026-12-11"), known = [park.id: park, pier.id: pier]
        func said(_ day: AddedDay, _ choice: AddedDay.Choice? = nil) -> [String] {
            AddDayCard.fates(day, choice ?? day.preset, known) { $0.placeName }.map { ($0.settled ? "✓" : "?") + ($0.changes ? "…" : "") + $0.text }
        }
        XCTAssertEqual(said(day("2026-12-11", 4, placed: [.init(outing: park.id, count: 4)], outings: [park.id])), ["✓归入当天的 eBird 清单"])
        XCTAssertEqual(said(day("2026-12-11", 4, placed: [.init(outing: park.id, count: 3), .init(outing: pier.id, count: 1)], outings: [park.id, pier.id])), ["✓按拍摄时间归入当天的 2 次出行"])
        let bare = day("2026-11-27", 4)
        XCTAssertEqual(said(bare), ["✓…当天没有清单，创建一次新出行"]); XCTAssertEqual(said(bare, .later), ["?…暂不归入，稍后确认"]); XCTAssertEqual(said(bare, .outing(park.id)), ["✓…归入 公园"])
        let mixed = day("2026-12-11", 4, placed: [.init(outing: park.id, count: 3)], outings: [park.id, pier.id])
        XCTAssertEqual(said(mixed), ["✓归入当天的 eBird 清单", "?…其中 1 张无法确定属于哪一次出行，稍后确认"]); XCTAssertEqual(said(mixed, .outing(pier.id)).last, "✓…其中 1 张归入 码头")
        let away = day("2026-12-11", 2, outings: [park.id], away: 2)
        XCTAssertEqual(said(away), ["?…离当天的出行较远，稍后确认"]); XCTAssertEqual(said(away, .create), ["✓…离当天的出行较远，单独创建一次出行"])
        XCTAssertEqual(said(day(nil, 2)), ["?…照片中没有拍摄时间，稍后确认"]); XCTAssertEqual(said(day("2031-01-01", 2, future: true, off: true)), ["?相机日期晚于今天，请先修正相机时间"], "nothing to choose until the clock is right")
        XCTAssertEqual(said(day("2031-01-01", 2, future: true)), ["?…相机日期晚于今天，稍后确认"], "the camera's other photos are right: its clock is left alone")
    }

    func testOnlyWhatWaitsForThePersonIsAsked() {
        func photos(_ count: Int, _ day: String?) -> [OriginalsSorter.Sorted] {
            (0..<count).map { .init(photo: OriginalPhoto(path: "\(day ?? "x")/\($0).NEF", fileSize: 1, modified: 1, capturedAt: day.map { $0 + "T09:00:00" }), placement: day == nil ? .noDate : .noOuting, byHand: false, isPlacedByHand: false) }
        }
        func unplaced(_ photos: [OriginalsSorter.Sorted]) -> UnplacedPhotos { UnplacedPhotos(photos, outings: [], today: "2026-12-31") }
        XCTAssertEqual(AddQuestion.all(counts: [:], unplaced: UnplacedPhotos(), missing: 0), [])
        let some = AddQuestion.all(counts: [.pendingMappings: 1, .unidentifiedPhotos: 12, .unlinkedObservations: 57], unplaced: unplaced(photos(40, "2026-11-27") + photos(2, nil)), missing: 0)
        XCTAssertEqual(some.map(\.title), ["42 张照片未归入出行", "1 个清单名称待对照"], "finished photos are identified in their outing"); XCTAssertEqual(some.map(\.section), [.unplacedPhotos, .mappings])
        XCTAssertEqual(some[0].detail, "2026年11月27日 · 当天没有出行 · 共 2 组"); XCTAssertEqual(some.map(\.asks), [2, 1])
        XCTAssertEqual(AddQuestion.all(counts: [:], unplaced: unplaced(photos(2, nil)), missing: 3).map(\.detail), ["无拍摄时间", "成片文件夹中找不到文件"])
    }

    /// The likeliest answer stands first and is the only one that leads; where nothing speaks for one, none does.
    func testTheLikeliestAnswerStandsFirst() throws {
        func group(_ day: String?, _ placement: OriginalPlacement) throws -> UnplacedPhotos.Group {
            let photo = OriginalPhoto(path: "x/1.NEF", fileSize: 1, modified: 1, capturedAt: day.map { $0 + "T09:00:00" })
            return try XCTUnwrap(UnplacedPhotos([.init(photo: photo, placement: placement, byHand: false, isPlacedByHand: false)], outings: [], today: "2026-12-31").groups.first)
        }
        let park = outing("公园", "2026-12-11"), pier = outing("码头", "2026-12-11"), before = outing("海边", "2026-11-26"), all = [park, pier, before]
        func said(_ group: UnplacedPhotos.Group, near: NearbyPlace? = nil, likely: OutingKey? = nil, outings: [Outing]? = nil) -> [String] { AddAnswer.of(group, outings: outings ?? all, near: near, likely: likely).map { ($0.isBest ? "✓" : "") + $0.title } }
        XCTAssertEqual(said(try group("2026-11-27", .noOuting)), ["✓创建一次新出行", "海边", "归入其他出行…", "修正拍摄时间…"], "the day before's is near")
        XCTAssertEqual(said(try group("2026-11-20", .noOuting), outings: []), ["✓创建一次新出行", "修正拍摄时间…"], "nowhere else to put them")
        XCTAssertEqual(said(try group("2026-12-11", .undecided([park.id, pier.id]))), ["公园", "码头", "单独创建一次出行", "归入其他出行…", "修正拍摄时间…"])
        XCTAssertEqual(said(try group(nil, .noDate)), ["✓选择拍摄日期…", "归入其他出行…"]); XCTAssertEqual(said(try group(nil, .noDate), likely: park.id), ["✓公园", "选择拍摄日期…", "归入其他出行…"])
        XCTAssertEqual(said(try group("2031-01-01", .noOuting)), ["✓选择拍摄日期…", "归入其他出行…"])
        XCTAssertEqual(AddAnswer.of(try group("2026-12-11", .undecided([park.id])), outings: all, near: nil, likely: nil)[0].detail, "08:00–09:00")
        // A name: what the table says of it, or the search where it says nothing.
        let name = TaxonSourceMapping(id: UUID(), fields: TaxonMappingFields(source: .ebird, originalScientificName: "Larus vegae"), metadata: person.metadata)
        let gull = BirdSpeciesLabel(index: 1, ebirdCode: "g", scientificName: "Larus smithsonianus", englishName: "Gull", category: "species")
        func names(_ candidates: [String]) -> [String] { AddAnswer.of(name, check: NameCheck(automatic: false, reason: nil, candidates: candidates, existingTaxonID: nil), taxa: [], labels: [gull]) { $0.scientificName }.map { ($0.isBest ? "✓" : "") + $0.title } }
        XCTAssertEqual(names(["Larus smithsonianus"]), ["✓Larus smithsonianus", "其他鸟种…"]); XCTAssertEqual(names([]), ["✓搜索鸟种…"])
        // The list of names offers the same, species the library has not got among them.
        let listed = AddAnswer.suggestions(name, check: NameCheck(automatic: false, reason: nil, candidates: ["larus smithsonianus"], existingTaxonID: nil), taxa: [], labels: [gull])
        XCTAssertEqual(listed, [.init(choice: .label(gull), why: "eBird 分类表的建议")]); XCTAssertEqual(AddAnswer.suggestions(name, check: nil, taxa: [], labels: [gull]), [])
    }

    /// What a time of adding brought is told in outings and photos, and one that changed nothing says so quietly.
    func testARecordIsToldInOutingsAndPhotos() {
        func list(_ place: String, _ day: String, new: Bool = true) -> ImportedChecklist { ImportedChecklist(id: UUID(), date: day, place: place, isNew: new) }
        func csv(_ checklists: [ImportedChecklist], _ outcome: OrganizeImportEntry.Outcome = .done, withdrew: Bool = false) -> AddRecordWords {
            var entry = OrganizeImportEntry(id: UUID(), kind: .csv, day: "2026-12-16"); entry.outcome = outcome; entry.withdrew = withdrew
            return AddRecordWords(entry, checklists: checklists, record: nil, outings: [])
        }
        XCTAssertEqual(csv([list("公园", "2026-12-11")]).title, "1 次新出行"); XCTAssertEqual(csv([list("公园", "2026-12-11"), list("码头", "2026-12-10"), list("公园", "2026-12-09")]).detail, "公园、码头")
        XCTAssertEqual(csv((1...4).map { list("公园", "2026-12-0\($0)") }).detail, "2026年12月1日 – 2026年12月4日")
        XCTAssertEqual(csv([list("公园", "2026-12-11", new: false)]).title, "1 次出行有变更"); XCTAssertFalse(csv([list("公园", "2026-12-11")]).isQuiet)
        XCTAssertEqual(csv([]).title, "没有变化"); XCTAssertTrue(csv([]).isQuiet); XCTAssertEqual(csv([], withdrew: true).title, "有记录作废"); XCTAssertFalse(csv([], withdrew: true).isQuiet)
        // Given up or broken off, it brought nothing, and must not read as if all had been there already.
        XCTAssertEqual([csv([], .cancelled), csv([], .failed)].map { $0.title + "/" + $0.detail }, ["已取消/未导入任何记录", "导入失败/未导入任何记录"]); XCTAssertEqual(["completed", "cancelled", "failed", "running"].map(OrganizeImportEntry.Outcome.init), [.done, .cancelled, .failed, .failed])
        XCTAssertEqual(AddChecklistRecord.reason("SQLite (13): database or disk is full"), "写入资料库时出错，请重新导入。"); XCTAssertEqual(AddChecklistRecord.reason("磁盘空间不足，请腾出空间后重新导入。"), "磁盘空间不足，请腾出空间后重新导入。")
        let park = outing("公园", "2026-11-30")
        XCTAssertEqual(AddRecordWords.days(["2026-11-30/a.NEF", "2026-11-30/b.NEF"], [park]), "2026年11月30日 · 公园")
        XCTAssertEqual(AddRecordWords.days(["2026-11-30/a.NEF", "2026-11-28/b.NEF"], [park]), "2026年11月30日 等 2 天"); XCTAssertEqual(AddRecordWords.days(["旧/a.NEF"], [park]), "")
        // Photos without a time lie under some other day; they are of none, as when they were checked.
        XCTAssertEqual(AddRecordWords.days(["2026-11-30/a.NEF", "2026-12-30/b.NEF"], [park], undated: ["2026-12-30/b.NEF"]), "2026年11月30日 · 公园"); XCTAssertEqual(AddRecordWords.days(["2026-12-30/b.NEF"], [park], undated: ["2026-12-30/b.NEF"]), "无拍摄时间")
    }

    /// The desk is opened right after photos were added, while they are still being identified: what is found later is put into
    /// the groups that wait for it, and nothing else moves.
    func testAnOpenDeskTakesTheCandidatesFoundLater() {
        func shot(_ name: String) -> OriginalPhoto { OriginalPhoto(path: name, fileSize: 1, modified: 1, capturedAt: nil) }
        func group(_ photos: [OriginalPhoto], _ found: String? = nil, cover: Int = 0) -> OriginalGroup {
            let bird = found.map { BirdCandidate(label: BirdSpeciesLabel(index: 7, ebirdCode: "test", scientificName: $0, englishName: $0, category: "species"), score: 0.9, recordedOnOuting: true, regionWeight: 1) }
            return OriginalGroup(photos: photos, cover: photos[cover], coverRegion: found == nil ? nil : CGRect(x: 1, y: 2, width: 3, height: 4), candidates: bird.map { [$0] } ?? [], decision: nil)
        }
        let a = shot("a"), b = shot("b"), c = shot("c"), d = shot("d"), waiting = [group([a, b]), group([c], "Corvus corone"), group([d])]
        func review(_ undecided: [OriginalGroup]) -> OutingReview { OutingReview(rows: [], undecided: undecided, notBirds: [], pending: 0, workIDs: [], loneWorks: [], identifications: [:], decidedPhotoCount: 0) }
        XCTAssertNil(OutingsModel.identified(waiting, by: review(waiting)), "nothing found yet")
        let after = OutingsModel.identified(waiting, by: review([group([a, b], "Larus canus", cover: 1), group([c], "Pica serica"), group([d])]))
        XCTAssertEqual(after?.map { $0.candidates.first?.label.scientificName }, ["Larus canus", "Corvus corone", nil], "one that had its candidates keeps them")
        XCTAssertEqual(after?[0].cover, b); XCTAssertNotNil(after?[0].coverRegion); XCTAssertEqual(after?.map(\.id), waiting.map(\.id))
    }

    /// Bursts put together for picking, and those decided before, come without candidates. They take what their photos were read as, so
    /// that a number key works on them too; where a person pointed at the bird, that reading alone.
    func testBurstsForPickingAndDecidedOnesHaveTheirCandidates() {
        let labels = ["egret", "robin"].enumerated().map { BirdSpeciesLabel(index: $0.offset, ebirdCode: $0.element, scientificName: "Avis " + $0.element, englishName: $0.element, category: "species") }
        let photos = (0..<3).map { OriginalPhoto(path: "A/\($0).NEF", fileSize: 1, modified: 1, capturedAt: "2026-11-19T13:0\($0):00") }
        func reading(_ values: [(Int, Float)]) -> BirdPhotoReading {
            BirdPhotoReading(imageSize: CGSize(width: 100, height: 100), areas: [BirdAreaReading(region: CGRect(x: 0, y: 0, width: 50, height: 50), evidence: BirdSubjectEvidence(birdConfidence: 0.9), scores: values.map { BirdScore(index: $0.0, value: $0.1) })])
        }
        let robin = OriginalDecision(taxonID: UUID(), taxon: TaxonFields(scientificName: "Avis robin"), ebirdCode: "robin", batchID: UUID(), decidedAt: "")
        let review = OutingReview.build(species: [], photos: photos, readings: [photos[0].id: reading([(0, 0.6), (1, 0.3)]), photos[1].id: reading([(1, 0.9), (0, 0.05)])], labels: labels, decisions: [OriginalIdentity(photos[1])!: [robin]])
        func names(_ groups: [OriginalGroup]?) -> [[String]]? { groups?.map { $0.candidates.map(\.label.ebirdCode) } }
        func group(_ shown: [OriginalPhoto], decision: OriginalDecision? = nil, leftOut: [OriginalPhoto] = []) -> OriginalGroup { OriginalGroup(photos: shown, cover: shown[0], coverRegion: nil, candidates: [], decision: decision, leftOut: leftOut) }
        let picking = OutingsModel.identified([group([photos[0]], leftOut: [photos[2]]), group([photos[1]]), group([photos[2]])], by: review)
        XCTAssertEqual(names(picking), [["egret", "robin"], ["robin", "egret"], []]); XCTAssertEqual(picking?[0].leftOut, [photos[2]])
        let decided = review.rows.flatMap(\.groups).filter { $0.decision != nil }, again = OutingsModel.identified(decided, by: review)
        XCTAssertEqual(names(decided), [[]]); XCTAssertEqual(names(again), [["robin", "egret"]]); XCTAssertEqual(again?.first?.decision, robin)
        let both = [group([photos[0], photos[1]], decision: robin)]
        XCTAssertEqual(names(OutingsModel.identified(both, by: review)), [["robin", "egret"]]); XCTAssertEqual(names(OutingsModel.identified(both, by: review, pointed: [photos[0].id])), [["egret", "robin"]])
        XCTAssertEqual(names(OutingsModel.identified([group([photos[0], photos[1]])], by: review)), [["robin", "egret"]], "one of it was left out when the other was confirmed: a key confirms both")
        XCTAssertNil(OutingsModel.identified([group([photos[2]])], by: review))
    }

    /// The desk's last page says what was done, and nothing of what was not: whoever only gives stars picked no photo.
    func testTheDesksLastPageCountsWhatWasDone() {
        XCTAssertEqual(IdentificationDesk.picked((looked: 40, total: 40, picked: 8)), "留用 8 张 · 共 40 组"); XCTAssertEqual(IdentificationDesk.picked((looked: 28, total: 40, picked: 8)), "留用 8 张 · 12 组未标记")
        XCTAssertEqual(IdentificationDesk.picked((looked: 40, total: 40, picked: 0)), "共 40 组"); XCTAssertEqual(IdentificationDesk.picked((looked: 0, total: 3, picked: 0)), "3 组未标记")
        let photos = (0..<4).map { OriginalPhoto(path: "A/\($0).NEF", fileSize: 1, modified: 1, capturedAt: "2026-11-19T13:0\($0):00") }
        func review(birds: Int) -> OutingReview {
            let robin = UUID(), decisions = photos.enumerated().map { index, photo in (OriginalIdentity(photo)!, [index < birds ? OriginalDecision(taxonID: robin, taxon: TaxonFields(scientificName: "Avis robin"), ebirdCode: "robin", batchID: UUID(), decidedAt: "") : OriginalDecision(taxonID: nil, taxon: nil, ebirdCode: nil, batchID: UUID(), decidedAt: "")]) }
            return OutingReview.build(species: [], photos: photos, readings: [:], labels: [], decisions: Dictionary(uniqueKeysWithValues: decisions))
        }
        XCTAssertEqual(IdentificationDesk.confirmed(review(birds: 4)), "已确认 1 种 · 4 张"); XCTAssertEqual(IdentificationDesk.confirmed(review(birds: 1)), "已确认 1 种 · 1 张 · 另 3 张非鸟类"); XCTAssertEqual(IdentificationDesk.confirmed(review(birds: 0)), "已确认 4 张：非鸟类")
    }

    /// Whatever stands on the page ends and begins on the lines of its four columns.
    @MainActor func testThePageStandsOnFourColumns() {
        for width in [880, 864] as [CGFloat] {
            let half = AddMetrics.width(2, of: width), one = AddMetrics.width(1, of: width)
            XCTAssertEqual(half * 2 + AddMetrics.gutter, width, "two cards"); XCTAssertEqual(one * 4 + AddMetrics.gutter * 3, width, "four of the latest")
            XCTAssertEqual(one * 2 + AddMetrics.gutter, half, "the second of the latest ends where the first card does")
        }
    }

    func testAPhotoThatCameInLeadsToItsOuting() {
        let park = outing("TEST Park", "2026-10-19"), root = URL(fileURLWithPath: "/originals", isDirectory: true)
        func original(_ name: String, _ time: String) -> OriginalPhoto { OriginalPhoto(path: "2026-10-19/" + name, fileSize: 1, modified: 0, capturedAt: "2026-10-19T" + time) }
        let work = OutingWork(photoID: UUID(), stem: "DSC_3", capturedAt: "2026-10-19T09:10:00")
        let found = AddedWhereabouts.of([(original("DSC_1.NEF", "08:10:00"), park.id), (original("DSC_9.NEF", "20:10:00"), nil)], works: [(work, park.id)], in: [park], root: root)
        XCTAssertEqual(found.pictures, [.file(root.appendingPathComponent("2026-10-19/DSC_1.NEF")), .work(work.photoID), .file(root.appendingPathComponent("2026-10-19/DSC_9.NEF"))])
        XCTAssertEqual(found.pictures.map { found.homes[$0] }, [park.id, park.id, nil], "one that went to no outing leads nowhere")
        XCTAssertEqual(found.stops.map(\.id), [park.id], "where the button beside its day leads")
    }

    func testFiveOfADaysPhotosSpanTheDay() {
        let files = (0..<430).map { URL(fileURLWithPath: "/card/\($0).NEF") }
        XCTAssertEqual(AddMosaic.picks(files).map(\.lastPathComponent), ["0.NEF", "107.NEF", "214.NEF", "321.NEF", "429.NEF"]); XCTAssertEqual(AddMosaic.picks(Array(files.prefix(3))).count, 3)
    }

    /// A file on 添加: read, compared, told in outings; imported, it says what came and what is next, and the page goes back to its two ways in.
    @MainActor func testAChecklistFileIsToldInOutings() async throws {
        let base = TestFolder.url.appendingPathComponent("Atlas-AddList-" + UUID().uuidString); try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let app = AppModel(); await app.activateWithFamily(base.appendingPathComponent("Library"))
        let head = "Submission ID,Common Name,Scientific Name,Count,State/Province,Location ID,Location,Latitude,Longitude,Date,Time,Protocol,Duration (Min),All Obs Reported\n"
        func file(_ name: String, _ rows: [String]) throws -> URL { let url = base.appendingPathComponent(name); try Data((head + rows.joined(separator: "\n") + "\n").utf8).write(to: url); return url }
        let first = ["S900001,Kingfisher,Alcedo atthis,1,JP-13,L900001,TEST Park,35.1,139.1,2026-10-18,09:10 AM,eBird - Traveling Count,60,1", "S900001,Mallard,Anas platyrhynchos,12,JP-13,L900001,TEST Park,35.1,139.1,2026-10-18,09:10 AM,eBird - Traveling Count,60,1"]
        let second = "S900002,Osprey,Pandion haliaetus,2,JP-13,L900002,TEST Pier,35.2,139.2,2026-10-20,08:10 AM,eBird - Traveling Count,60,0"
        func compared(_ url: URL) async throws -> [CSVChecklistChange] {
            await app.prepareObservationCSV(url); app.adoptCSVMember(); await app.updateCSVPreview()
            return CSVChecklistChange.of(try XCTUnwrap(app.csvFile), plan: try XCTUnwrap(app.csvPlan))
        }
        var changes = try await compared(file("one.csv", first))
        XCTAssertEqual(changes.map(\.kind), [.new]); XCTAssertEqual(changes[0].species, 2); XCTAssertTrue(changes[0].isComplete); XCTAssertEqual(app.organizeSection, .csv)
        app.startCSVImport(); await app.csvTask?.value
        XCTAssertEqual(app.justImported?.new, 1); XCTAssertEqual(app.justImported?.notes, []); XCTAssertEqual(app.organizeSection, .csv, "said on the same page"); XCTAssertNil(app.csvFile)
        app.navigate(to: .inbox); XCTAssertNil(app.organizeSection); XCTAssertNil(app.justImported)
        changes = try await compared(file("two.csv", first + [second]))
        XCTAssertEqual(changes.map(\.kind), [.new, .same]); XCTAssertEqual(changes.map(\.day), ["2026-10-20", "2026-10-18"]); XCTAssertFalse(changes[0].isComplete)
        // Looked back at, each import has the outings it brought: the first file's, then only what the second added.
        app.startCSVImport(); await app.csvTask?.value; await app.reloadObservationData(); await app.reloadImportedChecklists()
        let brought = app.csvBatches.sorted { $0.createdAt < $1.createdAt }.map { app.importedChecklists[$0.id] ?? [] }
        XCTAssertEqual(brought.map { $0.map(\.place) }, [["TEST Park"], ["TEST Pier"]]); XCTAssertEqual(brought.flatMap { $0.map(\.isNew) }, [true, true])
        // A list that only lost a line on eBird has changed, though every line it still has is as it was.
        app.navigate(to: .inbox)
        changes = try await compared(file("three.csv", [first[0], second]))
        XCTAssertEqual(changes.map(\.kind), [.same, .changed]); XCTAssertEqual(app.csvPlan?.reconciliations.map(\.submissionID), ["S900001"])
        app.csvPolicy = .updateSource; await app.updateCSVPreview()
        XCTAssertEqual(CSVChecklistChange.of(try XCTUnwrap(app.csvFile), plan: try XCTUnwrap(app.csvPlan)).map(\.kind), [.same, .same], "nothing is taken away then")
        try await app.workspace.close()
    }
}

/// A checklist file whose records differ from the library's, and one that is given up while it is read.
@MainActor final class AddChecklistTests: XCTestCase {
    private var base: URL!, app: AppModel!
    override func setUp() async throws {
        base = TestFolder.url.appendingPathComponent("Atlas-AddChecklist-" + UUID().uuidString); try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        app = AppModel(); await app.activateWithFamily(base.appendingPathComponent("Library"))
    }
    override func tearDown() async throws { try? await app.workspace.close(); try? FileManager.default.removeItem(at: base) }
    /// Checklists of one bird each, by number and count.
    private func file(_ counts: [(id: Int, count: Int)]) throws -> URL {
        let head = "Submission ID,Common Name,Scientific Name,Count,State/Province,Location ID,Location,Latitude,Longitude,Date,Time,Protocol,Duration (Min),All Obs Reported\n", url = base.appendingPathComponent(UUID().uuidString + ".csv")
        try Data((head + counts.map { "S90000\($0.id),Kingfisher,Alcedo atthis,\($0.count),JP-13,L900001,TEST Park,35.1,139.1,2026-10-1\($0.id),09:10 AM,eBird - Traveling Count,60,1" }.joined(separator: "\n") + "\n").utf8).write(to: url); return url
    }
    private func compared(_ counts: [(id: Int, count: Int)], policy: ObservationChangePolicy = .reconcileChecklists) async throws -> [CSVChecklistChange.Kind] {
        await app.prepareObservationCSV(try file(counts)); app.adoptCSVMember(); app.csvPolicy = policy; await app.updateCSVPreview()
        return CSVChecklistChange.of(try XCTUnwrap(app.csvFile), plan: try XCTUnwrap(app.csvPlan)).map(\.kind)
    }
    private func imported() async throws -> ImportedChecklists { app.startCSVImport(); await app.csvTask?.value; return try XCTUnwrap(app.justImported) }

    /// What is kept as it is counts as no update, on the check, on the page that says what came of it and among the records.
    func testRecordsThatAreKeptAreNoUpdate() async throws {
        _ = try await compared([(1, 1), (2, 1)]); _ = try await imported()
        var kinds = try await compared([(1, 5), (2, 1)], policy: .keepExisting); XCTAssertEqual(kinds, [.same, .kept]); XCTAssertEqual(app.csvPlan?.changesApplied, 0); XCTAssertEqual(CSVImportWording.changes(try XCTUnwrap(app.csvPlan)), "保留原记录 1")
        kinds = try await compared([(1, 5), (2, 1), (3, 1)], policy: .keepExisting); XCTAssertEqual(kinds, [.new, .same, .kept])
        var done = try await imported(); await app.reloadImportedChecklists(); XCTAssertEqual([done.new, done.changed], [1, 0]); XCTAssertEqual(done.notes, ["1 条有变更，已保留原记录"]); XCTAssertEqual(app.importedChecklists[done.batchID]?.map(\.isNew), [true])
        let library = try await app.workspace.library(); var left = try await library.inbox(.sourceConflicts); XCTAssertEqual(left.total, 1)
        XCTAssertEqual(try XCTUnwrap(left.entries.first).source?.commonName, "Kingfisher"); XCTAssertEqual(OrganizeEntryList.why(left.entries[0]), "内容有变更，本次保留已有记录。")
        // New ones and changed ones in one file: both are counted, and nothing waits after.
        kinds = try await compared([(1, 5), (2, 1), (3, 1), (4, 1)]); XCTAssertEqual(kinds, [.new, .same, .same, .changed])
        done = try await imported(); XCTAssertEqual([done.new, done.changed], [1, 1]); XCTAssertEqual(done.notes, []); left = try await library.inbox(.sourceConflicts); XCTAssertEqual(left.total, 0)
    }

    /// One given up is let go of at once, and nothing of it comes in after.
    func testAFileIsGivenUpWhileItIsRead() async throws {
        let url = try file([(1, 1)]), reading = Task { await app.prepareObservationCSV(url) }
        while app.csvReadTask == nil, app.csvFile == nil { await Task.yield() }
        app.cancelCSVReading(); XCTAssertFalse(app.isPreparingCSV); XCTAssertNil(app.organizeSection)
        await reading.value; XCTAssertNil(app.csvFile); XCTAssertNil(app.csvRefusal); XCTAssertFalse(app.isBusy)
        let kinds = try await compared([(1, 1)]); XCTAssertEqual(kinds, [.new], "another may be read after it")
        // What an import came to is put away for the next file: it would lie over the page with the way out.
        _ = try await imported(); await app.prepareObservationCSV(try file([(1, 1), (2, 1)])); XCTAssertNil(app.justImported); XCTAssertNotNil(app.csvFile)
    }

    /// An import stopped on its way brings nothing, and leads back to the page the file was chosen on. Once one is in, what is begun from its last page is begun on 添加.
    func testAnImportGivenUpLeadsBackToWhereItWasBegun() async throws {
        app.navigate(to: .outings); _ = try await compared([(1, 1)]); XCTAssertEqual(app.selection, .inbox)
        app.startCSVImport(); let given = app.csvTask; app.cancelCSVWork(); await given?.value
        XCTAssertNil(app.justImported); XCTAssertEqual(app.selection, .outings); XCTAssertNil(app.organizeSection)
        _ = try await compared([(1, 1)]); _ = try await imported(); XCTAssertEqual(app.selection, .inbox)
        app.openOrganize(.photos(.dropped)); app.leaveBatch(); XCTAssertEqual(app.selection, .inbox)
    }
}

/// Files of every kind chosen on 添加: what they are is told by the app, and asked only where nothing in them says it.
@MainActor final class AddKindTests: XCTestCase {
    private var base: URL!
    private var app: AppModel!
    private var person: UUID!
    private let status = PhotoCopyStatus.shared

    override func setUp() async throws {
        base = TestFolder.url.appendingPathComponent("Atlas-AddKind-" + UUID().uuidString)
        app = AppModel(); await app.activateWithFamily(base.appendingPathComponent("Library"))
        person = try XCTUnwrap(app.selectedPersonID); status.pending = nil; status.run = nil
        let library = app.snapshot?.manifest.libraryID
        for name in ["Originals", "Works"] { try FileManager.default.createDirectory(at: base.appendingPathComponent(name), withIntermediateDirectories: true) }
        UserDefaults.standard.set(base.appendingPathComponent("Originals").path, forKey: OutingsModel.originalsKey(library: library, person: person))
        await app.setWorksFolder(base.appendingPathComponent("Works"), for: person)
    }
    override func tearDown() async throws {
        let library = app.snapshot?.manifest.libraryID
        status.pending = nil; status.run = nil; status.notice = nil
        UserDefaults.standard.removeObject(forKey: OutingsModel.originalsKey(library: library, person: person)); UserDefaults.standard.removeObject(forKey: AppModel.worksKey(library: library, person: person))
        try? await app.workspace.close(); try? FileManager.default.removeItem(at: base)
    }
    /// A small JPEG, as a camera writes it or as a program saves it.
    private func shoot(_ name: String, _ day: String, software: String? = nil, gray: CGFloat = 0.5) throws -> URL {
        let url = base.appendingPathComponent("In/" + name); try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(gray: gray, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        var tiff: [CFString: Any] = [kCGImagePropertyTIFFMake: "TEST", kCGImagePropertyTIFFModel: "CAM"]; if let software { tiff[kCGImagePropertyTIFFSoftware] = software }
        let target = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: day.replacingOccurrences(of: "-", with: ":") + " 09:20:00"], kCGImagePropertyTIFFDictionary: tiff] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target)); return url
    }
    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<600 where !done() { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(done(), what)
    }

    func testACamerasJPEGsAreAskedAboutAndEditedOnesAreNot() async throws {
        let camera = try shoot("A.JPG", "2026-10-19"), edited = try shoot("B.jpg", "2026-10-19", software: "Adobe Lightroom Classic 14.0", gray: 0.3)
        await app.offerPhotoCopy([edited], kind: .dropped)
        XCTAssertEqual(status.pending?.asksKind, false); XCTAssertEqual(status.pending?.worksCount, 1); XCTAssertEqual(app.organizeSection, .photos(.dropped))
        status.pending = nil
        await app.offerPhotoCopy([camera, edited], kind: .dropped)
        XCTAssertEqual(status.pending?.asksKind, true)
        // The camera's own as originals: the edited one is a finished photo all the same, and nothing is left behind.
        XCTAssertEqual(status.pending?.looseAsOriginals, true); XCTAssertEqual(status.pending?.originals.items.count, 1); XCTAssertEqual(status.pending?.worksCount, 1); XCTAssertEqual(status.pending?.photoCount, 2)
        status.pending?.looseAsOriginals = false
        XCTAssertEqual(status.pending?.originals.items.count, 0); XCTAssertEqual(status.pending?.worksCount, 2)
        // Chosen by the button for originals, though they are finished ones: taken for what they are.
        status.pending = nil; await app.offerPhotoCopy([edited], kind: .originals); XCTAssertEqual(status.pending?.kind, .dropped); XCTAssertEqual(status.pending?.worksCount, 1)
    }

    /// With nothing new among the photos chosen, the page they were chosen on comes back, though they took long enough to read to be told of.
    func testPhotosAllThereAlreadyLeadBackToWhereTheyWereChosen() async throws {
        let file = try shoot("A.jpg", "2026-10-19", software: "Adobe Lightroom Classic 14.0")
        await app.offerPhotoCopy([file], kind: .works); await app.sortPendingDays()
        app.startPendingCopy(); try await until("copied") { status.run?.finished == true && !app.isBusy }
        app.showAddPage(); app.navigate(to: .outings); app.openOrganize(.photos(.works))
        await app.offerPhotoCopy([file], kind: .works)
        XCTAssertNil(status.pending); XCTAssertEqual(app.selection, .outings); XCTAssertNil(app.organizeSection)
    }

    /// The very same JPEG once more: which kind it is matters no more, wherever it went, and one line says it, as with a RAW.
    func testAPictureThereAlreadyIsNotAskedAbout() async throws {
        let camera = try shoot("A.JPG", "2026-10-19"), other = try shoot("C.JPG", "2026-10-19", gray: 0.2), edited = try shoot("B.jpg", "2026-10-19", software: "Adobe Lightroom Classic 14.0", gray: 0.3)
        func add(_ files: [URL], originals: Bool) async throws {
            await app.offerPhotoCopy(files, kind: .dropped); status.pending?.looseAsOriginals = originals; status.pending?.asksKind = false; await app.sortPendingDays()
            app.startPendingCopy(); try await until("copied") { status.run?.finished == true && !app.isBusy }; app.showAddPage()
        }
        try await add([camera], originals: true); try await add([other, edited], originals: false)
        for (files, words) in [([camera], "此照片已添加过，无需再次添加。"), ([other], "此照片已添加过，无需再次添加。"), ([camera, other, edited], "此 3 张照片均已添加过，无需再次添加。")] {
            status.notice = nil; await app.offerPhotoCopy(files, kind: .dropped); XCTAssertNil(status.pending); XCTAssertEqual(status.notice, words); XCTAssertNil(app.organizeSection)
        }
        await app.offerPhotoCopy([camera, try shoot("D.JPG", "2026-10-20", gray: 0.9)], kind: .dropped); XCTAssertEqual(status.pending?.asksKind, true, "one of them is new")
    }

    /// Photos given up while they are read are not offered, and another choice made meanwhile goes on.
    func testReadingPhotosIsGivenUp() async throws {
        let file = try shoot("A.JPG", "2026-10-19"), stop = status.beginReading(.dropped); app.openOrganize(.photos(.dropped))
        app.cancelPhotoReading(); XCTAssertTrue(stop.isSet); XCTAssertNil(status.reading); XCTAssertNil(app.organizeSection)
        let next = status.beginReading(.originals)
        await app.offerPhotoCopy([file], kind: .dropped, goesOn: stop); XCTAssertNil(status.pending); XCTAssertEqual(status.reading, .originals, "the other's")
        status.endReading(next); XCTAssertNil(status.reading)
    }

    /// Whoever went on to another page while they were read stays there; the photos wait on 添加.
    func testPhotosReadMeanwhileDoNotCallBack() async throws {
        let file = try shoot("A.JPG", "2026-10-19"), stop = status.beginReading(.originals); app.openOrganize(.photos(.originals)); app.navigate(to: .outings)
        await app.offerPhotoCopy([file], kind: .originals, goesOn: stop)
        XCTAssertEqual(app.selection, .outings); XCTAssertEqual(status.pending?.photoCount, 1); XCTAssertEqual(status.notice, "1 张照片等待添加，可在“添加”中继续。")
    }

    /// Read once more for the folder just chosen, a batch that waits cannot be added as it stands; given up meanwhile, it does not come back.
    func testAWaitingBatchGivenUpWhileItIsReadAgainStaysAway() async throws {
        await app.offerPhotoCopy([try shoot("A.JPG", "2026-10-19")], kind: .originals); await app.sortPendingDays(); XCTAssertEqual(status.pending?.photoCount, 1)
        let again = Task { await app.refreshPendingCopy() }
        while status.reading == nil { await Task.yield() }
        XCTAssertTrue(status.readsAgain); app.startPendingCopy(); XCTAssertNil(status.run)
        status.pending = nil; app.leaveBatch(); XCTAssertNil(status.reading)
        await again.value; XCTAssertNil(status.pending); XCTAssertNil(status.reading); XCTAssertNil(app.organizeSection); XCTAssertNil(status.notice)
    }

    /// Chosen before there was a folder for them, photos that turn out to be in the one chosen then wait no more: they would be put beside themselves.
    func testAWaitingBatchThatIsInTheFolderChosenForItWaitsNoMore() async throws {
        let file = try shoot("A.JPG", "2026-10-19"), key = OutingsModel.originalsKey(library: app.snapshot?.manifest.libraryID, person: person), folder = base.appendingPathComponent("Kept")
        UserDefaults.standard.removeObject(forKey: key); await app.offerPhotoCopy([file], kind: .originals); XCTAssertEqual(status.pending?.photoCount, 1)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("公园"), withIntermediateDirectories: true); try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent("公园/A.JPG"))
        UserDefaults.standard.set(folder.path, forKey: key); await app.refreshPendingCopy()
        XCTAssertNil(status.pending); XCTAssertNil(app.organizeSection); XCTAssertEqual(status.notice, "此照片已添加过，无需再次添加。")
    }

    /// Given up over a batch that is through: back to the page they were begun on, which is that batch's own only where they were chosen there.
    func testPhotosGivenUpOverAFinishedBatchLeadBackToWhereTheyWereBegun() async throws {
        await app.offerPhotoCopy([try shoot("A.JPG", "2026-10-19")], kind: .originals); await app.sortPendingDays()
        app.startPendingCopy(); try await until("copied") { status.run?.finished == true && !app.isBusy }; app.navigate(to: .outings)
        _ = status.beginReading(.dropped, followsBatch: app.showsPhotosFlow); app.openOrganize(.photos(.dropped)); app.cancelPhotoReading()
        XCTAssertEqual(app.selection, .outings); XCTAssertNil(app.organizeSection); XCTAssertNotNil(status.pending)
        app.openOrganize(.photos(.originals)); _ = status.beginReading(.dropped, followsBatch: app.showsPhotosFlow); app.cancelPhotoReading()
        XCTAssertEqual(app.selection, .inbox); XCTAssertEqual(app.organizeSection, .photos(.originals)); XCTAssertNil(status.reading)
    }

    /// Photos being read are for the member shown when they were chosen; for another they are not offered.
    func testPhotosReadForOneMemberDoNotWaitForAnother() async throws {
        let file = try shoot("A.JPG", "2026-10-19"), other = try XCTUnwrap(app.snapshot?.people.first { $0.id != person }), stop = status.beginReading(.originals)
        app.selectedPersonID = other.id; XCTAssertTrue(stop.isSet); XCTAssertNil(status.reading)
        let offered = await app.offerPhotoCopy([file], kind: .originals, goesOn: stop); XCTAssertFalse(offered); XCTAssertNil(status.pending)
    }

    /// Originals and finished photos added together are one time of adding: the finished ones are not told of once more as new in their folder.
    func testPhotosAddedTogetherAreCountedOnce() async throws {
        let files = [try shoot("A.JPG", "2026-10-19"), try shoot("B.jpg", "2026-10-19", software: "Adobe Lightroom Classic 14.0", gray: 0.3)]
        func came() -> [String] { OrganizeTimeline(model: app, works: .shared, copies: status).entries.map { "\($0.kind) \($0.count)" } }
        await app.offerPhotoCopy(files, kind: .dropped); status.pending?.asksKind = false; await app.sortPendingDays()
        app.startPendingCopy(); try await until("copied") { status.run?.finished == true && !app.isBusy }; await app.reloadWorksFolderInfo()
        XCTAssertEqual(status.run?.record?.works.count, 1); XCTAssertEqual(WorksFolderStatus.shared.arrivals.first?.works.count, 1); XCTAssertEqual(came(), ["copy 2"])
        app.showAddPage(); await app.offerPhotoCopy([try shoot("C.jpg", "2026-10-20", software: "Adobe Lightroom Classic 14.0", gray: 0.7)], kind: .works); await app.sortPendingDays()
        app.startPendingCopy(); try await until("copied") { status.run?.finished == true && !app.isBusy }; await app.reloadWorksFolderInfo()
        XCTAssertEqual(came().sorted(), ["arrival 1", "copy 2"], "one that came alone is new there")
    }

    /// From the choice to the outing: a day without a checklist has one once its photos are in.
    func testPhotosOfABareDayMakeAnOuting() async throws {
        let files = [try shoot("A.JPG", "2026-10-19"), try shoot("B.JPG", "2026-10-19", gray: 0.4)]
        await app.offerPhotoCopy(files, kind: .originals); await app.sortPendingDays()
        XCTAssertEqual(status.days?.count, 2); XCTAssertEqual(status.days?.days.map(\.preset), [.create])
        app.startPendingCopy(); try await until("copied") { status.run?.finished == true }
        XCTAssertEqual(status.run?.failures, []); XCTAssertEqual(status.run?.record?.originalPhotos, 2)
        let found = await app.outingsModel.whereabouts(of: AddedPhotos(try XCTUnwrap(status.run?.record)), in: app, fresh: true)
        XCTAssertEqual(status.run?.found?.stops.map(\.originals), [2], "known by the time the page says that they are in")
        XCTAssertEqual(found?.stops.map { "\($0.outing.date) \($0.originals)" }, ["2026-10-19 2"]); XCTAssertNotNil(found?.stops.first?.outing.fromPhotos); XCTAssertEqual(found?.elsewhere, 0)
        let stop = try XCTUnwrap(found?.stops.first); XCTAssertEqual(found.map { Array($0.homes.values) }, [stop.id, stop.id], "each of them opens it")
        app.showAddPage(); XCTAssertNil(app.organizeSection); XCTAssertNil(status.pending); XCTAssertNil(status.run)
    }

    /// Photos that could not be copied are listed as Finder lists them, and only those are tried again.
    func testPhotosThatFailedAreListedByName() async throws {
        let originals = base.appendingPathComponent("Originals"), names = ["DSC_10.JPG", "DSC_2.JPG", "DSC_1.JPG"]
        let files = try names.enumerated().map { index, name in try shoot(name, "2026-10-19", gray: 0.2 + CGFloat(index) / 5) }
        await app.offerPhotoCopy(files, kind: .originals); await app.sortPendingDays()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: originals.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: originals.path) }
        app.startPendingCopy(); try await until("tried") { status.run?.finished == true }
        XCTAssertEqual(status.run?.failures.map(\.name), ["DSC_1.JPG", "DSC_2.JPG", "DSC_10.JPG"]); XCTAssertNil(status.run?.record)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: originals.path)
        await app.retryFailedCopy(); XCTAssertEqual(status.pending?.photoCount, 3); await app.sortPendingDays()
        app.startPendingCopy(); try await until("copied") { status.run?.finished == true && status.run?.record != nil }; XCTAssertEqual(status.run?.failures, []); XCTAssertEqual(status.run?.record?.originalPhotos, 3)
        // The same name from two folders: by where they are.
        func failure(_ path: String) -> PhotoCopyFailure { PhotoCopyFailure(source: URL(fileURLWithPath: path), name: (path as NSString).lastPathComponent, reason: .unreadable) }
        XCTAssertEqual(PhotoCopyStatus.inOrder([failure("/b/A.NEF"), failure("/a/B.NEF"), failure("/a/A.NEF")]).map(\.source.path), ["/a/A.NEF", "/b/A.NEF", "/a/B.NEF"])
    }

    /// A finished photo that shows no bird, as its original does, has no name and waits for none.
    func testAFinishedPhotoWithoutABirdIsNeitherNamedNorWaiting() {
        func work(_ stem: String, nonBird: Bool = false) -> (work: OutingWork, outing: OutingKey?) { (OutingWork(photoID: UUID(), stem: stem, capturedAt: "2026-11-19T15:28:30", isNonBird: nonBird), nil) }
        let found = AddedWhereabouts.of([], works: [work("DSC_1", nonBird: true), work("DSC_2")], in: [], root: nil)
        XCTAssertEqual(found.nonBirds, 1); XCTAssertEqual(found.elsewhere, 1, "a landscape asks for no outing"); XCTAssertEqual(found.pictures.count, 2)
    }

    /// Put in, a card is asked about once; taken out and put in again, once more.
    @MainActor func testACardIsAskedAboutOnceEachTimeItIsPutIn() async throws {
        let suite = "org.natureatlasstudio.tests.cards", defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defaults.removePersistentDomain(forName: suite); defer { defaults.removePersistentDomain(forName: suite) }
        let root = TestFolder.url.appendingPathComponent("card-\(UUID().uuidString)", isDirectory: true), folder = root.appendingPathComponent("DCIM/100TEST"), app = AppModel()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var here = [MemoryCard(id: "A", root: root, name: "TEST CAMERA")]
        let watch = CardWatch(defaults: defaults) { here }
        await watch.look(in: app)
        XCTAssertEqual(watch.asked?.card.name, "TEST CAMERA"); XCTAssertNil(watch.asked?.count, "not looked into before the person says so"); XCTAssertNil(watch.asked?.told)
        watch.answer(try XCTUnwrap(watch.asked)); await watch.look(in: app)
        XCTAssertNil(watch.asked); XCTAssertEqual(watch.cards.count, 1, "still on the page itself")
        here = []; await watch.look(in: app); XCTAssertEqual(watch.cards, [])
        here = [MemoryCard(id: "A", root: root, name: "TEST CAMERA")]; await watch.look(in: app); XCTAssertNotNil(watch.asked)

        // Read once, a card says what is on it as soon as it is in; one with nothing new is not asked about.
        let opens = await watch.opens(try XCTUnwrap(watch.asked)); XCTAssertTrue(opens); await watch.look(in: app, counts: true)
        XCTAssertNil(watch.asked); XCTAssertEqual(watch.cards.first?.told, "没有照片")
        try Data("raw".utf8).write(to: folder.appendingPathComponent("DSC_1.NEF")); await watch.look(in: app, counts: true)
        XCTAssertEqual(watch.asked?.told, "1 张新照片")
        // Not to be read any more: back to only saying that it is there.
        here = [MemoryCard(id: "B", root: root.appendingPathComponent("gone"), name: "")]; await watch.look(in: app)
        XCTAssertNotNil(watch.asked); XCTAssertNil(watch.asked?.count); XCTAssertFalse(watch.isReadable)
        XCTAssertEqual(CardWatch.Card(card: here[0], count: .init(new: 1172, already: 86)).told, "1172 张新照片 · 另有 86 张已添加过")
        XCTAssertEqual(CardWatch.Card(card: here[0], count: .init(new: 0, already: 86)).told, "86 张照片均已添加过")
    }
}
