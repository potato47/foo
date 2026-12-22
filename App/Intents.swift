import AppIntents
import FooCore

/// The actions in Shortcuts and Spotlight.
///
/// The system reads these titles from the app bundle, so they are written as
/// `LocalizedStringResource` and follow the language of macOS.
enum ScreenshotKind: String, AppEnum {
    case area, window, screen, scrolling

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("Screenshot Type"))
    static let caseDisplayRepresentations: [ScreenshotKind: DisplayRepresentation] = [
        .area: DisplayRepresentation(title: LocalizedStringResource("Area")),
        .window: DisplayRepresentation(title: LocalizedStringResource("Window")),
        .screen: DisplayRepresentation(title: LocalizedStringResource("Screen")),
        .scrolling: DisplayRepresentation(title: LocalizedStringResource("Scrolling")),
    ]

    var command: String {
        self == .scrolling ? "capture.scroll" : "capture.\(rawValue)"
    }
}

struct TakeScreenshotIntent: AppIntent {
    static let title = LocalizedStringResource("Take Screenshot")
    static let description =
        IntentDescription(LocalizedStringResource("Captures an area, a window or the whole screen."))

    @Parameter(title: LocalizedStringResource("Type"), default: .area)
    var kind: ScreenshotKind

    func perform() async throws -> some IntentResult {
        try await AppDelegate.shared.registry.perform(kind.command)
        return .result()
    }
}

struct ToggleRecordingIntent: AppIntent {
    static let title = LocalizedStringResource("Start or Stop Recording")
    static let description =
        IntentDescription(LocalizedStringResource("Starts a screen recording, or finishes the current one."))

    func perform() async throws -> some IntentResult {
        try await AppDelegate.shared.registry.perform("record.toggle")
        return .result()
    }
}

struct RecognizeTextIntent: AppIntent {
    static let title = LocalizedStringResource("Copy Text from Screen")
    static let description = IntentDescription(LocalizedStringResource("Recognizes the text in an area you select."))

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let result = try await AppDelegate.shared.screenshots.recognizeText(in: nil)
        return .result(value: result.combined)
    }
}

struct FooShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TakeScreenshotIntent(),
            phrases: ["Take a screenshot with \(.applicationName)"],
            shortTitle: LocalizedStringResource("Take Screenshot"),
            systemImageName: "camera.viewfinder",
        )
        AppShortcut(
            intent: ToggleRecordingIntent(),
            phrases: ["Record the screen with \(.applicationName)"],
            shortTitle: LocalizedStringResource("Start or Stop Recording"),
            systemImageName: "record.circle",
        )
        AppShortcut(
            intent: RecognizeTextIntent(),
            phrases: ["Copy text from the screen with \(.applicationName)"],
            shortTitle: LocalizedStringResource("Copy Text from Screen"),
            systemImageName: "text.viewfinder",
        )
    }
}
