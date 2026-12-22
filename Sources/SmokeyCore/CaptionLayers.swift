import AppKit
import CoreText
import QuartzCore

/// Builds the Core Animation layers shared by preview and export.
public enum CaptionLayers {
    public static func layer(
        for caption: Caption, style: SubtitleStyle, canvas: CGSize, activeWord: Int?
    ) -> CALayer {
        let style = caption.style ?? style
        let layout = CaptionLayout(words: caption.words, style: style, canvas: canvas)
        let frame = CGRect(origin: .zero, size: canvas)
        let root = CALayer()
        root.frame = frame
        // Paths are rotated instead of layers, so shadows fall straight down and render(in:) matches the screen.
        func shape(_ path: CGPath, fill: CGColor, shadow: CGFloat = 0) -> CAShapeLayer {
            var transform = layout.transform
            return Self.shape(path.copy(using: &transform) ?? path, fill: fill, frame: frame, shadow: shadow)
        }

        if style.backgroundEnabled {
            let radius = min((style.backgroundShape == .block ? 18 : 8) * layout.scale, layout.bounds.height / 2)
            let rectangles = switch style.backgroundShape {
            case .block: [layout.bounds]
            case .lines: layout.lineBounds
            case .words: layout.wordBounds
            }
            let path = CGMutablePath()
            for rect in rectangles {
                path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
            }
            root.addSublayer(
                shape(path, fill: style.backgroundColor.cgColor, shadow: style.shadow * layout.scale))
        }

        let looks = caption.words.indices.map { look(of: $0, in: caption, style: style, activeWord: activeWord) }
        for word in layout.words {
            switch looks[word.index].mode {
            case .box:
                let isTile = style.backgroundEnabled && style.backgroundShape == .words
                let box = isTile
                    ? layout.wordBounds[word.index] : word.box.insetBy(dx: -word.box.height * 0.12, dy: 0)
                let radius = isTile ? 8 * layout.scale : box.height * 0.18
                root.addSublayer(
                    shape(
                        CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil),
                        fill: looks[word.index].color.cgColor))
            case .marker:
                root.addSublayer(
                    shape(markerPath(word.box), fill: looks[word.index].color.cgColor))
            case .none, .color, .reveal:
                break
            }
        }

        let glyphs = layout.words.map { (word: $0, content: content(of: $0)) }
        let textShadow = style.backgroundEnabled ? 0 : style.shadow * layout.scale
        if style.outlineWidth > 0 {
            let outline = CGMutablePath()
            glyphs.forEach { outline.addPath($0.content.path) }
            let layer = shape(outline, fill: style.outlineColor.cgColor, shadow: textShadow)
            layer.strokeColor = style.outlineColor.cgColor
            layer.lineWidth = CGFloat(style.outlineWidth) * layout.scale * 2
            layer.lineJoin = .round
            root.addSublayer(layer)
        }
        for (word, content) in glyphs {
            let look = looks[word.index]
            var color = look.mode == .color || look.mode == .reveal ? look.color : style.textColor
            // Darker but opaque: translucent words got lost on bright footage.
            if look.isDimmed { color = RGBA(color.red * 0.62, color.green * 0.62, color.blue * 0.62, color.alpha) }
            let group = CALayer()
            group.frame = frame
            group.addSublayer(
                shape(
                    content.path, fill: color.cgColor,
                    shadow: style.outlineWidth > 0 ? 0 : textShadow))
            for image in content.images {
                image.position = image.position.applying(layout.transform)
                image.setAffineTransform(CGAffineTransform(rotationAngle: atan2(layout.transform.b, layout.transform.a)))
                group.addSublayer(image)
            }
            root.addSublayer(group)
        }
        return root
    }

    /// How a word looks right now: `mode` differs from `none` only while the word is highlighted.
    static func look(
        of index: Int, in caption: Caption, style: SubtitleStyle, activeWord: Int?
    ) -> (mode: HighlightMode, color: RGBA, isDimmed: Bool) {
        let own = caption.words[index].highlight
        let isOn = index == activeWord || own?.isPermanent == true
        let upcoming = activeWord.map { index > $0 } ?? true
        return (
            isOn ? own?.mode ?? style.highlight : .none,
            own?.color ?? style.highlightColor,
            (own?.mode ?? style.highlight) == .reveal && upcoming && !isOn
        )
    }

    /// A slightly slanted band, like a stroke of a highlighter.
    private static func markerPath(_ box: CGRect) -> CGPath {
        let band = CGRect(
            x: box.minX - box.height * 0.1, y: box.minY + box.height * 0.13,
            width: box.width + box.height * 0.2, height: box.height * 0.7)
        let tilt = box.height * 0.05
        let path = CGMutablePath()
        path.addLines(between: [
            CGPoint(x: band.minX, y: band.minY), CGPoint(x: band.maxX - tilt, y: band.minY + tilt),
            CGPoint(x: band.maxX, y: band.maxY), CGPoint(x: band.minX + tilt, y: band.maxY - tilt),
        ])
        path.closeSubpath()
        return path
    }

    private static func shape(
        _ path: CGPath, fill: CGColor, frame: CGRect, shadow: CGFloat
    ) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.frame = frame
        layer.path = path
        layer.fillColor = fill
        if shadow > 0 {
            layer.shadowColor = CGColor(gray: 0, alpha: 1)
            layer.shadowOpacity = 0.85
            layer.shadowRadius = 9 * shadow
            layer.shadowOffset = CGSize(width: 0, height: -4 * shadow)
        }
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

    /// Emoji have no outlines, so they go into the layer as a bitmap.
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
