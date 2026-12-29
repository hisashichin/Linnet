import AppKit
import LinnetCore
import SwiftUI

/// Numbers of the year in review that several of its pages share: how things move, where they stand, what colours a year has.
enum ReviewMotion {
    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    static func smooth(_ x: Double) -> Double { let x = clamp(x); return x * x * (3 - 2 * x) }
    static func out(_ x: Double, _ power: Double = 3) -> Double { 1 - pow(1 - clamp(x), power) }
    /// A timing curve by its two handles, as CSS and Core Animation write them.
    struct Curve: Sendable {
        let a, b, c, d: Double
        init(_ a: Double, _ b: Double, _ c: Double, _ d: Double) { self.a = a; self.b = b; self.c = c; self.d = d }
        func callAsFunction(_ x: Double) -> Double {
            let x = clamp(x); if x <= 0 || x >= 1 { return x }
            func at(_ p: Double, _ q: Double, _ t: Double) -> Double { 3 * p * t * (1 - t) * (1 - t) + 3 * q * t * t * (1 - t) + t * t * t }
            var low = 0.0, high = 1.0, t = x
            for _ in 0..<18 { if at(a, c, t) < x { low = t } else { high = t }; t = (low + high) / 2 }
            return at(b, d, t)
        }
    }
    static let glide = Curve(0.42, 0, 0.08, 1), turn = Curve(0.45, 0, 0.2, 1), fly = Curve(0.42, 0, 0.3, 1), spin = Curve(0.16, 0.62, 0.14, 1)
    static let rise = Curve(0.16, 0.7, 0.24, 1), open = Curve(0.46, 0, 0.14, 1), come = Curve(0.22, 0.72, 0.16, 1), sink = Curve(0.42, 0, 0.72, 0.62)
    static let settle = Curve(0.16, 0.84, 0.3, 1), window = Curve(0.4, 0, 0.2, 1)
    /// The same number every time for the same thing, so a flock flies the same way twice.
    static func random(_ i: Int) -> Double { let s = sin(Double(i) * 127.1 + 11.7) * 43758.5453; return s - s.rounded(.down) }
}

/// Twelve columns that a page stands on. A module is as high as a column is wide; the picture is six modules high, the row under it one
/// more, two gutters below. Three sizes of type, by the width of the window.
struct ReviewGrid: Equatable {
    let size: CGSize
    /// 0, 1 or 2: a small, an ordinary and a large window.
    let step: Int
    let margin, gutter, column, top, foot, row: CGFloat
    init(_ size: CGSize) {
        self.size = size
        step = size.width < 1100 ? 0 : size.width < 1600 ? 1 : 2
        margin = max(48, min(96, (size.width * 0.05).rounded())); gutter = [12, 16, 24][step]
        column = (size.width - 2 * margin - 11 * gutter) / 12
        top = [72, 72, 88][step]
        foot = top + min(6 * column + 5 * gutter, size.height - top - 2 * gutter - column - 40)
        row = foot + 2 * gutter
    }
    var width: CGFloat { size.width }
    var height: CGFloat { size.height }
    var bottom: CGFloat { row + column }
    /// Drawings measured for the ordinary window are this much larger or smaller.
    var scale: CGFloat { [0.8, 1, 1.35][step] }
    func pick<T>(_ small: T, _ usual: T, _ large: T) -> T { [small, usual, large][step] }
    func x(_ column: Int) -> CGFloat { margin + CGFloat(column) * (self.column + gutter) }
    func span(_ columns: Int) -> CGFloat { CGFloat(columns) * column + CGFloat(columns - 1) * gutter }
    /// Baselines shared by the pages: the small title, the large number, the line under it and the quiet one under that.
    var titleLine: CGFloat { pick(88, 88, 108) }
    var numberLine: CGFloat { pick(192, 216, 272) }
    var leadLine: CGFloat { pick(232, 256, 320) }
    var noteLine: CGFloat { pick(256, 280, 352) }
    var titleSize: CGFloat { pick(17, 17, 22) }
    var numberSize: CGFloat { pick(108, 144, 184) }
    var unitSize: CGFloat { pick(26, 34, 43) }
    var leadSize: CGFloat { pick(17, 20, 26) }
    var noteSize: CGFloat { pick(13, 13, 16) }
}

