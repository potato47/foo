import Annotation
import AppKit
import CaptureEngine
import CaptureUI
import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// Screenshots, text recognition, pins and the color picker.
public final class ScreenshotModule: FooModule {
    public let id = "screenshot"

    private let settings = SettingsStore.shared
    private var pins: PinnedImages {
        .shared
    }

    public init() {
        Task(priority: .background) {
            // Launching has to stay fast.
            try? await Task.sleep(for: .seconds(5))
            await TextRecognition.warmUp()
        }
    }

    // MARK: Commands

    public private(set) lazy var commands: [FooCommand] = [
        FooCommand(
            id: "capture.area", title: tr("Area"), fullTitle: { tr("Capture Area") },
            panelTitle: { tr("Capture Area") }, symbol: "rectangle.dashed",
            hotKey: HotKey(settingText: "opt+cmd+4"), capturesPanel: true, isInPanel: true,
        ) { [self] in try await captureArea() },
        FooCommand(
            id: "capture.window", title: tr("Window"), fullTitle: { tr("Capture Window") },
            panelTitle: { tr("Capture Window") }, symbol: "macwindow",
            hotKey: HotKey(settingText: "opt+cmd+5"), isInPanel: true,
        ) { [self] in try await captureWindow() },
        FooCommand(
            id: "capture.screen", title: tr("Screen"), fullTitle: { tr("Capture Screen") },
            panelTitle: { tr("Capture Screen") },
            symbol: "menubar.dock.rectangle",
            hotKey: HotKey(settingText: "opt+cmd+3"), capturesPanel: true,
        ) { [self] in try await captureScreen() },
        FooCommand(
            id: "capture.scroll", title: tr("Scrolling"), fullTitle: { tr("Capture Scrolling Page") },
            panelTitle: { tr("Long Screenshot") },
            symbol: "arrow.up.and.down.text.horizontal",
        ) { [self] in try await captureScrolling() },
        FooCommand(
            id: "capture.text", title: tr("Text"), fullTitle: { tr("Copy Text from Screen") },
            panelTitle: { tr("Copy Text") }, symbol: "text.viewfinder", isInPanel: true,
        ) { [self] in try await captureText() },
        FooCommand(
            id: "capture.color", title: tr("Color"), fullTitle: { tr("Pick Color") },
            panelTitle: { tr("Pick Color") }, symbol: "eyedropper",
        ) { [self] in _ = try await pickColor() },
    ]

    private func captureArea() async throws {
        try await prepare(delay: settings[.screenshotDelay])
        let (selection, accessory) = try await selectWithToolbar()
        guard let image = accessory.render(selection) else { throw captureFailure }
        switch accessory.outcome {
        case .copy:
            try await deliver(image, copies: true, saves: false, app: selection.window?.app)
        case .save:
            try await deliverToChosenLocation(image, app: selection.window?.app)
        case .pin:
            pin(image, over: selection.rect)
        case .recognizeText:
            try await copyText(in: image)
        case .scroll:
            try await deliver(
                ScrollCapture.run(selection.rect, on: selection.displayID),
                copies: true, saves: false, app: selection.window?.app,
            )
        }
    }

    private func captureWindow() async throws {
        try await prepare(delay: settings[.screenshotDelay])
        let selection = try await SelectionOverlay.select(.window, freezes: false)
        guard let window = selection.window else { throw FooError.cancelled }
        let image = try await Screenshot.window(
            window.id, includesShadow: settings[.screenshotShadow], showsCursor: settings[.screenshotCursor],
        )
        try await deliver(
            image,
            copies: settings[.screenshotCopies],
            saves: settings[.screenshotSaves],
            app: window.app,
        )
    }

    private func captureScreen() async throws {
        try await prepare(delay: settings[.screenshotDelay])
        let image = try await Screenshot.display(
            displayWithPointer, showsCursor: settings[.screenshotCursor], including: FloatingPanel.windowsInScreenshots,
        )
        try await deliver(image, copies: settings[.screenshotCopies], saves: settings[.screenshotSaves], app: nil)
    }

    private func captureScrolling() async throws {
        try await prepare(delay: 0)
        let selection = try await SelectionOverlay.select(.area)
        let image = try await ScrollCapture.run(selection.rect, on: selection.displayID)
        try await deliver(image, copies: true, saves: false, app: selection.window?.app)
    }

    private func captureText() async throws {
        try await prepare(delay: 0)
        guard let image = try await SelectionOverlay.select(.area).image else { throw captureFailure }
        try await copyText(in: image)
    }

    // MARK: Steps

    private var captureFailure: FooError {
        .failed(tr("The screen could not be captured."))
    }

    private var displayWithPointer: CGDirectDisplayID {
        NSScreen.withPointer?.displayID ?? CGMainDisplayID()
    }

