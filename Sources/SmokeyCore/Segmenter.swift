import Foundation

public struct SegmentationOptions: Codable, Hashable, Sendable {
    public var maxWords: Int
    public var maxLines: Int
    public var pauseThreshold: Double

    public init(maxWords: Int = 5, maxLines: Int = 2, pauseThreshold: Double = 0.5) {
        self.maxWords = maxWords
        self.maxLines = maxLines
        self.pauseThreshold = pauseThreshold
    }
}

public enum Segmenter {
    static let tailHold = 0.3

    /// `lineCount` measures text with the same layout the preview and the export use.
    public static func segment(
        _ words: [CaptionWord], options: SegmentationOptions = .init(),
        lineCount: ([CaptionWord]) -> Int = { _ in 1 }
    ) -> [Caption] {
        var groups: [[CaptionWord]] = []
        for phrase in phrases(words, pause: options.pauseThreshold) {
            groups += chunks(phrase, options: options, lineCount: lineCount)
        }
        return groups.enumerated().map { index, group in
            let next = index + 1 < groups.count ? groups[index + 1][0].start : .infinity
            let end = min(max(group.last!.end, group[0].start + 0.2) + tailHold, max(next, group.last!.end))
            return Caption(start: group[0].start, end: end, words: group)
        }
    }

    static func phrases(_ words: [CaptionWord], pause: Double) -> [[CaptionWord]] {
        var result: [[CaptionWord]] = []
        var current: [CaptionWord] = []
        for (index, word) in words.enumerated() {
            current.append(word)
            guard index + 1 < words.count else { break }
            let next = words[index + 1]
            if next.start - word.end >= pause || endsSentence(word.text, next: next.text) {
                result.append(current)
                current = []
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    static func endsSentence(_ text: String, next: String) -> Bool {
        let core = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"”“»«')]"))
        guard let last = core.last else { return false }
        if "?!…".contains(last) { return true }
        guard last == "." else { return false }
        // Polish "5. maja", "np. rano": a lowercase letter follows an abbreviation or an ordinal number.
        return next.first { $0.isLetter || $0.isNumber }?.isLowercase != true
    }

    /// Dynamic programming: as few captions as possible, even lengths, cuts after commas,
    /// and no one-letter conjunctions or prepositions left at the end.
    static func chunks(
        _ words: [CaptionWord], options: SegmentationOptions, lineCount: ([CaptionWord]) -> Int
    ) -> [[CaptionWord]] {
        let count = words.count
        let limit = max(1, options.maxWords)
        var best = [Double](repeating: .infinity, count: count + 1)
        var previous = [Int](repeating: 0, count: count + 1)
        best[0] = 0
        for end in 1...count {
            for start in stride(from: end - 1, through: max(0, end - limit), by: -1) {
                let slice = Array(words[start..<end])
                if slice.count > 1, lineCount(slice) > max(1, options.maxLines) { break }
                let slack = Double(limit - slice.count) / Double(limit)
                var cost = best[start] + 10 + 6 * slack * slack
                if end < count {
                    let text = slice.last!.text
                    if let last = text.last, ",;:–—".contains(last) { cost -= 5 }
                    if text.count == 1, text.first!.isLetter { cost += 4 }
                }
                if cost < best[end] {
                    best[end] = cost
                    previous[end] = start
                }
            }
        }
        var result: [[CaptionWord]] = []
        var end = count
        while end > 0 {
            result.append(Array(words[previous[end]..<end]))
            end = previous[end]
        }
        return result.reversed()
    }
}
