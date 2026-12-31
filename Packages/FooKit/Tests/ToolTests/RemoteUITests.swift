import AppKit
@testable import FooCore
import FooProtocol
import Foundation
@testable import RemoteUI
import SwiftUI
import Testing

struct PromptQueueTests {
    /// Waits until everything that can run has run.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(50))
    }

    @Test func `shows one at A time, in order`() async throws {
        let queue = PromptQueue()
        var events: [String] = []
        let tasks = (1 ... 3).map { number in
            Task {
                try await queue.run {
                    events.append("begin \(number)")
                    try await Task.sleep(for: .milliseconds(20))
                    events.append("end \(number)")
                }
            }
        }
        for task in tasks {
            try await task.value
        }
        #expect(events == (1 ... 3).flatMap { ["begin \($0)", "end \($0)"] })
    }

    @Test func `forgets who no longer waits`() async throws {
        let queue = PromptQueue()
        var shown: [Int] = []
        func enter(_ number: Int) -> Task<Void, any Error> {
            Task { try await queue.run { shown.append(number); try await Task.sleep(for: .seconds(20)) } }
        }
        let first = enter(1)
        try await settle()
        let second = enter(2)
        try await settle()
        let third = enter(3)
        try await settle()
        second.cancel()
        await #expect(throws: CancellationError.self) { try await second.value }
        #expect(shown == [1])
        // The caller of the first is gone, so the next one that still waits follows.
        first.cancel()
        for _ in 0 ..< 100 where shown.count < 2 {
            try await settle()
        }
        #expect(shown == [1, 3])
        third.cancel()
        _ = try? await third.value
        #expect(try await queue.run { "free" } == "free")
    }

    @Test func `A failure makes room`() async throws {
        let queue = PromptQueue()
        await #expect(throws: FooError.self) { try await queue.run { throw FooError.failed("") } }
        #expect(try await queue.run { 1 } == 1)
    }
}

struct PromptTimeoutTests {
    @Test func `tells apart no answer and cancelled`() async throws {
        await #expect { try await RemoteUIModule.withTimeout(0.05) { try await Task.sleep(for: .seconds(20)) } }
            throws: { ($0 as? FooError)?.code == .failed }
        await #expect { try await RemoteUIModule.withTimeout(20) { throw FooError.cancelled } }
            throws: { FooError.isCancellation($0) }
        #expect(try await RemoteUIModule.withTimeout(20) { "yes" } == "yes")
        #expect(try await RemoteUIModule.withTimeout(nil) { "yes" } == "yes")
    }

    @Test func `ends when the caller is gone`() async throws {
        let task = Task { try await RemoteUIModule.withTimeout(20) { try await Task.sleep(for: .seconds(20)) } }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        await #expect { try await task.value } throws: { FooError.isCancellation($0) }
    }
}

struct QuestionCheckTests {
    /// Only what can be shown and answered.
    @Test(arguments: [
        #"{"message":" "}"#, #"{"message":"?","buttons":["a","a"]}"#, #"{"message":"?","buttons":[""]}"#,
        #"{"message":"?","buttons":["a"],"cancelButton":"a"}"#, #"{"message":"?","buttons":["a","b","c","d","e"]}"#,
    ]) func `refuses confirmations`(json: String) throws {
        let command = try ConfirmCommand(json: Data(json.utf8))
        #expect(throws: FooError.self) { try command.question.check(); try command.check() }
    }

    @Test(arguments: [
        #"{"message":"?","choices":[]}"#, #"{"message":"?","choices":["a"],"selected":["b"]}"#,
        #"{"message":"?","choices":["a","b"],"selected":["a","b"]}"#,
    ]) func `refuses lists`(json: String) throws {
        let command = try ChooseCommand(json: Data(json.utf8))
        #expect(throws: FooError.self) { try command.check() }
    }
}

struct KeyGuardTests {
    /// Which of the keys arrive, for a panel that appears at 10 seconds.
    private func accepted(_ times: [TimeInterval]) -> [TimeInterval] {
        var keys = KeyGuard(from: 10)
        return times.filter { keys.accepts(at: $0) }
    }

    @Test func `waits until the keyboard is quiet`() {
        // Someone types, or holds a key down. Both the shortcut and the key
        // itself are asked about, so times can repeat.
        #expect(accepted([10.1, 10.4, 10.8, 11.2, 11.6, 11.6, 12.2, 12.21]) == [12.2, 12.21])
    }

    @Test func `is open after A pause`() {
        #expect(accepted([10.6]) == [10.6])
    }

    /// Typed before the panel appeared, but delivered after it.
    @Test func `ignores keys from before`() {
        #expect(accepted([9.9, 10.45]) == [])
    }
}

struct ConfirmPromptTests {
    private final class Answers {
        var all: [String?] = []
    }

