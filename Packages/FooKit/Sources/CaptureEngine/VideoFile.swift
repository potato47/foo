import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Joins, trims and converts recordings.
public enum VideoFile {
    public enum Failure: Error {
        case noVideo
        case unsupportedFormat(String)
        case exportFailed
    }

    public struct Info: Sendable, Equatable {
        public let duration: Double
        public let width: Int
        public let height: Int
        public let audioTrackCount: Int
    }

    public static func info(of url: URL) async throws -> Info {
        let asset = AVURLAsset(url: url)
        let (duration, tracks) = try await asset.load(.duration, .tracks)
        guard let video = tracks.first(where: { $0.mediaType == .video }) else { throw Failure.noVideo }
        let size = try await video.load(.naturalSize)
        return Info(
            duration: duration.seconds,
            width: Int(size.width),
            height: Int(size.height),
            audioTrackCount: tracks.count { $0.mediaType == .audio },
        )
    }

    // MARK: Joining

    /// Writes the parts of a recording into one file without encoding them again.
    public static func join(_ parts: [URL], to output: URL) async throws {
        guard let first = parts.first else { throw Failure.noVideo }
        let type = try fileType(of: output)
        try prepare(output)
        if parts.count == 1, type == .mp4 {
            try FileManager.default.moveItem(at: first, to: output)
            return
        }

        let composition = AVMutableComposition()
        var end = CMTime.zero
        for part in parts {
            let asset = AVURLAsset(url: part)
            let duration = try await asset.load(.duration)
            guard duration > .zero else { continue }
            for mediaType in [AVMediaType.video, .audio] {
                for (index, track) in try await asset.loadTracks(withMediaType: mediaType).enumerated() {
                    let targets = composition.tracks(withMediaType: mediaType)
                    let target = index < targets.count
                        ? targets[index]
                        : composition.addMutableTrack(
                            withMediaType: mediaType,
                            preferredTrackID: kCMPersistentTrackID_Invalid,
                        )
                    let range = try await track.load(.timeRange)
                    try target?.insertTimeRange(range, of: track, at: end + range.start)
                }
            }
            end = end + duration
        }
        try await export(composition, preset: AVAssetExportPresetPassthrough, range: nil, to: output, type: type)
    }

    // MARK: Converting

    /// Trims a recording and converts it to the format of the extension of `output`.
    public static func convert(
        _ input: URL,
        to output: URL,
        range: ClosedRange<Double>? = nil,
        framesPerSecond: Int? = nil,
        width: Int? = nil,
        progress: @escaping @Sendable (Double) -> Void = { _ in },
    ) async throws {
        let asset = AVURLAsset(url: input)
        let duration = try await asset.load(.duration).seconds
        let range = (range ?? 0 ... duration).clamped(to: 0 ... duration)
        if output.pathExtension.lowercased() == "gif" {
            try prepare(output)
            try await writeGIF(
                asset, to: output, range: range, framesPerSecond: framesPerSecond ?? 15, width: width ?? 800,
                progress: progress,
            )
            return
        }

        let type = try fileType(of: output)
        try prepare(output)
        let timeRange = CMTimeRange(
            start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
            end: CMTime(seconds: range.upperBound, preferredTimescale: 600),
        )
        guard width != nil || framesPerSecond != nil else {
            try await export(asset, preset: AVAssetExportPresetPassthrough, range: timeRange, to: output, type: type)
            return
        }
        let composition = try await scaledComposition(of: asset, width: width, framesPerSecond: framesPerSecond)
        try await export(
            asset, preset: AVAssetExportPresetHEVCHighestQuality, range: timeRange, to: output, type: type,
            composition: composition,
        )
    }

    private static func scaledComposition(
        of asset: AVAsset, width: Int?, framesPerSecond: Int?,
    ) async throws -> AVVideoComposition {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideo }
        let size = try await track.load(.naturalSize)
        let factor = min(1, CGFloat(width ?? Int(size.width)) / size.width)
        let target = DisplayGeometry.evenSize(CGSize(width: size.width * factor, height: size.height * factor))
        let (range, rate) = try await track.load(.timeRange, .nominalFrameRate)

