import AVFoundation
import AppKit
import SmokeyCore
import SwiftUI
import Testing

@testable import smokey

/// Prawdziwe okno edytora, nigdy niepokazywane na ekranie. Zdarzenia trafiają prosto do widoków.
@Suite(.serialized) @MainActor
struct EditorTests {
    private let model = AppModel.shared
    private let window: NSWindow
    private let timeline: TimelineNSView

    init() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appending(path: "smokey-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let video = folder.appending(path: "film.mov")
        try await Self.writeVideo(to: video, seconds: 4)
        let words = { (texts: [String], start: Double) in
            texts.enumerated().map {
                CaptionWord($1, start: start + Double($0) * 0.5, end: start + Double($0 + 1) * 0.5)
            }
        }
        let captions = [
            Caption(start: 0, end: 1.5, words: words(["raz", "dwa", "trzy"], 0)),
            Caption(start: 2, end: 3, words: words(["cztery", "pięć"], 2)),
        ]
        let project = folder.appending(path: "film.json")
        try Project(
            video: video, language: "pl", segmentation: SegmentationOptions(), style: StylePreset.all[0].style,
            captions: captions
        ).save(to: project)

        // Zapis do pliku poprzedniego testu: bez niego otwarcie pytałoby o niezapisane zmiany.
        if model.videoURL != nil { model.saveProject() }
        model.open(project)
        for _ in 0..<200 where model.isBusy || model.videoURL != video { try await Task.sleep(for: .milliseconds(20)) }
        try #require(model.captions.count == 2)
        model.timelineScale = 200

        window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 1280, height: 800), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("main")
        let host = NSHostingView(rootView: ContentView().environment(model))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        var found: TimelineNSView?
        for _ in 0..<100 where found == nil {
            try await Task.sleep(for: .milliseconds(20))
            host.layoutSubtreeIfNeeded()
            found = Self.find(TimelineNSView.self, in: host)
        }
        timeline = try #require(found)
    }

    // Tory osi czasu: napisy ok. y = 116, słowa ok. y = 150. Czas t leży w x = 14 + 200 t.
    @Test func timelineEditsCaptionsAndWords() async throws {
        try drag(from: (1.5, 116), to: (1.8, 116))
        #expect(abs(model.captions[0].end - 1.8) < 0.03)
        model.undo()
        #expect(model.captions[0].end == 1.5)

        try await settle()
        try drag(from: (0.5, 150), to: (0.7, 150))
        #expect(abs(model.captions[0].words[1].start - 0.7) < 0.03)
        #expect(model.captions[0].end == 1.5)
        model.undo()

        try await settle()
        try drag(from: (2.5, 116), to: (2.7, 116))
        #expect(abs(model.captions[1].start - 2.2) < 0.03)
        #expect(abs(model.captions[1].end - 3.2) < 0.03)
        model.undo()
        #expect(model.captions[1].start == 2)
    }

    @Test func clickedWordGetsItsOwnHighlight() async throws {
        try drag(from: (0.75, 150), to: (0.75, 150))
        #expect(model.highlightedWord?.text == "dwa")
        let green = WordHighlight(mode: .box, color: RGBA(0, 0.6, 0.2), isPermanent: true)
        model.setHighlight(green)
        try await settle()
        try drag(from: (1.25, 150), to: (1.25, 150))
        model.setHighlight(green)
        #expect(model.captions[0].words.map { $0.highlight != nil } == [false, true, true])
        model.undo()
        #expect(model.captions[0].words.map { $0.highlight != nil } == [false, true, false])
        model.apply(StylePreset.all[1])
        #expect(model.style == StylePreset.all[1].style)
        #expect(model.captions[0].words[1].highlight == green)
    }

    @Test func spaceTogglesPlaybackUnlessTyping() async throws {
        let id = model.captions[0].id
        model.select(id)
        model.apply(StylePreset.all[1])
        try await settle()
        #expect(AppDelegate.handleKey(try space()) == nil)
        #expect(model.player.rate != 0)
        #expect(AppDelegate.handleKey(try space()) == nil)
        #expect(model.player.rate == 0)

        model.editingID = id
        #expect(AppDelegate.handleKey(try space()) != nil, "pole jeszcze nie ma fokusu")
        for _ in 0..<100 where !(window.firstResponder is NSText) { try await settle() }
        try #require(window.firstResponder is NSText)
        #expect(AppDelegate.handleKey(try space()) != nil)
        #expect(model.player.rate == 0)

        try drag(from: (2.75, 116), to: (2.75, 116))
        try await settle()
        #expect(model.editingID == nil)
        #expect(!(window.firstResponder is NSText))
        #expect(AppDelegate.handleKey(try space()) == nil)
        model.player.pause()
    }

    // MARK: Pomocnicze

    private func settle() async throws {
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
    }

    private func drag(from: (time: Double, y: Double), to: (time: Double, y: Double)) throws {
        func event(_ type: NSEvent.EventType, _ time: Double, _ y: Double) throws -> NSEvent {
            let point = timeline.convert(CGPoint(x: 14 + time * 200, y: y), to: nil)
            return try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        timeline.mouseDown(with: try event(.leftMouseDown, from.time, from.y))
        if from.time != to.time {
            timeline.mouseDragged(with: try event(.leftMouseDragged, (from.time + to.time) / 2, to.y))
            timeline.mouseDragged(with: try event(.leftMouseDragged, to.time, to.y))
        }
        timeline.mouseUp(with: try event(.leftMouseUp, to.time, to.y))
    }

    private func space() throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
    }

    private static func find<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
        if let view = view as? View { return view }
        for child in view.subviews { if let found = find(type, in: child) { return found } }
        return nil
    }

    private static func writeVideo(to url: URL, seconds: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<(seconds * 10) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &buffer)
            adaptor.append(try #require(buffer), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
    }
}