/// How far the strokes of a line reach, measured from its origin. Type set by its boxes looks out of line where sizes differ, since every
/// glyph carries a little air at its sides; set by its strokes, a number and the words under it share one edge.
@MainActor enum ReviewInk {
    struct Edges { let left, right, top, bottom, advance: CGFloat; var width: CGFloat { right - left } }
    private static var known: [String: Edges] = [:]
    static func edges(_ text: String, size: CGFloat, weight: NSFont.Weight, tracking: CGFloat = 0) -> Edges {
        let key = "\(size)|\(weight.rawValue)|\(tracking)|\(text)"
        if let hit = known[key] { return hit }
        let string = NSMutableAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)])
        if tracking != 0, let last = text.indices.last { string.addAttribute(.tracking, value: tracking, range: NSRange(text.startIndex..<last, in: text)) }
        let line = CTLineCreateWithAttributedString(string), box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let value = Edges(left: box.minX, right: box.maxX, top: box.maxY, bottom: -box.minY, advance: CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        if known.count > 4000 { known = [:] }
        known[key] = value; return value
    }
}

/// One line of type, its strokes beginning (or ending) at `x` and its baseline on `y`. Stands in a top-leading `ZStack`.
struct ReviewLine: View {
    let text: String
    var styled: Text? = nil
    let size: CGFloat
    var weight: Font.Weight = .regular
    var tracking: CGFloat = 0
    var color = Color.white
    let x: CGFloat, y: CGFloat
    var trailing = false
    /// Longer than this is cut.
    var limit: CGFloat? = nil
    /// Measured by this instead, where the text itself changes (a number that counts).
    var measure: String? = nil
    var body: some View {
        let ink = ReviewInk.edges(measure ?? text, size: size, weight: weight.appKit, tracking: tracking), x = x, y = y, trailing = trailing
        spaced.font(.system(size: size, weight: weight)).foregroundStyle(color).lineLimit(1)
            .frame(maxWidth: limit, alignment: trailing ? .trailing : .leading).fixedSize(horizontal: limit == nil, vertical: true)
            .alignmentGuide(.leading) { d in trailing ? d.width - (ink.advance - ink.right) - x : ink.left - x }
            .alignmentGuide(.top) { $0[.firstTextBaseline] - y }
    }
    /// Closer set between its letters only. After the last one as well, the text's own box would end inside the last stroke, which is then
    /// cut off wherever the line is drawn by itself, as it is while it fades.
    private var spaced: Text {
        if let styled { return styled.tracking(tracking) }
        guard tracking != 0, text.count > 1 else { return Text(verbatim: text) }
        var line = AttributedString(text); line[line.startIndex..<line.index(beforeCharacter: line.endIndex)].tracking = tracking; return Text(line)
    }
}
extension Font.Weight {
    var appKit: NSFont.Weight {
        switch self { case .medium: .medium; case .semibold: .semibold; case .bold: .bold; case .heavy: .heavy; default: .regular }
    }
}

