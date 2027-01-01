@testable import FooProtocol
import Foundation
import Testing

/// What plugins send, so it must not change by accident.
struct PublicFormatTests {
    private func read<Command: RemoteCommand>(_: Command.Type, _ json: String) throws -> Command {
        try Command(json: Data(json.utf8))
    }

    private func text(_ command: some RemoteCommand) throws -> String {
        try String(decoding: command.json(), as: UTF8.self)
    }

    @Test(arguments: [
        (#"{"target":"area"}"#, .selectArea), (#"{"target":"window"}"#, .selectWindow),
        (#"{"target":"window","window":7}"#, .window(7)), (#"{"target":"screen"}"#, .screen(nil)),
        (#"{"display":2,"target":"screen"}"#, .screen(2)), (#"{"target":"scroll"}"#, .scroll(nil)),
        (
            #"{"rect":{"height":4,"width":3,"x":-1,"y":2},"target":"area"}"#,
            .area(.init(x: -1, y: 2, width: 3, height: 4)),
        ),
    ] as [(String, CaptureCommand.Target)])
    func `reads what to capture`(json: String, target: CaptureCommand.Target) throws {
        let command = try read(CaptureCommand.self, json)
        #expect(command.target == target)
        #expect(command.delay == 0 && !command.copies && !command.isTransient && command.output == nil)
        #expect(try read(CaptureCommand.self, text(command)).target == target)
        if json.contains("scroll") {
            #expect(throws: DecodingError.self) { try read(RecordStartCommand.self, json) }
        } else {
            let recording = try read(RecordStartCommand.self, json)
            #expect(try text(recording) == json)
        }
    }

    /// Otherwise the user would have to select something that the caller has already named.
    @Test(arguments: [
        #"{}"#, #"{"target":"moon"}"#, #"{"target":"screen","rect":{"x":0,"y":0,"width":1,"height":1}}"#,
        #"{"target":"area","window":1}"#, #"{"target":"window","window":-1}"#, #"{"target":"window","display":1}"#,
        #"{"target":"area","rect":{"x":0,"y":0,"width":0,"height":1}}"#,
        #"{"target":"area","rect":{"x":1e300,"y":0,"width":1,"height":1}}"#, #"{"target":"area","copies":1}"#,
    ])
    func `refuses A target that makes no sense`(json: String) {
        #expect(throws: DecodingError.self) { try read(CaptureCommand.self, json) }
    }

    @Test func `keeps every option`() throws {
        var capture = CaptureCommand(target: .screen(1))
        (capture.delay, capture.output, capture.format) = (1.5, "/a.png", .heic)
        (capture.copies, capture.pins, capture.recognizesText, capture.annotates) = (true, true, true, true)
        (capture.showsCursor, capture.includesShadow, capture.isTransient) = (true, false, true)
        #expect(try text(capture) == #"{"annotates":true,"copies":true,"delay":1.5,"display":1,"format":"heic","#
            + #""includesShadow":false,"isTransient":true,"output":"\/a.png","pins":true,"recognizesText":true,"#
            + #""showsCursor":true,"target":"screen"}"#)
        #expect(try text(read(CaptureCommand.self, text(capture))) == text(capture))

        var recording = RecordStartCommand(target: .window(3))
        (recording.output, recording.duration, recording.framesPerSecond) = ("/a.mp4", 2, 30)
        (recording.capturesMicrophone, recording.microphoneID, recording.capturesSystemAudio) = (true, "m", false)
        (recording.showsKeystrokes, recording.showsClicks, recording.showsCursor) = (true, false, true)
        #expect(try text(recording).count(where: { $0 == ":" }) == 11)
        #expect(try text(read(RecordStartCommand.self, text(recording))) == text(recording))
    }

    @Test func `questions are flat`() throws {
        let confirm = try read(ConfirmCommand.self, #"{"message":"Sure?"}"#)
        #expect(confirm.question == Question("Sure?") && confirm.canCancel && confirm.buttons.isEmpty)
        let input = try read(InputCommand.self, #"{"message":"Name","style":"secure","timeout":3}"#)
        #expect(input.style == .secure && input.question.timeout == 3)
        var choose = ChooseCommand(question: Question("Which?", detail: "d", source: "s", timeout: 2), choices: ["a"])
        (choose.selected, choose.allowsMultiple) = (["a"], true)
        #expect(try text(choose) == #"{"allowsMultiple":true,"choices":["a"],"detail":"d","message":"Which?","#
            + #""selected":["a"],"source":"s","timeout":2}"#)
        #expect(try text(read(ChooseCommand.self, text(choose))) == text(choose))
        #expect(throws: DecodingError.self) { try read(ChooseCommand.self, #"{"message":"Which?"}"#) }
        #expect(throws: DecodingError.self) { try read(ConfirmCommand.self, #"{"choices":[]}"#) }
    }

    @Test func `reads what to say`() throws {
        let plain = try read(SpeakCommand.self, #"{"text":"Hi"}"#)
        #expect(plain.voice == nil && plain.rate == nil && plain.volume == 1 && plain.waits)
        let json = #"{"rate":1.5,"text":"Hi","voice":"v","volume":0.5,"waits":false}"#
        #expect(try text(read(SpeakCommand.self, json)) == json)
        for wrong in [#"{}"#, #"{"text":"Hi","rate":3}"#, #"{"text":"Hi","rate":0}"#, #"{"text":"Hi","volume":1.1}"#] {
            #expect(throws: DecodingError.self) { try read(SpeakCommand.self, wrong) }
        }
    }

    @Test func `the rest has defaults as well`() throws {
        #expect(try read(HistoryCommand<ScreenshotAPI>.self, "{}").limit == 20)
        #expect(try read(PluginCallCommand.self, #"{"plugin":"a","interface":"b"}"#).arguments == .object([:]))
        #expect(try read(PluginLogCommand.self, #"{"plugin":"a"}"#).lines == 100)
        #expect(try read(RecognizeTextCommand.self, "{}").path == nil)
        #expect(try read(ConfigGetCommand.self, "{}").key == nil)
        #expect(throws: DecodingError.self) { try read(PluginLogCommand.self, #"{"plugin":"a","lines":-1}"#) }
    }

    /// A very large number of seconds would crash the app.
    @Test(arguments: ["0", "-1", "86401", "1e300"]) func `limits the time`(seconds: String) {
        #expect(throws: DecodingError.self) {
            try read(ConfirmCommand.self, #"{"message":"a","timeout":\#(seconds)}"#)
        }
        #expect(throws: DecodingError.self) { try read(AIStreamCommand.self, #"{"timeout":\#(seconds)}"#) }
        #expect(throws: DecodingError.self) {
            try read(PluginCallCommand.self, #"{"plugin":"a","interface":"b","timeout":\#(seconds)}"#)
        }
    }

    /// The order of the properties of a tool matters to a model.
    @Test func `passes on A request for A model as it is`() throws {
        let json = #"{"timeout": 5, "model":"a/b","context":{"z":1.0,"a":12345678901234567890}}"#
        let command = try read(AIStreamCommand.self, json)
        #expect(try text(command) == json && command.request.timeout == 5)
        #expect(throws: DecodingError.self) { try read(AIStreamCommand.self, "[]") }
    }
}
