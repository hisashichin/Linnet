import AppKit
import LinnetCore
import SwiftUI
import UniformTypeIdentifiers

/// 导出图片: the pages of the year have become a set of stamps. The one of the whole year rises, and from behind it the others open like
/// the tail on the first page. The one that is chosen comes forward with its ground: that is exactly what is written to the file.
@MainActor final class ReviewStampsModel: ObservableObject {
    typealias Shape = ReviewStamp.Shape
    /// Where a stamp is; a picture is told by its long side, for an upright one turned by a right angle is just as large as one on its side.
    struct Pose { var x, y, turn, long: CGFloat; var gone = 0.0
        static func mix(_ a: Pose, _ b: Pose, _ t: Double) -> Pose { let m = { (p: CGFloat, q: CGFloat) in p + (q - p) * CGFloat(t) }; return Pose(x: m(a.x, b.x), y: m(a.y, b.y), turn: m(a.turn, b.turn), long: m(a.long, b.long), gone: a.gone + (b.gone - a.gone) * t) }
    }
    /// The sizes for one shape: alone, the first in the tail and the others; the angle between them, how far out they stand and about what.
    private struct Form { var alone, first, other, angle, reach, lift, foot: CGFloat
        static func mix(_ a: Form, _ b: Form, _ t: Double) -> Form { let m = { (p: CGFloat, q: CGFloat) in p + (q - p) * CGFloat(t) }; return Form(alone: m(a.alone, b.alone), first: m(a.first, b.first), other: m(a.other, b.other), angle: m(a.angle, b.angle), reach: m(a.reach, b.reach), lift: m(a.lift, b.lift), foot: m(a.foot, b.foot)) }
    }
    private struct Step { let from: [Pose]; let was: Int?; let a, b: Form; let turnedFrom, turnedTo: Double; let stays: Bool; var under = false; var start: Pose? }

    let source: ReviewStampSource, kinds: [ReviewStamp.Kind]
    private(set) var grid = ReviewGrid(CGSize(width: 1280, height: 800))
    private(set) var poses: [Pose] = [] { didSet { picture.send() } }
    /// 0 upright, 1 on its side; half way the other picture takes over on the same paper.
    private(set) var turned = 0.0
    @Published private(set) var chosen: Int?
    @Published private(set) var shape = Shape.tall
    @Published var showsName = true
    @Published var lifted: Int?
    /// How far the words have come the first time.
    private(set) var time = 1e9 { didSet { if time != oldValue { text.send() } } }
    @Published private(set) var order: [Double] = []
    @Published private(set) var said: Said?
    enum Said: Equatable { case exported, copied }
    @Published private(set) var images: [String: CGImage] = [:]
    /// The long side the pictures are made for.
    private(set) var full: CGFloat = 700
    private var form = Form(alone: 1, first: 1, other: 1, angle: 1, reach: 1, lift: 0, foot: 0), step: Step?, top = 40.0, saying: Task<Void, Never>?
    var isChanging: Bool { step != nil }
    /// Said when the picture has moved, and when the words have changed: what follows the one is not made again for the other.
    let picture = ReviewSignal(), text = ReviewSignal()
    let runner = ReviewRunner()

    init(_ source: ReviewStampSource) { self.source = source; kinds = source.kinds; layout(grid); rest() }
    static func key(_ i: Int, _ shape: Shape) -> String { "\(i)\(shape)" }
    /// The shadow under a stamp, drawn once: cast anew for six turning stamps it cost more than everything else on the page.
    static let room: CGFloat = 72
    private var shades: [Shape: (full: CGFloat, image: CGImage)] = [:]
    func shade(_ shape: Shape) -> CGImage? {
        if let known = shades[shape], known.full == full { return known.image }
        let k = full / 1500, size = CGSize(width: shape.paper.width * k, height: shape.paper.height * k), color = Color(review: source.content.palette.deep)
        let renderer = ImageRenderer(content: Rectangle().fill(color).padding(8 * k).shadow(color: color.opacity(0.5), radius: 22, y: 18).frame(width: size.width, height: size.height).padding(Self.room)); renderer.scale = 1
        guard let image = renderer.cgImage else { return nil }
        shades[shape] = (full, image); return image
    }

