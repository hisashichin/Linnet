import Accelerate
import AppKit
import Metal
import LinnetCore
import QuartzCore
import SwiftUI
import os

/// One strip closing while another opens: how far each is open at a time, in `CACurrentMediaTime`.
struct HomeStripMotion: Equatable, Sendable {
    /// Its own turn has come, or it was asked for.
    enum Kind: Sendable { case turn, asked, still }
    var from: [Double], to: Int, began: Double, kind: Kind
    static func at(_ i: Int, of count: Int) -> Self { Self(from: (0..<count).map { $0 == i ? 1 : 0 }, to: i, began: 0, kind: .still) }
    static let turn = ReviewMotion.Curve(0.55, 0, 0.3, 1), asked = ReviewMotion.Curve(0.4, 0, 0.15, 1)
    var duration: Double { switch kind { case .turn: 1.2; case .asked: 0.75; case .still: 0 } }
    /// 0 at the beginning, 1 once it is over.
    func part(at time: Double) -> Double {
        guard duration > 0 else { return 1 }
        let t = (time - began) / duration
        return kind == .turn ? Self.turn(t) : Self.asked(t)
    }
    func isOver(at time: Double) -> Bool { time >= began + duration }
    func open(_ e: Double) -> [Double] { from.indices.map { from[$0] * (1 - e) + ($0 == to ? e : 0) } }
    /// From wherever it is now.
    func turned(to i: Int, at time: Double, kind: Kind) -> Self { Self(from: open(part(at: time)), to: i, began: time, kind: kind) }
}

/// A strip's photo as large as it stands in the cover, ready to be drawn.
struct HomeStripPicture: @unchecked Sendable {
    let texture: MTLTexture
    /// The same out of focus, which a closed strip shows.
    let blurred: MTLTexture
    /// Where the bird is, in parts of the photo: at the same place in its strip however wide that is, or the photo would run into its own
    /// edge on the way and stop there with a jerk.
    let focus: CGPoint
    /// When it was read; it comes in over its colours.
    let since: Double
}

/// The graphics side, made once. Nil where nothing can be drawn: the cover is then one photo.
final class HomeStripsPainter: @unchecked Sendable {
    static let shared = HomeStripsPainter()
    let device: MTLDevice, queue: MTLCommandQueue
    fileprivate let bands, photo, gap, sum: MTLRenderPipelineState
    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let library = try? device.makeDefaultLibrary(bundle: Bundle(for: HomeStripsPainter.self)) else { return nil }
        func pipeline(_ vertex: String, _ fragment: String, _ format: MTLPixelFormat, adds: Bool) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex); d.fragmentFunction = library.makeFunction(name: fragment)
            let c = d.colorAttachments[0]!; c.pixelFormat = format; c.isBlendingEnabled = adds
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .one
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let bands = pipeline("stripVertex", "stripBands", .rgba16Float, adds: true), let photo = pipeline("stripVertex", "stripPhoto", .rgba16Float, adds: true), let gap = pipeline("stripVertex", "stripGap", .rgba16Float, adds: true), let sum = pipeline("stripWhole", "stripSum", .bgra8Unorm, adds: false) else { return nil }
        self.device = device; self.queue = queue; self.bands = bands; self.photo = photo; self.gap = gap; self.sum = sum
    }
    /// A picture drawn once at the size it is shown at, `pixels` large, filling it.
    func texture(_ image: CGImage, pixels: CGSize) -> MTLTexture? {
        let w = max(1, Int(pixels.width.rounded())), h = max(1, Int(pixels.height.rounded())), row = w * 4
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let k = max(CGFloat(w) / CGFloat(image.width), CGFloat(h) / CGFloat(image.height)), size = CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k)
        c.interpolationQuality = .high; c.draw(image, in: CGRect(x: (CGFloat(w) - size.width) / 2, y: (CGFloat(h) - size.height) / 2, width: size.width, height: size.height))
        return texture(c.data, w, h, row, .bgra8Unorm)
    }
    /// The same picture as through frosted glass: small, and out of focus by a twentieth of its height.
    func blurred(_ image: CGImage, pixels: CGSize) -> MTLTexture? {
        let h = 200, w = max(8, Int((CGFloat(h) * pixels.width / max(1, pixels.height)).rounded())), row = w * 4
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let data = c.data else { return nil }
        let k = max(CGFloat(w) / CGFloat(image.width), CGFloat(h) / CGFloat(image.height)), size = CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k)
        c.interpolationQuality = .medium; c.draw(image, in: CGRect(x: (CGFloat(w) - size.width) / 2, y: (CGFloat(h) - size.height) / 2, width: size.width, height: size.height))
        // Three passes of a box are as good as a lens out of focus.
        var from = [UInt8](repeating: 0, count: row * h), box = UInt32(21)
        from.withUnsafeMutableBytes { other in
            var a = vImage_Buffer(data: data, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: row), b = vImage_Buffer(data: other.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: row)
            for _ in 0..<3 { box = 21; vImageBoxConvolve_ARGB8888(&a, &b, nil, 0, 0, box, box, nil, vImage_Flags(kvImageEdgeExtend)); swap(&a, &b) }
            if a.data != data { memcpy(data, a.data, row * h) }
        }
        return texture(data, w, h, row, .bgra8Unorm)
    }
    /// `columns` of colours from top to foot.
    func texture(columns: [[UInt8]]) -> MTLTexture? {
        let rows = HomeStripColors.rows; var bytes = [UInt8](repeating: 255, count: columns.count * rows * 4)
        for (x, column) in columns.enumerated() { for y in 0..<rows { for c in 0..<3 { bytes[(y * columns.count + x) * 4 + c] = column[y * 3 + c] } } }
        return bytes.withUnsafeMutableBytes { texture($0.baseAddress, columns.count, rows, columns.count * 4, .rgba8Unorm) }
    }
    private func texture(_ data: UnsafeMutableRawPointer?, _ w: Int, _ h: Int, _ row: Int, _ format: MTLPixelFormat) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
        guard let data, let made = device.makeTexture(descriptor: d) else { return nil }
        made.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: row); return made
    }
}

