import Foundation

/// Podświetlenie jednego słowa, ważniejsze niż ustawienie stylu.
public struct WordHighlight: Codable, Hashable, Sendable {
    public var mode: HighlightMode
    public var color: RGBA
    /// Widoczne przez cały napis, a nie tylko w chwili wypowiadania słowa.
    public var isPermanent: Bool

    public init(mode: HighlightMode, color: RGBA, isPermanent: Bool = false) {
        self.mode = mode
        self.color = color
        self.isPermanent = isPermanent
    }
}

public struct CaptionWord: Codable, Hashable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double
    public var highlight: WordHighlight?

    public init(_ text: String, start: Double, end: Double, highlight: WordHighlight? = nil) {
        self.text = text
        self.start = start
        self.end = end
        self.highlight = highlight
    }

    func timed(_ start: Double, _ end: Double) -> CaptionWord {
        CaptionWord(text, start: start, end: end, highlight: highlight)
    }
}

public struct Caption: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var start: Double
    public var end: Double
    public var words: [CaptionWord]
    /// Własny styl napisu, ważniejszy niż styl filmu.
    public var style: SubtitleStyle?

    public init(
        id: UUID = UUID(), start: Double, end: Double, words: [CaptionWord], style: SubtitleStyle? = nil
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.words = words
        self.style = style
    }

    public var text: String { words.map(\.text).joined(separator: " ") }

    public func contains(_ time: Double) -> Bool { time >= start && time < end }

    public func activeWordIndex(at time: Double) -> Int? {
        guard contains(time) else { return nil }
        return words.lastIndex { $0.start <= time } ?? (words.isEmpty ? nil : 0)
    }

    /// Okno podświetlenia słowa: trwa do początku następnego, żeby podświetlenie nie migało w przerwach.
    /// Pierwsze słowo zaczyna się razem z napisem.
    public func highlightWindow(for index: Int) -> ClosedRange<Double> {
        let from = index == 0 ? start : min(max(start, words[index].start), end)
        let to = index + 1 < words.count ? words[index + 1].start : end
        return from...max(from, min(to, end))
    }
}
