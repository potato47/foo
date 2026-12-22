import Accelerate
import CoreGraphics

/// Joins the frames of scrolling content into one tall image.
///
/// Bars that stay in place at the top and bottom are recognized and appear only
/// once. A frame that cannot be matched with certainty is rejected, so the
/// result never contains a wrong seam.
public struct Stitcher {
    public enum Outcome: Equatable, Sendable {
        /// The first frame, or new rows at the bottom.
        case extended
        /// The content did not move, or moved over parts that are already known.
        case unchanged
        /// The frame does not overlap the previous one.
        case lost
        /// The image has reached the maximum height.
        case full
    }

    /// Tall enough for long pages, small enough for a bitmap in memory.
    public static let defaultMaximumHeight = 60000

    private struct Strip {
        let image: CGImage
        let rows: Range<Int>
    }

    private let maximumHeight: Int
    private var strips: [Strip] = []
    private var previous: RowSignatures?
    private var lastImage: CGImage?
    /// Rows at the top and bottom that do not scroll. Known after the first movement.
    private var bars: (top: Int, bottom: Int)?
    /// The position of the previous frame in the content.
    private var position = 0
    /// The end of the content collected so far, without the bottom bar.
    private var contentEnd = 0

    public init(maximumHeight: Int = Stitcher.defaultMaximumHeight) {
        self.maximumHeight = maximumHeight
    }

    /// The height of the result in pixels.
    public var height: Int {
        guard let lastImage else { return 0 }
        return bars == nil ? lastImage.height : contentEnd + (bars?.bottom ?? 0)
    }

    public mutating func add(_ image: CGImage) -> Outcome {
        guard let current = RowSignatures(image) else { return .lost }
        guard let previous, let first = lastImage else {
            self.previous = current
            lastImage = image
            return .extended
        }
        guard image.width == first.width, image.height == first.height else { return .lost }
        guard let match = Matcher.match(previous, current, bars: bars) else { return .lost }
        guard match.offset != 0 else { return .unchanged }

        if bars == nil {
            bars = (match.top, match.bottom)
            contentEnd = first.height - match.bottom
            strips = [Strip(image: first, rows: 0 ..< contentEnd)]
        }
        self.previous = current
        lastImage = image
        position += match.offset

        let visibleEnd = position + image.height - bars!.bottom
        let added = visibleEnd - contentEnd
        guard added > 0 else { return .unchanged }
        guard height + added <= maximumHeight else { return .full }
        let end = image.height - bars!.bottom
        strips.append(Strip(image: image, rows: end - added ..< end))
        contentEnd = visibleEnd
        return .extended
    }

    public func makeImage() -> CGImage? {
        guard let lastImage else { return nil }
        return bars == nil ? lastImage : draw(width: lastImage.width, scale: 1)
    }

    /// A small version of the image so far.
    public func makePreview(width: Int) -> CGImage? {
        guard let lastImage else { return nil }
        return draw(width: width, scale: CGFloat(width) / CGFloat(lastImage.width))
    }

    private func draw(width: Int, scale: CGFloat) -> CGImage? {
        guard let lastImage else { return nil }
        let height = Int((CGFloat(height) * scale).rounded())
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: lastImage.colorSpace
                .flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue,
        ) else { return nil }
        context.interpolationQuality = scale == 1 ? .none : .medium

        let bottom = bars?.bottom ?? 0
        let footer = Strip(image: lastImage, rows: lastImage.height - bottom ..< lastImage.height)
        let first = strips.isEmpty ? [Strip(image: lastImage, rows: 0 ..< lastImage.height)] : strips
        var top = 0
        for strip in first + (bottom > 0 ? [footer] : []) {
            let rows = strip.rows
            let source = CGRect(x: 0, y: rows.lowerBound, width: strip.image.width, height: rows.count)
            guard let part = strip.image.cropping(to: source) else { return nil }
            context.draw(part, in: CGRect(
                x: 0, y: CGFloat(height) - CGFloat(top + rows.count) * scale,
                width: CGFloat(width), height: CGFloat(rows.count) * scale,
            ))
            top += rows.count
        }
        return context.makeImage()
    }
}

/// The brightness of every row, reduced to a few columns.
struct RowSignatures {
    static let columns = 64

    let rowCount: Int
    let values: [Float]