/// The strips, drawn on a thread of their own and told by the display when each frame is due, so that nothing the page does holds one up.
/// At rest nothing is drawn.
final class HomeStripsDrawing: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    struct Scene: @unchecked Sendable {
        var layout = HomeStripLayout(size: .zero, ratios: [], hasReview: false)
        var motion = HomeStripMotion.at(0, of: 0)
        var pointed: Int?
        var colors: MTLTexture?
        var pictures: [Int: HomeStripPicture] = [:]
        var scale: CGFloat = 2, dark = false, stopped = false
        /// Told once the first frame with its photo is on screen.
        var shown: (@MainActor () -> Void)?
    }
    let scene = OSAllocatedUnfairLock(initialState: Scene())
    private let layer: CAMetalLayer, painter: HomeStripsPainter
    private var thread: Thread?
    // On the drawing thread only.
    private var link: CAMetalDisplayLink?, sum: MTLTexture?, buffers: [MTLBuffer] = [], turn = 0
    private var point: [Double] = [], lit = 0.0, last: Double?
    /// How long the shutter stands open, and into how many moments that is parted at most.
    static let shutter = 0.014, moments = 14

    init(layer: CAMetalLayer, painter: HomeStripsPainter) { self.layer = layer; self.painter = painter }

    func start() {
        guard thread == nil else { return }
        let thread = Thread { [self] in
            let link = CAMetalDisplayLink(metalLayer: layer)
            link.delegate = self; link.preferredFrameLatency = 2; link.add(to: .current, forMode: .default); self.link = link
            // Kept waiting even while the link rests.
            RunLoop.current.add(NSMachPort(), forMode: .default)
            while !scene.withLock({ $0.stopped }) { autoreleasepool { _ = RunLoop.current.run(mode: .default, before: .distantFuture) } }
            link.invalidate(); self.link = nil
        }
        thread.name = "Home cover"; thread.qualityOfService = .userInteractive
        self.thread = thread; thread.start()
    }
    func change(_ change: @Sendable (inout Scene) -> Void) {
        scene.withLock { change(&$0) }
        if let thread { perform(#selector(wake), on: thread, with: nil, waitUntilDone: false) }
    }
    @objc private func wake() { link?.isPaused = false }

    private struct Edge { var x, end, photo, light: Float }
    private struct Moment { var size: SIMD2<Float>; var part, shift, dim, count: Float }
    private struct Photo { var x, width, left, top, height, show, clear, light, part: Float }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let now = scene.withLock { $0 }, layout = now.layout, photos = layout.ratios.count, target = update.drawable.texture, time = update.targetPresentationTimestamp
        guard !now.stopped, photos > 0, layout.size.height > 0, let colors = now.colors, colors.width == photos, now.motion.from.count == layout.count else { link.isPaused = true; return }
        let scale = now.scale, width = CGFloat(target.width), height = CGFloat(target.height)

        // Under the pointer it grows, quickly but without a jump.
        if point.count != layout.count { point = Array(repeating: 0, count: layout.count) }
        let step = last.map { min(0.05, max(0, time - $0)) } ?? 1.0 / 120, follow = 1 - exp(-step / 0.045); last = time
        var moves = false
        func go(_ value: inout Double, _ aim: Double) { value += (aim - value) * follow; if abs(aim - value) < 0.002 { value = aim } else { moves = true } }
        for i in point.indices { go(&point[i], now.pointed == i && i != now.motion.to ? 1 : 0) }
        go(&lit, now.pointed == now.motion.to ? AtlasPhotoLight.brightness : 0)

        func spans(_ t: Double) -> (e: Double, spans: [HomeStripLayout.Span]) {
            let e = now.motion.part(at: t); return (e, layout.spans(open: now.motion.open(e), point: point, main: now.motion.to))
        }
        let end = spans(time), start = spans(time - Self.shutter), running = !now.motion.isOver(at: time)
        let far = zip(end.spans, start.spans).reduce(0) { max($0, abs($1.0.x - $1.1.x), abs($1.0.end - $1.1.end)) } * scale
        let count = running || moves ? max(4, min(Self.moments, Int((far / 2.5).rounded(.up)))) : 1
        // At rest every edge is on a pixel. It gets there, and leaves, over a few frames.
        let settles = running ? max(ReviewMotion.smooth((end.e - 0.8) / 0.2), 1 - ReviewMotion.smooth(end.e / 0.12)) : 1

        guard let buffer = painter.queue.makeCommandBuffer(), let sum = sum(target.width, target.height), let edges = room(count * layout.count * 3) else { return }
        let pass = MTLRenderPassDescriptor(); pass.colorAttachments[0].texture = sum; pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let into = edges.contents().bindMemory(to: Edge.self, capacity: count * layout.count * 3), whole = into + count * layout.count * 2
        let part = Float(1) / Float(count), closed = layout.showsClosed
        for m in 0..<count {
            let at = count == 1 ? end : spans(time - Self.shutter * (1 - (Double(m) + 0.5) / Double(count)))
            let shift = count == 1 ? 0 : Float((Double(m) + 0.5) / Double(count) - 0.5)
            var shown: [(Int, Photo)] = [], before: CGFloat = 0
            for i in 0..<photos {
                func pixel(_ x: CGFloat) -> CGFloat { let p = x * scale; return p + (p.rounded() - p) * settles }
                let x = pixel(at.spans[i].x), last = pixel(at.spans[i].end), wide = last - x
                let open = now.motion.from[i] * (1 - at.e) + (i == now.motion.to ? at.e : 0)
                var show = 0.0
                if let picture = now.pictures[i], wide > 0 {
                    // The one that closes turns into its colours while it is still on its way, not in the last moment of it.
                    let isOpen = i == now.motion.to ? ReviewMotion.smooth(open / 0.12) : ReviewMotion.smooth((open - 0.07) / 0.38)
                    // Closed it is out of focus; pointed at, or opening, it comes into focus.
                    let clear = max(isOpen, ReviewMotion.smooth(point[i]))
                    show = max(isOpen, closed ? 1 : ReviewMotion.smooth(point[i] * 1.6)) * ReviewMotion.smooth((time - picture.since) / 0.25)
                    if time - picture.since < 0.25 { moves = true }
                    if show > 0 {
                        let natural = height * layout.ratios[i], zoom = max(1, wide / natural), left = -(natural * zoom - wide) * picture.focus.x
                        let top = min(max(0, picture.focus.y * height * zoom - height * 0.46), height * (zoom - 1))
                        shown.append((i, Photo(x: Float(x), width: Float(natural * zoom), left: Float(left + (left.rounded() - left) * settles), top: Float(top), height: Float(height * zoom), show: Float(show), clear: Float(clear),
                                               light: i == now.motion.to ? Float(lit) : 0, part: part)))
                    }
                }
                // What lies beneath, the year in review, is not to be seen between them.
                if i > 0 { into[(count + m) * layout.count + i] = Edge(x: Float(before), end: Float(x), photo: 0, light: 0) }
                // Its colours are not drawn where the photo covers them.
                into[m * layout.count + i] = Edge(x: Float(x), end: Float(show > 0.999 ? x : last), photo: Float(show), light: i == now.motion.to ? Float(lit) : 0)
                before = last; whole[m * layout.count + i] = Edge(x: Float(x), end: Float(last), photo: Float(show), light: 0)
            }
            var moment = Moment(size: SIMD2(Float(width), Float(height)), part: part, shift: shift, dim: now.dark ? 0.86 : 1, count: Float(photos))
            encoder.setVertexBuffer(edges, offset: m * layout.count * MemoryLayout<Edge>.stride, index: 0); encoder.setVertexBytes(&moment, length: MemoryLayout<Moment>.stride, index: 1)
            encoder.setRenderPipelineState(painter.bands); encoder.setFragmentBytes(&moment, length: MemoryLayout<Moment>.stride, index: 1); encoder.setFragmentTexture(colors, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: photos)
            if layout.gap > 0, photos > 1 {
                let g = Float(now.dark ? 0x1A : 0xFF) / 255; var page = SIMD4(g * part, g * part, g * part, part)
                encoder.setVertexBufferOffset((count + m) * layout.count * MemoryLayout<Edge>.stride, index: 0); encoder.setRenderPipelineState(painter.gap); encoder.setFragmentBytes(&page, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: photos - 1, baseInstance: 1)
                encoder.setVertexBufferOffset(m * layout.count * MemoryLayout<Edge>.stride, index: 0)
            }
            if !shown.isEmpty { encoder.setRenderPipelineState(painter.photo); encoder.setVertexBufferOffset((count * 2 + m) * layout.count * MemoryLayout<Edge>.stride, index: 0) }
            for (i, photo) in shown {
                var photo = photo; encoder.setFragmentBytes(&photo, length: MemoryLayout<Photo>.stride, index: 1); encoder.setFragmentTexture(now.pictures[i]!.texture, index: 0); encoder.setFragmentTexture(now.pictures[i]!.blurred, index: 1)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 1, baseInstance: i)
            }
        }
        encoder.endEncoding()
        let out = MTLRenderPassDescriptor(); out.colorAttachments[0].texture = target; out.colorAttachments[0].loadAction = .dontCare; out.colorAttachments[0].storeAction = .store
        guard let last = buffer.makeRenderCommandEncoder(descriptor: out) else { return }
        var shade = SIMD2(Float(min(230, layout.size.height * 0.62) * scale), Float(0.62))
        last.setRenderPipelineState(painter.sum); last.setFragmentBytes(&shade, length: MemoryLayout<SIMD2<Float>>.stride, index: 0); last.setFragmentTexture(sum, index: 0)
        last.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); last.endEncoding()
        if let shown = now.shown, now.motion.to >= photos || now.pictures[now.motion.to] != nil {
            scene.withLock { $0.shown = nil }
            buffer.addCompletedHandler { _ in DispatchQueue.main.async { MainActor.assumeIsolated { shown() } } }
        }
        buffer.present(update.drawable); buffer.commit()
        if !running, !moves { self.last = nil; link.isPaused = true }
    }
    private func sum(_ w: Int, _ h: Int) -> MTLTexture? {
        if let sum, sum.width == w, sum.height == h { return sum }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
        sum = painter.device.makeTexture(descriptor: d); return sum
    }
    /// One of four in turn: the display holds at most three frames.
    private func room(_ edges: Int) -> MTLBuffer? {
        let bytes = edges * MemoryLayout<Edge>.stride; turn = (turn + 1) % 4
        if buffers.count < 4 { guard let made = painter.device.makeBuffer(length: max(bytes, 65536)) else { return nil }; buffers.append(made); turn = buffers.count - 1 }
        if buffers[turn].length < bytes { guard let made = painter.device.makeBuffer(length: bytes) else { return nil }; buffers[turn] = made }
        return buffers[turn]
    }
}

