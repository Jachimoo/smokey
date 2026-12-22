import AppKit
import CoreText

/// The single source of truth for caption placement. Coordinates are frame pixels with a bottom-left origin,
/// and they describe the block before `transform` rotates it around `center`.
public struct CaptionLayout {
    public struct Word {
        public let index: Int
        public let line: CTLine
        public let origin: CGPoint
        public let box: CGRect
    }

    public let words: [Word]
    public let lineCount: Int
    /// Padded word rectangles that never touch, for a background under each word.
    public var wordBounds: [CGRect] { words.map { $0.box.insetBy(dx: -$0.box.height * 0.13, dy: $0.box.height * 0.03) } }
    public let bounds: CGRect
    /// Padded line rectangles, for a background that follows the length of each line.
    public let lineBounds: [CGRect]
    public let scale: CGFloat
    public let center: CGPoint
    public let transform: CGAffineTransform
    /// The upright rectangle around the rotated block.
    public var frame: CGRect { bounds.applying(transform) }

    static let widthFraction: CGFloat = 0.88
    static let edgeMargin: CGFloat = 0.03

    public init(words source: [CaptionWord], style: SubtitleStyle, canvas: CGSize) {
        let scale = min(canvas.width, canvas.height) / 1080
        self.scale = scale
        let padding = CGFloat(28) * scale
        let angle = -CGFloat(style.rotation) * .pi / 180
        let (cosine, sine) = (abs(cos(angle)), abs(sin(angle)))
        let reach = min(canvas.width / max(cosine, 0.001), canvas.height / max(sine, 0.001))
        let maxWidth = reach * Self.widthFraction - 2 * padding

        var size = CGFloat(style.fontSize) * scale
        var measured = Self.measure(source, style: style, size: size)
        if let widest = measured.map(\.width).max(), widest > maxWidth {
            size *= maxWidth / widest
            measured = Self.measure(source, style: style, size: size)
        }

        let font = Self.font(for: style, size: size)
        // The metrics of some fonts, such as Rockwell, leave no room for accents above capitals.
        let accents = CTLineGetBoundsWithOptions(Self.line("ŹŻŚĆÄÊÑąęçy", font: font), .useGlyphPathBounds)
        let ascent = max(CTFontGetAscent(font), accents.maxY + size * 0.04)
        let descent = max(CTFontGetDescent(font), -accents.minY + size * 0.04)
        let lineHeight = (ascent + descent) * 1.12
        let space = max(size * 0.24, Self.width(of: " ", font: font)) + CGFloat(style.outlineWidth) * scale * 0.5
            + (style.backgroundEnabled && style.backgroundShape == .words ? size * 0.26 : style.highlight == .box ? size * 0.12 : 0)

        // Near a side edge the lines get shorter, because a full-width block could not move sideways at all.
        let side = min(max(2 * min(style.horizontalPosition, 1 - style.horizontalPosition), 0.5), 1)
        let lineLimit = max(maxWidth * CGFloat(side), measured.map(\.width).max() ?? 0)
        let lines = Self.breakLines(measured.map(\.width), space: space, maxWidth: lineLimit)
        lineCount = lines.count

        let blockHeight = CGFloat(lines.count) * lineHeight
        let lineWidths = lines.map { range in
            measured[range].map(\.width).reduce(0, +) + space * CGFloat(range.count - 1)
        }
        let widest = lineWidths.max() ?? 0
        let half = CGSize(width: widest / 2 + padding, height: blockHeight / 2 + padding * 0.6)
        let margin = min(canvas.width, canvas.height) * Self.edgeMargin
        let center = CGPoint(
            x: Self.clamp(
                canvas.width * CGFloat(style.horizontalPosition), length: canvas.width,
                margin: half.width * cosine + half.height * sine + margin),
            y: Self.clamp(
                canvas.height * CGFloat(style.verticalPosition), length: canvas.height,
                margin: half.width * sine + half.height * cosine + margin))
        self.center = center
        transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: angle)
            .translatedBy(x: -center.x, y: -center.y)

        var placed: [Word] = []
        var rows: [CGRect] = []
        for (row, range) in lines.enumerated() {
            let lineWidth = lineWidths[row]
            var x = center.x - lineWidth / 2
            let bottom = center.y + blockHeight / 2 - CGFloat(row + 1) * lineHeight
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
            x: center.x - half.width, y: center.y - half.height, width: 2 * half.width, height: 2 * half.height)
    }

    private static func clamp(_ value: CGFloat, length: CGFloat, margin: CGFloat) -> CGFloat {
        margin * 2 > length ? length / 2 : min(max(value, margin), length - margin)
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
            let text = style.uppercase ? word.text.uppercased() : word.text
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

    /// The fewest lines, with widths as even as possible.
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
