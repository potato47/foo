import Foundation

/// Builds file names from a template such as `{kind} {date} {time}`.
public struct FileNaming: Sendable {
    public static let defaultTemplate = "{kind} {date} {time}"
    public static let tokens = ["{kind}", "{date}", "{time}", "{app}"]

    public let template: String

    public init(template: String) {
        self.template = template
    }

    public func name(kind: String, app: String? = nil, date: Date, timeZone: TimeZone = .current) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let parts = calendar.dateComponents(in: timeZone, from: date)
        let day = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        // A colon would show up as a slash in the Finder.
        let time = String(format: "%02d.%02d.%02d", parts.hour!, parts.minute!, parts.second!)
        let name = template
            .replacing("{kind}", with: kind)
            .replacing("{date}", with: day)
            .replacing("{time}", with: time)
            .replacing("{app}", with: app ?? "")
        let cleaned = name
            .replacing("/", with: "-")
            .replacing(":", with: ".")
            .split(separator: " ").joined(separator: " ")
        let limited = String(cleaned.prefix(180))
        return limited.isEmpty || limited.hasPrefix(".") ? "\(kind) \(day) \(time)" : limited
    }

    /// A URL in `folder` that no file uses yet.
    public static func availableURL(in folder: URL, name: String, fileExtension: String) -> URL {
        var url = folder.appending(path: "\(name).\(fileExtension)")
        var number = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            url = folder.appending(path: "\(name) \(number).\(fileExtension)")
            number += 1
        }
        return url
    }
}