    private func make(
        _ buttons: [String] = [], destructive: Bool = false, canCancel: Bool = true,
    ) -> (ConfirmPrompt, Answers) {
        var command = ConfirmCommand(question: Question("?"))
        command.buttons = buttons
        command.cancelButton = "No"
        command.isDestructive = destructive
        command.canCancel = canCancel
        let answers = Answers()
        return (ConfirmPrompt(command) { answers.all.append($0?.button) }, answers)
    }

    @Test func `the main button is last and selected`() {
        let (prompt, answers) = make(["Save", "Discard"])
        #expect(prompt.buttons.map(\.title) == ["No", "Discard", "Save"])
        #expect(prompt.buttons.map(\.isProminent) == [false, false, true])
        prompt.handle(.submit)
        prompt.handle(.left)
        prompt.handle(.submit)
        prompt.handle(.left)
        prompt.handle(.submit)
        #expect(answers.all == ["Save", "Discard", nil])
        prompt.handle(.left)
        #expect(prompt.selection == 2)
    }

    @Test func `return does not destroy`() {
        let (prompt, answers) = make(["Delete", "Archive"], destructive: true)
        #expect(prompt.buttons.map(\.isDestructive) == [false, false, true])
        prompt.handle(.submit)
        prompt.buttons[2].action()
        #expect(answers.all == [nil, "Delete"])
    }

    @Test func `A message can only be closed`() {
        let (prompt, answers) = make(["Fine"], canCancel: false)
        #expect(prompt.buttons.map(\.title) == ["Fine"])
        prompt.handle(.right)
        prompt.cancel()
        #expect(answers.all == ["Fine"])
    }
}

struct ChoosePromptTests {
    private final class Answers {
        var all: [[String]?] = []
    }

    private func make(
        _ choices: [String], selected: [String] = [], multiple: Bool = false,
    ) -> (ChoosePrompt, Answers) {
        var command = ChooseCommand(question: Question("?"), choices: choices)
        command.selected = selected
        command.allowsMultiple = multiple
        let answers = Answers()
        return (ChoosePrompt(command) { answers.all.append($0?.values) }, answers)
    }

    @Test func `chooses with the keyboard`() {
        let (prompt, answers) = make(["a", "b", "c"], selected: ["b"])
        prompt.handle(.submit)
        prompt.handle(.down)
        prompt.handle(.commit)
        prompt.handle(.down)
        prompt.handle(.submit)
        prompt.cancel()
        #expect(answers.all == [["b"], ["c"], ["a"], nil])
    }

    @Test func `filters by name, pinyin and punctuation`() async {
        let (prompt, answers) = make(["生产环境", "测试环境", "a/b", "main"])
        // Works at once, and better when the readings are known.
        prompt.query = "测试"
        #expect(prompt.results.map(\.title) == ["测试环境"])
        await prompt.readTexts()
        for (query, titles) in [
            ("schj", ["生产环境"]), ("ceshi", ["测试环境"]), ("环境", ["生产环境", "测试环境"]), ("/", ["a/b"]), ("zzz", []),
            (" ", ["生产环境", "测试环境", "a/b", "main"]),
        ] {
            prompt.query = query
            #expect(prompt.results.map(\.title) == titles)
        }
        prompt.query = "zzz"
        prompt.handle(.down)
        prompt.handle(.submit)
        #expect(answers.all.isEmpty)
    }

    @Test func `keeps the check marks while filtering`() async {
        let (prompt, answers) = make(["one", "two", "three"], selected: ["three"], multiple: true)
        await prompt.readTexts()
        prompt.query = "one"
        prompt.handle(.submit)
        #expect(answers.all.isEmpty)
        prompt.query = ""
        #expect(prompt.selected?.title == "one")
        prompt.handle(.commit)
        // In the order of the list, not of the clicks.
        #expect(answers.all == [["one", "three"]])
        prompt.pick(prompt.choices[0])
        prompt.pick(prompt.choices[2])
        prompt.handle(.commit)
        #expect(answers.all.last == [])
    }
}

struct PromptPanelTests {
    private final class Recorder: Prompt {
        var content: AnyView?
        var buttons: [PromptButton] = []
        var keys: [PromptKey] = []
        var cancellations = 0
        func handle(_ key: PromptKey) {
            keys.append(key)
        }

        func cancel() {
            cancellations += 1
        }
    }

