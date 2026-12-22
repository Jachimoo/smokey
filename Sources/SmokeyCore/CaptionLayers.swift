import AppKit
import CoreText
import QuartzCore

/// Buduje warstwy Core Animation wspólne dla podglądu i eksportu.
public enum CaptionLayers {
    public static func layer(
        for caption: Caption, style: SubtitleStyle, canvas: CGSize, activeWord: Int?
    ) -> CALayer {
        let layout = CaptionLayout(words: caption.words, style: style, canvas: canvas)
        let frame = CGRect(origin: .zero, size: canvas)
        let root = CALayer()
        root.frame = frame

        if style.backgroundEnabled {
            let radius = min(18 * layout.scale, layout.bounds.height / 2)
            root.addSublayer(
                shape(
                    CGPath(roundedRect: layout.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil),
                    fill: style.backgroundColor.cgColor, frame: frame))
        }

        if style.highlight == .box {
            for word in layout.words where word.index == activeWord {
                let box = word.box.insetBy(dx: -word.box.height * 0.12, dy: 0)
                let radius = box.height * 0.18
                root.addSublayer(
                    shape(
                        CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil),
                        fill: style.highlightColor.cgColor, frame: frame))
            }
        }

        let glyphs = layout.words.map { (word: $0, content: content(of: $0)) }
        if style.outlineWidth > 0 {
            let outline = CGMutablePath()
            glyphs.forEach { outline.addPath($0.content.path) }
            let layer = shape(outline, fill: style.outlineColor.cgColor, frame: frame)
            layer.strokeColor = style.outlineColor.cgColor
            layer.lineWidth = CGFloat(style.outlineWidth) * layout.scale * 2
            layer.lineJoin = .round
            root.addSublayer(layer)
        }
        for (word, content) in glyphs {
            let highlighted = style.highlight == .color && word.index == activeWord
            let color = highlighted ? style.highlightColor : style.textColor
            root.addSublayer(shape(content.path, fill: color.cgColor, frame: frame))
            content.images.forEach(root.addSublayer)
        }
        return root
    }

    private static func shape(_ path: CGPath, fill: CGColor, frame: CGRect) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.frame = frame
        layer.path = path
        layer.fillColor = fill
        return layer
    }

    private static func content(of word: CaptionLayout.Word) -> (path: CGPath, images: [CALayer]) {
        let path = CGMutablePath()
        var images: [CALayer] = []
        for run in CTLineGetGlyphRuns(word.line) as! [CTRun] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let font = attributes[kCTFontAttributeName] as! CTFont
            if CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) {
                if let layer = colorGlyphLayer(run, origin: word.origin) { images.append(layer) }
                continue
            }
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &positions)
            for (glyph, position) in zip(glyphs, positions) {
                let transform = CGAffineTransform(
                    translationX: word.origin.x + position.x, y: word.origin.y + position.y)
                if let outline = CTFontCreatePathForGlyph(font, glyph, nil) {
                    path.addPath(outline, transform: transform)
                }
            }
        }
        return (path, images)
    }

    /// Emoji nie mają konturów, więc trafiają do warstwy jako bitmapa.
    private static func colorGlyphLayer(_ run: CTRun, origin: CGPoint) -> CALayer? {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(), &ascent, &descent, nil))
        var start = CGPoint.zero
        CTRunGetPositions(run, CFRange(location: 0, length: 1), &start)
        let size = CGSize(width: width.rounded(.up) + 2, height: (ascent + descent).rounded(.up) + 2)
        guard
            let context = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.textPosition = CGPoint(x: 1 - start.x, y: descent + 1)
        CTRunDraw(run, context, CFRange())
        let layer = CALayer()
        layer.contents = context.makeImage()
        layer.frame = CGRect(
            origin: CGPoint(x: origin.x + start.x - 1, y: origin.y - descent - 1), size: size)
        return layer
    }
}
