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

/// A checklist as the pictures show it: the place, the day with how many species, and the first few birds. The same margin
/// on all four sides, and the birds share the height that is left, so no line crowds another and nothing is left empty.
struct ChecklistPicture: View {
    let place: Text
    let day: String
    let birds: [(name: Text, count: String)]
    var radius: CGFloat = AtlasStyle.Radius.card
    var body: some View {
        ChecklistLines(rows: birds.count, radius: radius) {
            VStack(alignment: .leading, spacing: 3) {
                place.font(AtlasStyle.Scale.body.weight(.semibold)).truncationMode(.middle)
                Text(day).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
            }
            .lineLimit(1)
        } row: { index in
            HStack(spacing: 8) {
                birds[index].name
                Spacer(minLength: 0)
                Text(birds[index].count).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit()
            }
            .font(AtlasStyle.Scale.supporting).lineLimit(1)
        }
    }
}

/// The frame of that picture, also used empty before there is a checklist.
struct ChecklistLines<Header: View, Row: View>: View {
    let rows: Int
    let radius: CGFloat
    @ViewBuilder let header: Header
    @ViewBuilder let row: (Int) -> Row
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.bottom, 8)
            ForEach(0..<rows, id: \.self) { index in
                Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1)
                row(index).frame(maxHeight: .infinity)
            }
        }
        // A row's text stands in the middle of its height; a little less below the last one makes the margins look equal.
        .padding(EdgeInsets(top: 13, leading: 14, bottom: 9, trailing: 14))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AtlasStyle.Palette.ink.opacity(0.05), in: .rect(cornerRadius: radius))
        .accessibilityHidden(true)
    }
}

/// The checklist of the assistant's first page, in the interface's language: the same three birds at the same park, so only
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