    /// All twelve, one after another with room between for whatever else moves.
    func load(calm: @MainActor () async -> Void) async {
        let scale = max(0.6, min(2, full / 1500 * 2))
        for shape in [Shape.tall, .wide] { for (i, kind) in kinds.enumerated() where images[Self.key(i, shape)] == nil {
            if Task.isCancelled { return }
            await calm(); try? await Task.sleep(for: .milliseconds(30))
            images[Self.key(i, shape)] = source.image(kind, shape, scale: scale)
        } }
    }

    // MARK: Where they stand

    private var middle: CGPoint { let x0 = grid.x(3); return CGPoint(x: (x0 + grid.width - grid.margin) / 2, y: (grid.top + grid.bottom) / 2) }
    private var room: CGSize { CGSize(width: grid.width - grid.margin - grid.x(3), height: grid.bottom - grid.top) }
    func layout(_ grid: ReviewGrid) { self.grid = grid; full = max(makeForm(.tall).alone, makeForm(.wide).alone) }
    private func makeForm(_ shape: Shape) -> Form {
        let u = min(room.width / 860, room.height / 681), n = CGFloat(kinds.count), tall = shape == .tall
        let first: CGFloat = tall ? 446 : 296, other: CGFloat = tall ? 336 : 212, reach: CGFloat = (tall ? 350 : 326) * u, spread: CGFloat = tall ? 44.5 : 45, seen: CGFloat = tall ? 0.665 : 0.74
        let angle = min(26, 2 * spread / max(1, n - 2)), oh = other * u, fh = first * u, k: CGFloat = tall ? 1500 / 1300 : 1500 / 800, lift = -reach - oh / 2 + seen * oh + fh / 2, whole = seen * oh + fh
        return Form(alone: tall ? room.height : min(room.width * 0.97, room.height * 1.5), first: fh * k, other: oh * k, angle: angle, reach: reach, lift: lift, foot: middle.y - whole / 2 + reach + oh / 2)
    }
    /// The first stands in the middle, the others to both sides of it, the months behind it.
    private func side(_ i: Int) -> CGFloat {
        if i == 0 { return 0 }
        let order = [1, 2, 4, 3, 5].filter { k in kinds.contains { $0.rawValue == k } }; return CGFloat(order.firstIndex(of: kinds[i].rawValue) ?? 0) - CGFloat(order.count - 1) / 2
    }
    private func size(_ f: Form, _ i: Int) -> CGFloat { i == 0 ? f.first : f.other }
    /// `open` 0: all of them behind the first.
    private func inTail(_ f: Form, _ i: Int, _ open: Double = 1, _ out: Double? = nil) -> Pose {
        let y0 = f.foot + f.lift, out = CGFloat(out ?? open); if i == 0 { return Pose(x: middle.x, y: y0, turn: 0, long: f.first) }
        let a = side(i) * f.angle * CGFloat(open), r = a * .pi / 180; return Pose(x: middle.x + sin(r) * f.reach * out, y: y0 + (f.foot - cos(r) * f.reach - y0) * out, turn: a, long: f.other)
    }
    private func alone(_ f: Form) -> Pose { Pose(x: middle.x, y: middle.y, turn: 0, long: f.alone) }
    private func below(_ f: Form, _ i: Int, _ long: CGFloat) -> Pose { let a = side(i); return Pose(x: middle.x + a * room.width * 0.15, y: grid.height + long * 0.5 + grid.height * 0.16, turn: a * 7, long: long) }
    private func goal(_ f: Form, _ i: Int) -> Pose { chosen == nil ? inTail(f, i) : i == chosen ? alone(f) : below(f, i, size(f, i)) }
    private func depth(_ i: Int) -> Double { i == 0 ? 30 : 20 - Double(abs(side(i)) * 2) }