    private func prepare(delay: Int) async throws {
        try await PermissionCenter.shared.require(.screenRecording)
        CaptureThumbnail.dismiss(animated: false)
        try await Countdown.run(seconds: delay)
    }

    private func selectWithToolbar() async throws -> (Selection, ScreenshotAccessory) {
        let accessory = ScreenshotAccessory()
        let selection = try await SelectionOverlay.select(
            .area, showsCursor: settings[.screenshotCursor], accessory: accessory, onReady: accessory.attach,
        )
        return (selection, accessory)
    }

    /// Copies and saves the image, then shows its thumbnail.
    private func deliver(_ image: CapturedImage, copies: Bool, saves: Bool, app: String?) async throws {
        Self.playSound()
        if copies { ImageOutput.copy(image) }
        let item = saves
            ? try await ImageOutput.save(image, app: app)
            : try await ImageOutput.keepTemporarily(image, app: app)
        await showThumbnail(for: item, image: image)
        if !settings[.showsThumbnail] {
            Toast.show(saves ? tr("Screenshot saved") : tr("Screenshot copied"))
        }
    }

    /// Asks where to save the image. If the user cancels, it stays in the history,
    /// because its marks would be lost otherwise.
    private func deliverToChosenLocation(_ image: CapturedImage, app: String?) async throws {
        Self.playSound()
        guard let url = await ImageOutput.chooseURL(app: app) else {
            return try await showThumbnail(for: ImageOutput.keepTemporarily(image, app: app), image: image)
        }
        let item = try await ImageOutput.save(image, to: url)
        await showThumbnail(for: item, image: image)
        if !settings[.showsThumbnail] { showSaved(item) }
    }

    private func showThumbnail(for item: CaptureItem, image: CapturedImage) async {
        var actions = [
            CaptureThumbnail.Action(tr("Copy"), symbol: "doc.on.doc") {
                ImageOutput.copy(image)
                Toast.show(tr("Screenshot copied"))
            },
            CaptureThumbnail.Action(tr("Pin to Screen"), symbol: "pin") { [self] in pin(image) },
        ]
        if item.isTemporary {
            actions.append(.init(tr("Save…"), symbol: "square.and.arrow.down") { [self] in
                Task { await save(image) }
            })
        } else {
            actions.append(.init(tr("Show in Finder"), symbol: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            })
        }
        await CaptureThumbnail.show(item, actions: actions) { [self] in edit(image, title: item.url.lastPathComponent) }
    }

    /// Asks where to save the image. Returns whether it was saved.
    @discardableResult
    private func save(_ image: CapturedImage, over window: NSWindow? = nil) async -> Bool {
        guard let url = await ImageOutput.chooseURL(over: window) else { return false }
        do {
            try await showSaved(ImageOutput.save(image, to: url))
            return true
        } catch {
            Toast.showError(error.localizedDescription)
            return false
        }
    }

    private func showSaved(_ item: CaptureItem) {
        Toast.show(tr("Saved to “\(item.url.deletingLastPathComponent().lastPathComponent)”"))
    }

    private func edit(_ image: CapturedImage, title: String) {
        AnnotationEditor.open(image, title: title, actions: .init(
            copy: { image in
                ImageOutput.copy(image)
                Toast.show(tr("Screenshot copied"))
            },
            save: { [self] in await save($0, over: $1) },
            pin: { [self] in pin($0) },
        ))
    }

    /// `rect` is where the image was on screen, in the global display space.
    private func pin(_ image: CapturedImage, over rect: CGRect? = nil) {
        let origin = rect.map {
            DisplayGeometry.flip(CGPoint(x: $0.minX, y: $0.minY), mainHeight: NSScreen.screens[0].frame.height)
        }
        pins.pin(image, at: origin) { [self] in edit($0, title: tr("Pinned image")) }
    }

    private func copyText(in image: CapturedImage) async throws {
        let result = try await recognize(image)
        guard !result.combined.isEmpty else {
            Toast.show(tr("No text found"), symbol: "text.magnifyingglass")
            return
        }
        ImageOutput.copy(result.combined)
        let preview = result.combined.split(separator: "\n").first.map { String($0.prefix(40)) } ?? ""
        Toast.show(tr("Copied text: \(preview)"), symbol: "text.viewfinder")
    }

