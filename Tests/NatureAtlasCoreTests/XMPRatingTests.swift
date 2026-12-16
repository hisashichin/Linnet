import XCTest
@testable import NatureAtlasCore

final class XMPRatingTests: XCTestCase {
    /// Shaped like the sidecar Lightroom writes in its Local view, with made-up values.
    private let lightroom = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 7.0-c000 1.000000, 0000/00/00-00:00:00        ">
     <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
      <rdf:Description rdf:about=""
        xmlns:xmp="http://ns.adobe.com/xap/1.0/"
        xmlns:crd="http://ns.adobe.com/camera-raw-defaults/1.0/"
        xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
       xmp:CreatorTool="CAMERA"
       xmp:Rating="4"
       xmp:MetadataDate="2026-11-26T12:56:28+09:00"
       crd:Exposure2012="0.00"
       crs:HasSettings="False">
       <xmpMM:History xmlns:xmpMM="http://ns.adobe.com/xap/1.0/mm/">
        <rdf:Seq><rdf:li>saved</rdf:li></rdf:Seq>
       </xmpMM:History>
      </rdf:Description>
     </rdf:RDF>
    </x:xmpmeta>
    """

    func testReadsAndChangesOnlyTheRating() throws {
        XCTAssertEqual(XMPRating.rating(in: lightroom), 4)
        let now = ISO8601DateFormatter().date(from: "2026-11-27T01:02:03Z")!
        let changed = try XMPRating.updated(lightroom, rating: 2, now: now)
        XCTAssertEqual(XMPRating.rating(in: changed), 2)
        // Everything else stays: only the rating and the metadata date lines differ.
        let before = lightroom.components(separatedBy: "\n"), after = changed.components(separatedBy: "\n")
        XCTAssertEqual(before.count, after.count)
        let differing = zip(before, after).filter { $0 != $1 }.map(\.0.trimmed)
        XCTAssertEqual(differing, ["xmp:Rating=\"4\"", "xmp:MetadataDate=\"2026-11-26T12:56:28+09:00\""])
        XCTAssertTrue(changed.contains("crd:Exposure2012=\"0.00\"") && changed.contains("<rdf:li>saved</rdf:li>"))
        XCTAssertThrowsError(try XMPRating.updated(changed, rating: -1, now: now)) { XCTAssertEqual($0 as? XMPRatingError, .outOfRange, "rejects are a flag, not a rating") }
    }

    func testAddsARatingWhereNoneWasAndKeepsOtherPrefixes() throws {
        let withoutRating = lightroom.replacingOccurrences(of: "   xmp:Rating=\"4\"\n", with: "")
        XCTAssertNil(XMPRating.rating(in: withoutRating))
        XCTAssertEqual(XMPRating.rating(in: try XMPRating.updated(withoutRating, rating: 3)), 3)
        let element = "<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\"><rdf:Description rdf:about=\"\" xmlns:xap=\"http://ns.adobe.com/xap/1.0/\"><xap:Rating>1</xap:Rating></rdf:Description></rdf:RDF></x:xmpmeta>"
        XCTAssertEqual(XMPRating.rating(in: element), 1)
        XCTAssertTrue(try XMPRating.updated(element, rating: 5).contains("<xap:Rating>5</xap:Rating>"))
        let foreign = "<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\"><rdf:Description rdf:about=\"\" xmlns:tiff=\"http://ns.adobe.com/tiff/1.0/\" tiff:Orientation=\"1\"/></rdf:RDF></x:xmpmeta>"
        let added = try XMPRating.updated(foreign, rating: 2)
        XCTAssertEqual(XMPRating.rating(in: added), 2); XCTAssertTrue(added.contains("tiff:Orientation=\"1\""))
        XCTAssertThrowsError(try XMPRating.updated("not xmp at all", rating: 2)) { XCTAssertEqual($0 as? XMPRatingError, .unrecognized) }
        XCTAssertThrowsError(try XMPRating.updated(lightroom, rating: 6)) { XCTAssertEqual($0 as? XMPRatingError, .outOfRange) }
    }

    /// Lightroom (Local view) wrote these two lines for a picked and a rejected photo, beside unchanged stars.
    func testReadsAndWritesLightroomsFlagBesideTheStars() throws {
        let picked = lightroom.replacingOccurrences(of: "xmlns:crs=", with: "xmlns:xmpDM=\"http://ns.adobe.com/xmp/1.0/DynamicMedia/\"\n    xmlns:crs=")
            .replacingOccurrences(of: "xmp:Rating=\"4\"\n", with: "xmp:Rating=\"4\"\n   xmpDM:good=\"True\"\n")
        XCTAssertEqual(XMPRating.flag(in: picked), .picked); XCTAssertEqual(XMPRating.rating(in: picked), 4)
        let now = ISO8601DateFormatter().date(from: "2026-11-27T01:02:03Z")!
        let rejected = try XMPRating.updated(picked, flag: .rejected, now: now)
        XCTAssertEqual(XMPRating.flag(in: rejected), .rejected); XCTAssertEqual(XMPRating.rating(in: rejected), 4, "the stars stay")
        let differing = zip(picked.components(separatedBy: "\n"), rejected.components(separatedBy: "\n")).filter { $0 != $1 }.map(\.0.trimmed)
        XCTAssertEqual(differing, ["xmpDM:good=\"True\"", "xmp:MetadataDate=\"2026-11-26T12:56:28+09:00\""])
        let cleared = try XMPRating.updated(rejected, flag: nil, now: now)
        XCTAssertNil(XMPRating.flag(in: cleared)); XCTAssertFalse(cleared.contains(":good")); XCTAssertEqual(XMPRating.rating(in: cleared), 4)
        // A sidecar without the DynamicMedia namespace gets it declared together with the flag.
        XCTAssertNil(XMPRating.flag(in: lightroom))
        let added = try XMPRating.updated(lightroom, flag: .picked, now: now)
        XCTAssertEqual(XMPRating.flag(in: added), .picked); XCTAssertTrue(added.contains("xmlns:xmpDM=\"http://ns.adobe.com/xmp/1.0/DynamicMedia/\""))
        XCTAssertEqual(try XMPRating.updated(lightroom, flag: nil, now: now), lightroom, "clearing an absent flag changes nothing")
    }

    func testFlagsOnDiskAndTheOldRejectRatingBecomesARejectFlag() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let raw = temp.url.appendingPathComponent("DSC_7.NEF"); try Data("raw".utf8).write(to: raw)
        try XMPRating.write(flag: nil, for: raw)
        XCTAssertFalse(FileManager.default.fileExists(atPath: XMPRating.sidecar(for: raw).path), "nothing to write")
        try XMPRating.write(flag: .picked, for: raw); try XMPRating.write(5, for: raw)
        XCTAssertEqual(XMPRating.marks(for: [raw]), [raw: XMPMarks(rating: 5, flag: .picked)])
        // What earlier versions wrote for X: a rating of -1. It is rewritten as unrated and rejected.
        let old = temp.url.appendingPathComponent("DSC_8.NEF"); try Data().write(to: old)
        try Data(XMPRating.minimal(rating: -1).utf8).write(to: XMPRating.sidecar(for: old))
        XCTAssertTrue(try XMPRating.convertLegacyReject(for: old))
        XCTAssertEqual(XMPRating.marks(for: [old]), [old: XMPMarks(rating: 0, flag: .rejected)])
        XCTAssertFalse(try XMPRating.convertLegacyReject(for: old), "already in the new form")
        XCTAssertFalse(try XMPRating.convertLegacyReject(for: raw))
        XCTAssertEqual(try Data(contentsOf: raw), Data("raw".utf8))
    }

    /// Opening an outing only reads; the old reject is rewritten when the person sets stars or a flag, and that
    /// change keeps what the old rating meant.
    func testTheOldRejectReadsAsARejectAndIsRewrittenOnlyByThePersonsOwnChange() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let raw = temp.url.appendingPathComponent("DSC_9.NEF"); try Data().write(to: raw)
        let sidecar = XMPRating.sidecar(for: raw), old = XMPRating.minimal(rating: -1)
        try Data(old.utf8).write(to: sidecar)
        XCTAssertEqual(XMPRating.marks(for: [raw])[raw]?.meaning, XMPMarks(rating: nil, flag: .rejected))
        XCTAssertEqual(try String(contentsOf: sidecar, encoding: .utf8), old, "reading writes nothing")
        // Stars given to the old reject keep it rejected.
        try XMPRating.write(3, for: raw)
        XCTAssertEqual(XMPRating.marks(for: [raw])[raw], XMPMarks(rating: 3, flag: .rejected))
        // Clearing the flag of the old reject leaves it unrated, not rejected again by its rating.
        try Data(old.utf8).write(to: sidecar)
        try XMPRating.write(flag: nil, for: raw)
        XCTAssertEqual(XMPRating.marks(for: [raw])[raw]?.meaning, XMPMarks(rating: 0, flag: nil))
    }

    /// Stars and a flag written at the same moment each read the old sidecar, and the later write dropped the other
    /// (48 of 60 rounds lost the stars in the review). Both must stay, whether the sidecar already exists or is being made.
    func testStarsAndFlagWrittenAtOnceBothStay() async throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let raw = temp.url.appendingPathComponent("DSC_4.NEF"); try Data("raw".utf8).write(to: raw)
        for round in 0..<60 {
            let sidecar = temp.url.appendingPathComponent("DSC_4.xmp")
            if round.isMultiple(of: 2) { try Data(XMPRating.minimal(rating: 1).utf8).write(to: sidecar, options: .atomic) }
            else { try? FileManager.default.removeItem(at: sidecar) }
            async let stars: Void = Task.detached { try XMPRating.write(5, for: raw) }.value
            async let flag: Void = Task.detached { try XMPRating.write(flag: .picked, for: raw) }.value
            _ = try await (stars, flag)
            XCTAssertEqual(XMPRating.marks(for: [raw])[raw], XMPMarks(rating: 5, flag: .picked), "round \(round)")
        }
        // The old reject being rewritten while stars are given: either order is fine, but the stars are never lost.
        for round in 0..<30 {
            try Data(XMPRating.minimal(rating: -1).utf8).write(to: XMPRating.sidecar(for: raw), options: .atomic)
            async let stars: Void = Task.detached { try XMPRating.write(5, for: raw) }.value
            async let convert: Bool = Task.detached { try XMPRating.convertLegacyReject(for: raw) }.value
            _ = try await (stars, convert)
            XCTAssertEqual(XMPRating.marks(for: [raw])[raw]?.rating, 5, "round \(round)")
        }
        XCTAssertEqual(try Data(contentsOf: raw), Data("raw".utf8))
    }

    func testWritesTheSidecarOnlyAndNeverTheRawFile() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let raw = temp.url.appendingPathComponent("DSC_1.NEF"); try Data("raw bytes".utf8).write(to: raw)
        XCTAssertNil(XMPRating.read(for: raw))
        try XMPRating.write(3, for: raw)
        XCTAssertEqual(XMPRating.read(for: raw), 3)
        XCTAssertEqual(try Data(contentsOf: raw), Data("raw bytes".utf8))
        // A sidecar in another letter case is the same sidecar.
        try FileManager.default.moveItem(at: temp.url.appendingPathComponent("DSC_1.xmp"), to: temp.url.appendingPathComponent("DSC_1.XMP"))
        try XMPRating.write(5, for: raw)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temp.url.path).sorted(), ["DSC_1.NEF", "DSC_1.XMP"])
        XCTAssertEqual(XMPRating.read(for: raw), 5)
        // A sidecar that cannot be understood is left exactly as it was.
        try Data("garbage".utf8).write(to: temp.url.appendingPathComponent("DSC_1.XMP"))
        XCTAssertThrowsError(try XMPRating.write(2, for: raw))
        XCTAssertEqual(try String(contentsOf: temp.url.appendingPathComponent("DSC_1.XMP"), encoding: .utf8), "garbage")
        let other = temp.url.appendingPathComponent("DSC_3.NEF"); try Data().write(to: other); try XMPRating.write(4, for: other)
        XCTAssertEqual(XMPRating.ratings(for: [raw, other, temp.url.appendingPathComponent("DSC_9.NEF")]), [other: 4], "the unreadable sidecar and the missing one are absent")
        let jpeg = temp.url.appendingPathComponent("DSC_2.JPG"); try Data().write(to: jpeg)
        XCTAssertThrowsError(try XMPRating.write(2, for: jpeg)) { XCTAssertEqual($0 as? XMPRatingError, .notRaw) }
    }

    /// A write that expects a value is made only while the file holds it, the stars and the flag each on their own.
    func testAWriteThatExpectsAValueLeavesAnotherOneAlone() throws {
        let temp = try TemporaryDirectory(); defer { temp.remove() }
        let raw = temp.url.appendingPathComponent("DSC_1.NEF"); try Data("raw".utf8).write(to: raw)
        // No sidecar yet: unrated, as 0 is.
        XCTAssertEqual(try XMPRating.write(3, for: raw, ifStill: XMPMarks()), .init(before: XMPMarks(), written: true))
        XCTAssertEqual(try XMPRating.write(flag: .picked, for: raw, ifStill: XMPMarks(rating: 1)), .init(before: XMPMarks(rating: 3), written: true), "only the flag is looked at")
        XCTAssertEqual(try XMPRating.write(5, for: raw, ifStill: XMPMarks(rating: 2)), .init(before: XMPMarks(rating: 3, flag: .picked), written: false))
        XCTAssertEqual(try XMPRating.write(flag: nil, for: raw, ifStill: XMPMarks(flag: .rejected)).written, false)
        XCTAssertEqual(XMPRating.marks(for: [raw])[raw], XMPMarks(rating: 3, flag: .picked))
        XCTAssertEqual(try XMPRating.write(0, for: raw, ifStill: XMPMarks(rating: 3)).written, true)
        XCTAssertEqual(try XMPRating.write(4, for: raw, ifStill: XMPMarks()).before.rating, 0)
        // Nothing expected: written over whatever is there, as a press of a key is.
        XCTAssertEqual(try XMPRating.write(1, for: raw).before.rating, 4)
        try Data("not XML".utf8).write(to: XMPRating.sidecar(for: raw))
        XCTAssertThrowsError(try XMPRating.write(3, for: raw, ifStill: XMPMarks()))
        XCTAssertEqual(try Data(contentsOf: XMPRating.sidecar(for: raw)), Data("not XML".utf8))
    }
}

private extension String { var trimmed: String { trimmingCharacters(in: .whitespaces) } }