    // MARK: Moving

    /// The first time: one rises, and the others open from behind it to both sides.
    func tour(at t: Double) -> Bool {
        form = makeForm(shape); let open = ReviewMotion.open((t - 520) / 1500), out = ReviewMotion.open((t - 440) / 1300), up = (1 - ReviewMotion.rise(t / 1000)) * (grid.height - form.foot - form.lift + form.first * 0.6)
        poses = kinds.indices.map { var p = inTail(form, $0, open, out); p.y += up; return p }; let depths = kinds.indices.map(depth); if order != depths { order = depths }; time = t
        return t < 2300
    }
    func rest() {
        runner.stop(); form = makeForm(shape); turned = shape == .wide ? 1 : 0; poses = kinds.indices.map { goal(form, $0) }
        order = kinds.indices.map { $0 == chosen ? 40 : depth($0) }; top = 40; time = 1e9; step = nil
    }
    func choose(_ next: Int?) { go(next, shape) }
    func turn(_ next: Shape) { go(chosen, next) }
    private func go(_ next: Int?, _ shape: Shape) {
        guard next != chosen || shape != self.shape else { return }
        if time < 1e8 { rest() }
        let was = chosen; var from = poses; chosen = next; self.shape = shape; lifted = nil
        let b = makeForm(shape); var made = Step(from: from, was: was, a: form, b: b, turnedFrom: turned, turnedTo: shape == .wide ? 1 : 0, stays: was == next)
        if let next, let was, next != was { made.under = true; var p = below(b, next, b.alone); p.x = middle.x; p.turn = next > was ? 7 : -7; made.start = p; top += 1; order[next] = top }
        else if let next { top += 1; order[next] = top }
        if next == nil, let was { top = 40; order = kinds.indices.map(depth); for i in kinds.indices where i != was { from[i] = below(b, i, size(b, i)) }; made = Step(from: from, was: was, a: form, b: b, turnedFrom: turned, turnedTo: made.turnedTo, stays: false) }
        step = made
        runner.run({ [weak self] (t: Double) -> Bool in self?.move(t) ?? false }, end: { [weak self] in self?.rest() })
    }
    private func move(_ t: Double) -> Bool {
        guard let s = step else { return false }
        if s.stays {
            // The shape changes: one stamp turns where it is; the tail closes first, turns as one, and opens again.
            if chosen != nil { let e = ReviewMotion.turn(t / 760); form = .mix(s.a, s.b, e); turned = ReviewMotion.mix(s.turnedFrom, s.turnedTo, e); poses = kinds.indices.map { .mix(s.from[$0], goal(form, $0), e) }; return t < 780 }
            let e = ReviewMotion.turn((t - 300) / 640), closed = ReviewMotion.open(t / 520), open = ReviewMotion.open((t - 700) / 900); form = .mix(s.a, s.b, e); turned = ReviewMotion.mix(s.turnedFrom, s.turnedTo, e)
            poses = kinds.indices.map { .mix(s.from[$0], inTail(form, $0, open), closed) }; return t < 1620
        }
        form = s.b; turned = ReviewMotion.mix(s.turnedFrom, s.turnedTo, ReviewMotion.turn(t / 500))
        poses = kinds.indices.map { i in
            let a = s.from[i], b = goal(form, i)
            if let chosen {
                if i == chosen { return s.under ? .mix(s.start ?? a, b, ReviewMotion.come(t / 820)) : .mix(a, b, ReviewMotion.turn((t - 40) / 860)) }
                if i == s.was { if t >= 900 { return b }; var p = alone(form); p.long = a.long + (form.alone * 0.95 - a.long) * CGFloat(ReviewMotion.smooth(t / 420)); p.gone = ReviewMotion.smooth(t / 360); return p }
                return .mix(a, b, ReviewMotion.sink((t - Double(abs(i - chosen)) * 18) / 560))
            }
            // Back to the tail: the one in front finds its place, the others come up round it.
            return i == s.was ? .mix(a, b, ReviewMotion.turn(t / 860)) : .mix(a, b, ReviewMotion.come((t - 90 - Double(abs(i - (s.was ?? 0))) * 34) / 860))
        }
        return t < (chosen != nil ? 900 : 1140)
    }

