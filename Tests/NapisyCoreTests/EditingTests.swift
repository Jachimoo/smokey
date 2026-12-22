import Foundation
import Testing

@testable import NapisyCore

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
        #expect(throws: NapisyError.unsupportedProject(99)) { try Project.load(from: url) }
    }
}
