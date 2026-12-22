import Foundation

public enum SRT {
    static let maxLineLength = 42

    public static func format(_ captions: [Caption]) -> String {
        captions
            .sorted { $0.start < $1.start }
            .filter { !$0.words.isEmpty }
            .enumerated()
            .map { index, caption in
                "\(index + 1)\n\(timestamp(caption.start)) --> \(timestamp(caption.end))\n\(wrap(caption.words.map(\.text)))\n"
            }
            .joined(separator: "\n")
    }

    public static func write(_ captions: [Caption], to url: URL) throws {
        try Data(format(captions).utf8).write(to: url, options: .atomic)
    }

    public static func timestamp(_ seconds: Double) -> String {
        let total = Int((max(0, seconds) * 1000).rounded())
        return String(
            format: "%02d:%02d:%02d,%03d",
            total / 3_600_000, total / 60_000 % 60, total / 1000 % 60, total % 1000)
    }

    static func wrap(_ words: [String]) -> String {
        let full = words.joined(separator: " ")
        guard full.count > maxLineLength, words.count > 1 else { return full }
        let split = (1..<words.count).min { lhs, rhs in imbalance(words, lhs) < imbalance(words, rhs) }!
        return words[..<split].joined(separator: " ") + "\n" + words[split...].joined(separator: " ")
    }

    private static func imbalance(_ words: [String], _ split: Int) -> Int {
        abs(words[..<split].joined(separator: " ").count - words[split...].joined(separator: " ").count)
    }
}
