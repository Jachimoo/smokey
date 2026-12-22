import AVFoundation
import AppKit
import SmokeyCore
import SwiftUI
import Testing

@testable import smokey

/// A real editor window that never appears on screen. Events go straight to the views.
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

        // Saves over the previous test's file, otherwise opening would ask about unsaved changes.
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

    // Timeline lanes: captions near y = 116, words near y = 150. Time t is at x = 14 + 200 t.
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

        model.edit(id)
        #expect(AppDelegate.handleKey(try space()) != nil, "the field has no focus yet")
        try await waitForField()
        #expect(AppDelegate.handleKey(try space()) != nil)
        #expect(model.player.rate == 0)

        try drag(from: (2.75, 116), to: (2.75, 116))
        try await settle()
        #expect(model.editing == nil)
        #expect(!(window.firstResponder is NSText))
        #expect(AppDelegate.handleKey(try space()) == nil)
        model.player.pause()
    }

    @Test func typingHappensOnTheTimeline() async throws {
        try drag(from: (0.25, 116), to: (0.25, 116), clicks: 2)
        try await waitForField()
        #expect(editor.field.stringValue == "raz dwa trzy")
        #expect(editor.field.currentEditor()?.selectedRange.length == 0)
        type("raz dwa cztery")
        #expect(model.captions[0].text == "raz dwa cztery")
        #expect(model.captions[0].words[1].start == 0.5)

        command(#selector(NSResponder.insertTab(_:)))
        try await waitForField()
        #expect(model.editing == TextEditing(caption: model.captions[1].id))
        type("zupełnie inny")
        command(#selector(NSResponder.cancelOperation(_:)))
        try await settle()
        #expect(model.captions[1].text == "cztery pięć")
        #expect(model.editing == nil && editor.isHidden)

        try drag(from: (0.75, 150), to: (0.75, 150), clicks: 2)
        try await waitForField()
        #expect(editor.field.stringValue == "dwa")
        #expect(editor.field.currentEditor()?.selectedRange.length == 3)
        type("dwa i pół")
        command(#selector(NSResponder.insertNewline(_:)))
        try await settle()
        #expect(model.captions[0].text == "raz dwa i pół cztery")
        #expect(model.captions[0].words[4].start == 1)
        #expect(!(window.firstResponder is NSText))
        model.undo()
        #expect(model.captions[0].text == "raz dwa cztery")
    }

    @Test func cutsDeletesAndAddsWithoutTheList() async throws {
        try drag(from: (0.95, 116), to: (0.95, 116))
        #expect(AppDelegate.handleKey(try key(11, "b")) == nil)
        #expect(model.captions.map(\.text) == ["raz dwa", "trzy", "cztery pięć"])
        #expect(model.selection == model.captions[1].id)

        try await settle()
        #expect(AppDelegate.handleKey(try key(51, "\u{7F}")) == nil)
        #expect(model.captions.map(\.text) == ["raz dwa", "cztery pięć"])
        #expect(model.selection == nil)

        try await settle()
        try drag(from: (0.75, 150), to: (0.75, 150))
        _ = AppDelegate.handleKey(try key(51, "\u{7F}"))
        #expect(model.captions[0].text == "raz")

        try await settle()
        try drag(from: (3.4, 116), to: (3.4, 116), clicks: 2)
        #expect(model.captions.count == 3)
        try await waitForField()
        type("nowy tekst")
        #expect(model.captions[2].text == "nowy tekst")
        #expect(abs(model.captions[2].start - 3.4) < 0.02 && model.captions[2].end <= model.duration)
        command(#selector(NSResponder.insertNewline(_:)))
        #expect(AppDelegate.handleKey(try key(126, "")) == nil)
        #expect(model.selection == model.captions[1].id)
    }

    @Test func styleCanBelongToOneCaption() async throws {
        let film = model.style
        let neon = StylePreset.all[1].style
        model.select(model.captions[0].id)
        #expect(model.styleScope == .film)
        model.styleScope = .caption
        model.apply(StylePreset.all[1])
        model.setStyle(\.fontSize, 100)
        #expect(model.style == film)
        #expect(model.captions[0].style?.fontSize == 100 && model.captions[0].style?.fontFamily == neon.fontFamily)
        #expect(model.captions[1].style == nil)

        model.select(model.captions[1].id)
        #expect(model.styleScope == .film && model.editedStyle == film)
        model.apply(StylePreset.all[2])
        #expect(model.captions[0].style?.fontSize == 100)

        model.select(model.captions[0].id)
        #expect(model.styleScope == .caption)
        model.segmentation.maxWords = 1
        try await settle()
        model.resegment()
        #expect(model.captions.map { $0.style != nil } == [true, true, true, false, false])
        model.undo()
        #expect(model.captions.count == 2)
        try await settle()
        model.select(model.captions[0].id)
        model.resetCaptionStyle()
        #expect(model.captions[0].style == nil && model.styleScope == .film)
        model.undo()
        #expect(model.captions[0].style?.fontSize == 100)
    }

    @Test func captionIsPlacedOnTheVideo() async throws {
        let preview = try #require(Self.find(PreviewNSView.self, in: window.contentView!))
        let video = AVMakeRect(aspectRatio: model.canvas, insideRect: preview.bounds.insetBy(dx: 12, dy: 12))
        #expect(video.width > 400)
        func center() throws -> CGPoint {
            let caption = model.captions[0]
            let layout = CaptionLayout(words: caption.words, style: caption.style ?? model.style, canvas: model.canvas)
            return CGPoint(
                x: video.minX + layout.center.x / model.canvas.width * video.width,
                y: video.minY + layout.center.y / model.canvas.height * video.height)
        }
        model.seek(to: 0.2)
        try await settle()

        let before = model.style.placement
        var start = try center()
        try press(preview, start, CGPoint(x: start.x - 90, y: start.y + 120))
        #expect(model.selection == model.captions[0].id)
        #expect(abs(model.style.horizontalPosition - (0.5 - 90 / video.width)) < 0.005)
        #expect(try abs(center().y - start.y - 120) < 1)
        #expect(model.captions[0].style == nil)
        model.undo()
        #expect(model.style.placement == before)

        try await settle()
        model.styleScope = .caption
        try press(preview, start, CGPoint(x: start.x + 60, y: start.y + 150))
        #expect(model.style.placement == before && (model.captions[0].style?.horizontalPosition ?? 0) > 0.55)

        try await settle()
        start = try center()
        let caption = model.captions[0]
        let height = CaptionLayout(words: caption.words, style: caption.style!, canvas: model.canvas).bounds.height
        let distance = height / 2 * video.height / model.canvas.height + 20
        let grip = CGPoint(x: start.x, y: start.y + distance)
        try press(preview, grip, CGPoint(x: start.x + distance * 0.5, y: start.y + distance * 0.866))
        #expect(model.captions[0].style?.rotation == 30)
        model.apply(StylePreset.all[1])
        #expect(model.captions[0].style?.rotation == 30)
        model.resetPlacement()
        #expect(model.captions[0].style?.rotation == 0 && model.captions[0].style?.horizontalPosition == 0.5)

        try await settle()
        let corner = CGPoint(x: video.minX + 5, y: video.maxY - 5)
        try press(preview, corner, corner)
        #expect(model.player.rate != 0, "a click beside the caption still plays the video")
        model.player.pause()
    }

    @Test func previewZoomsAndPans() async throws {
        let preview = try #require(Self.find(PreviewNSView.self, in: window.contentView!))
        let playerLayer = try #require(preview.layer?.sublayers?.first { $0 is AVPlayerLayer })
        let scale = window.backingScaleFactor
        let fitted = playerLayer.frame
        #expect(preview.bounds.contains(fitted))
        for level in PreviewNSView.zoomLevels {
            model.previewZoom = level
            try await settle()
            #expect(abs(playerLayer.frame.width - model.canvas.width * level / scale) < 0.5, "\(level)")
            #expect(abs(playerLayer.frame.midX - preview.bounds.midX) < 0.5)
        }
        model.previewZoom = 1
        model.stepZoom(1)
        #expect(model.previewZoom == 1.5)
        model.stepZoom(-1)
        #expect(model.previewZoom == 1)

        // The test video is small, so an oversized level stands in for a large one.
        model.previewZoom = 20
        model.select(model.captions[1].id)
        try await settle()
        let time = model.clock.time
        model.apply(StylePreset.all[6])
        let middle = playerLayer.frame
        let corner = CGPoint(x: 20, y: preview.bounds.maxY - 20)
        try press(preview, corner, CGPoint(x: corner.x + 50, y: corner.y - 30))
        try await settle()
        #expect(abs(playerLayer.frame.minX - middle.minX - 50) < 0.5 && abs(playerLayer.frame.minY - middle.minY + 30) < 0.5)
        #expect(model.player.rate == 0, "panning does not start playback")
        try press(preview, corner, CGPoint(x: corner.x + 9000, y: corner.y))
        try await settle()
        #expect(abs(playerLayer.frame.minX) < 0.5, "the edge of the video stops at the edge of the view")

        try await Task.sleep(for: .milliseconds(400))
        #expect(time > 2 && model.clock.time == time, "styles and panning leave the playhead alone")

        model.previewZoom = nil
        try await settle()
        #expect(playerLayer.frame == fitted)
    }

    @Test func captionsAreAccessible() async throws {
        let elements = (timeline.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        #expect(elements.map { $0.accessibilityLabel() } == ["raz dwa trzy", "cztery pięć"])
        #expect(elements.allSatisfy { $0.accessibilityFrame().width > 100 })
        #expect(elements[1].accessibilityPerformPress())
        #expect(model.selection == model.captions[1].id)
    }

    // MARK: Helpers

    private var editor: InlineEditor { Self.find(InlineEditor.self, in: timeline)! }

    private func waitForField() async throws {
        for _ in 0..<100 where editor.isHidden || !(window.firstResponder is NSText) { try await settle() }
        try #require(!editor.isHidden && window.firstResponder is NSText)
    }

    private func type(_ text: String) {
        (editor.field.currentEditor() as? NSTextView)?.insertText(
            text, replacementRange: NSRange(location: 0, length: (editor.field.stringValue as NSString).length))
    }

    private func command(_ selector: Selector) { editor.field.currentEditor()?.doCommand(by: selector) }

    private func settle() async throws {
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
    }

    private func drag(from: (time: Double, y: Double), to: (time: Double, y: Double), clicks: Int = 1) throws {
        func event(_ type: NSEvent.EventType, _ time: Double, _ y: Double) throws -> NSEvent {
            let point = timeline.convert(CGPoint(x: 14 + time * 200, y: y), to: nil)
            return try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
        }
        timeline.mouseDown(with: try event(.leftMouseDown, from.time, from.y))
        if from.time != to.time {
            timeline.mouseDragged(with: try event(.leftMouseDragged, (from.time + to.time) / 2, to.y))
            timeline.mouseDragged(with: try event(.leftMouseDragged, to.time, to.y))
        }
        timeline.mouseUp(with: try event(.leftMouseUp, to.time, to.y))
    }

    private func press(_ view: NSView, _ from: CGPoint, _ to: CGPoint) throws {
        func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, from))
        if from != to {
            view.mouseDragged(with: try event(.leftMouseDragged, CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)))
            view.mouseDragged(with: try event(.leftMouseDragged, to))
        }
        view.mouseUp(with: try event(.leftMouseUp, to))
    }

    private func space() throws -> NSEvent { try key(49, " ") }

    private func key(_ code: UInt16, _ characters: String) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
                keyCode: code))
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
