import LinnetCore
import SwiftUI

/// One thing about a day's photos, on the card's own two columns: what it is about by its icon, its words, and the way to change it. All as
/// high as that button, so the lines stand evenly whether they have one or not.
struct AddDayLine<Words: View, Control: View>: View {
    let icon: String
    let tint: Color
    @ViewBuilder let words: Words
    @ViewBuilder let control: Control
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            AtlasIcon(symbol: icon, size: 15).foregroundStyle(tint).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2.5 }
            words
            control
        }
        .frame(minHeight: 24)
    }
}

/// Where the photos were taken an outing is made of: the place once it has a name, and what province and city it is in.
struct AddSpotLine: View {
    let spot: PhotoSpot
    /// The day has others: how many photos this one is said of.
    let amongSeveral: Bool
    @ObservedObject private var copy = PhotoCopyStatus.shared
    @State private var open = false
    var body: some View {
        let place = copy.place(of: spot), area = OutingRegions.area(place.region, place.city), isNamed = !place.name.isEmpty
        let alike = SpotPlaces.alike(spot, among: copy.days?.spots ?? []).count
        AddDayLine(icon: "mappin", tint: isNamed ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(isNamed ? shortPlaceName(place.name) : area ?? L("地点未定")).font(AtlasStyle.Scale.body.weight(.medium)).foregroundStyle(isNamed || area != nil ? AtlasStyle.Palette.ink : AtlasStyle.Palette.soft)
                    .typeset(place.name, region: place.region).lineLimit(1).layoutPriority(1)
                let more = [isNamed ? area : nil, amongSeveral ? L("\(spot.count) 张") : nil].compactMap { $0 }
                if !more.isEmpty { Text(more.joined(separator: " · ")).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
            }
        } control: {
            Button(isNamed ? L("更改") : L("选择地点")) { open.toggle() }.buttonStyle(AtlasTintedButtonStyle(symbol: "chevron.down")).fixedSize().accessibilityIdentifier("add.spot.place")
                .atlasFloatingMenu(isPresented: $open, width: PlacePicker.width) {
                    PlacePicker(position: spot.position, current: isNamed ? place : nil, region: place.region, readCity: place.city, known: copy.days?.known ?? [], suggestion: spot.folder,
                                note: alike > 0 ? L("同一地点的另外 \(alike) 天也使用此地点") : nil) { value, better in
                        open = false; copy.choose(value, better: better, for: spot)
                    } chooseRegion: { code in
                        copy.choose(PhotoPlace(name: place.name, latitude: place.latitude, longitude: place.longitude, region: code), better: nil, for: spot)
                    }
                }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("add.spot")
    }
}

/// Photos without a position: where they were taken is asked once for the lot, as it also says which birds to expect.
struct AddRegionNote: View {
    /// Those an outing is made of.
    let spots: [PhotoSpot]
    @ObservedObject private var copy = PhotoCopyStatus.shared
    @State private var open = false
    var body: some View {
        let unknown = spots.filter { spot in spot.position == nil && SpotPlaces().place(of: spot, known: copy.days?.known ?? [], mapped: nil).region == nil }
        let region = copy.pending?.spots.region
        if !unknown.isEmpty {
            ImportNote(icon: "mappin", text: L("\(unknown.reduce(0) { $0 + $1.count }) 张照片没有位置信息，选择地区后按当地鸟种识别")) {
                Button(region.map { OutingRegions.name(code: $0) } ?? L("选择地区")) { open.toggle() }.buttonStyle(AtlasTintedButtonStyle(symbol: "chevron.down")).fixedSize().accessibilityIdentifier("add.region")
                    .atlasFloatingMenu(isPresented: $open, width: 280) {
                        PlaceRegionList(selected: region, known: (copy.days?.known ?? []).compactMap(\.region), back: nil) {} choose: { code in open = false; copy.pending?.spots.region = code }
                    }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("add.region.note")
        }
    }
}