        var layer = AVVideoCompositionLayerInstruction.Configuration(assetTrack: track)
        layer.setTransform(CGAffineTransform(scaleX: factor, y: factor), at: .zero)
        let instruction = AVVideoCompositionInstruction.Configuration(
            layerInstructions: [AVVideoCompositionLayerInstruction(configuration: layer)], timeRange: range,
        )
        let frames = framesPerSecond ?? Int(rate.rounded(.up))
        let configuration = AVVideoComposition.Configuration(
            frameDuration: CMTime(value: 1, timescale: CMTimeScale(max(1, frames))),
            instructions: [AVVideoCompositionInstruction(configuration: instruction)],
            renderSize: CGSize(width: target.width, height: target.height),
        )
        return AVVideoComposition(configuration: configuration)
    }

    private static func export(
        _ asset: AVAsset, preset: String, range: CMTimeRange?, to output: URL, type: AVFileType,
        composition: AVVideoComposition? = nil,
    ) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw Failure.exportFailed }
        if let range { session.timeRange = range }
        session.videoComposition = composition
        session.shouldOptimizeForNetworkUse = true
        try await session.export(to: output, as: type)
    }

    private static func fileType(of url: URL) throws -> AVFileType {
        switch url.pathExtension.lowercased() {
        case "mp4", "m4v": .mp4
        case "mov": .mov
        default: throw Failure.unsupportedFormat(url.pathExtension)
        }
    }

    private static func prepare(_ output: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        if files.fileExists(atPath: output.path(percentEncoded: false)) {
            try files.removeItem(at: output)
        }
    }

    // MARK: GIF

    private static func writeGIF(
        _ asset: AVAsset, to output: URL, range: ClosedRange<Double>, framesPerSecond: Int, width: Int,
        progress: @Sendable (Double) -> Void,
    ) async throws {
        // GIF delays are multiples of 10 ms, and most viewers slow down
        // animations with less than 20 ms.
        let delay = max(0.02, (100 / Double(framesPerSecond)).rounded() / 100)
        let count = max(1, Int(((range.upperBound - range.lowerBound) / delay).rounded()))
        let times = (0 ..< count).map {
            CMTime(seconds: range.lowerBound + Double($0) * delay, preferredTimescale: 600)
        }
        guard let destination = CGImageDestinationCreateWithURL(
            output as CFURL, UTType.gif.identifier as CFString, count, nil,
        ) else { throw Failure.exportFailed }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        let frameProperties = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay,
            ],
        ] as CFDictionary

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: width, height: 0)
        generator.requestedTimeToleranceBefore = CMTime(seconds: delay / 2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: delay / 2, preferredTimescale: 600)

        // A still screen produces few frames, so a time may have none nearby.
        // The previous image is what was on screen then. The file needs exactly
        // `count` images, so times before the first image repeat that one.
        var previous: CGImage?
        var written = 0
        var skipped = 0
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            guard let image = (try? result.image) ?? previous else {
                skipped += 1
                continue
            }
            for _ in 0 ... skipped {
                CGImageDestinationAddImage(destination, image, frameProperties)
                written += 1
            }
            skipped = 0
            previous = image
            progress(Double(written) / Double(count))
        }
        guard written > 0, CGImageDestinationFinalize(destination) else { throw Failure.exportFailed }
    }

    /// Guesses the size of a GIF by writing a few evenly spaced frames.
    public static func estimatedGIFByteCount(
        _ input: URL, range: ClosedRange<Double>, framesPerSecond: Int, width: Int,
    ) async throws -> Int64 {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sampleLength = min(range.upperBound - range.lowerBound, 0.8)
        let middle = (range.lowerBound + range.upperBound) / 2
        let sample = (middle - sampleLength / 2) ... (middle + sampleLength / 2)
        let output = folder.appending(path: "sample.gif")
        try await convert(input, to: output, range: sample, framesPerSecond: framesPerSecond, width: width)
        let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard sampleLength > 0 else { return Int64(size) }
        return Int64(Double(size) * (range.upperBound - range.lowerBound) / sampleLength)
    }

    /// The first frame, for thumbnails.
    public static func posterImage(of url: URL, maximumSize: CGFloat) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maximumSize, height: maximumSize)
        return try? await generator.image(at: .zero).image
    }
}