    // MARK: Out of the App

    private var name: String? { showsName && !source.content.person.isEmpty ? source.content.person : nil }
    func fileName(_ i: Int) -> String { "\(source.content.review.year)-\(i + 1)-\(source.title(kinds[i])).jpg" }
    private func data(_ i: Int) -> Data? {
        guard let image = source.sheet(kinds[i], shape, name: name) else { return nil }
        let data = NSMutableData(); guard let out = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary); return CGImageDestinationFinalize(out) ? data as Data : nil
    }
    private var wanted: [Int] { chosen.map { [$0] } ?? Array(kinds.indices) }
    /// A picture as a file of its own, for what is dragged or copied; kept where dragged photos are, and gone the day after.
    func file(_ i: Int) -> URL? {
        let folder = PhotoDragFile.folder.appendingPathComponent(UUID().uuidString, isDirectory: true), url = folder.appendingPathComponent(fileName(i))
        guard let data = data(i), (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil, (try? data.write(to: url)) != nil else { return nil }
        return url
    }
    func copy(to board: NSPasteboard = .general) {
        let items = wanted.compactMap { i -> NSPasteboardItem? in
            guard let url = file(i) else { return nil }
            let item = NSPasteboardItem(); item.setString(url.absoluteString, forType: .fileURL)
            if wanted.count == 1, let data = try? Data(contentsOf: url) { item.setData(data, forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier)); if let tiff = NSImage(data: data)?.tiffRepresentation { item.setData(tiff, forType: .tiff) } }
            return item
        }
        guard !items.isEmpty else { return }
        board.clearContents(); board.writeObjects(items); say(.copied)
    }
    func export(from window: NSWindow?) {
        let list = wanted
        if list.count == 1 {
            let panel = NSSavePanel(); panel.nameFieldStringValue = fileName(list[0]); panel.allowedContentTypes = [.jpeg]; panel.title = L("导出图片")
            show(panel, window) { [weak self] url in self?.write([(list[0], url)]) }
        } else {
            let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true; panel.title = L("导出图片"); panel.message = L("选择存放 \(list.count) 张图片的文件夹。"); panel.prompt = L("导出")
            show(panel, window) { [weak self] folder in guard let self else { return }; write(list.map { ($0, Self.free(folder.appendingPathComponent(self.fileName($0)))) }) }
        }
    }
    private func show(_ panel: NSSavePanel, _ window: NSWindow?, _ then: @escaping (URL) -> Void) {
        let done: (NSApplication.ModalResponse) -> Void = { if $0 == .OK, let url = panel.url { then(url) } }
        if let window { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }
    /// Another name where there is a file already: nothing is written over without asking.
    static func free(_ url: URL) -> URL {
        var next = url, i = 2; let folder = url.deletingLastPathComponent(), stem = url.deletingPathExtension().lastPathComponent
        while FileManager.default.fileExists(atPath: next.path) { next = folder.appendingPathComponent("\(stem) \(i).\(url.pathExtension)"); i += 1 }
        return next
    }
    func write(_ files: [(Int, URL)]) {
        do { for (i, url) in files { guard let data = data(i) else { throw CocoaError(.fileWriteUnknown) }; try data.write(to: url, options: .atomic) }; say(.exported) }
        catch { NSAlert(error: error).runModal() }
    }
    private func say(_ what: Said) {
        said = what; saying?.cancel()
        saying = Task { [weak self] in try? await Task.sleep(for: .seconds(1.7)); if !Task.isCancelled { self?.said = nil } }
    }
}

struct ReviewStampsPage: View {
    @ObservedObject var model: ReviewStampsModel
    let wordsGone: Bool
    @State private var hovered: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var palette: ReviewPalette { model.source.content.palette }
    private var review: YearReview { model.source.content.review }

