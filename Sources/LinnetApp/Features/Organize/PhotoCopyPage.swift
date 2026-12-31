import AppKit
import ImageIO
import LinnetCore
import SwiftUI

/// A picture file's thumbnail, read once and kept: photos about to be copied are not in the library yet.
@MainActor enum FileThumbnails {
    private static let cache = NSCache<NSURL, NSImage>()
    static func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }
    static func load(_ url: URL, size: Int) async -> NSImage? {
        if let image = cache.object(forKey: url as NSURL) { return image }
        let image = await Task.detached(priority: .utility) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageIfAbsent: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                           kCGImageSourceThumbnailMaxPixelSize: size] as CFDictionary) else { return nil }
            return NSImage(cgImage: OriginalScanner.rawExtensions.contains(url.pathExtension.lowercased()) ? cg : withoutBars(cg, of: source), size: .zero)
        }.value
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }
    /// A camera's JPEG carries a small copy of 4:3 whatever its own shape, with black bars above and below: only the picture.
    nonisolated static func withoutBars(_ small: CGImage, of source: CGImageSource) -> CGImage {
        guard let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], var w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue, var h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, w > 0, h > 0 else { return small }
        if let turn = (p[kCGImagePropertyOrientation] as? NSNumber)?.intValue, turn >= 5 { swap(&w, &h) }
        let sw = Double(small.width), sh = Double(small.height), aspect = w / h
        guard abs(sw / sh / aspect - 1) > 0.03 else { return small }
        let cw = min(sw, sh * aspect), ch = min(sh, sw / aspect)
        return small.cropping(to: CGRect(x: ((sw - cw) / 2).rounded(.up), y: ((sh - ch) / 2).rounded(.up), width: cw.rounded(.down), height: ch.rounded(.down))) ?? small
    }
}

/// One square of a file about to be (or just) copied: its picture, the format in the corner for RAW, dimmed when left out.
struct FileThumbnail: View {
    let url: URL
    var dimmed = false
    @State private var image: NSImage?
    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = image ?? FileThumbnails.cached(url) { Image(nsImage: image).resizable().scaledToFill().allowsHitTesting(false) }
                else { AtlasStyle.Palette.card }
            }
            // The picture reaches out of its square, over the next one: only the square takes the pointer.
            .clipped().clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo)).contentShape(.rect)
            .overlay(alignment: .bottomLeading) {
                // Every file says its format (NEF, JPG, HIF, TIF, ...), so a RAW and its JPEG are told apart.
                let kind = url.pathExtension.uppercased()
                if !kind.isEmpty {
                    AtlasPhotoTag(on: AtlasStyle.Radius.photo) { Text(kind == "JPEG" ? "JPG" : kind) }
                }
            }
            .opacity(dimmed ? 0.35 : 1)
            .help(url.lastPathComponent)
            .task(id: url) { image = await FileThumbnails.load(url, size: 256) }
    }
}

/// The photos that did not get across: which, and why, above those that did.
struct PhotoCopyFailures: View {
    let failures: [PhotoCopyFailure]
    let moving: Bool
    private static let folded = 50
    @State private var all = false
    /// By its place in the list: the same name may come from two folders.
    private struct Line: Identifiable { let id: Int; let failure: PhotoCopyFailure }
    var body: some View {
        let shown = (all ? failures : Array(failures.prefix(Self.folded))).enumerated().map { Line(id: $0.offset, failure: $0.element) }
        return VStack(alignment: .leading, spacing: 0) {
            ImportNote(icon: "exclamationmark.triangle", tint: AtlasStyle.Palette.red, text: moving ? L("以下照片未能移动，保留在原位置。") : L("以下照片未能复制，请先不要清空存储卡。")) { EmptyView() }
            AddRows(items: shown) { line in
                HStack(spacing: 10) {
                    Text(line.failure.name).font(AtlasStyle.Scale.body).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 12)
                    Text(PhotoCopyStatus.text(line.failure.reason)).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.red).lineLimit(1)
                }
                .padding(.horizontal, AddMetrics.inset).padding(.vertical, 12).help(line.failure.source.path)
            }
            if shown.count < failures.count { Button(L("全部 \(failures.count) 张")) { all = true }.buttonStyle(AtlasTintedButtonStyle(symbol: "chevron.down")).padding(.top, 8) }
        }
        .padding(.bottom, AtlasStyle.Spacing.medium)
        .accessibilityElement(children: .contain).accessibilityIdentifier("photoCopy.failed")
    }
}

/// The short message after adding photos added nothing, at the window's foot for a few seconds.
struct PhotoCopyNotice: View {
    @ObservedObject private var copy = PhotoCopyStatus.shared
    var body: some View {
        if let notice = copy.notice {
            HStack(spacing: 8) {
                AtlasIcon(symbol: "info.circle", size: 12).foregroundStyle(AtlasStyle.Palette.blue)
                Text(notice).font(AtlasStyle.Scale.body).foregroundStyle(AtlasStyle.Palette.ink).fixedSize(horizontal: false, vertical: true)
                AtlasCloseButton(title: L("关闭提示")) { copy.notice = nil }.padding(.vertical, -4).padding(.trailing, -6)
            }
            .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: 560)
            .modifier(AtlasFloatingSurface(radius: AtlasStyle.Radius.card))
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine).accessibilityIdentifier("photoCopy.notice")
        }
    }
}
