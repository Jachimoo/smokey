import Foundation
import Testing

@testable import SmokeyCore

private func caption(_ text: String, start: Double = 1) -> Caption {
    let words = timed(text, start: start)
    return Caption(start: start, end: words.last!.end + 0.2, words: words)
}

private func expectValid(_ caption: Caption, _ comment: Comment? = nil) {
    for word in caption.words {
        #expect(word.start <= word.end + 1e-9, comment)
        #expect(word.start >= caption.start - 1e-9 && word.end <= caption.end + 1e-9, comment)
    }
    for (a, b) in zip(caption.words, caption.words.dropFirst()) { #expect(a.end <= b.start + 1e-9, comment) }
}

@Suite struct RetimingTests {
    @Test func typoFixKeepsAllTimes() {
        let source = caption("żółta łudź płynie")
        let edited = Retimer.retime(source, text: "Żółta łódź płynie!")
        #expect(edited.text == "Żółta łódź płynie!")
        #expect(edited.words.map(\.start) == source.words.map(\.start))
        #expect(edited.words.map(\.end) == source.words.map(\.end))
    }

    @Test func replacedFragmentKeepsNeighbours() {
        let source = caption("raz dwa trzy cztery")
        let edited = Retimer.retime(source, text: "raz coś zupełnie innego cztery")
        #expect(edited.words.first == source.words.first)
        #expect(edited.words.last == source.words.last)
        #expect(edited.words[1].start == source.words[1].start)
        #expect(abs(edited.words[3].end - source.words[2].end) < 1e-9)
        expectValid(edited)
    }

    @Test(arguments: [
        "nowe raz dwa trzy", "raz nowe dwa trzy", "raz dwa trzy nowe słowa", "trzy", "dwa", "zupełnie inny tekst w całości",
        "trzy dwa raz", "raz", "a b c d e f g h i j k",
    ])
    func alwaysOrderedAndInsideCaption(text: String) {
        let edited = Retimer.retime(caption("raz dwa trzy"), text: text)
        #expect(edited.text == text)
        expectValid(edited, "\(text)")
        #expect(edited.words.allSatisfy { $0.end - $0.start > 0.01 }, "\(text)")
    }

    @Test func emptyTextIsIgnored() {
        let source = caption("raz dwa")
        #expect(Retimer.retime(source, text: "  \n") == source)
    }

    @Test func shiftKeepsRhythm() {
        let source = caption("raz dwa")
        let moved = Retimer.setTimes(source, start: source.start + 2, end: source.end + 2)
        #expect(abs(moved.words[1].start - source.words[1].start - 2) < 1e-9)
        expectValid(moved)
    }

    @Test func extendingKeepsWordsAndShrinkingScales() {
        let source = caption("raz dwa trzy cztery")
        #expect(Retimer.setTimes(source, start: 0.5, end: source.end + 1).words == source.words)
        let short = Retimer.setTimes(source, start: 1, end: 1.4)
        expectValid(short)
        #expect(short.words.allSatisfy { $0.end - $0.start > 0.05 })
    }
}

@Suite struct ListEditingTests {
    @Test func splitAndMergeRoundTrip() {
        var captions = [caption("raz dwa trzy cztery")]
        let original = captions[0]
        captions.split(at: 0, beforeWord: 2)
        #expect(captions.map(\.text) == ["raz dwa", "trzy cztery"])
        #expect(captions[0].end <= captions[1].start)
        captions.forEach { expectValid($0) }
        captions.mergeWithNext(at: 0)
        #expect(captions == [original])
    }

    @Test func splitPointFollowsPlayhead() {
        let captions = [caption("raz dwa trzy cztery")]
        #expect(captions.splitPoint(at: 0, time: captions[0].words[3].start + 0.01) == 3)
        #expect(captions.splitPoint(at: 0, time: 99) == 2)
        #expect([caption("raz")].splitPoint(at: 0, time: 1) == nil)
    }

    @Test func timesAreClampedToNeighbours() {
        var captions = [caption("raz dwa", start: 0), caption("trzy cztery", start: 2), caption("pięć", start: 5)]
        captions.setTimes(at: 1, start: 0.1, end: 9, duration: 10)
        #expect(captions[1].start == captions[0].end)
        #expect(captions[1].end == captions[2].start)
        captions.setTimes(at: 2, start: 5, end: 99, duration: 10)
        #expect(captions[2].end == 10)
        captions.forEach { expectValid($0) }
    }
}

@Suite struct ProjectTests {
    @Test func roundTripAndRelocation() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Projekt świąteczny \(UUID().uuidString)")
        let moved = root.appendingPathExtension("przeniesiony")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: moved) }
        let video = root.appending(path: "Żółta łódź.mp4")
        try Data().write(to: video)
        let file = root.appending(path: "projekt.json")
        let project = Project(
            video: video, language: "pl", segmentation: .init(maxWords: 3), style: StylePreset.all[1].style,
            captions: [caption("zażółć gęślą jaźń")])
        try project.save(to: file)
        try FileManager.default.moveItem(at: root, to: moved)

        let newFile = moved.appending(path: "projekt.json")
        let loaded = try Project.load(from: newFile)
        #expect(loaded.captions == project.captions)
        #expect(loaded.style == project.style)
        #expect(loaded.segmentation == project.segmentation)
        #expect(loaded.locateVideo(projectURL: newFile)?.lastPathComponent == "Żółta łódź.mp4")
    }

    @Test func rejectsNewerVersion() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"version": 99}"#.utf8).write(to: url)
        #expect(throws: SmokeyError.unsupportedProject(99)) { try Project.load(from: url) }
    }
}