    var body: some View {
        let grid = model.grid, glow = Color(review: ReviewPalette.blend(palette.grounds[0], palette.feathers[3], 0.4))
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: palette.grounds.map { Color(review: ReviewPalette.blend($0, palette.deep, 0.14)) }, startPoint: .topLeading, endPoint: .bottomTrailing)
            EllipticalGradient(stops: [.init(color: glow, location: 0), .init(color: glow.opacity(0.69), location: 0.3), .init(color: glow.opacity(0.35), location: 0.58), .init(color: glow.opacity(0), location: 1)], center: UnitPoint(x: 0.615, y: 0.52), startRadiusFraction: 0, endRadiusFraction: 0.62)
            Color.clear.contentShape(.rect).onTapGesture { if model.time < 1e8 { model.rest() } else if model.chosen != nil { model.choose(nil) } }
            ForEach(model.kinds.indices, id: \.self) { i in ReviewPart(model.picture) { card(i) }.zIndex(model.order.indices.contains(i) ? model.order[i] : 0) }
            Group { ReviewPart(model.text) { words }; ReviewPart(model.text) { table }; ReviewPart(model.text) { tools } }.zIndex(100).opacity(wordsGone ? 0 : 1)
        }
        .frame(width: grid.width, height: grid.height, alignment: .topLeading)
    }

    // MARK: The stamps

    @ViewBuilder private func card(_ i: Int) -> some View {
        let p = model.poses[i], full = model.full, q = model.turned, other = ReviewMotion.smooth((q - 0.36) / 0.28), up = model.lifted == i
        if p.y - p.long * 0.62 < model.grid.height {
            ZStack {
                if other < 1 { face(i, .tall).rotationEffect(.degrees(90 * q)) }
                if other > 0 { face(i, .wide).rotationEffect(.degrees(-90 * (1 - q))).opacity(other) }
            }
            .frame(width: full, height: full).scaleEffect(up && i == 0 ? 1.025 : 1).offset(y: up && i > 0 ? -full * 0.07 : 0).animation(reduceMotion ? nil : .timingCurve(0.22, 0.72, 0.16, 1, duration: 0.32), value: up)
            .opacity(1 - p.gone).scaleEffect(p.long / full).rotationEffect(.degrees(p.turn)).offset(x: p.x - full / 2, y: p.y - full / 2)
        }
    }
    private func face(_ i: Int, _ shape: ReviewStamp.Shape) -> some View {
        let k = model.full / 1500, sheet = shape.sheet, paper = shape.paper, on = model.chosen == i
        // Said to the ground and the mark: left to themselves they grow to the shadow's size, which is more than the file has.
        let ground = CGSize(width: sheet.width * k, height: sheet.height * k)
        let comes: Animation? = reduceMotion ? nil : on ? .easeOut(duration: 0.5).delay(0.25) : .easeOut(duration: 0.3)
        return ZStack {
            if on || model.isChanging {
                ReviewSheetGround(palette: palette).frame(width: ground.width, height: ground.height).overlay { Rectangle().strokeBorder(.white.opacity(0.11), lineWidth: 1) }.shadow(color: Color(review: palette.deep, 0.45), radius: 25, y: 20)
                    .opacity(on ? 1 : 0).animation(comes, value: on)
            }
            if let shade = model.shade(shape) { Image(decorative: shade, scale: 1).resizable().frame(width: paper.width * k + 2 * ReviewStampsModel.room, height: paper.height * k + 2 * ReviewStampsModel.room).allowsHitTesting(false) }
            if on || model.isChanging { ReviewSheetMaker(palette: palette, shape: shape).frame(width: ground.width, height: ground.height).opacity(on ? 1 : 0).animation(comes, value: on).allowsHitTesting(false) }
            if let image = model.images[ReviewStampsModel.key(i, shape)] { Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: paper.width * k, height: paper.height * k) }
            else { ReviewStamp.perforated(paper).fill(Color(review: palette.paper)).frame(width: paper.width, height: paper.height).scaleEffect(k).frame(width: paper.width * k, height: paper.height * k) }
            ReviewStampMarks(palette: palette, shape: shape, name: nil, number: i + 1, of: model.kinds.count).frame(width: paper.width * k, height: paper.height * k)
            ReviewStampMarks(palette: palette, shape: shape, name: model.source.content.person, number: nil, of: 0).frame(width: paper.width * k, height: paper.height * k).opacity(model.showsName ? 1 : 0).animation(.easeOut(duration: 0.25), value: model.showsName)
            Color.clear.frame(width: paper.width * k, height: paper.height * k).contentShape(.rect)
                .onHover { inside in guard !model.runner.isRunning, model.chosen == nil else { return }; if inside { model.lifted = i } else if model.lifted == i { model.lifted = nil } }
                .onTapGesture { press(i) }
                .onDrag { model.file(i).flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() } preview: { preview(i, shape) }
        }
        .frame(width: ground.width, height: ground.height)
        .accessibilityElement(children: .ignore).accessibilityLabel(model.source.title(model.kinds[i])).accessibilityAddTraits(.isButton).accessibilityAction { press(i) }
    }
    private func press(_ i: Int) { if model.time < 1e8 { model.rest() } else { model.choose(model.chosen == nil ? i : nil) } }
    @ViewBuilder private func preview(_ i: Int, _ shape: ReviewStamp.Shape) -> some View {
        if let image = model.images[ReviewStampsModel.key(i, shape)] { Image(decorative: image, scale: 1).resizable().scaledToFit().frame(width: 150, height: 150) }
    }

    // MARK: The words

    /// The first time they come one after another.
    private func rise(_ i: Int) -> Rise { let q = (model.time - (i < 2 ? 640 + Double(i) * 110 : 860 + Double(i) * 48)) / 620; return Rise(up: (1 - ReviewMotion.out(q, 3.4)) * 12, opacity: ReviewMotion.smooth(q * 1.25)) }
    private struct Rise: ViewModifier { let up: CGFloat, opacity: Double; func body(content: Content) -> some View { content.offset(y: up).opacity(opacity) } }
    private var rowHeight: CGFloat { let g = model.grid; return (g.foot - g.top - (g.foot - g.top + g.gutter) / 2) / 6 }
    private var listTop: CGFloat { model.grid.foot - rowHeight * CGFloat(model.kinds.count) }

    private var words: some View {
        let grid = model.grid, n = model.kinds.count, lines = model.chosen.map { model.source.headline(model.kinds[$0]) } ?? [L("全部"), L("\(n) 张", as: "stamps")], wide = grid.span(3)
        let widest = lines.map { ReviewInk.edges($0, size: 100, weight: .bold, tracking: -1).width }.max() ?? 100, size = min(grid.pick(46, 62, 86), wide / widest * 100), back = listTop - grid.pick(14, 20, 26) + 5, y: CGFloat = grid.pick(152, 172, 212), step: CGFloat = grid.pick(52, 70, 98), pixels = model.shape.pixels
        return ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ReviewLine(text: L("导出图片"), size: grid.titleSize, weight: .semibold, x: grid.margin, y: grid.titleLine)
            ReviewHeadline(lines: lines, size: size, x: grid.margin, y: y, step: step).id(lines.joined()).transition(reduceMotion ? .identity : .asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.16)))).modifier(rise(0))
            ReviewLine(text: "\(pixels.0) × \(pixels.1) " + L("像素"), size: grid.pick(12, 13, 16), color: .white.opacity(0.72), x: grid.margin, y: grid.pick(238, 280, 352)).modifier(rise(1))
            // Back to all of them, over the list, and only while one is chosen.
            Button { model.choose(nil) } label: {
                HStack(spacing: 5) { AtlasIcon(symbol: "chevron.left", size: grid.pick(10, 10, 12)); Text(L("全部 \(n) 张")).font(.system(size: grid.pick(12, 14, 18), weight: .semibold)) }.foregroundStyle(.white.opacity(0.8)).padding(.vertical, 6).contentShape(.rect)
            }
            .buttonStyle(ReviewPlainStyle()).fixedSize().alignmentGuide(.leading) { _ in 3 - grid.margin }.alignmentGuide(.top) { $0[.firstTextBaseline] - back }
            .offset(x: model.chosen == nil ? 6 : 0).opacity(model.chosen == nil ? 0 : 1).allowsHitTesting(model.chosen != nil).animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: model.chosen == nil)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: lines)
    }
    private var table: some View {
        // Handed in, for a list of the same rows would not be drawn again while they rise.
        let grid = model.grid, wide = grid.span(3), row = rowHeight, rises = model.kinds.indices.map { rise($0 + 2) }
        return ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(model.kinds.indices, id: \.self) { i in
                let kind = model.kinds[i], on = model.chosen == i, hot = hovered == i || model.lifted == i, quiet = model.chosen != nil && !on || model.lifted != nil && !hot
                Button { if model.time < 1e8 { model.rest() }; model.choose(on ? nil : i) } label: {
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        Rectangle().fill(.white.opacity(0.14)).frame(height: 1)
                        ReviewLine(text: model.source.title(kind), size: grid.pick(13, 15, 19), weight: .medium, color: .white.opacity(on ? 1 : hot || !quiet ? 0.9 : 0.5), x: 0, y: row / 2 + grid.pick(4.6, 5.4, 6.8), limit: wide - ReviewInk.edges(model.source.figure(kind), size: grid.pick(11.5, 13, 16), weight: .regular).width - 6)
                        ReviewLine(text: model.source.figure(kind), size: grid.pick(11.5, 13, 16), color: .white.opacity(on ? 0.79 : hot || !quiet ? 0.62 : 0.38), x: wide, y: row / 2 + grid.pick(4.6, 5.4, 6.8), trailing: true)
                    }
                    .frame(width: wide, height: row).contentShape(.rect)
                }
                .buttonStyle(ReviewPlainStyle()).offset(x: grid.margin, y: listTop + CGFloat(i) * row).modifier(rises[i])
                .onHover { inside in hovered = inside ? i : hovered == i ? nil : hovered; if model.chosen == nil, !model.runner.isRunning { model.lifted = inside ? i : model.lifted == i ? nil : model.lifted } }
            }
            if let chosen = model.chosen { Rectangle().fill(.white).frame(width: wide, height: 2).offset(x: grid.margin, y: listTop + CGFloat(chosen) * row).animation(reduceMotion ? nil : .timingCurve(0.42, 0, 0.16, 1, duration: 0.5), value: chosen).transition(.opacity).allowsHitTesting(false) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.chosen).animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.lifted)
    }
    private var tools: some View {
        let grid = model.grid, high = max(28, (grid.column - grid.gutter) / 2), y1 = grid.bottom - high, y0 = y1 - min(grid.gutter, grid.pick(8, 16, 24)) - high, two = grid.span(2), x2 = grid.x(2), f: CGFloat = grid.pick(12, 13, 17), n = model.kinds.count
        return ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            HStack(spacing: 0) { shapeButton(.tall, L("竖")); shapeButton(.wide, L("横")) }
                .background { GeometryReader { g in RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.18)).frame(width: g.size.width / 2 - 6, height: g.size.height - 6).offset(x: model.shape == .tall ? 3 : g.size.width / 2 + 3, y: 3).animation(reduceMotion ? nil : .timingCurve(0.42, 0, 0.16, 1, duration: 0.42), value: model.shape) } }
                .background(Color(review: palette.deep, 0.5), in: .rect(cornerRadius: 8)).frame(width: grid.column, height: high).offset(x: grid.margin, y: y0).modifier(rise(8))
            Button { model.showsName.toggle() } label: {
                HStack { Text(L("名字")).font(.system(size: f, weight: .medium)).foregroundStyle(.white.opacity(model.showsName ? 0.85 : 0.6)).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength: 2); toggle }.frame(maxHeight: .infinity).contentShape(.rect)
            }
            .buttonStyle(ReviewPlainStyle()).frame(width: grid.column, height: high).offset(x: x2, y: y0).modifier(rise(9)).accessibilityValue(model.showsName ? L("开") : L("关"))
            wide(model.said == .exported ? L("已导出") : model.chosen == nil ? L("导出 \(n) 张…") : L("导出…"), done: model.said == .exported, bright: true, f, high) { model.export(from: ReviewWindowLayer.current?.window) }.frame(width: two, height: high).offset(x: grid.margin, y: y1).modifier(rise(10))
            wide(model.said == .copied ? L("已拷贝") : L("拷贝"), done: model.said == .copied, bright: false, f, high) { model.copy() }.frame(width: grid.column, height: high).offset(x: x2, y: y1).modifier(rise(11))
        }
    }
    /// A little stamp standing or lying; its name is said when one points at it.
    private func shapeButton(_ shape: ReviewStamp.Shape, _ title: String) -> some View {
        let long: CGFloat = model.grid.pick(13, 14, 18), short: CGFloat = model.grid.pick(9, 10, 13)
        return Button { model.turn(shape) } label: {
            RoundedRectangle(cornerRadius: 2).strokeBorder(lineWidth: 1.5).frame(width: shape == .tall ? short : long, height: shape == .tall ? long : short)
                .foregroundStyle(.white.opacity(model.shape == shape ? 1 : 0.66)).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
        }
        .buttonStyle(ReviewPlainStyle()).accessibilityLabel(title).accessibilityAddTraits(model.shape == shape ? .isSelected : []).atlasTooltip(title)
    }
    private var toggle: some View {
        Capsule().fill(.white.opacity(model.showsName ? 1 : 0.18)).frame(width: model.grid.pick(26, 32, 38), height: model.grid.pick(16, 19, 23))
            .overlay(alignment: model.showsName ? .trailing : .leading) { Circle().fill(model.showsName ? Color(review: palette.grounds[0]) : .white.opacity(0.72)).frame(width: model.grid.pick(11, 14, 18), height: model.grid.pick(11, 14, 18)).padding(2.5) }
            .animation(reduceMotion ? nil : .timingCurve(0.42, 0, 0.16, 1, duration: 0.25), value: model.showsName)
    }
    private func wide(_ title: String, done: Bool, bright: Bool, _ f: CGFloat, _ high: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) { if done { AtlasIcon(symbol: "checkmark", size: 15) }; Text(title).font(.system(size: f, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8) }
                .foregroundStyle(bright ? Color(review: palette.grounds[1]) : .white).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.capsule)
        }
        .buttonStyle(ReviewCapsuleStyle(bright: bright))
    }
}
private struct ReviewCapsuleStyle: ButtonStyle {
    let bright: Bool
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(bright ? .white.opacity(hovered ? 0.9 : 1) : .white.opacity(hovered ? 0.22 : 0.15), in: .capsule).opacity(configuration.isPressed ? 0.75 : 1).onHover { hovered = $0 }.animation(.easeOut(duration: 0.2), value: hovered)
    }
}
/// The name of what is chosen, in two lines as large as the column allows; each line rises into its place.
private struct ReviewHeadline: View {
    let lines: [String], size: CGFloat, x: CGFloat, y: CGFloat, step: CGFloat
    @State private var there = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                ReviewLine(text: line, size: size, weight: .bold, tracking: -0.01 * size, x: x, y: y + CGFloat(i) * step).offset(y: there ? 0 : size * 0.24).opacity(there ? 1 : 0)
                    .animation(reduceMotion ? nil : .timingCurve(0.16, 0.84, 0.3, 1, duration: 0.62).delay(0.1 + Double(i) * 0.06), value: there)
            }
        }
        .allowsHitTesting(false).onAppear { there = true }
    }
}
