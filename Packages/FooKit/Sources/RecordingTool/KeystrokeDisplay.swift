import AppKit
import FooCore
import FooUI
import Observation
import SwiftUI

/// Shows pressed shortcuts at the bottom of the recorded area.
///
/// The panel is part of the recording. All other windows of Foo are not.
final class KeystrokeDisplay {
    private let panel = FloatingPanel(level: .statusBar)
    private let model = KeystrokeModel()
    private let showsAllKeys: Bool
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var hiding: Task<Void, Never>?

    var windowID: CGWindowID {
        CGWindowID(panel.windowNumber)
    }

    /// `area` is in AppKit coordinates.
    init(area: CGRect, showsAllKeys: Bool) {
        self.showsAllKeys = showsAllKeys
        panel.ignoresMouseEvents = true
        let size = CGSize(width: min(area.width, 720), height: min(area.height, 110))
        panel.setContent(KeystrokeView(model: model).frame(width: size.width, height: size.height))
        panel.setFrame(
            CGRect(x: area.midX - size.width / 2, y: area.minY + 16, width: size.width, height: size.height),
            display: true,
        )
        // On screen from the start, because the recording looks for it then.
        panel.orderFrontRegardless()
    }

    func start() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        // Listening only: the tap cannot delay or change what is typed. macOS
        // hides passwords from it.
        tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return nil }
                let address = UInt(bitPattern: context)
                let isDisabled = type == .tapDisabledByTimeout || type == .tapDisabledByUserInput
                let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                let flags = event.flags.rawValue
                // The source is on the main run loop.
                MainActor.assumeIsolated {
                    guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
                    let display = Unmanaged<KeystrokeDisplay>.fromOpaque(pointer).takeUnretainedValue()
                    if isDisabled {
                        display.enable()
                    } else {
                        display.show(keyCode: code, flags: NSEvent.ModifierFlags(rawValue: UInt(flags)))
                    }
                }
                return nil
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque(),
        )
        guard let tap else { return }
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        enable()
    }

    func stop() {
        hiding?.cancel()
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        panel.orderOut(nil)
    }

    private func enable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    func show(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        let modifiers = HotKey.Modifiers(flags)
        guard Self.isVisible(keyCode: keyCode, modifiers: modifiers, showsAllKeys: showsAllKeys) else { return }
        model.text = HotKey(keyCode: Int(keyCode), modifiers: modifiers).displayText
        model.isVisible = true
        hiding?.cancel()
        hiding = Task { [model] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { model.isVisible = false }
        }
    }

    /// By default only shortcuts and keys that produce no text are shown.
    static func isVisible(keyCode: UInt16, modifiers: HotKey.Modifiers, showsAllKeys: Bool) -> Bool {
        if showsAllKeys || !modifiers.isDisjoint(with: [.control, .command]) { return true }
        // Option alone types special characters on many layouts.
        let silent: Set<UInt16> = [53, 48, 123, 124, 125, 126, 115, 116, 119, 121]
        return silent.contains(keyCode) || KeyNames.isFunctionKey(keyCode)
    }
}

@Observable
private final class KeystrokeModel {
    var text = ""
    var isVisible = false
}

private struct KeystrokeView: View {
    let model: KeystrokeModel

    var body: some View {
        Text(model.text)
            .font(.system(size: 34, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            // A solid background, because glass has nothing to refract in a recording.
            .background(.black.opacity(0.72), in: .rect(cornerRadius: 16))
            .opacity(model.isVisible ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: model.isVisible)
            .frame(maxHeight: .infinity, alignment: .bottom)
    }
}
