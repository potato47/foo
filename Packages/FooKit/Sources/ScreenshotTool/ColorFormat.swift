import AppKit
import FooCore

/// How a picked color is written.
public nonisolated enum ColorFormat: String, CaseIterable, SettingValue {
    case hex, rgb, hsl, oklch, swiftUI

    public var title: String {
        switch self {
        case .hex: "HEX"
        case .rgb: "RGB"
        case .hsl: "HSL"
        case .oklch: "OKLCH"
        case .swiftUI: "SwiftUI"
        }
    }

    /// Components are sRGB from 0 to 1.
    public func string(red: Double, green: Double, blue: Double) -> String {
        func byte(_ value: Double) -> Int {
            Int((min(max(value, 0), 1) * 255).rounded())
        }
        switch self {
        case .hex:
            return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
        case .rgb:
            return "rgb(\(byte(red)), \(byte(green)), \(byte(blue)))"
        case .hsl:
            let (hue, saturation, lightness) = Self.hsl(red, green, blue)
            return "hsl(\(Int(hue.rounded()) % 360), \(Int((saturation * 100).rounded()))%, \(Int((lightness * 100).rounded()))%)"
        case .oklch:
            let (lightness, chroma, hue) = Self.oklch(red, green, blue)
            return String(format: "oklch(%.1f%% %.3f %.1f)", lightness * 100, chroma, chroma < 0.0005 ? 0 : hue)
        case .swiftUI:
            return String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", red, green, blue)
        }
    }

    private static func hsl(_ red: Double, _ green: Double, _ blue: Double) -> (Double, Double, Double) {
        let high = max(red, green, blue), low = min(red, green, blue)
        let lightness = (high + low) / 2, range = high - low
        guard range > 0 else { return (0, 0, lightness) }
        let saturation = range / (1 - abs(2 * lightness - 1))
        var hue = switch high {
        case red: (green - blue) / range
        case green: (blue - red) / range + 2
        default: (red - green) / range + 4
        }
        if hue < 0 { hue += 6 }
        return (hue * 60, saturation, lightness)
    }

    private static func oklch(_ red: Double, _ green: Double, _ blue: Double) -> (Double, Double, Double) {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let r = linear(red), g = linear(green), b = linear(blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let hue = atan2(bb, a) * 180 / .pi
        return (lightness, hypot(a, bb), hue < 0 ? hue + 360 : hue)
    }
}