/// A year's colours: a bird for each, the same for everybody, round again after twenty-five (some life lists go back decades). Changing how many there are
/// changes the colours of years already looked back on.
struct ReviewPalette: Equatable, Sendable {
    let bird: String
    /// What the year is called after, in the language of the interface.
    var name: String {
        switch bird {
        case "linnet": L("赤胸朱顶雀")
        case "kingfisher": L("普通翠鸟")
        case "oriole": L("黑枕黄鹂")
        case "roller": L("蓝胸佛法僧")
        case "mandarin": L("鸳鸯")
        case "ibis": L("朱鹮")
        case "mallard": L("绿头鸭")
        case "redstart": L("北红尾鸲")
        case "bee-eater": L("栗喉蜂虎")
        case "hoopoe": L("戴胜")
        case "swamphen": L("紫水鸡")
        case "flycatcher": L("寿带")
        case "crane": L("丹顶鹤")
        case "purple-starling": L("紫辉椋鸟")
        case "white-eye": L("日本绣眼鸟")
        case "blackbird": L("乌鸫")
        case "azure-magpie": L("灰喜鹊")
        case "golden-pheasant": L("红腹锦鸡")
        case "white-throated-kingfisher": L("白胸翡翠")
        case "rosy-starling": L("粉红椋鸟")
        case "green-magpie": L("蓝绿鹊")
        case "blue-tit": L("青山雀")
        case "cock-of-the-rock": L("安第斯动冠伞鸟")
        case "blue-magpie": L("红嘴蓝鹊")
        case "pitta": L("仙八色鸫")
        default: bird
        }
    }
    let grounds: [UInt32], feathers: [UInt32]
    let quill: UInt32, eye: UInt32
    /// Its charts on the statistics page, on the light and on the dark card: the first feather's colour (where that is grey the crown's or
    /// the eye's), made only as much darker or lighter as it takes to be read there.
    let bars: (light: UInt32, dark: UInt32)
    static func == (a: Self, b: Self) -> Bool { a.bird == b.bird }

