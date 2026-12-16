import SwiftUI

/// Lightroom's basic panel, reduced to what helps see a bird: exposure, highlights for a white one and shadows for a dark
/// one, all starting in the middle.
struct DeskAdjustPanel: View {
    @Binding var adjustment: DeskAdjustment
    let burstCount: Int
    let automatic: () -> Void
    let applyToBurst: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("调整画面").font(AtlasStyle.Scale.body.weight(.semibold)).foregroundStyle(AtlasStyle.Palette.ink)
                Spacer(minLength: 8)
                Button("自动", action: automatic)
                    .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.ink, symbol: "wand.and.stars", height: 24)).accessibilityIdentifier("desk.adjust.auto")
                Button("还原") { adjustment = DeskAdjustment() }
                    .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.ink, symbol: "arrow.uturn.backward", height: 24))
                    .disabled(adjustment.isNeutral).accessibilityIdentifier("desk.adjust.reset")
            }
            .padding(.bottom, 10)
            DeskSlider(title: "曝光", value: $adjustment.exposure, range: 5, step: 0.05) { $0 == 0 ? "0" : String(format: "%+.2f", $0) }
            DeskSlider(title: "高光", value: $adjustment.highlights)
            DeskSlider(title: "阴影", value: $adjustment.shadows)
            if burstCount > 1 {
                Button("用于整组", action: applyToBurst)
                    .buttonStyle(AtlasTintedButtonStyle(tint: AtlasStyle.Palette.ink, symbol: "square.stack", height: 22))
                    .frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 8)
                    .atlasTooltip("将此照片的调整应用到本组 \(burstCount) 张").accessibilityIdentifier("desk.adjust.burst")
            }
        }
        .padding(16).frame(width: 320)
    }
}

/// A thin track and a small ring, as in Lightroom: the ring lights up once moved from the middle, the name and value with it.
/// Drag anywhere on the track; double-click the name to return to the middle.
struct DeskSlider: View {
    let title: String
    @Binding var value: Double
    var range = 100.0
    var step = 1.0
    var format: (Double) -> String = { $0 == 0 ? "0" : String(format: "%+.0f", $0) }
    @State private var dragging = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let knob: CGFloat = 12
    private var changed: Bool { value != 0 }
    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(AtlasStyle.Scale.body).foregroundStyle(changed ? AtlasStyle.Palette.ink : AtlasStyle.Palette.soft)
                .lineLimit(1).frame(width: 64, alignment: .leading)
                .contentShape(.rect).onTapGesture(count: 2) { value = 0 }
            GeometryReader { proxy in
                let width = proxy.size.width, travel = width - Self.knob
                let x = Self.knob / 2 + travel * CGFloat((value + range) / (2 * range))
                ZStack(alignment: .leading) {
                    // The track breaks around the ring instead of running under it.
                    Capsule().fill(AtlasStyle.Palette.ink.opacity(0.22)).frame(width: max(0, x - Self.knob / 2 - 3), height: 2)
                    Capsule().fill(AtlasStyle.Palette.ink.opacity(0.22)).frame(width: max(0, width - x - Self.knob / 2 - 3), height: 2)
                        .offset(x: x + Self.knob / 2 + 3)
                    Circle().strokeBorder(changed || dragging ? AtlasStyle.Palette.ink : AtlasStyle.Palette.ink.opacity(0.55), lineWidth: 2)
                        .background(Circle().fill(dragging ? AtlasStyle.Palette.ink : .clear))
                        .frame(width: Self.knob, height: Self.knob)
                        .scaleEffect(dragging || hovered ? 1.15 : 1)
                        .offset(x: x - Self.knob / 2)
                }
                // The whole track takes the pointer, not just the part the drawn pieces happen to cover.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragging = true
                        let fraction = Double(min(1, max(0, (drag.location.x - Self.knob / 2) / max(1, travel))))
                        let next = ((fraction * 2 - 1) * range / step).rounded() * step
                        if next != value { value = next }
                    }
                    .onEnded { _ in dragging = false })
            }
            .frame(height: 22)
            Text(format(value)).font(AtlasStyle.Scale.body).monospacedDigit()
                .foregroundStyle(changed ? AtlasStyle.Palette.ink : AtlasStyle.Palette.soft).frame(width: 46, alignment: .trailing)
        }
        .frame(height: 30)
        .onHover { hovered = $0 }
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: hovered)
        .animation(AtlasStyle.Motion.curve(AtlasStyle.Motion.highlight, reduceMotion: reduceMotion), value: dragging)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title).accessibilityValue(format(value))
        .accessibilityAdjustableAction { direction in
            let delta = range / 20 * (direction == .increment ? 1 : -1)
            value = min(range, max(-range, ((value + delta) / step).rounded() * step))
        }
    }
}