    private func key(_ characters: String, _ modifiers: NSEvent.ModifierFlags = .command, after: Double) throws
        -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime + after, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 36,
        ))
    }

    @Test func `ignores keys at first`() throws {
        let prompt = Recorder()
        let panel = PromptPanel(question: Question("?"), prompt: prompt)
        // ⌘Q meant for another app must not quit Foo either.
        #expect(try panel.performKeyEquivalent(with: key("q", after: 0.1)))
        try panel.sendEvent(key("\r", [], after: 0.2))
        #expect(prompt.cancellations == 0 && prompt.keys.isEmpty)
        #expect(try panel.performKeyEquivalent(with: key("\r", after: 1)))
        #expect(try panel.performKeyEquivalent(with: key("q", after: 1.1)))
        #expect(try panel.performKeyEquivalent(with: key("w", after: 1.2)))
        #expect(prompt.keys == [.commit] && prompt.cancellations == 2)
    }

    @Test func `long text does not make the panel too high`() {
        let short = PromptPanel(question: Question("?"), prompt: Recorder())
        let long = PromptPanel(
            question: Question("?", detail: String(repeating: "Line\n", count: 500)), prompt: Recorder(),
        )
        #expect(long.frame.height > short.frame.height + 100)
        #expect(long.frame.height < 480)
        #expect(long.frame.width == short.frame.width)
    }
}

/// Dragging the card moves it, which must not take clicks from what is on it.
@Suite(.serialized)
struct PromptMouseTests {
    /// Sends events at a point from the top left of the card.
    private func send(_ types: [NSEvent.EventType], to panel: PromptPanel, x: CGFloat, y: CGFloat) async throws {
        let margin = PromptView.margin
        for (index, type) in types.enumerated() {
            let offset = type == .leftMouseDragged ? CGFloat(index) * 10 : 0
            try panel.sendEvent(#require(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: margin + x + offset, y: panel.frame.height - margin - y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: index, clickCount: 1, pressure: 1,
            )))
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func show(_ prompt: any Prompt, _ body: (DragRecorder) async throws -> Void) async throws {
        let panel = DragRecorder(question: Question("Click"), prompt: prompt)
        try panel.show(on: #require(NSScreen.main))
        defer { panel.orderOut(nil) }
        // Many windows of other tests may open at the same time.
        try await Task.sleep(for: .milliseconds(700))
        try await body(panel)
    }

    @Test func `buttons can be clicked`() async throws {
        var answers: [String?] = []
        try await show(ConfirmPrompt(ConfirmCommand(question: Question("Click"))) { answers.append($0?.button) }) {
            let bottom = $0.frame.height - 2 * PromptView.margin - 34
            try await send([.leftMouseDown, .leftMouseUp], to: $0, x: 460, y: bottom)
            try await send([.leftMouseDown, .leftMouseUp], to: $0, x: 370, y: bottom)
        }
        #expect(answers.count == 2 && answers.first != .some(nil) && answers.last == .some(nil))
    }

    @Test func `rows can be clicked`() async throws {
        var answers: [[String]?] = []
        let command = ChooseCommand(question: Question("Click"), choices: ["a", "b", "c"])
        try await show(ChoosePrompt(command) { answers.append($0?.values) }) {
            // The buttons take 48 points and the list 102, with 16 between them.
            let list = $0.frame.height - 2 * PromptView.margin - 20 - 28 - 16 - 102
            try await send([.leftMouseDown, .leftMouseUp], to: $0, x: 200, y: list + 34 * 1.5)
        }
        #expect(answers == [["b"]])
    }

    @Test func `only empty space and text move the panel`() async throws {
        let command = ChooseCommand(question: Question("Drag"), choices: ["a", "b", "c"])
        try await show(ChoosePrompt(command) { _ in }) { panel in
            let bottom = panel.frame.height - 2 * PromptView.margin - 34
            let places: [(name: String, x: CGFloat, y: CGFloat, moves: Bool)] = [
                ("title", 60, 30, true), ("edge", 8, 100, true), ("beside the buttons", 150, bottom, true),
                ("text field", 200, 80, false), ("row", 200, 130, false), ("button", 460, bottom, false),
            ]
            for place in places {
                panel.drags = 0
                try await send([.leftMouseDown, .leftMouseDragged, .leftMouseUp], to: panel, x: place.x, y: place.y)
                #expect(panel.drags == (place.moves ? 1 : 0), "\(place.name)")
            }
        }
    }

    /// After a click in another window, the keyboard is there.
    @Test func `the first click moves the panel too`() async throws {
        let other = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .nonactivatingPanel],
            backing: .buffered, defer: false,
        )
        other.isReleasedWhenClosed = false
        defer { other.orderOut(nil) }
        try await show(ConfirmPrompt(ConfirmCommand(question: Question("Drag"))) { _ in }) { panel in
            other.makeKeyAndOrderFront(nil)
            #expect(!panel.isKeyWindow)
            try await send([.leftMouseDown, .leftMouseDragged, .leftMouseUp], to: panel, x: 60, y: 30)
            #expect(panel.drags == 1)
        }
    }
}

private final class DragRecorder: PromptPanel {
    var drags = 0
    override func performDrag(with _: NSEvent) {
        drags += 1
    }
}
