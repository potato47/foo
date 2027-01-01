import AVFoundation

nonisolated enum Waveform {
    /// The loudest sample of each part, from 0 to 1.
    @concurrent static func levels(of url: URL, count: Int) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let (duration, tracks) = try await asset.load(.duration, .tracks)
        guard let track = tracks.first(where: { $0.mediaType == .audio }), duration.seconds > 0 else { return [] }
        // Enough to see, and much less to read.
        let rate = 8000
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        let provider = reader.outputProvider(for: output)
        try reader.start()
        defer { reader.cancelReading() }

        let total = max(1, Int(duration.seconds * Double(rate)))
        var levels = [Float](repeating: 0, count: count), position = 0
        while let next = try await provider.next() {
            try Task.checkCancellation()
            guard let buffer = CMReadySampleBuffer<CMReadOnlyDataBlockBuffer>(next) else { continue }
            for region in buffer.content.regions {
                region.withContiguousStorageIfAvailable { (bytes: UnsafeBufferPointer<UInt8>) in
                    UnsafeRawBufferPointer(bytes).withMemoryRebound(to: Int16.self) { samples in
                        for sample in samples {
                            let index = min(count - 1, position * count / total)
                            levels[index] = max(levels[index], abs(Float(sample)) / 32768)
                            position += 1
                        }
                    }
                }
            }
        }
        // Quiet recordings should be visible as well.
        let loudest = levels.max() ?? 0
        return loudest > 0 ? levels.map { $0 / loudest } : levels
    }
}
