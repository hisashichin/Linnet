import AppKit

/// Presentation mode changes how an image fits its cell, never the grid geometry or identity.
enum PhotoWallMode: String, CaseIterable {
    case original
    case square
}

struct PhotoWallRow {
    let indices: Range<Int>
    let frame: CGRect
}

struct PhotoWallGeometry {
    /// As the works wall: squares 4 apart.
    static let gap: CGFloat = 4
    static let allowedColumns = [3, 5, 7, 9]
    let columns: Int
    let spacing: CGFloat
    let frames: [CGRect]
    let rows: [PhotoWallRow]
    let contentSize: CGSize

    static func validatedColumns(_ requested: Int) -> Int {
        guard requested > allowedColumns[0] else { return allowedColumns[0] }
        guard requested < allowedColumns[allowedColumns.count - 1] else { return allowedColumns[allowedColumns.count - 1] }
        return allowedColumns.min { abs($0 - requested) < abs($1 - requested) } ?? 5
    }

    fileprivate static func normalizedWidth(_ width: CGFloat) -> CGFloat { width.isFinite ? max(1, width) : 1 }
    fileprivate static func normalizedInset(_ inset: CGFloat, width: CGFloat) -> CGFloat {
        min(max(0, inset.isFinite ? inset : 0), max(0, (width - 1) / 2))
    }
    fileprivate static func normalizedVerticalInset(_ inset: CGFloat) -> CGFloat { max(0, inset.isFinite ? inset : 0) }

    init(itemCount: Int, width: CGFloat, columns: Int, horizontalInset: CGFloat, verticalInset: CGFloat = 12,
         cellSide: CGFloat? = nil, horizontalTranslation: CGFloat = 0) {
        let count = max(0, itemCount)
        let columns = Self.validatedColumns(columns)
        let width = Self.normalizedWidth(width)
        let inset = Self.normalizedInset(horizontalInset, width: width)
        let verticalInset = Self.normalizedVerticalInset(verticalInset)
        let available = max(1, width - inset * 2)
        let gestureSide = cellSide.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let translation = gestureSide == nil || !horizontalTranslation.isFinite ? 0 : horizontalTranslation
        // Extremely small test viewports cannot fit normal gaps; retain positive, bounded squares.
        let spacing = gestureSide == nil ? min(Self.gap, available / CGFloat(columns * 2)) : Self.gap
        let side = gestureSide ?? (available - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let rowCount = count / columns + (count.isMultiple(of: columns) ? 0 : 1)
        var frames = [CGRect](); frames.reserveCapacity(count)
        var rows = [PhotoWallRow](); rows.reserveCapacity(rowCount)
        for row in 0..<rowCount {
            let start = row * columns, end = min(count, start + columns)
            let y = verticalInset + CGFloat(row) * (side + spacing)
            for index in start..<end {
                let x = inset + translation + CGFloat(index - start) * (side + spacing)
                frames.append(CGRect(x: x, y: y, width: side, height: side))
            }
            rows.append(PhotoWallRow(indices: start..<end,
                                     frame: CGRect(x: inset + translation, y: y, width: CGFloat(end - start) * side + CGFloat(end - start - 1) * spacing, height: side)))
        }
        self.columns = columns; self.spacing = spacing
        self.frames = frames; self.rows = rows
        contentSize = CGSize(width: width, height: count == 0 ? 0 : verticalInset * 2 + CGFloat(rowCount) * side + CGFloat(rowCount - 1) * spacing)
    }

    private init(columns: Int, spacing: CGFloat, frames: [CGRect], rows: [PhotoWallRow], contentSize: CGSize) {
        self.columns = columns; self.spacing = spacing
        self.frames = frames; self.rows = rows; self.contentSize = contentSize
    }

    /// Intermediate frames are exclusively for the short density-settling transition. Its endpoint
    /// is always the exact packed target, never an interpolated arrangement saved as a preference.
    static func transition(from source: PhotoWallGeometry, to target: PhotoWallGeometry, progress: CGFloat) -> PhotoWallGeometry {
        guard source.frames.count == target.frames.count else { return target }
        let progress = min(1, max(0, progress.isFinite ? progress : 0))
        if progress == 0 { return source }; if progress == 1 { return target }
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        let frames = zip(source.frames, target.frames).map { a, b in
            CGRect(x: mix(a.minX, b.minX), y: mix(a.minY, b.minY), width: mix(a.width, b.width), height: mix(a.height, b.height))
        }
        // Source-row buckets enclose every moving cell, even while it crosses a row boundary.
        // Item y coordinates stay monotonic by index, so their union bounds remain binary-searchable.
        let rows = source.rows.map { row in
            PhotoWallRow(indices: row.indices, frame: row.indices.reduce(CGRect.null) { $0.union(frames[$1]) })
        }
        return PhotoWallGeometry(columns: source.columns, spacing: mix(source.spacing, target.spacing), frames: frames, rows: rows,
                                 contentSize: CGSize(width: mix(source.contentSize.width, target.contentSize.width), height: mix(source.contentSize.height, target.contentSize.height)))
    }

    /// Binary row lookup keeps scrolling independent of the total number of offscreen photographs.
    func indices(in rect: CGRect) -> [Int] {
        guard !rows.isEmpty, !rect.isNull else { return [] }
        var low = 0, high = rows.count
        while low < high {
            let mid = (low + high) / 2
            if rows[mid].frame.maxY < rect.minY { low = mid + 1 } else { high = mid }
        }
        var result = [Int](), row = low
        while row < rows.count, rows[row].frame.minY <= rect.maxY {
            for index in rows[row].indices where frames[index].intersects(rect) { result.append(index) }
            row += 1
        }
        return result
    }

    func verticalNeighbor(from index: Int, direction: Int) -> Int? {
        guard frames.indices.contains(index), direction != 0 else { return nil }
        let targetRow = index / columns + (direction < 0 ? -1 : 1)
        guard rows.indices.contains(targetRow) else { return nil }
        return min(targetRow * columns + index % columns, frames.count - 1)
    }
}

@MainActor final class PhotoWallLayout: NSCollectionViewLayout {
    private struct Configuration: Equatable {
        let itemCount: Int
        let width: CGFloat
        let columns: Int
        let horizontalInset: CGFloat
        let verticalInset: CGFloat
        init(itemCount: Int, width: CGFloat, columns: Int, horizontalInset: CGFloat, verticalInset: CGFloat) {
            self.itemCount = max(0, itemCount)
            self.width = PhotoWallGeometry.normalizedWidth(width)
            self.columns = PhotoWallGeometry.validatedColumns(columns)
            self.horizontalInset = PhotoWallGeometry.normalizedInset(horizontalInset, width: self.width)
            self.verticalInset = PhotoWallGeometry.normalizedVerticalInset(verticalInset)
        }
    }
    private(set) var geometry = PhotoWallGeometry(itemCount: 0, width: 1, columns: 5, horizontalInset: 0)
    private(set) var isPresentingGesture = false
    private var configuration: Configuration?
    private var isDirty = false

