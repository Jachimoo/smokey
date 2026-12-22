import Foundation

public struct CaptionWord: Codable, Hashable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(_ text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

public struct Caption: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var start: Double
    public var end: Double
    public var words: [CaptionWord]

    public init(id: UUID = UUID(), start: Double, end: Double, words: [CaptionWord]) {
        self.id = id
        self.start = start
        self.end = end
        self.words = words
    }

    public var text: String { words.map(\.text).joined(separator: " ") }

    public func contains(_ time: Double) -> Bool { time >= start && time < end }

    public func activeWordIndex(at time: Double) -> Int? {
        guard contains(time) else { return nil }
        return words.lastIndex { $0.start <= time }
    }

    /// Okno podświetlenia słowa: trwa do początku następnego, żeby podświetlenie nie migało w przerwach.
    public func highlightWindow(for index: Int) -> ClosedRange<Double> {
        let from = max(start, words[index].start)
        let to = index + 1 < words.count ? words[index + 1].start : end
        return from...max(from, min(to, end))
    }
}