@Suite struct WordHighlightTests {
    private let red = WordHighlight(mode: .box, color: RGBA(1, 0, 0), isPermanent: true)

    private func highlighted() -> Caption {
        var source = caption("raz dwa trzy cztery")
        source.words[1].highlight = red
        return source
    }

    @Test(arguments: ["raz dwa! trzy cztery", "raz dwie trzy cztery", "nowe raz dwa trzy cztery", "raz dwa trzy"])
    func survivesTextEdits(text: String) {
        let edited = Retimer.retime(highlighted(), text: text)
        #expect(edited.words.compactMap(\.highlight) == [red])
        #expect(edited.words.first { $0.highlight != nil }!.text.hasPrefix("dw"))
    }

    @Test func survivesTimeChanges() {
        let source = highlighted()
        for (start, end) in [(3.0, 3 + source.end - source.start), (1, 1.4), (1.1, 4)] {
            #expect(Retimer.setTimes(source, start: start, end: end).words[1].highlight == red)
        }
    }

    @Test func overridesStyle() {
        let source = highlighted()
        let style = StylePreset.all[0].style
        #expect(CaptionLayers.look(of: 1, in: source, style: style, activeWord: 3).mode == .box)
        #expect(CaptionLayers.look(of: 1, in: source, style: style, activeWord: 3).color == RGBA(1, 0, 0))
        #expect(CaptionLayers.look(of: 0, in: source, style: style, activeWord: 3).mode == .none)
        #expect(CaptionLayers.look(of: 3, in: source, style: style, activeWord: 3).mode == style.highlight)
    }

    @Test func firstWordIsActiveFromCaptionStart() {
        let source = Retimer.setTimes(caption("raz dwa"), start: 0.2, end: 2)
        #expect(source.activeWordIndex(at: 0.3) == 0)
        #expect(source.highlightWindow(for: 0).lowerBound == 0.2)
    }
}

@Suite struct TimelineEditingTests {
    @Test func wordBoundaryStaysBetweenNeighbours() {
        let source = caption("raz dwa trzy")
        for time in [-5.0, 1.2, 1.5, 1.79, 50] {
            let moved = Retimer.moveWordStart(source, index: 1, to: time)
            expectValid(moved, "\(time)")
            #expect(moved.words[2] == source.words[2])
            #expect(moved.highlightWindow(for: 0).upperBound == moved.words[1].start)
        }
        #expect(abs(Retimer.moveWordStart(source, index: 1, to: 1.5).words[1].start - 1.5) < 1e-9)
        #expect(Retimer.moveWordStart(source, index: 0, to: 1.5) == source)
    }

