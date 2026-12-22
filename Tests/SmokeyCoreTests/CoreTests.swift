import CoreText
import Foundation
import Testing

@testable import SmokeyCore

func timed(_ text: String, start: Double = 0, step: Double = 0.4) -> [CaptionWord] {
    text.split(separator: " ").enumerated().map { index, word in
        let from = start + Double(index) * step
        return CaptionWord(String(word), start: from, end: from + step * 0.9)
    }
}

@Suite struct SegmenterTests {
    @Test func respectsWordLimitAndKeepsEveryWord() {
        let words = timed("jeden dwa trzy cztery pięć sześć siedem osiem dziewięć dziesięć jedenaście")
        for limit in 1...6 {
            let captions = Segmenter.segment(words, options: .init(maxWords: limit))
            #expect(captions.allSatisfy { $0.words.count <= limit })
            #expect(captions.flatMap(\.words) == words)
        }
    }

    @Test func breaksOnSentenceEnd() {
        #expect(Segmenter.segment(timed("Cześć. Jak leci? Dobrze")).map(\.text) == ["Cześć.", "Jak leci?", "Dobrze"])
    }

    @Test func ordinalsAndAbbreviationsDoNotEndSentence() {
        #expect(Segmenter.segment(timed("Był 5. maja np. rano")).count == 1)
    }

    @Test func breaksOnPause() {
        let words = timed("raz dwa") + timed("trzy cztery", start: 3)
        let captions = Segmenter.segment(words)
        #expect(captions.map(\.text) == ["raz dwa", "trzy cztery"])
        #expect(captions[0].end < 3)
    }

    @Test func prefersCommaAndAvoidsOrphans() {
        #expect(
            Segmenter.segment(timed("kup chleb i masło, potem wróć prosto do domu")).map(\.text)
                == ["kup chleb i masło,", "potem wróć prosto do domu"])
        #expect(Segmenter.segment(timed("raz dwa trzy cztery pięć sześć")).map(\.words.count) == [3, 3])
    }

    @Test func doesNotLeaveSingleLetterPrepositionAtEnd() {
        let captions = Segmenter.segment(timed("pojechaliśmy wczoraj w góry razem"), options: .init(maxWords: 3))
        #expect(captions.dropLast().allSatisfy { $0.words.last!.text.count > 1 })
    }

    @Test func respectsLineLimit() {
        let captions = Segmenter.segment(timed("aa bb cc dd ee"), options: .init(maxWords: 5, maxLines: 2)) { $0.count }
        #expect(captions.allSatisfy { $0.words.count <= 2 })
    }

    @Test func captionsNeverOverlap() {
        let captions = Segmenter.segment(timed("Raz. Dwa. Trzy. Cztery i pięć, sześć.", step: 0.2))
        for (a, b) in zip(captions, captions.dropFirst()) { #expect(a.end <= b.start) }
    }

    @Test func emptyInput() { #expect(Segmenter.segment([]).isEmpty) }
}

@Suite struct SRTTests {
    @Test func timestamps() {
        #expect(SRT.timestamp(0) == "00:00:00,000")
        #expect(SRT.timestamp(3661.0425) == "01:01:01,043")
        #expect(SRT.timestamp(59.9996) == "00:01:00,000")
        #expect(SRT.timestamp(-1) == "00:00:00,000")
    }

    @Test func formatWithPolishCharacters() {
        let captions = [
            Caption(start: 1.5, end: 2.25, words: timed("Zażółć gęślą")),
            Caption(start: 3, end: 4, words: timed("jaźń!")),
        ]
        #expect(
            SRT.format(captions)
                == "1\n00:00:01,500 --> 00:00:02,250\nZażółć gęślą\n\n2\n00:00:03,000 --> 00:00:04,000\njaźń!\n")
    }

    @Test func writesUTF8ToPolishFilename() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "zażółć-\(UUID().uuidString).srt")
        defer { try? FileManager.default.removeItem(at: url) }
        try SRT.write([Caption(start: 0, end: 1, words: timed("ąćęłńóśźż"))], to: url)
        #expect(try String(contentsOf: url, encoding: .utf8).contains("ąćęłńóśźż"))
    }

    @Test func wrapsLongText() {
        let text = SRT.wrap("Konstantynopolitańczykowianeczka przygotowała nadzwyczajnie skomplikowane".split(separator: " ").map(String.init))
        #expect(text.split(separator: "\n").count == 2)
    }
}

