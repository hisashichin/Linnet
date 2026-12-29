@testable import LinnetCore
import SwiftUI
import XCTest

@MainActor final class SpeciesNameLinkTests: XCTestCase {
    private static let page = URL(string: "https://ebird.org/species/plured1")!
    private func name(_ text: String, link: Bool) -> some View {
        Text(text).font(AtlasStyle.Scale.speciesTitle).lineLimit(3).fixedSize(horizontal: false, vertical: true).speciesNameLink(text, to: link ? Self.page : nil)
    }

    /// The arrow takes no room: the name is as large as plain text and breaks its lines in the same places, also where the last line is full.
    func testTheNameStandsAsItDidWithoutALink() {
        for text in ["红尾水鸲", "White-throated Kingfisher", "Gray-chested Jungle Flycatcher", "Myophonus flavirostris", "日本樹鶯日本樹鶯日本樹"] {
            for width in [180.0, 302, 332, 700] {
                func size(_ link: Bool) -> CGSize { NSHostingView(rootView: name(text, link: link).frame(width: width, alignment: .leading)).fittingSize }
                XCTAssertEqual(size(true), size(false), "\(text) in \(width)")
            }
        }
    }

    /// Its own page or none: never eBird's front page.
    func testOnlyASpeciesWithItsOwnPageIsALink() {
        XCTAssertEqual(LifeDexBrowserModel.ownPage(LifeDexBrowserModel.eBirdPage(code: "plured1")), Self.page)
        XCTAssertNil(LifeDexBrowserModel.ownPage(LifeDexBrowserModel.eBirdPage(code: nil))); XCTAssertNil(LifeDexBrowserModel.ownPage(nil))
    }
}
