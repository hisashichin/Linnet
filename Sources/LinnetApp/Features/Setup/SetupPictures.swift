import LinnetCore
import SwiftUI

/// The bird the app is named after, a male linnet among flowering gorse, drawn for the assistant and the home page's first
/// steps: small in the whole view as an original, close as a finished work. Vector pictures with a light and a dark look
/// (`LinnetOriginal`, `LinnetWork`).
struct LinnetPicture: View {
    enum Kind { case original, work }
    let kind: Kind
    /// The part of the 320 × 200 drawing to show; none fills the space from its middle.
    var crop: CGRect? = nil
    /// The bird's frame and the RAW mark, as the app shows an original.
    var marked = false
    var radius: CGFloat = AtlasStyle.Radius.card
    static let canvas = CGSize(width: 320, height: 200)
    static let bird = CGRect(x: 136, y: 79, width: 66, height: 67)
    /// The finished work as a square, with the bird whole, its tail too.
    static let square = CGRect(x: 58, y: 0, width: 200, height: 200)
    /// The original close enough for the bird to be seen in a 66 × 44 picture.
    static let small = CGRect(x: 52, y: 36, width: 210, height: 140)
    /// Closer still, as the desk shows the bird to be named.
    static let close = CGRect(x: 92, y: 58, width: 150, height: 100)

    var body: some View {
        GeometryReader { proxy in
            let place = Self.place(crop, in: proxy.size)
            Image(kind == .original ? "LinnetOriginal" : "LinnetWork").resizable().interpolation(.high)
                .frame(width: Self.canvas.width * place.scale, height: Self.canvas.height * place.scale)
                .overlay(alignment: .topLeading) {
                    if marked {
                        RoundedRectangle(cornerRadius: 5 * place.scale).strokeBorder(AtlasStyle.Palette.blue, lineWidth: 2)
                            .frame(width: Self.bird.width * place.scale, height: Self.bird.height * place.scale)
                            .openingPart(after: 0.42, rise: 0, scale: 1.35, lasting: 0.28)
                            .offset(x: Self.bird.minX * place.scale, y: Self.bird.minY * place.scale)
                    }
                }
                .offset(x: place.offset.width, y: place.offset.height)
        }
        .overlay(alignment: .bottomLeading) {
            if marked {
                // The same mark as the number of photos on an outing's and the atlas' cards.
                AtlasPhotoTag { Text("RAW") }
            }
        }
        .clipShape(.rect(cornerRadius: radius))
        .accessibilityHidden(true)
    }
    static func place(_ crop: CGRect?, in size: CGSize) -> (scale: CGFloat, offset: CGSize) {
        let part = crop ?? CGRect(origin: .zero, size: canvas)
        let scale = max(size.width / part.width, size.height / part.height)
        return (scale, CGSize(width: (size.width - part.width * scale) / 2 - part.minX * scale, height: (size.height - part.height * scale) / 2 - part.minY * scale))
    }
}

/// The checklist 添加 pictures before one has any, in the interface's language: the same three birds at the same park, so only
/// the names change. In London, as a linnet is hardly ever seen in the parks of eastern China, Japan or New York.
enum SampleChecklist {
    struct Sample { let place: String; let day: String; let birds: [String] }
    static let counts = [7, 12, 2]
    static func sample(_ language: String) -> Sample {
        if language.hasPrefix("ja") { return Sample(place: "リッチモンド公園", day: "3月28日 · 21 種", birds: ["ムネアカヒワ", "マガモ", "アオサギ"]) }
        if language.hasPrefix("en") { return Sample(place: "Richmond Park", day: "Mar 28 · 21 species", birds: ["Eurasian Linnet", "Mallard", "Gray Heron"]) }
        return Sample(place: "里士满公园", day: "3月28日 · 21 种", birds: ["赤胸朱顶雀", "绿头鸭", "苍鹭"])
    }
    static var current: Sample { sample(InterfaceLanguage.current.rawValue) }
}
