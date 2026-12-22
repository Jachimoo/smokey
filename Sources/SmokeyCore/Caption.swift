import Foundation

/// The highlight of one word. Overrides the style.
public struct WordHighlight: Codable, Hashable, Sendable {
    public var mode: HighlightMode
    public var color: RGBA
    /// Visible for the whole caption, not only while the word is spoken.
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
    /// The caption's own style. Overrides the video's style.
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

    /// A word stays highlighted until the next one starts, so the highlight does not flicker in pauses.
    /// The first word starts together with the caption.
    public func highlightWindow(for index: Int) -> ClosedRange<Double> {
        let from = index == 0 ? start : min(max(start, words[index].start), end)
        let to = index + 1 < words.count ? words[index + 1].start : end
        return from...max(from, min(to, end))
    }
}