    func needsConfiguration(itemCount: Int, viewportWidth: CGFloat, columns: Int,
                            horizontalInset: CGFloat, verticalInset: CGFloat = 12) -> Bool {
        isPresentingGesture || configuration != Configuration(itemCount: itemCount, width: viewportWidth, columns: columns,
                                                              horizontalInset: horizontalInset, verticalInset: verticalInset)
    }

    @discardableResult func configure(itemCount: Int, viewportWidth: CGFloat, columns: Int,
                                      horizontalInset: CGFloat, verticalInset: CGFloat = 12) -> Bool {
        let next = Configuration(itemCount: itemCount, width: viewportWidth, columns: columns,
                                 horizontalInset: horizontalInset, verticalInset: verticalInset)
        guard isPresentingGesture || configuration != next else { return false }
        configuration = next; isPresentingGesture = false; isDirty = true; invalidateLayout(); return true
    }

    /// Gesture feedback resizes actual cells without changing their row membership. The viewport
    /// clips temporary horizontal overflow; configure restores a packed supported density afterward.
    func presentGesture(_ geometry: PhotoWallGeometry) {
        self.geometry = geometry; isPresentingGesture = true; isDirty = false; invalidateLayout()
    }

    override func prepare() {
        super.prepare()
        guard !isPresentingGesture, isDirty, let configuration else { return }
        geometry = PhotoWallGeometry(itemCount: configuration.itemCount, width: configuration.width, columns: configuration.columns,
                                     horizontalInset: configuration.horizontalInset, verticalInset: configuration.verticalInset)
        isDirty = false
    }

    override var collectionViewContentSize: NSSize { geometry.contentSize }
    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        geometry.indices(in: rect).compactMap { layoutAttributesForItem(at: IndexPath(item: $0, section: 0)) }
    }
    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard indexPath.section == 0, geometry.frames.indices.contains(indexPath.item) else { return nil }
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
        attributes.frame = geometry.frames[indexPath.item]; return attributes
    }
    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool { false }
    func itemSize(at index: Int) -> CGSize { geometry.frames.indices.contains(index) ? geometry.frames[index].size : CGSize(width: 180, height: 180) }
}