    static let all: [ReviewPalette] = [
        .init(bird: "linnet", grounds: [0x5B2A2F, 0x3F1D22], feathers: [0xC9414D, 0xA8663C, 0x8D5A52, 0xD9826F], quill: 0xF3E3CF, eye: 0xFFD9A8, bars: (0xC9414D, 0xDC525C)),
        .init(bird: "kingfisher", grounds: [0x0F4A5C, 0x0A3341], feathers: [0x1B8EA6, 0x2FB3C4, 0x146F8B, 0x59CBD0], quill: 0xE9F5F2, eye: 0xFF9A4A, bars: (0x1B8EA6, 0x2695AD)),
        .init(bird: "oriole", grounds: [0x5D4A12, 0x42330A], feathers: [0xD9A51F, 0xEFC443, 0xA97C14, 0xF0D274], quill: 0xFDF6DD, eye: 0x2A251A, bars: (0xAB8006, 0xD9A51F)),
        .init(bird: "roller", grounds: [0x3B3F7A, 0x282B57], feathers: [0x6D74C9, 0x8F97E0, 0x4F57A8, 0xA9B0EE], quill: 0xF0F0FB, eye: 0xFFB86B, bars: (0x6D74C9, 0x757DD2)),
        .init(bird: "mandarin", grounds: [0x1F4A45, 0x143430], feathers: [0xD8783A, 0xB9552F, 0x2F7F74, 0xE9B872], quill: 0xFBEEDB, eye: 0xF4EFE4, bars: (0xCB6C2C, 0xD8783A)),
        .init(bird: "ibis", grounds: [0x6A3442, 0x4A222E], feathers: [0xEE9FA6, 0xD97786, 0xC45A63, 0xF6C3BF], quill: 0xFFF0EC, eye: 0xFFE08A, bars: (0xCB6572, 0xEE9FA6)),
        .init(bird: "mallard", grounds: [0x26463A, 0x182F27], feathers: [0x2F8F63, 0x1F6F51, 0x8A6A4C, 0x5FB488], quill: 0xEEF4EA, eye: 0xF1C84B, bars: (0x2F8F63, 0x3D9B6E)),
        .init(bird: "redstart", grounds: [0x3A3A40, 0x26262B], feathers: [0xD9732E, 0xB8562A, 0x8F8F97, 0xEAA066], quill: 0xF3EFE9, eye: 0xFFF4DC, bars: (0xD06B24, 0xD9732E)),
        .init(bird: "bee-eater", grounds: [0x1F4D5B, 0x13353F], feathers: [0x3FA66B, 0x2B86A8, 0x9C4A2F, 0x7CC48A], quill: 0xEEF7EE, eye: 0xFFD25E, bars: (0x2E985E, 0x3FA66B)),
        .init(bird: "hoopoe", grounds: [0x5A3F34, 0x3D2A22], feathers: [0xE0A07A, 0xC57F58, 0x8A6656, 0xF0C3A2], quill: 0xFFF3E6, eye: 0x2A211D, bars: (0xC46E35, 0xE0A07A)),
        .init(bird: "swamphen", grounds: [0x33305F, 0x221F43], feathers: [0x5A55B8, 0x3D6FC0, 0x7D6FD0, 0x4A9AC0], quill: 0xEEEEFB, eye: 0xFF6F5A, bars: (0x5A55B8, 0x7977DE)),
        .init(bird: "flycatcher", grounds: [0x4D2F27, 0x331E19], feathers: [0xB5613A, 0x8F4528, 0x5B6B8C, 0xD79068], quill: 0xFBF0E8, eye: 0xCFE0FF, bars: (0xB5613A, 0xC16C45)),
        .init(bird: "crane", grounds: [0x30363D, 0x1E2328], feathers: [0x98A2AB, 0xC63A3C, 0x6C7681, 0xBFC7CE], quill: 0xF4F1EA, eye: 0xF0706B, bars: (0xC63A3C, 0xDE5150)),
        .init(bird: "purple-starling", grounds: [0x46215A, 0x2F143F], feathers: [0x9A48B4, 0xC07AD0, 0x6C2F8C, 0xD8A6E0], quill: 0xF8ECFA, eye: 0xFFD76A, bars: (0x9A48B4, 0xB25FCC)),
        .init(bird: "white-eye", grounds: [0x46501A, 0x2F360F], feathers: [0xA9B734, 0xC9D362, 0x7E8C25, 0xDDE296], quill: 0xFBFBE4, eye: 0xFFFFFF, bars: (0x828E00, 0xA9B734)),
        .init(bird: "blackbird", grounds: [0x202125, 0x121316], feathers: [0x4A4E5A, 0x6A7080, 0x363A46, 0x8C93A3], quill: 0xE9E7E2, eye: 0xFF9E2C, bars: (0xC37303, 0xFF9E2C)),
        .init(bird: "azure-magpie", grounds: [0x3D5870, 0x293D50], feathers: [0x86B4DB, 0xB4D0E8, 0xB9A897, 0x6A98C4], quill: 0xF6F4EF, eye: 0x23272E, bars: (0x3C8DCA, 0x86B4DB)),
        .init(bird: "golden-pheasant", grounds: [0x6A2410, 0x481608], feathers: [0xEBA91F, 0xD93A1E, 0xF4CB5C, 0x2B7566], quill: 0xFFF3D2, eye: 0xFFF3D2, bars: (0xB17D04, 0xEBA91F)),
        .init(bird: "white-throated-kingfisher", grounds: [0x4A2618, 0x32180E], feathers: [0x22A6CC, 0x77CCE2, 0xA55A38, 0x1681A6], quill: 0xFBF0E6, eye: 0xF4603C, bars: (0x0091B5, 0x22A6CC)),
        .init(bird: "rosy-starling", grounds: [0x2F2833, 0x1E1922], feathers: [0xE99AAC, 0xC8748A, 0x57505F, 0xF3C3CC], quill: 0xFBEEF0, eye: 0xF3C3CC, bars: (0xCA6680, 0xE99AAC)),
        .init(bird: "green-magpie", grounds: [0x1F5230, 0x133A20], feathers: [0x63C870, 0xA3E0A0, 0x9C3530, 0x3DA257], quill: 0xF1FAEC, eye: 0xFF8F73, bars: (0x309944, 0x63C870)),
        .init(bird: "blue-tit", grounds: [0x1F4472, 0x143052], feathers: [0x4A8AD0, 0xF2CE3C, 0x86B6E8, 0x2F69AE], quill: 0xF5F8FC, eye: 0xF2CE3C, bars: (0x4788CF, 0x4A8AD0)),
        .init(bird: "cock-of-the-rock", grounds: [0x7A3008, 0x551F04], feathers: [0xF4742C, 0xFF9C5C, 0xD1541A, 0x3A3436], quill: 0xFFF0E2, eye: 0xFFF0E2, bars: (0xDD5F07, 0xF4742C)),
        .init(bird: "blue-magpie", grounds: [0x1C2F63, 0x121F45], feathers: [0x3E6CC8, 0x6E98E6, 0xE65A42, 0xA8C2F0], quill: 0xF1F4FC, eye: 0xE65A42, bars: (0x3E6CC8, 0x5383E1)),
        .init(bird: "pitta", grounds: [0x1B4A42, 0x10322C], feathers: [0x2FA078, 0x34B8D6, 0xE9C692, 0xD6483C], quill: 0xF6F6E6, eye: 0xFFE08A, bars: (0x099A6F, 0x2FA078)),
    ]
    static func of(year: Int) -> ReviewPalette { all[((year - 2026) % all.count + all.count) % all.count] }

