import XCTest

/// Photos dragged out of the works wall, and the photo over the whole screen.
@MainActor final class PhotoDragOutTests: XCTestCase {
    private func folder() throws -> URL {
        let url = TestFolder.url.appendingPathComponent("DragOut-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
    }

    /// What is dragged is a copy under the name the photo was exported with: whatever is done to it, the library's file stays.
    func testWhatIsDraggedIsACopyUnderItsOwnName() throws {
        let home = try folder(), library = home.appendingPathComponent("Photos"), out = home.appendingPathComponent("Dragged")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        let files = try ["A1", "B2"].map { name in
            let url = library.appendingPathComponent(name + ".jpg"); try Data(name.utf8).write(to: url)
            return PhotoDragFile(id: UUID(), url: url, name: "DSC_0001.jpg")
        }
        let copies = PhotoDragFile.copies(files, in: out)
        XCTAssertEqual(copies.map(\.url.lastPathComponent), ["DSC_0001.jpg", "DSC_0001.jpg"], "two photos may have one name")
        XCTAssertEqual(Set(copies.map(\.url.path)).count, 2)
        XCTAssertEqual(try copies.map { try String(contentsOf: $0.url, encoding: .utf8) }, ["A1", "B2"])
        try Data("changed".utf8).write(to: copies[0].url); try FileManager.default.removeItem(at: copies[1].url)
        XCTAssertEqual(try files.map { try String(contentsOf: $0.url, encoding: .utf8) }, ["A1", "B2"])
    }
    /// Those of an earlier day are removed at the next drag, those of today are kept: a mail may still be reading them.
    func testEarlierCopiesAreRemovedAfterADay() throws {
        let home = try folder(), out = home.appendingPathComponent("Dragged"), file = home.appendingPathComponent("a.jpg")
        try Data([1]).write(to: file)
        let photo = PhotoDragFile(id: UUID(), url: file, name: "a.jpg")
        let first = PhotoDragFile.copies([photo], in: out)[0].url, second = PhotoDragFile.copies([photo], in: out)[0].url
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        let third = PhotoDragFile.copies([photo], in: out, now: Date().addingTimeInterval(90_000))[0].url
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path)); XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: third.path)); XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
    /// A file that cannot be copied here is still given, as it is.
    func testAFileThatCannotBeCopiedIsGivenItself() throws {
        let gone = PhotoDragFile(id: UUID(), url: try folder().appendingPathComponent("gone.jpg"), name: "a.jpg")
        XCTAssertEqual(PhotoDragFile.copies([gone], in: try folder()), [gone])
    }
    /// Only copies, only elsewhere: the wall takes in what is dropped on it, which is not to be its own photos.
    func testADragOnlyCopiesAndOnlyElsewhere() throws {
        let places = SquarePlaces(), photo = UUID(), other = UUID()
        let plan = PhotoWallPlan(.init(width: 1200, limit: 1600, inset: 28, isIndexed: false, size: 1), days: [.init(id: "2026-11-19", count: 2, lines: 3)], isOpen: false, drawer: 320)
        places.take(plan, [("2026-11-19", [photo, other])], nil); let square = plan.rect(day: 0, photo: 0)
        XCTAssertEqual(places.photo(at: CGPoint(x: square.minX + 1, y: square.maxY - 1)), photo); XCTAssertEqual(places.photo(at: CGPoint(x: square.maxX + 5, y: square.midY)), other)
        XCTAssertNil(places.photo(at: CGPoint(x: square.minX - 1, y: square.midY))); XCTAssertNil(places.photo(at: CGPoint(x: square.midX, y: square.maxY + 1)))
    }
}
