import AVFoundation

// Prints "WIDTH HEIGHT SECONDS FRAMES AUDIOTRACKS" of an image, GIF or video.

let url = URL(filePath: CommandLine.arguments[1])

if ["mov", "mp4"].contains(url.pathExtension) {
    let asset = AVURLAsset(url: url)
    guard let video = try await asset.loadTracks(withMediaType: .video).first else { fatalError("no video track") }
    let size = try await video.load(.naturalSize)
    let duration = try await asset.load(.duration).seconds
    let audio = try await asset.loadTracks(withMediaType: .audio).count
    print(Int(size.width), Int(size.height), String(format: "%.2f", duration), 0, audio)
} else {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("not an image") }
    let count = CGImageSourceGetCount(source)
    let seconds = (0 ..< count).reduce(0.0) { sum, index in
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        return sum + (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0)
    }
    print(image.width, image.height, String(format: "%.2f", seconds), count, 0)
}
