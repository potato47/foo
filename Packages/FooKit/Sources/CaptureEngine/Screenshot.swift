import CoreGraphics
import ScreenCaptureKit

/// A captured image and the number of its pixels per point.
public struct CapturedImage: @unchecked Sendable {
    // CGImage is immutable.
    public let image: CGImage
    public let scale: CGFloat

    public init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
    }

    /// The size in points.
    public var size: CGSize {
        CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }

    public func cropped(to pixels: CGRect) -> CapturedImage? {
        image.cropping(to: pixels).map { CapturedImage(image: $0, scale: scale) }
    }
}

/// Takes still images.
public enum Screenshot {
    public enum Failure: Error {
        case noImage
    }

    /// Captures a whole display without the windows of Foo, except those listed.
    public static func display(
        _ id: CGDirectDisplayID,
        showsCursor: Bool,
        including ownWindows: Set<CGWindowID>,
    ) async throws -> CapturedImage {
        let content = try await ScreenContent.shareable()
        let display = try ScreenContent.display(id, in: content)
        let filter = SCContentFilter(
            display: display,
            excludingApplications: ScreenContent.ownApplication(in: content),
            exceptingWindows: content.windows.filter { ownWindows.contains($0.windowID) },
        )
        return try await capture(filter) {
            $0.showsCursor = showsCursor
            $0.setSize(filter.contentRect.size, scale: filter.pointPixelScale)
        }
    }

    /// Captures one window, even where other windows cover it.
    public static func window(
        _ id: CGWindowID,
        includesShadow: Bool,
        showsCursor: Bool,
    ) async throws -> CapturedImage {
        let content = try await ScreenContent.shareable()
        let filter = try SCContentFilter(desktopIndependentWindow: ScreenContent.window(id, in: content))
        // Without a size, the image is as large as the window with its shadow.
        return try await capture(filter) {
            $0.showsCursor = showsCursor
            $0.ignoreShadows = !includesShadow
        }
    }

    fileprivate static func capture(
        _ filter: SCContentFilter,
        _ configure: (SCScreenshotConfiguration) -> Void,
    ) async throws -> CapturedImage {
        let configuration = SCScreenshotConfiguration()
        configuration.dynamicRange = .sdr
        configure(configuration)
        let output = try await SCScreenshotManager.captureScreenshot(
            contentFilter: filter,
            configuration: configuration,
        )
        guard let image = output.sdrImage else { throw Failure.noImage }
        return CapturedImage(image: image, scale: CGFloat(filter.pointPixelScale))
    }
}

private extension SCScreenshotConfiguration {
    func setSize(_ size: CGSize, scale: Float) {
        width = Int((size.width * CGFloat(scale)).rounded())
        height = Int((size.height * CGFloat(scale)).rounded())
    }
}

/// Captures the same part of a display again and again.
public struct AreaCapturer: @unchecked Sendable {
    // The filter is not changed after it is made.
    private let filter: SCContentFilter
    private let sourceRect: CGRect

    /// `rect` is in points of the global display space. The windows of Foo are
    /// left out, except those listed.
    public init(rect: CGRect, display id: CGDirectDisplayID, including ownWindows: Set<CGWindowID>) async throws {
        let content = try await ScreenContent.shareable()
        let display = try ScreenContent.display(id, in: content)
        filter = SCContentFilter(
            display: display,
            excludingApplications: ScreenContent.ownApplication(in: content),
            exceptingWindows: content.windows.filter { ownWindows.contains($0.windowID) },
        )
        sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
    }

    public func capture() async throws -> CapturedImage {
        try await Screenshot.capture(filter) {
            $0.showsCursor = false
            $0.sourceRect = sourceRect
            $0.setSize(sourceRect.size, scale: filter.pointPixelScale)
        }
    }
}
