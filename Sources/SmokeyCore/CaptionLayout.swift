import AppKit
import CoreText

/// Jedyne źródło prawdy o położeniu napisów. Współrzędne w pikselach kadru, początek w lewym dolnym rogu.
public struct CaptionLayout {
    public struct Word {
        public let index: Int
        public let line: CTLine
        public let origin: CGPoint
        public let box: CGRect
    }

    public let words: [Word]
    public let lineCount: Int
    public let bounds: CGRect
    /// Prostokąty wierszy z marginesem, dla tła dopasowanego do długości każdego wiersza.
    public let lineBounds: [CGRect]
    public let scale: CGFloat

    static let widthFraction: CGFloat = 0.88
    static let edgeMargin: CGFloat = 0.03

    public init(words source: [CaptionWord], style: SubtitleStyle, canvas: CGSize) {
        let scale = min(canvas.width, canvas.height) / 1080
        self.scale = scale
        let padding = CGFloat(28) * scale
        let maxWidth = canvas.width * Self.widthFraction - 2 * padding

        var size = CGFloat(style.fontSize) * scale
        var measured = Self.measure(source, style: style, size: size)
        if let widest = measured.map(\.width).max(), widest > maxWidth {
            size *= maxWidth / widest
            measured = Self.measure(source, style: style, size: size)
        }

        let font = Self.font(for: style, size: size)
        // Metryki niektórych fontów (np. Rockwell) nie mieszczą kresek nad wielkimi literami.
        let accents = CTLineGetBoundsWithOptions(Self.line("ŹŻŚĆąęy", font: font), .useGlyphPathBounds)
        let ascent = max(CTFontGetAscent(font), accents.maxY + size * 0.04)
        let descent = max(CTFontGetDescent(font), -accents.minY + size * 0.04)
        let lineHeight = (ascent + descent) * 1.12
        let space = max(size * 0.24, Self.width(of: " ", font: font)) + CGFloat(style.outlineWidth) * scale * 0.5
            + (style.highlight == .box ? size * 0.12 : 0)

        let lines = Self.breakLines(measured.map(\.width), space: space, maxWidth: maxWidth)
        lineCount = lines.count

        let blockHeight = CGFloat(lines.count) * lineHeight
        let margin = min(canvas.width, canvas.height) * Self.edgeMargin + padding * 0.6
        let lowest = blockHeight / 2 + margin
        let highest = max(lowest, canvas.height - lowest)
        let centerY = min(max(canvas.height * CGFloat(style.verticalPosition), lowest), highest)

        var placed: [Word] = []
        var widest: CGFloat = 0
        var rows: [CGRect] = []
        for (row, range) in lines.enumerated() {
            let widths = measured[range].map(\.width)
            let lineWidth = widths.reduce(0, +) + space * CGFloat(max(0, widths.count - 1))
            widest = max(widest, lineWidth)
            var x = (canvas.width - lineWidth) / 2
            let bottom = centerY + blockHeight / 2 - CGFloat(row + 1) * lineHeight
            rows.append(
                CGRect(x: x, y: bottom, width: lineWidth, height: lineHeight)
                    .insetBy(dx: -padding * 0.8, dy: -lineHeight * 0.02))
            let baseline = bottom + (lineHeight - ascent - descent) / 2 + descent
            for index in range {
                let box = CGRect(x: x, y: bottom, width: measured[index].width, height: lineHeight)
                placed.append(
                    Word(index: index, line: measured[index].line, origin: CGPoint(x: x, y: baseline), box: box))
                x += measured[index].width + space
            }
        }
        words = placed
        lineBounds = rows
        bounds = CGRect(
            x: (canvas.width - widest) / 2, y: centerY - blockHeight / 2, width: widest, height: blockHeight
        ).insetBy(dx: -padding, dy: -padding * 0.6)
    }

    public static func font(for style: SubtitleStyle, size: CGFloat) -> CTFont {
        let manager = NSFontManager.shared
        let traits: NSFontTraitMask = style.bold ? [.boldFontMask, .unitalicFontMask] : .unitalicFontMask
        return manager.font(withFamily: style.fontFamily, traits: traits, weight: style.bold ? 9 : 5, size: size)
            ?? NSFont(name: style.fontFamily, size: size)
            ?? NSFont.systemFont(ofSize: size, weight: style.bold ? .bold : .regular)
    }

    private static func measure(
        _ words: [CaptionWord], style: SubtitleStyle, size: CGFloat
    ) -> [(line: CTLine, width: CGFloat)] {
        let font = font(for: style, size: size)
        return words.map { word in
            let text = style.uppercase ? word.text.uppercased(with: Locale(identifier: "pl")) : word.text
            let line = line(text, font: font)
            return (line, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        }
    }

    private static func line(_ text: String, font: CTFont) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
    }

    private static func width(of text: String, font: CTFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line(text, font: font), nil, nil, nil))
    }

    /// Najmniejsza liczba wierszy, a przy niej możliwie równe szerokości.
    static func breakLines(_ widths: [CGFloat], space: CGFloat, maxWidth: CGFloat) -> [Range<Int>] {
        guard !widths.isEmpty else { return [] }
        let count = widths.count
        var best = [(lines: Int, cost: CGFloat)](repeating: (.max, .infinity), count: count + 1)
        var previous = [Int](repeating: 0, count: count + 1)
        best[0] = (0, 0)
        for end in 1...count {
            var width = -space
            for start in stride(from: end - 1, through: 0, by: -1) {
                width += widths[start] + space
                if width > maxWidth + 0.5, end - start > 1 { break }
                let slack = max(0, maxWidth - width) / maxWidth
                let candidate = (best[start].lines + 1, best[start].cost + slack * slack)
                if candidate < best[end] {
                    best[end] = candidate
                    previous[end] = start
                }
            }
        }
        var ranges: [Range<Int>] = []
        var end = count
        while end > 0 {
            ranges.append(previous[end]..<end)
            end = previous[end]
        }
        return ranges.reversed()
    }
}