    @Test func resizingPushesNeighbour() {
        let source = [caption("raz dwa", start: 0), caption("trzy cztery", start: 1.0), caption("pięć", start: 5)]
        for end in [-3.0, 0.5, 1.4, 1.9, 99] {
            var captions = source
            captions.resize(at: 0, end: end, duration: 10)
            for (a, b) in zip(captions, captions.dropFirst()) { #expect(a.end <= b.start + 1e-9, "\(end)") }
            captions.forEach { expectValid($0, "\(end)") }
            #expect(captions[2] == source[2])
        }
        var captions = source
        captions.resize(at: 1, start: 0.6, duration: 10)
        #expect(captions[0].end == 0.6 && captions[1].start == 0.6)
        captions.resize(at: 2, end: 99, duration: 10)
        #expect(captions[2].end == 10)
        captions.forEach { expectValid($0) }
    }

    @Test func moveStopsAtNeighbours() {
        var captions = [caption("raz", start: 0), caption("dwa", start: 2), caption("trzy", start: 5)]
        let length = captions[1].end - captions[1].start
        captions.move(at: 1, start: -4, duration: 10)
        #expect(captions[1].start == captions[0].end)
        captions.move(at: 1, start: 40, duration: 10)
        #expect(abs(captions[1].end - captions[2].start) < 1e-9)
        #expect(abs(captions[1].end - captions[1].start - length) < 1e-9)
        captions.forEach { expectValid($0) }
    }
}

@Suite struct StyleCodingTests {
    @Test func readsStylesSavedBeforeNewFields() throws {
        let data = try JSONEncoder().encode(StylePreset.all[2].style)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["backgroundShape"] = nil
        object["shadow"] = nil
        object["horizontalPosition"] = nil
        object["rotation"] = nil
        let style = try JSONDecoder().decode(SubtitleStyle.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(style.backgroundShape == .block)
        #expect(style.shadow == 0)
        #expect(style.horizontalPosition == 0.5 && style.rotation == 0)
        #expect(style.fontFamily == StylePreset.all[2].style.fontFamily)
    }

    @Test func presetKeepsPlacementSetByHand() {
        let (lantern, neon) = (StylePreset.all[0], StylePreset.all[1])
        #expect(lantern.style.applying(neon) == neon.style)
        var moved = lantern.style
        moved.placement = Placement(horizontal: 0.2, vertical: 0.8, rotation: -12)
        let changed = moved.applying(neon)
        #expect(changed.placement == moved.placement && changed.fontFamily == neon.style.fontFamily)
        #expect(changed.matches(neon) && !changed.matches(lantern))
    }
}

@Suite struct CaptionToolsTests {
    @Test func replacesOneWord() {
        let source = caption("raz dwa trzy")
        let split = Retimer.replaceWord(source, index: 1, text: " dwa i ")
        expectValid(split)
        #expect(split.text == "raz dwa i trzy")
        #expect(split.words[0] == source.words[0] && split.words[3] == source.words[2])
        #expect(Retimer.replaceWord(source, index: 1, text: "  ").text == "raz trzy")
        #expect(Retimer.replaceWord(caption("raz"), index: 0, text: "").text == "raz")
    }

    @Test func insertsOnlyIntoFreeSpace() {
        let source = [caption("raz", start: 1), caption("dwa", start: 5)]
        for time in [0.0, 0.95, 3, 4.95, 9.99] {
            var captions = source
            let index = captions.insert(text: "nowy napis", at: time, duration: 10)
            #expect(index != nil, "\(time)")
            #expect(captions.count == 3)
            for (a, b) in zip(captions, captions.dropFirst()) { #expect(a.end <= b.start + 1e-9, "\(time)") }
            captions.forEach { expectValid($0, "\(time)") }
            #expect(captions.last!.end <= 10)
        }
        var captions = source
        #expect(captions.insert(text: "x", at: source[0].start + 0.05, duration: 10) == nil)
    }

    @Test func cutsAtNearestWord() {
        let source = [caption("raz dwa trzy cztery")]
        for word in 1..<4 {
            #expect(source.splitPoint(at: 0, time: source[0].words[word].start + 0.02) == word)
            #expect(source.splitPoint(at: 0, time: source[0].words[word].start - 0.02) == word)
        }
    }

    @Test func ownStyleSurvivesSplitMergeAndProject() throws {
        var source = caption("raz dwa trzy")
        source.style = StylePreset.all[3].style
        var captions = [source]
        captions.split(at: 0, beforeWord: 1)
        #expect(captions.allSatisfy { $0.style == source.style })
        captions.mergeWithNext(at: 0)
        #expect(captions[0].style == source.style)
        #expect(Retimer.retime(source, text: "coś innego").style == source.style)
        #expect(Retimer.setTimes(source, start: 5, end: 7).style == source.style)
        let copy = try JSONDecoder().decode(Caption.self, from: JSONEncoder().encode(source))
        #expect(copy == source)
    }
}
