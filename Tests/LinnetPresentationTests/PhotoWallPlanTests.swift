@testable import LinnetCore
import SwiftUI
import XCTest

/// Where the works wall puts its days and photos, without the inspector and beside it.
@MainActor final class PhotoWallPlanTests: XCTestCase {
    private func page(_ width: CGFloat, limit: CGFloat? = 1600, inset: CGFloat = 28, isIndexed: Bool = true, size: Int = 1) -> PhotoWallPlan.Page { .init(width: width, limit: limit, inset: inset, isIndexed: isIndexed, size: size) }
    private let days: [PhotoWallPlan.Entry] = [.init(id: "2026-11-19", count: 31, lines: 4), .init(id: "2026-11-08", count: 1, lines: 4), .init(id: "2026-10-30", count: 12, lines: 5), .init(id: "", count: 3, lines: 3)]
    private func plans(_ page: PhotoWallPlan.Page) -> (plain: PhotoWallPlan, open: PhotoWallPlan) {
        (PhotoWallPlan(page, days: days, isOpen: false, drawer: 320), PhotoWallPlan(page, days: days, isOpen: true, drawer: 320))
    }

    /// From the smallest window to the largest, in all three sizes: nothing lies under the inspector or outside the page, a row holds as many
    /// photos either way, and the photos never grow for it.
    func testNoPhotoLiesUnderTheInspectorAndRowsStayWhole() {
        for width in stride(from: CGFloat(900), through: 3400, by: 37) { for size in 0...2 { for indexed in [false, true] {
            let page = page(width, inset: min(32, max(20, width / 45)), isIndexed: indexed, size: size), (plain, open) = plans(page), at = "\(width) \(size) \(indexed)"
            XCTAssertEqual(plain.columns, open.columns, at); XCTAssertGreaterThanOrEqual(open.columns, PhotoTimeline.minimumColumns, at)
            XCTAssertLessThanOrEqual(open.left + open.width, width - 320 - page.inset + 0.5, at); XCTAssertLessThanOrEqual(plain.left + plain.width, width - page.inset + 0.5, at)
            XCTAssertGreaterThanOrEqual(open.left, indexed ? 36 : page.inset, at); XCTAssertLessThanOrEqual(open.side, plain.side + 0.01, at)
            XCTAssertGreaterThan(open.side / plain.side, 0.78, at)
            XCTAssertGreaterThanOrEqual(plain.left, plain.labelLeft + plain.labelWidth + 20 - 0.01, at)
            // The words are beside the photos or over them, never in part under the index.
            if !open.saysAbove { XCTAssertGreaterThanOrEqual(open.labelLeft, indexed ? 36 : page.inset, at); XCTAssertEqual(open.side, plain.side, at) }
        } } }
    }
    /// On a page wide enough the wall only steps aside, or not even that.
    func testAWidePageKeepsItsWords() {
        XCTAssertTrue(plans(page(1219)).open.saysAbove); XCTAssertFalse(plans(page(2500)).open.saysAbove)
        let vast = plans(page(2400)); XCTAssertEqual(vast.plain, vast.open, "nothing would be covered")
    }
    func testDaysFollowOneAnotherWithRoomForTheirWords() {
        for plan in [plans(page(1219)).plain, plans(page(1219)).open] {
            XCTAssertEqual(plan.days[0].top, PhotoWallPlan.first)
            XCTAssertEqual(plan.days[1].top - plan.days[0].end, PhotoWallPlan.gap); XCTAssertEqual(plan.days[2].top - plan.days[1].end, PhotoWallPlan.monthGap, "another month")
            for (index, day) in plan.days.enumerated() {
                XCTAssertGreaterThanOrEqual(day.end, plan.rect(day: index, photo: day.entry.count - 1).maxY - 0.01)
                if !plan.saysAbove { XCTAssertGreaterThanOrEqual(day.height, CGFloat(day.entry.lines) * PhotoWallPlan.line - 10) }
            }
            XCTAssertGreaterThan(plan.height, plan.days[3].end)
        }
    }
    /// What is built covers what is seen, and what is at a point is what is drawn there.
    func testEveryPhotoIsFoundWhereItIs() {
        for plan in [plans(page(1219)).plain, plans(page(1219)).open, plans(page(919, size: 0)).plain] {
            let all = Set(plan.rows(from: 0, to: plan.height)); XCTAssertEqual(all.count, days.indices.reduce(0) { $0 + plan.rows($1) })
            for (day, entry) in days.enumerated() { for index in 0..<entry.count {
                let rect = plan.rect(day: day, photo: index)
                for point in [CGPoint(x: rect.minX + 0.5, y: rect.minY + 0.5), CGPoint(x: rect.midX, y: rect.midY), CGPoint(x: rect.maxX - 0.5, y: rect.maxY - 0.5)] {
                    let found = plan.photo(at: point); XCTAssertEqual(found?.day, day); XCTAssertEqual(found?.index, index)
                }
                XCTAssertNil(plan.photo(at: CGPoint(x: rect.maxX + 2, y: rect.midY))); XCTAssertNil(plan.photo(at: CGPoint(x: rect.midX, y: rect.maxY + 2)))
                XCTAssertTrue(plan.rows(from: rect.midY, to: rect.midY).contains(.init(day: day, row: index / plan.columns)))
            } }
            XCTAssertNil(plan.photo(at: CGPoint(x: plan.left + 10, y: plan.days[1].top - 10))); XCTAssertNil(plan.photo(at: CGPoint(x: plan.left - 1, y: plan.days[0].top + 10)))
            // The first photo seen, and going to a day.
            for offset in stride(from: CGFloat(0), to: plan.days[2].top, by: 13) {
                let first = plan.firstPhoto(from: offset); XCTAssertNotNil(first)
                if let first { XCTAssertGreaterThan(plan.rect(day: first.day, photo: first.index).maxY, offset); XCTAssertEqual(first.index % plan.columns, 0) }
            }
            XCTAssertEqual(plan.firstPhoto(from: plan.offset(ofDay: 2))?.day, 2)
        }
    }
    /// The wall is laid out for the arrangement it is going to: on the way it begins as it was and ends as it is, whichever of the two is laid out.
    func testOnItsWayItBeginsAsItWas() {
        let a = CGRect(x: 280, y: 900, width: 960, height: 158), b = CGRect(x: 28, y: 790, width: 840, height: 137), shift: CGFloat = 110
        func seen(_ isOpen: Bool, _ place: CGFloat) -> CGRect { WallPlace.seen(plain: a, open: b, isOpen: isOpen, shift: shift, place: place) }
        XCTAssertEqual(seen(false, 0), a); XCTAssertEqual(seen(true, 1), b)
        // Scrolled `shift` less beside the inspector: the same height in the window at both ends of either way.
        XCTAssertEqual(seen(true, 0), a.offsetBy(dx: 0, dy: -shift)); XCTAssertEqual(seen(false, 1), b.offsetBy(dx: 0, dy: shift))
        // Turned back half way, nothing jumps.
        XCTAssertEqual(seen(true, 0.4).minY + shift, seen(false, 0.4).minY, accuracy: 0.001); XCTAssertEqual(seen(true, 0.4).minX, seen(false, 0.4).minX)
    }
    func testADaysWords() {
        func words(_ id: String, _ places: [String]) -> WallDayWords { WallDayWords(PhotoTimelineDay(id: id, outings: [], photos: [], places: places)) }
        XCTAssertEqual(words("2026-11-19", ["青苔市--潮風海岸"]).places, ["潮風海岸", "青苔市"], "the place, its town under it"); XCTAssertEqual(words("2026-11-19", ["潮風海岸"]).places, ["潮風海岸"])
        XCTAssertEqual(words("2026-11-19", ["a", "b", "c", "d"]).places.count, 3); XCTAssertEqual(words("2026-11-19", []).lines, 3); XCTAssertEqual(words("2026-11-19", ["青苔市--潮風海岸"]).lines, 4)
        XCTAssertEqual(words("2026-11-19", ["青苔市--潮風海岸", "雪原町--月見公園", "雪原町--潮風海岸"]).short, ["潮風海岸", "月見公園"], "the places alone in one line, each once")
        XCTAssertEqual(words("2026-11-19", []).date, OutingText.full("2026-11-19"), "always with its year"); XCTAssertEqual(words("", []).weekday, "")
    }
}