    static func blend(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        func part(_ shift: UInt32) -> UInt32 { UInt32((ReviewMotion.mix(Double(a >> shift & 255), Double(b >> shift & 255), t)).rounded()) << shift }
        return part(16) | part(8) | part(0)
    }
    /// Darker than either ground: the shade behind words, the paper's ink.
    var deep: UInt32 { Self.blend(grounds[1], 0x000000, 0.3) }
    /// The four tones a photo's light is turned into, dark to bright.
    var tones: [UInt32] { [deep, Self.blend(grounds[1], grounds[0], 0.5), Self.blend(grounds[0], feathers[0], 0.3), Self.blend(feathers[1], feathers[0], 0.25)] }
    var land: UInt32 { Self.blend(grounds[0], feathers[3], 0.38) }
    var glow: UInt32 { Self.blend(grounds[0], feathers[3], 0.36) }
    /// What stands out against the ground: the eye, or where a year's eye is dark, its quill.
    var bright: UInt32 { (Double(eye >> 16 & 255) + Double(eye >> 8 & 255) + Double(eye & 255)) / 3 > 120 ? eye : quill }
    var paper: UInt32 { 0xF5EBDB }
    /// The one colour that stands for the year where a single feather does (an atlas cell without a photo): its first feather's, made
    /// lighter on a dark ground and darker on a light one until it can be told from it.
    func mark(dark: Bool) -> UInt32 {
        let ground: UInt32 = dark ? 0x232323 : 0xF5F5F5, least = dark ? 2.6 : 2.0
        var color = feathers[0], step = 0.0
        while Self.contrast(color, ground) < least, step < 1 { step += 0.1; color = Self.blend(feathers[0], dark ? 0xFFFFFF : grounds[0], step) }
        return color
    }
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double { let x = light(a), y = light(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
    /// Relative luminance, 0 to 1.
    static func light(_ c: UInt32) -> Double {
        [(16, 0.2126), (8, 0.7152), (0, 0.0722)].reduce(0) { sum, part in
            let v = Double(c >> UInt32(part.0) & 255) / 255
            return sum + part.1 * (v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4))
        }
    }
    var chart: Color { AtlasStyle.Palette.adaptive(dark: bars.dark, light: bars.light) }
    func feather(_ i: Int) -> Color { Color(review: feathers[((i % 4) + 4) % 4]) }
    var ground: LinearGradient { LinearGradient(colors: grounds.map { Color(review: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing) }
}
extension Color {
    init(review hex: UInt32, _ opacity: Double = 1) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, opacity: opacity)
    }
}

/// Calls back on every frame of the screen until it is told to stop. Times are in milliseconds since it began.
@MainActor final class ReviewRunner: NSObject {
    private var link: CADisplayLink?
    private var began: CFTimeInterval?
    private var step: ((Double) -> Bool)?, end: (() -> Void)?
    var isRunning: Bool { step != nil }
    /// `step` gives back whether there is more to come.
    func run(_ step: @escaping (Double) -> Bool, end: @escaping () -> Void = {}) {
        self.step = step; self.end = end; began = nil
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { finish(); return }
        if link == nil, let screen = ReviewWindowLayer.current?.window?.screen ?? NSScreen.main {
            let made = screen.displayLink(target: self, selector: #selector(tick(_:)))
            made.add(to: .main, forMode: .common); link = made
        }
        if link == nil { finish() }
    }
    /// Straight to how it ends.
    func finish() { let end = end; stop(); end?() }
    func stop() { step = nil; end = nil; began = nil; link?.invalidate(); link = nil }
    @objc private func tick(_ link: CADisplayLink) {
        guard let step else { return }
        let now = link.targetTimestamp
        if began == nil { began = now }
        if !step((now - began!) * 1000) { finish() }
    }
}

/// The light of a photo over a whole page: the photo out of focus, its light and dark turned into the year's four tones, and a little of its
/// own colours laid softly over that. Drawn small and enlarged; it has no detail to lose.
enum ReviewLight {
    static let side = (width: 160, height: 100)
    static func make(_ photo: CGImage, palette: ReviewPalette) -> CGImage? {
        let (w, h) = side, bytes = w * 4
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bytes, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = context.data?.bindMemory(to: UInt8.self, capacity: bytes * h) else { return nil }
        let scale = max(CGFloat(w) / CGFloat(photo.width), CGFloat(h) / CGFloat(photo.height)) * 1.14
        let box = CGRect(x: (CGFloat(w) - CGFloat(photo.width) * scale) / 2, y: (CGFloat(h) - CGFloat(photo.height) * scale) / 2, width: CGFloat(photo.width) * scale, height: CGFloat(photo.height) * scale)
        context.interpolationQuality = .medium; context.draw(photo, in: box)
        var plane = [[Float]](repeating: [Float](repeating: 0, count: w * h), count: 3)
        for i in 0..<w * h { for c in 0..<3 { plane[c][i] = Float(data[i * 4 + c]) / 255 } }
        // Three passes of a box are as good as a lens out of focus.
        for c in 0..<3 { for _ in 0..<3 { blur(&plane[c], w, h, 7) } }
        let tones = palette.tones.map { [Float($0 >> 16 & 255) / 255, Float($0 >> 8 & 255) / 255, Float($0 & 255) / 255] }
        for i in 0..<w * h {
            let r = plane[0][i], g = plane[1][i], b = plane[2][i], light = 0.3 * r + 0.59 * g + 0.11 * b
            let at = min(2.999, max(0, light * 3)), k = Int(at), t = at - Float(k)
            for (c, own) in [r, g, b].enumerated() {
                let ground = tones[k][c] + (tones[k + 1][c] - tones[k][c]) * t
                let source = min(1, max(0, (light + (own - light) * 1.3) * 0.9))
                let lift = ground <= 0.25 ? ((16 * ground - 12) * ground + 4) * ground : ground.squareRoot()
                let soft = source <= 0.5 ? ground - (1 - 2 * source) * ground * (1 - ground) : ground + (2 * source - 1) * (lift - ground)
                data[i * 4 + c] = UInt8(min(255, max(0, (ground + (soft - ground) * 0.55) * 255)))
            }
        }
        return context.makeImage()
    }
    private static func blur(_ p: inout [Float], _ w: Int, _ h: Int, _ r: Int) {
        var q = p; let k = 1 / Float(2 * r + 1)
        for y in 0..<h {
            var sum: Float = 0; for d in -r...r { sum += p[y * w + min(w - 1, max(0, d))] }
            for x in 0..<w { q[y * w + x] = sum * k; sum += p[y * w + min(w - 1, x + r + 1)] - p[y * w + max(0, x - r)] }
        }
        for x in 0..<w {
            var sum: Float = 0; for d in -r...r { sum += q[min(h - 1, max(0, d)) * w + x] }
            for y in 0..<h { p[y * w + x] = sum * k; sum += q[min(h - 1, y + r + 1) * w + x] - q[max(0, y - r) * w + x] }
        }
    }
}

/// Shades that begin and end without an edge.
enum ReviewShade {
    static func stops(_ color: UInt32, from a: Double, to b: Double, between start: CGFloat = 0, and end: CGFloat = 1) -> [Gradient.Stop] {
        (0...12).map { i in
            let t = Double(i) / 12, e = t * t * t * (t * (t * 6 - 15) + 10)
            return .init(color: Color(review: color, ReviewMotion.mix(a, b, e)), location: start + (end - start) * CGFloat(t))
        }
    }
}

extension View {
    /// Stands with its first baseline on `y` and its left edge at `x`, moved by the air its first glyph has.
    func reviewPlaced(x: CGFloat, baseline y: CGFloat, ink: CGFloat = 0) -> some View {
        alignmentGuide(.leading) { _ in ink - x }.alignmentGuide(.top) { $0[.firstTextBaseline] - y }
    }
}

/// How much more or fewer than the year before. The signs are drawn, as long and as thick as each other, which those of the font are not.
struct ReviewDelta: View {
    let value: Int
    let size: CGFloat
    let palette: ReviewPalette
    var body: some View {
        if value == 0 { Text(L("持平")).font(.system(size: size)).foregroundStyle(.white.opacity(0.62)) }
        else {
            let color = value > 0 ? Color(review: palette.bright) : .white.opacity(0.55), side = size * 1.15 * 0.6
            HStack(alignment: .firstTextBaseline, spacing: size * 0.08) {
                Path { p in
                    p.move(to: CGPoint(x: side * 0.1, y: side / 2)); p.addLine(to: CGPoint(x: side * 0.9, y: side / 2))
                    if value > 0 { p.move(to: CGPoint(x: side / 2, y: side * 0.1)); p.addLine(to: CGPoint(x: side / 2, y: side * 0.9)) }
                }
                .stroke(color, style: StrokeStyle(lineWidth: side * 0.175, lineCap: .round)).frame(width: side, height: side)
                .alignmentGuide(.firstTextBaseline) { $0.height + size * 0.063 }
                Text(verbatim: abs(value).grouped).font(.system(size: size * 1.15, weight: .semibold)).foregroundStyle(color)
            }
            .accessibilityElement().accessibilityLabel(value > 0 ? L("增加 \(value)") : L("减少 \(-value)"))
        }
    }
}

/// A row of choices at the foot of a page: a line over each, lit over the one that shows, its name and a few quiet words.
struct ReviewChoice: View {
    let grid: ReviewGrid
    let title: String, note: String
    let lit: CGFloat
    let on: Bool
    let x: CGFloat, width: CGFloat
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topLeading) {
                Color.clear
                ReviewBar(lit: lit)
                ReviewLine(text: title, size: grid.leadSize, weight: .semibold, color: .white.opacity(on || hovered ? 1 : 0.62), x: 0, y: grid.pick(28, 32, 42), limit: width)
                ReviewLine(text: note, size: grid.pick(11.5, 12, 15), color: .white.opacity(on || hovered ? 0.79 : 0.5), x: 0, y: grid.pick(48, 55.5, 70), limit: width)
            }
            .contentShape(.rect)
        }
        .buttonStyle(ReviewPlainStyle()).onHover { hovered = $0 }.frame(width: width, height: grid.column).offset(x: x, y: grid.row)
    }
}
struct ReviewBar: View {
    let lit: CGFloat
    var body: some View {
        GeometryReader { g in
            Capsule().fill(.white.opacity(0.22)).overlay(alignment: .leading) { Capsule().fill(.white).frame(width: max(0, g.size.width * min(1, lit))) }
        }
        .frame(height: 2)
    }
}
/// A part of a page that is worked out again only when what it reads has changed. While the picture moves the words stay as they are; as one
/// view, a page made all its type and buttons anew on every frame.
@MainActor final class ReviewSignal: ObservableObject { func send() { objectWillChange.send() } }
struct ReviewPart<Content: View>: View {
    @ObservedObject var signal: ReviewSignal
    @ViewBuilder let content: () -> Content
    init(_ signal: ReviewSignal, @ViewBuilder content: @escaping () -> Content) { self.signal = signal; self.content = content }
    var body: some View { content() }
}
/// Nothing of the system's own: the review draws what a button looks like itself.
struct ReviewPlainStyle: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.75 : 1) } }

/// The dark plate that says what is under the pointer.
struct ReviewPlate<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 12).padding(.vertical, 10).background(Color(review: 0x292929), in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.1), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.45), radius: 14, y: 8).fixedSize().allowsHitTesting(false)
    }
}
