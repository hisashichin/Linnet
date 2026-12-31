import CoreGraphics

/// Where a zoomed photo sits in its viewer. Points are top-left based; `scale` is view points per photo pixel.
struct PhotoViewport: Equatable {
    private(set) var imageSize = CGSize.zero
    private(set) var viewSize = CGSize.zero
    private(set) var scale: CGFloat = 0
    /// The photo pixel in the middle of the view.
    private(set) var center = CGPoint.zero

    var isReady: Bool { imageSize.width > 0 && imageSize.height > 0 && viewSize.width > 0 && viewSize.height > 0 }
    var fitScale: CGFloat { isReady ? min(viewSize.width / imageSize.width, viewSize.height / imageSize.height) : 0 }
    var maximumScale: CGFloat { max(fitScale, 4) }
    var isFitted: Bool { scale <= fitScale * 1.001 }
    /// The whole photo in view coordinates.
    var frame: CGRect {
        CGRect(x: viewSize.width / 2 - center.x * scale, y: viewSize.height / 2 - center.y * scale, width: imageSize.width * scale, height: imageSize.height * scale)
    }
    /// The part of the photo on screen, in photo pixels.
    var visible: CGRect {
        guard isReady, scale > 0 else { return .zero }
        let size = CGSize(width: viewSize.width / scale, height: viewSize.height / scale)
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height).intersection(CGRect(origin: .zero, size: imageSize))
    }

    /// A part of the photo in view coordinates, and the photo pixel under a point of the view.
    func view(_ part: CGRect) -> CGRect { let frame = frame; return CGRect(x: frame.minX + part.minX * scale, y: frame.minY + part.minY * scale, width: part.width * scale, height: part.height * scale) }
    func pixel(_ point: CGPoint) -> CGPoint { guard scale > 0 else { return .zero }; let frame = frame; return CGPoint(x: (point.x - frame.minX) / scale, y: (point.y - frame.minY) / scale) }

    mutating func fit() {
        scale = fitScale; center = CGPoint(x: imageSize.width / 2, y: imageSize.height / 2)
    }
    mutating func show(_ rect: CGRect) {
        guard isReady, rect.width > 0, rect.height > 0 else { fit(); return }
        scale = min(maximumScale, max(fitScale, min(viewSize.width / rect.width, viewSize.height / rect.height)))
        center = CGPoint(x: rect.midX, y: rect.midY); clamp()
    }
    /// Keeps the photo pixel under `point` where it is.
    mutating func zoom(by factor: CGFloat, at point: CGPoint) {
        guard isReady, scale > 0, factor.isFinite, factor > 0 else { return }
        let next = min(maximumScale, max(fitScale, scale * factor)), offset = CGPoint(x: point.x - viewSize.width / 2, y: point.y - viewSize.height / 2)
        center = CGPoint(x: center.x + offset.x / scale - offset.x / next, y: center.y + offset.y / scale - offset.y / next)
        scale = next; clamp()
    }
    mutating func pan(by delta: CGSize) {
        guard isReady, scale > 0 else { return }
        center = CGPoint(x: center.x - delta.width / scale, y: center.y - delta.height / scale); clamp()
    }
    mutating func move(to point: CGPoint) { center = point; clamp() }

    /// Same place in the photo when the window changes, and still the whole photo if it was all in view.
    mutating func resize(_ size: CGSize) {
        guard size != viewSize else { return }
        let fitted = scale <= 0 || isFitted, before = min(viewSize.width, viewSize.height)
        viewSize = size
        if fitted || before <= 0 { fit() } else { scale = min(maximumScale, max(fitScale, scale * min(size.width, size.height) / before)); clamp() }
    }
    /// Frames of one burst usually share a size, so the place being looked at carries over.
    mutating func adopt(_ size: CGSize) {
        guard size != imageSize else { return }
        let fitted = scale <= 0 || isFitted, old = imageSize
        imageSize = size
        guard !fitted, old.width > 0, old.height > 0, size.width > 0 else { fit(); return }
        center = CGPoint(x: center.x * size.width / old.width, y: center.y * size.height / old.height)
        scale = min(maximumScale, max(fitScale, scale * old.width / size.width)); clamp()
    }
    private mutating func clamp() {
        func bound(_ value: CGFloat, _ length: CGFloat, _ view: CGFloat) -> CGFloat {
            let half = view / scale / 2
            return half * 2 >= length ? length / 2 : min(length - half, max(half, value))
        }
        guard scale > 0 else { return }
        center = CGPoint(x: bound(center.x, imageSize.width, viewSize.width), y: bound(center.y, imageSize.height, viewSize.height))
    }
}