struct HomeStripsArt: NSViewRepresentable {
    let layout: HomeStripLayout, motion: HomeStripMotion, pointed: Int?, dark: Bool
    let colors: MTLTexture?, pictures: [Int: HomeStripPicture]
    let shown: (@MainActor () -> Void)?
    let painter: HomeStripsPainter
    func makeNSView(context: Context) -> HomeStripsView { HomeStripsView(painter) }
    func updateNSView(_ view: HomeStripsView, context: Context) {
        nonisolated(unsafe) let colors = colors; let (layout, motion, pointed, dark, pictures, shown) = (layout, motion, pointed, dark, pictures, shown)
        view.drawing.change { $0.layout = layout; $0.motion = motion; $0.pointed = pointed; $0.dark = dark; $0.colors = colors; $0.pictures = pictures; $0.shown = shown }
    }
    static func dismantleNSView(_ view: HomeStripsView, coordinator: ()) { view.drawing.change { $0.stopped = true } }
}
final class HomeStripsView: NSView {
    private let metal = CAMetalLayer()
    let drawing: HomeStripsDrawing
    init(_ painter: HomeStripsPainter) {
        drawing = HomeStripsDrawing(layer: metal, painter: painter); super.init(frame: .zero)
        metal.device = painter.device; metal.isOpaque = false; metal.pixelFormat = .bgra8Unorm; metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB); metal.framebufferOnly = true
        layer = metal; wantsLayer = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); measure() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); measure() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); measure(); if window != nil { drawing.start() } }
    private func measure() {
        let scale = window?.backingScaleFactor ?? 2, pixels = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        metal.contentsScale = scale; if pixels.width > 0, pixels.height > 0, metal.drawableSize != pixels { metal.drawableSize = pixels }
        drawing.change { $0.scale = scale }
    }
}