@Suite struct LayoutTests {
    @Test(arguments: [CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920), CGSize(width: 640, height: 480)])
    func staysInsideFrame(canvas: CGSize) {
        for preset in StylePreset.all {
            for position in [0.0, 0.5, 1.0] {
                var style = preset.style
                style.verticalPosition = position
                let layout = CaptionLayout(words: timed("Konstantynopolitańczykowianeczka świętowała żółtą łódź"), style: style, canvas: canvas)
                #expect(CGRect(origin: .zero, size: canvas).contains(layout.bounds), "\(preset.name) \(position)")
                #expect(abs(layout.bounds.midX - canvas.width / 2) < 0.5)
            }
        }
    }

    @Test(arguments: [CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920)])
    func movedAndRotatedBlockStaysInsideFrame(canvas: CGSize) {
        let words = timed("żółta łódź płynie szybciej")
        for preset in StylePreset.all {
            for horizontal in [0.0, 0.3, 0.5, 1.0] {
                for rotation in stride(from: -180.0, through: 180, by: 15) {
                    var style = preset.style
                    style.placement = Placement(horizontal: horizontal, vertical: 0.5, rotation: rotation)
                    let frame = CaptionLayout(words: words, style: style, canvas: canvas).frame
                    #expect(
                        CGRect(origin: .zero, size: canvas).insetBy(dx: -1, dy: -1).contains(frame),
                        "\(preset.name) \(horizontal) \(rotation) \(frame)")
                }
            }
        }
    }

    @Test func placementMovesAndTurnsClockwise() {
        let canvas = CGSize(width: 1920, height: 1080)
        var style = SubtitleStyle.default
        style.placement = Placement(horizontal: 0.3, vertical: 0.6, rotation: 90)
        let layout = CaptionLayout(words: timed("raz dwa"), style: style, canvas: canvas)
        #expect(abs(layout.center.x - 576) < 0.5 && abs(layout.center.y - 648) < 0.5)
        #expect(abs(layout.frame.width - layout.bounds.height) < 0.5)
        let last = CGPoint(x: layout.words[1].box.midX, y: layout.words[1].box.midY).applying(layout.transform)
        #expect(last.y < layout.center.y, "after a clockwise quarter turn the text reads downwards")

        style.rotation = 0
        let right = CaptionLayout(words: timed("raz dwa"), style: style, canvas: canvas)
        style.horizontalPosition = 0.7
        let moved = CaptionLayout(words: timed("raz dwa"), style: style, canvas: canvas)
        #expect(abs(moved.bounds.midX - right.bounds.midX - 768) < 0.5)
        #expect(abs(moved.bounds.width - right.bounds.width) < 0.5)
    }

    @Test func wideCaptionWrapsInsteadOfStayingInTheMiddle() {
        let canvas = CGSize(width: 1080, height: 1920)
        let words = timed("sprawdzimy czy żółta łódź płynie")
        var style = StylePreset.all[1].style
        let middle = CaptionLayout(words: words, style: style, canvas: canvas)
        style.horizontalPosition = 0.25
        let left = CaptionLayout(words: words, style: style, canvas: canvas)
        #expect(left.center.x < canvas.width * 0.42)
        #expect(left.lineCount > middle.lineCount)
        #expect(abs(left.words[0].box.height - middle.words[0].box.height) < 0.5, "the font keeps its size")
    }

    @Test func scalesWithResolution() {
        let words = timed("żółta łódź płynie")
        let small = CaptionLayout(words: words, style: .default, canvas: CGSize(width: 1920, height: 1080)).bounds
        let large = CaptionLayout(words: words, style: .default, canvas: CGSize(width: 3840, height: 2160)).bounds
        #expect(abs(large.width / small.width - 2) < 0.02)
    }

    @Test func presetFontsCoverInterfaceLanguages() {
        for preset in StylePreset.all {
            let font = CaptionLayout.font(for: preset.style, size: 40)
            #expect(CTFontCopyFamilyName(font) as String == preset.style.fontFamily)
            let characters = Array("ąćęłńóśźżĄĆĘŁŃÓŚŹŻäöüßÄÖÜàâçéèêëîïôùûœÀÂÇÉÈÊËÎÏÔÙÛŒáíúñÁÍÚÑ¿¡«»".utf16)
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            #expect(CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count), "\(preset.name)")
        }
    }
}

@Suite struct TranscriptAssemblyTests {
    @Test func joinsFragmentsAndPunctuation() {
        let words = Transcriber.assemble(
            [(" Żół", 0, 0.2), ("ta", 0.2, 0.4), (" łódź", 0.5, 0.8), (" .", 0.8, 0.9), (" ", 1, 1)], duration: 5)
        #expect(words.map(\.text) == ["Żółta", "łódź."])
        #expect(words[0].end == 0.4)
    }
}
