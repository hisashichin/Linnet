import Accelerate
import AppKit
import Metal
import QuartzCore
import SwiftUI
import os

/// The opening drawn on its own thread, so the library being read and the home page being laid out never hold up a frame.
struct OpeningSky: NSViewRepresentable {
    let kind: OpeningTimeline.Kind
    let began: Double?
    let rest: CGPoint?
    let light: Bool
    func makeNSView(context: Context) -> OpeningSkyView { OpeningSkyView(kind: kind) }
    func updateNSView(_ view: OpeningSkyView, context: Context) { view.show(began: began, rest: rest, light: light) }
    static func dismantleNSView(_ view: OpeningSkyView, coordinator: ()) { view.stop() }
}

final class OpeningSkyView: NSView {
    private let metal = CAMetalLayer()
    private let drawing: OpeningDrawing
    private var running = false

    init(kind: OpeningTimeline.Kind) {
        drawing = OpeningDrawing(layer: metal, timeline: .of(kind))
        super.init(frame: .zero)
        metal.isOpaque = false; metal.pixelFormat = .bgra8Unorm; metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer = metal; wantsLayer = true
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(began: Double?, rest: CGPoint?, light: Bool) {
        drawing.settings.withLock { $0.began = began; $0.rest = rest; $0.light = light }
        run()
    }
    override func layout() { super.layout(); measure() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); measure() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); measure(); run()
    }
    /// The view may be there before the painter is made; `began` comes after it.
    private func run() {
        guard window != nil, !running, let painter = OpeningPainter.shared else { return }
        running = true
        metal.device = painter.device
        drawing.start(painter)
    }
    private func measure() {
        let scale = window?.backingScaleFactor ?? 2
        metal.contentsScale = scale
        let pixels = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        if pixels.width > 0, pixels.height > 0, metal.drawableSize != pixels { metal.drawableSize = pixels }
        let size = bounds.size
        drawing.settings.withLock { $0.size = size; $0.scale = scale }
    }
    func stop() { drawing.settings.withLock { $0.stopped = true } }
}

/// One frame after another on a thread of its own, told by the display when each is due.
final class OpeningDrawing: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    struct Settings: Sendable {
        var began: Double?
        var rest: CGPoint?
        var light = false
        var size = CGSize.zero
        var scale: CGFloat = 2
        var stopped = false
    }
    let settings = OSAllocatedUnfairLock(initialState: Settings())
    /// Both are used on the drawing thread only, once it runs.
    private let layer: CAMetalLayer
    private var painter: OpeningPainter?
    private let timeline: OpeningTimeline

    init(layer: CAMetalLayer, timeline: OpeningTimeline) { self.layer = layer; self.timeline = timeline }

    func start(_ painter: OpeningPainter) {
        self.painter = painter
        let thread = Thread { [self] in
            let link = CAMetalDisplayLink(metalLayer: layer)
            link.delegate = self; link.preferredFrameLatency = 2
            link.add(to: .current, forMode: .default)
            while !settings.withLock({ $0.stopped }) { RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.1)) }
            link.invalidate()
        }
        thread.name = "Opening"; thread.qualityOfService = .userInteractive
        thread.start()
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let now = settings.withLock { $0 }
        guard let painter, !now.stopped, now.size.width > 0 else { return }
        let time = now.began.map { max(0, update.targetPresentationTimestamp - $0) } ?? 0
        painter.draw(timeline.state(at: time, in: now.size, rest: now.rest), light: now.light, scale: now.scale, into: update.drawable.texture) { $0.present(update.drawable) }
    }
}

/// The graphics side: the compiled drawing and the bird's distances. Made once, while the library opens.
final class OpeningPainter: @unchecked Sendable {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let bird: MTLTexture

    private static let made = OSAllocatedUnfairLock<OpeningPainter?>(initialState: nil)
    static var shared: OpeningPainter? { made.withLock { $0 } }
    private static let making = Task.detached(priority: .userInitiated) { () -> Bool in
        guard let painter = OpeningPainter() else { return false }
        made.withLock { $0 = painter }
        return true
    }
    /// Nil where nothing can be drawn (no graphics device): the opening is then a plain fade.
    @discardableResult static func prepare() async -> OpeningPainter? { _ = await making.value; return shared }

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeDefaultLibrary(bundle: Bundle(for: OpeningPainter.self)) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "openingVertex"); descriptor.fragmentFunction = library.makeFunction(name: "openingFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: OpeningBird.side, height: OpeningBird.side, mipmapped: false)
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor), let bird = device.makeTexture(descriptor: shape) else { return nil }
        // Half floats: those every Mac can read between cells. (Swift's Float16 does not exist on Intel.)
        let side = OpeningBird.side
        var cells = OpeningBird.distances(), halves = [UInt16](repeating: 0, count: side * side)
        cells.withUnsafeMutableBytes { from in
            halves.withUnsafeMutableBytes { to in
                var source = vImage_Buffer(data: from.baseAddress, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side * 4)
                var target = vImage_Buffer(data: to.baseAddress, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side * 2)
                vImageConvert_PlanarFtoPlanar16F(&source, &target, vImage_Flags(kvImageNoFlags))
            }
        }
        halves.withUnsafeBytes { bird.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: side * 2) }
        self.device = device; self.queue = queue; self.pipeline = pipeline; self.bird = bird
    }

    /// As `OpeningUniforms` in Opening.metal.
    private struct Uniforms {
        var size, center: SIMD2<Float>
        var s, rise, one, two, morph, tone, plate, turn, light: Float
    }
    @discardableResult
    func draw(_ state: OpeningTimeline.State, light: Bool, scale: CGFloat, into texture: MTLTexture, finish: (MTLCommandBuffer) -> Void = { _ in }) -> MTLCommandBuffer? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture; pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var uniforms = Uniforms(size: SIMD2(Float(texture.width), Float(texture.height)), center: SIMD2(Float(state.center.x * scale), Float(state.center.y * scale)),
                                s: Float(state.scale * scale), rise: Float(state.rise), one: Float(state.one), two: Float(state.two), morph: Float(state.morph),
                                tone: Float(state.tone), plate: Float(state.plate), turn: Float(state.turn), light: light ? 1 : 0)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(bird, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        finish(buffer); buffer.commit()
        return buffer
    }
}
