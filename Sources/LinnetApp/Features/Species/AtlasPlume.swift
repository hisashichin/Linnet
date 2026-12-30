import SwiftUI

/// What stands for a species nobody has a photo of yet, wherever its photo would be: one small feather (`AtlasFeather`), in the colour of
/// the year it was first seen (`ReviewPalette`). It is also the back of its card, turned over once there is a photo (`AtlasTurning`).
struct AtlasPlume: View {
    /// The year of the first sighting; without a dated record, this year's.
    let year: Int
    @Environment(\.colorScheme) private var scheme
    /// The feather's box, as a part of the cell's width, or of its height where that is less (on the species' page).
    static let size: CGFloat = 0.27
    var body: some View {
        AtlasStyle.Palette.card.overlay {
            Canvas { c, size in
                let side = min(size.width, size.height) * Self.size
                AtlasFeather.draw(c, in: CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side), palette: ReviewPalette.of(year: year), on: scheme == .dark ? .dark : .light)
            }
        }
        .accessibilityHidden(true)
    }
    static func year(of record: LifeDexCardRecord) -> Int {
        record.firstDate.flatMap { Int($0.prefix(4)) } ?? Calendar(identifier: .gregorian).component(.year, from: Date())
    }
}