    /// Uses the system loupe, which works without the screen recording permission.
    private func pickColor() async throws -> PickColorCommand.Response {
        guard let color = await NSColorSampler().sample()?.usingColorSpace(.sRGB) else { throw FooError.cancelled }
        func string(_ format: ColorFormat) -> String {
            format.string(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
        }
        let value = string(settings[.colorFormat])
        ImageOutput.copy(value)
        Toast.show(tr("Copied \(value)"), symbol: "eyedropper.halffull")
        let formats = ColorFormat.allCases.map { ($0.rawValue, string($0)) }
        return .init(value: value, formats: Dictionary(uniqueKeysWithValues: formats))
    }

    private static let sound = NSSound(
        contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif",
        byReference: true,
    )

    private static func playSound() {
        guard SettingsStore.shared[.playsSounds] else { return }
        sound?.stop()
        sound?.play()
    }

    /// Opens a screenshot from the history.
    public func open(_ item: CaptureItem) {
        annotate(item.url)
    }

    /// Opens any image in the editor. Saving asks for a place, so the file stays as it is.
    public func annotate(_ url: URL) {
        do {
            try edit(ImageFile.read(url), title: url.lastPathComponent)
        } catch {
            Toast.showError(tr("“\(url.lastPathComponent)” could not be opened."))
        }
    }

    /// Copies the text in an image file.
    public func copyText(in url: URL) async throws {
        try await copyText(in: readImage(url.path(percentEncoded: false)))
    }

    // MARK: Interface

    public var panelStatus: AnyView? {
        AnyView(PinnedStatus(pins: pins))
    }

    public func panelOptions(for command: String) -> PanelOptions? {
        // The others start at once, as they have a selection first.
        guard ["capture.area", "capture.window", "capture.screen"].contains(command) else { return nil }
        return PanelOptions(opensFirst: false) { TimerOptions(command: command) }
    }

    public var settingsPane: SettingsPane? {
        SettingsPane(id: id, title: tr("Screenshots"), symbol: "camera.viewfinder", group: .tools) {
            ScreenshotSettingsView()
        }
    }

    // MARK: Command line

    public func register(with router: RemoteRouter, settings: SettingsStore) {
        settings.register(.screenshotFolder)
        settings.register(.screenshotFormat)
        settings.register(.screenshotDelay)
        settings.register(.screenshotCopies)
        settings.register(.screenshotSaves)
        settings.register(.screenshotCursor)
        settings.register(.screenshotShadow)
        settings.register(.colorFormat)
        settings.register(.annotationColor)
        settings.register(.annotationSize)

        router.handle(CaptureCommand.self) { [self] in try await capture($0) }
        router.handle(PickColorCommand.self) { [self] _ in try await pickColor() }
        router.handle(PinCommand.self) { [self] command in
            try pin(readImage(command.path))
            return Acknowledgement()
        }
        router.handle(RecognizeTextCommand.self) { [self] in try await recognizeText(in: $0.path) }
    }

    /// Reads the text in an image file, or in an area the user selects.
    public func recognizeText(in path: String?) async throws -> FooProtocol.RecognizedText {
        let image: CapturedImage
        if let path {
            image = try readImage(path)
        } else {
            try await prepare(delay: 0)
            guard let selected = try await SelectionOverlay.select(.area).image else { throw captureFailure }
            image = selected
        }
        return try await recognize(image)
    }

    private func recognize(_ image: CapturedImage) async throws -> FooProtocol.RecognizedText {
        let hint = Task {
            try await Task.sleep(for: .seconds(1))
            Toast.showProgress(tr("Recognizing text…"), symbol: "text.viewfinder")
        }
        defer { hint.cancel() }
        let start = ContinuousClock.now
        defer { if start.duration(to: .now) > .seconds(1) { Toast.dismiss() } }
        return try await TextRecognition.recognize(image.image)
    }

    private func readImage(_ path: String) throws -> CapturedImage {
        let url = try URL(remotePath: path)
        do {
            return try ImageFile.read(url)
        } catch {
            throw FooError.invalid(tr("“\(path)” is not an image Foo can read."))
        }
    }

    private func capture(_ command: CaptureCommand) async throws -> CaptureCommand.Response {
        guard (0 ... 3600).contains(command.delay) else { throw FooError.invalid(tr("The delay is out of range.")) }
        let output = try command.output.map { try URL(remotePath: $0) }
        try await prepare(delay: Int(command.delay.rounded(.up)))
        var (image, app) = try await takeImage(command)
        if command.annotates, command.target != .selectArea {
            image = try await annotate(image)
        }

        if command.copies { ImageOutput.copy(image) }
        if command.pins { pin(image) }
        let text = command.recognizesText ? try await recognize(image).combined : nil

        var path: String?
        let isUsedOtherwise = command.copies || command.pins || command.recognizesText
        if command.isTransient, let output {
            try await ImageOutput.write(image, to: output, format: command.format ?? .png)
            path = command.output
        } else if output != nil || !isUsedOtherwise {
            let item = try await ImageOutput.save(image, to: output, format: command.format, app: app)
            path = item.url.path(percentEncoded: false)
        }
        return .init(path: path, width: image.image.width, height: image.image.height, text: text)
    }

    private func takeImage(_ command: CaptureCommand) async throws -> (CapturedImage, String?) {
        let showsCursor = command.showsCursor ?? settings[.screenshotCursor]
        let includesShadow = command.includesShadow ?? settings[.screenshotShadow]
        switch command.target {
        case .selectArea where command.annotates:
            let (selection, accessory) = try await selectWithToolbar()
            guard let image = accessory.render(selection) else { throw captureFailure }
            return (image, selection.window?.app)
        case .selectArea:
            let selection = try await SelectionOverlay.select(.area, showsCursor: showsCursor)
            guard let image = selection.image else { throw captureFailure }
            return (image, selection.window?.app)
        case let .area(rect):
            return try await (captureArea(rect.cgRect, showsCursor: showsCursor), nil)
        case .selectWindow:
            let selection = try await SelectionOverlay.select(.window, freezes: false)
            guard let window = selection.window else { throw FooError.cancelled }
            let image = try await Screenshot.window(window.id, includesShadow: includesShadow, showsCursor: showsCursor)
            return (image, window.app)
        case let .window(id):
            guard let window = ScreenContent.visibleWindows(including: NSWindow.windowsInCaptures)
                .first(where: { $0.id == id }) else {
                throw FooError.invalid(tr("There is no window with the number \(String(id))."))
            }
            let image = try await Screenshot.window(id, includesShadow: includesShadow, showsCursor: showsCursor)
            return (image, window.app)
        case let .screen(id):
            if let id, !NSScreen.screens.contains(where: { $0.displayID == id }) {
                throw FooError.invalid(tr("There is no display with the number \(String(id))."))
            }
            let image = try await Screenshot.display(
                id ?? displayWithPointer, showsCursor: showsCursor, including: NSWindow.windowsInCaptures,
            )
            return (image, nil)
        case let .scroll(rect?):
            return try await (ScrollCapture.run(rect.cgRect, on: display(for: rect.cgRect).id), nil)
        case .scroll(nil):
            let selection = try await SelectionOverlay.select(.area)
            return try await (ScrollCapture.run(selection.rect, on: selection.displayID), selection.window?.app)
        }
    }

    /// The display that shows most of the area.
    private func display(for rect: CGRect) throws -> (id: CGDirectDisplayID, frame: CGRect) {
        let mainHeight = NSScreen.screens[0].frame.height
        let displays = NSScreen.screens.map {
            (id: $0.displayID, frame: DisplayGeometry.flip($0.frame, mainHeight: mainHeight))
        }
        guard let id = DisplayGeometry.bestDisplay(for: rect, among: displays),
              let display = displays.first(where: { $0.id == id }) else {
            throw FooError.invalid(tr("The area is not on any display."))
        }
        return display
    }

    private func captureArea(_ rect: CGRect, showsCursor: Bool) async throws -> CapturedImage {
        let (id, frame) = try display(for: rect)
        let screenshot = try await Screenshot.display(
            id, showsCursor: showsCursor, including: NSWindow.windowsInCaptures,
        )
        guard let image = screenshot.cropped(
            to: DisplayGeometry.pixelRect(of: rect, in: frame, scale: screenshot.scale),
        ) else { throw captureFailure }
        return image
    }

    /// Opens the editor and waits until the user is done.
    private func annotate(_ image: CapturedImage) async throws -> CapturedImage {
        try await withCheckedThrowingContinuation { continuation in
            var result: CapturedImage?
            let finish = { (image: CapturedImage) in result = image }
            AnnotationEditor.open(
                image, title: tr("Screenshot"), actions: .init(
                    copy: finish,
                    // The caller decides where the file goes.
                    save: { image, _ in
                        finish(image)
                        return true
                    },
                    pin: finish,
                ),
            ) {
                if let result {
                    continuation.resume(returning: result)
                } else {
                    continuation.resume(throwing: FooError.cancelled)
                }
            }
        }
    }
}

/// The same for every screenshot that can wait.
private struct TimerOptions: View {
    let command: String
    @State private var settings = SettingsStore.shared
    @Environment(CommandRegistry.self) private var registry

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(tr("Timer"), selection: settings.binding(.screenshotDelay)) {
                Text(tr("No Timer")).tag(0)
                ForEach([3, 5, 10], id: \.self) { Text(tr("\($0) seconds")).tag($0) }
            }
            .pickerStyle(.segmented)
            .buttonSizing(.flexible)
            .labelsHidden()
            HStack {
                Spacer()
                Button(tr("Capture")) { registry.run(command) }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
        }
    }
}

private struct PinnedStatus: View {
    let pins: PinnedImages

    var body: some View {
        if !pins.pins.isEmpty {
            PanelCard {
                HStack {
                    Label(tr("\(pins.pins.count) pinned"), systemImage: "pin.fill")
                    Spacer()
                    if pins.clickThroughCount > 0 {
                        Button(tr("Make Clickable"), action: pins.restoreInteraction)
                    }
                    Button(tr("Close All"), action: pins.closeAll)
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
        }
    }
}