    init?(_ image: CGImage) {
        let columns = Self.columns, rowCount = image.height
        // The right edge holds the scroll bar, which moves on its own.
        let usable = image.width - max(1, image.width / 25)
        guard usable >= columns,
              let content = image.cropping(to: CGRect(x: 0, y: 0, width: usable, height: rowCount)) else {
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: columns * rowCount)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: columns, height: rowCount, bitsPerComponent: 8,
                bytesPerRow: columns, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue,
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(content, in: CGRect(x: 0, y: 0, width: columns, height: rowCount))
            return true
        }
        guard isDrawn else { return nil }
        self.rowCount = rowCount
        values = vDSP.integerToFloatingPoint(bytes, floatingPointType: Float.self)
    }

    /// The mean absolute difference between two rows, from 0 to 255.
    static func difference(_ a: RowSignatures, _ rowA: Int, _ b: RowSignatures, _ rowB: Int) -> Float {
        let count = vDSP_Length(columns)
        var squared: Float = 0
        a.values.withUnsafeBufferPointer { a in
            b.values.withUnsafeBufferPointer { b in
                vDSP_distancesq(a.baseAddress! + rowA * columns, 1, b.baseAddress! + rowB * columns, 1, &squared, count)
            }
        }
        return (squared / Float(columns)).squareRoot()
    }
}

enum Matcher {
    struct Match: Equatable {
        /// How far the content moved up, in pixels. Negative when it moved down.
        let offset: Int
        let top: Int
        let bottom: Int
    }

    /// Rows that differ less than this are the same. Allows for dithering.
    private static let sameRow: Float = 1.2
    /// The largest mean difference of a match.
    private static let acceptable: Float = 3
    /// Candidates this close to the best one count as equally good.
    private static let tie: Float = 0.25
    private static let probeCount = 72

    static func match(_ previous: RowSignatures, _ current: RowSignatures, bars: (top: Int, bottom: Int)?) -> Match? {
        let count = current.rowCount
        var top = 0
        while top < count, RowSignatures.difference(previous, top, current, top) < sameRow {
            top += 1
        }
        if top == count { return Match(offset: 0, top: bars?.top ?? 0, bottom: bars?.bottom ?? 0) }
        var bottom = 0
        while bottom < count,
              RowSignatures.difference(previous, count - 1 - bottom, current, count - 1 - bottom) < sameRow {
            bottom += 1
        }
        if let bars {
            (top, bottom) = bars
        } else {
            // A bar that takes most of the frame is content that did not move.
            top = min(top, count * 2 / 5)
            bottom = min(bottom, count * 3 / 10)
        }

        let region = top ..< count - bottom
        let probes = distinctiveRows(of: current, in: region)
        guard probes.count >= 6 else { return nil }
        let minimumOverlap = max(24, region.count / 8)
        guard region.count > minimumOverlap else { return nil }
        let limit = region.count - minimumOverlap

        // A quick look at every offset, with a few rows each.
        var candidates: [(offset: Int, score: Float)] = []
        for offset in -limit ... limit where offset != 0 {
            var sum: Float = 0
            var used = 0
            for row in probes where region.contains(row + offset) {
                sum += RowSignatures.difference(previous, row + offset, current, row)
                used += 1
            }
            guard used >= 5 else { continue }
            candidates.append((offset, sum / Float(used)))
        }
        candidates.sort { $0.score < $1.score }

        // A careful look at the most promising ones, with all rows they share.
        let checked = candidates.prefix(12).filter { $0.score < acceptable * 2 }.map { candidate in
            let rows = max(region.lowerBound, region.lowerBound - candidate.offset)
                ..< min(region.upperBound, region.upperBound - candidate.offset)
            let sum = rows.reduce(Float(0)) {
                $0 + RowSignatures.difference(previous, $1 + candidate.offset, current, $1)
            }
            return (offset: candidate.offset, score: sum / Float(rows.count))
        }
        guard let best = checked.map(\.score).min(), best < acceptable else { return nil }
        // Repeating content, such as a table, matches at several offsets. The
        // smallest movement is the most likely one between two frames.
        let offset = checked.filter { $0.score <= best + tie }.min { abs($0.offset) < abs($1.offset) }!.offset
        return Match(offset: offset, top: top, bottom: bottom)
    }

    /// Rows that differ from the one above, spread over the region. Matching
    /// empty rows says nothing.
    private static func distinctiveRows(of frame: RowSignatures, in region: Range<Int>) -> [Int] {
        let size = max(1, region.count / probeCount)
        return stride(from: region.lowerBound + 1, to: region.upperBound, by: size).compactMap { start in
            (start ..< min(start + size, region.upperBound))
                .map { (row: $0, contrast: RowSignatures.difference(frame, $0 - 1, frame, $0)) }
                .max { $0.contrast < $1.contrast }
                .flatMap { $0.contrast > 2 ? $0.row : nil }
        }
    }
}
