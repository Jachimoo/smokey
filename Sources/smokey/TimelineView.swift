import AVFoundation
import AppKit
import SmokeyCore
import SwiftUI

struct TimelineView: NSViewRepresentable {
    @Environment(AppModel.self) private var model

    func makeNSView(context: Context) -> TimelineNSView { TimelineNSView(model: model) }

    func updateNSView(_ view: TimelineNSView, context: Context) {
        view.update(
            TimelineNSView.Content(
                video: model.videoURL, captions: model.captions, selection: model.selection,
                selectedWord: model.selectedWord, highlightMode: model.style.highlight,
                highlightColor: model.style.highlightColor, peaks: model.peaks, duration: model.duration,
                scale: model.timelineScale),
            time: model.clock.time, isPlaying: model.clock.isPlaying)
    }
}

/// Rysuje tylko widoczny wycinek, więc długość filmu nie wpływa na płynność.
final class TimelineNSView: NSView {
    struct Content: Equatable {
        var video: URL?
        var captions: [Caption] = []
        var selection: Caption.ID?
        var selectedWord: Int?
        var highlightMode = HighlightMode.none
        var highlightColor = RGBA(1, 1, 1)
        var peaks: [Float] = []
        var duration = 0.0
        var scale = 170.0
    }

    private enum Target: Equatable {
        case background
        case captionBody(Int)
        case captionStart(Int)
        case captionEnd(Int)
        case word(Int, Int)
        case wordStart(Int, Int)

        var isEdge: Bool {
            switch self {
            case .captionStart, .captionEnd, .wordStart: true
            default: false
            }
        }
    }

    private enum Lane {
        static let ruler = CGRect(x: 0, y: 0, width: 0, height: 20)
        static let film = CGRect(x: 0, y: 22, width: 0, height: 42)
        static let audio = CGRect(x: 0, y: 66, width: 0, height: 28)
        static let captions = CGRect(x: 0, y: 100, width: 0, height: 32)
        static let words = CGRect(x: 0, y: 136, width: 0, height: 28)
    }

    static let height: CGFloat = 186
    static let scaleRange = 12.0...600.0
    private static let inset: CGFloat = 14

    private let model: AppModel
    private var content = Content()
    private var time = 0.0
    private var offset: CGFloat = 0
    private var target: Target?
    private var pressed = CGPoint.zero
    private var pressedTime = 0.0
    private var hasMoved = false
    private var hovered: Target?
    private let playhead = CALayer()
    private let scroller = NSScroller(frame: CGRect(x: 0, y: 0, width: 200, height: 14))
    private let film = FilmStrip()

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        playhead.backgroundColor = NSColor.systemRed.cgColor
        playhead.zPosition = 10
        layer?.addSublayer(playhead)
        scroller.scrollerStyle = .overlay
        scroller.controlSize = .small
        scroller.target = self
        scroller.action = #selector(scrollerMoved)
        scroller.isEnabled = true
        addSubview(scroller)
        film.onImage = { [weak self] in self?.needsDisplay = true }
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Oś czasu")
        setAccessibilityHelp("Napisy można też wybierać na liście, a ich początek i koniec ustawiać w menu Napis.")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) nie jest używany") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Stan

    func update(_ next: Content, time: Double, isPlaying: Bool) {
        if next != content {
            if next.video != content.video {
                offset = 0
                film.load(next.video)
            }
            if next.scale != content.scale {
                let anchor = xPosition(self.time)
                let visible = bounds.insetBy(dx: Self.inset, dy: 0).contains(CGPoint(x: anchor, y: 1))
                let keep = visible ? anchor : bounds.midX
                let anchorTime = visible ? self.time : timeAt(bounds.midX)
                content = next
                offset = CGFloat(anchorTime * next.scale) + Self.inset - keep
            }
            content = next
            clampOffset()
            needsDisplay = true
        }
        if time != self.time {
            self.time = time
            follow(isPlaying: isPlaying)
        }
        movePlayhead()
    }

    private func xPosition(_ time: Double) -> CGFloat { CGFloat(time * content.scale) + Self.inset - offset }
    private func timeAt(_ x: CGFloat) -> Double {
        min(max(0, Double(x - Self.inset + offset) / content.scale), content.duration)
    }

    private var contentWidth: CGFloat { CGFloat(content.duration * content.scale) + 2 * Self.inset }

    private func clampOffset() {
        offset = min(max(0, offset), max(0, contentWidth - bounds.width))
        scroller.isHidden = contentWidth <= bounds.width
        scroller.knobProportion = min(1, bounds.width / max(1, contentWidth))
        scroller.doubleValue = Double(offset / max(1, contentWidth - bounds.width))
    }

    private func scroll(by delta: CGFloat) {
        offset += delta
        clampOffset()
        movePlayhead()
        needsDisplay = true
    }

    private func follow(isPlaying: Bool) {
        guard target == nil else { return }
        let x = xPosition(time)
        if x < 0 || x > bounds.width * (isPlaying ? 0.9 : 1) {
            scroll(by: x - bounds.width * (isPlaying ? 0.12 : 0.5))
        }
    }

    private func movePlayhead() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playhead.frame = CGRect(x: xPosition(time) - 1, y: 0, width: 2, height: Lane.words.maxY + 4)
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        scroller.frame = CGRect(x: 0, y: bounds.height - 14, width: bounds.width, height: 14)
        clampOffset()
        movePlayhead()
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsLayout = true
        needsDisplay = true
    }

    @objc private func scrollerMoved() {
        offset = CGFloat(scroller.doubleValue) * max(0, contentWidth - bounds.width)
        scroll(by: 0)
    }

    // MARK: Rysowanie

    private func rect(_ range: ClosedRange<Double>, _ lane: CGRect) -> CGRect {
        let from = xPosition(range.lowerBound)
        return CGRect(x: from, y: lane.minY, width: max(2, xPosition(range.upperBound) - from), height: lane.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        guard content.duration > 0 else { return }
        let visible = timeAt(-Self.inset)...max(timeAt(-Self.inset), timeAt(bounds.width + Self.inset))
        drawRuler(visible)
        film.draw(
            lane: CGRect(x: 0, y: Lane.film.minY, width: bounds.width, height: Lane.film.height), visible: visible,
            duration: content.duration, scale: content.scale, x: xPosition)
        drawAudio(visible)
        for (index, caption) in content.captions.enumerated()
        where caption.end >= visible.lowerBound && caption.start <= visible.upperBound {
            drawCaption(caption, index: index)
        }
    }

    private func drawRuler(_ visible: ClosedRange<Double>) {
        let steps = [0.1, 0.2, 0.5, 1, 2, 5, 10, 30, 60, 120, 300, 600]
        let step = steps.first { $0 * content.scale >= 70 } ?? 600
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        for tick in Int(visible.lowerBound / step)...Int((visible.upperBound / step).rounded(.up)) {
            let time = Double(tick) * step
            guard time <= content.duration else { break }
            let x = xPosition(time)
            NSColor.separatorColor.setFill()
            CGRect(x: x, y: 12, width: 1, height: 8).fill()
            let seconds = Int(time) % 60
            let label = step < 1
                ? String(format: "%d:%02d,%d", Int(time) / 60, seconds, Int((time * 10).rounded()) % 10)
                : String(format: "%d:%02d", Int(time) / 60, seconds)
            label.draw(at: CGPoint(x: x + 4, y: 3), withAttributes: attributes)
        }
    }

    private func drawAudio(_ visible: ClosedRange<Double>) {
        guard !content.peaks.isEmpty else { return }
        let rate = Double(AppModel.peaksPerSecond)
        let path = NSBezierPath()
        var x = max(0, xPosition(visible.lowerBound))
        let last = min(bounds.width, xPosition(visible.upperBound))
        while x < last {
            let from = Int(timeAt(x) * rate)
            let to = max(from + 1, Int(timeAt(x + 3) * rate))
            guard from < content.peaks.count else { break }
            let peak = content.peaks[from..<min(to, content.peaks.count)].max() ?? 0
            let height = max(1, CGFloat(peak.squareRoot()) * Lane.audio.height)
            path.appendRect(CGRect(x: x, y: Lane.audio.midY - height / 2, width: 2, height: height))
            x += 3
        }
        NSColor.tertiaryLabelColor.setFill()
        path.fill()
    }

    private func drawCaption(_ caption: Caption, index: Int) {
        let isSelected = caption.id == content.selection
        let block = rect(caption.start...caption.end, Lane.captions).insetBy(dx: 0.5, dy: 0)
        let shape = NSBezierPath(roundedRect: block, xRadius: 6, yRadius: 6)
        NSColor.controlAccentColor.withAlphaComponent(isSelected ? 0.95 : 0.42).setFill()
        shape.fill()
        let isGrabbed = [.captionStart(index), .captionEnd(index)].contains(target ?? hovered)
        if isSelected || isGrabbed {
            NSColor.white.withAlphaComponent(0.85).setFill()
            for x in [block.minX + 3, block.maxX - 5] where block.width > 16 {
                NSBezierPath(
                    roundedRect: CGRect(x: x, y: block.midY - 7, width: 2, height: 14), xRadius: 1, yRadius: 1
                ).fill()
            }
        }
        let duration = String(format: "%.1f s", caption.end - caption.start).replacingOccurrences(of: ".", with: ",")
        let labelWidth: CGFloat = isSelected && block.width > 110 ? 40 : 0
        drawText(
            caption.text, in: block.insetBy(dx: 10, dy: 0).divided(atDistance: labelWidth, from: .maxXEdge).remainder,
            color: isSelected ? .white : .labelColor, size: 12)
        if labelWidth > 0 {
            drawText(
                duration, in: CGRect(x: block.maxX - 46, y: block.minY, width: 38, height: block.height),
                color: .white.withAlphaComponent(0.8), size: 10)
        }
        for word in caption.words.indices { drawWord(word, of: caption, index: index, isSelected: isSelected) }
    }

    private func drawWord(_ word: Int, of caption: Caption, index: Int, isSelected: Bool) {
        let window = caption.highlightWindow(for: word)
        let block = rect(window, Lane.words).insetBy(dx: 0.75, dy: 0)
        guard block.maxX > 0, block.minX < bounds.width else { return }
        let own = caption.words[word].highlight
        let shape = NSBezierPath(roundedRect: block, xRadius: 5, yRadius: 5)
        var textColor = NSColor.labelColor
        if let own, own.mode != .none {
            let color = NSColor(cgColor: own.color.cgColor) ?? .systemYellow
            color.setFill()
            textColor = own.color.isLight ? .black : .white
        } else {
            NSColor.labelColor.withAlphaComponent(isSelected ? 0.16 : 0.08).setFill()
        }
        shape.fill()
        if isSelected, content.selectedWord == word {
            NSColor.controlAccentColor.setStroke()
            let ring = NSBezierPath(roundedRect: block.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4)
            ring.lineWidth = 2
            ring.stroke()
        }
        if (target ?? hovered) == .wordStart(index, word) {
            NSColor.controlAccentColor.setFill()
            CGRect(x: block.minX - 1.75, y: block.minY, width: 2.5, height: block.height).fill()
        }
        drawText(caption.words[word].text, in: block.insetBy(dx: min(5, block.width * 0.12), dy: 0), color: textColor, size: 11)
    }

    private func drawText(_ text: String, in rect: CGRect, color: NSColor, size: CGFloat) {
        guard rect.width > 8 else { return }
        // Tekst długiego bloku zostaje w widocznej części.
        let left = max(rect.minX, min(6, rect.maxX - 40))
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let font = NSFont.systemFont(ofSize: size, weight: .medium)
        let height = (font.ascender - font.descender).rounded(.up)
        (text as NSString).draw(
            with: CGRect(x: left, y: rect.midY - height / 2, width: rect.maxX - left, height: height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    // MARK: Mysz

    private func hit(_ point: CGPoint) -> Target {
        let inCaptions = (Lane.captions.minY - 3...Lane.captions.maxY + 1).contains(point.y)
        let inWords = (Lane.words.minY - 1...Lane.words.maxY + 4).contains(point.y)
        guard inCaptions || inWords else { return .background }
        var nearest: (target: Target, distance: CGFloat)?
        func consider(_ target: Target, _ edge: CGFloat, width: CGFloat, inside: Bool) {
            let distance = abs(point.x - edge)
            guard distance <= (inside ? min(8, width / 3) : 4), distance < nearest?.distance ?? .infinity else { return }
            nearest = (target, distance)
        }
        var body = Target.background
        for (index, caption) in content.captions.enumerated() {
            let block = rect(caption.start...caption.end, Lane.captions)
            guard block.maxX >= point.x - 8, block.minX <= point.x + 8 else { continue }
            let inside = block.minX <= point.x && point.x < block.maxX
            if inside { body = .captionBody(index) }
            consider(.captionStart(index), block.minX, width: block.width, inside: inside)
            consider(.captionEnd(index), block.maxX, width: block.width, inside: inside)
            guard inWords else { continue }
            for word in caption.words.indices {
                let box = rect(caption.highlightWindow(for: word), Lane.words)
                let inWord = box.minX <= point.x && point.x < box.maxX
                if inWord { body = .word(index, word) }
                if word > 0 { consider(.wordStart(index, word), box.minX, width: box.width, inside: inWord) }
            }
        }
        return nearest?.target ?? body
    }

    override func mouseMoved(with event: NSEvent) {
        let next = hit(convert(event.locationInWindow, from: nil))
        (next.isEdge ? NSCursor.resizeLeftRight : .arrow).set()
        if next != hovered {
            hovered = next
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        hovered = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        model.endEditing()
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let found = hit(point)
        target = found
        pressed = point
        pressedTime = timeAt(point.x)
        hasMoved = false
        switch found {
        case .background: model.seek(to: pressedTime)
        case .captionBody(let index), .captionStart(let index), .captionEnd(let index), .word(let index, _),
            .wordStart(let index, _):
            model.selection = content.captions[index].id
            model.beginDrag()
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let target else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !hasMoved, abs(point.x - pressed.x) < 3 { return }
        hasMoved = true
        if point.x > bounds.width - 16 { scroll(by: 12) } else if point.x < 16 { scroll(by: -12) }
        let now = timeAt(point.x)
        let duration = content.duration
        switch target {
        case .background:
            model.seek(to: now)
        case .captionBody(let index), .word(let index, _):
            model.updateDrag { $0.move(at: index, start: $0[index].start + now - pressedTime, duration: duration) }
        case .captionStart(let index):
            model.updateDrag { $0.resize(at: index, start: snapped(now), duration: duration) }
        case .captionEnd(let index):
            model.updateDrag { $0.resize(at: index, end: snapped(now), duration: duration) }
        case .wordStart(let index, let word):
            model.updateDrag { $0[index] = Retimer.moveWordStart($0[index], index: word, to: snapped(now)) }
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let target else { return }
        self.target = nil
        model.endDrag()
        if !hasMoved {
            switch target {
            case .word(let index, let word) where content.captions.indices.contains(index):
                model.selectWord(word, in: content.captions[index].id)
            case .captionBody(let index) where content.captions.indices.contains(index):
                if event.clickCount == 2 {
                    model.editingID = content.captions[index].id
                } else {
                    model.seek(to: pressedTime)
                }
            default: break
            }
        }
        needsDisplay = true
    }

    /// Krawędź przyciąga się do głowicy odtwarzania.
    private func snapped(_ time: Double) -> Double {
        abs(xPosition(time) - xPosition(self.time)) < 6 ? self.time : time
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            zoom(by: 1 + event.scrollingDeltaY * 0.01)
            return
        }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        scroll(by: -delta * (event.hasPreciseScrollingDeltas ? 1 : 12))
    }

    override func magnify(with event: NSEvent) { zoom(by: 1 + event.magnification) }

    private func zoom(by factor: Double) {
        model.timelineScale = min(max(model.timelineScale * factor, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
    }

    // MARK: Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let index: Int
        switch hit(convert(event.locationInWindow, from: nil)) {
        case .background: return nil
        case .word(let caption, let word), .wordStart(let caption, let word):
            index = caption
            let id = content.captions[index].id
            model.selectWord(word, in: id)
            let own = content.captions[index].words[word].highlight
            let mode = content.highlightMode
            let color = content.highlightColor
            menu.addItem(
                MenuAction(own?.isPermanent == true ? "Podświetlaj tylko w swoim czasie" : "Podświetlaj przez cały napis") { [model] in
                    var next = own ?? WordHighlight(mode: mode == .none || mode == .reveal ? .color : mode, color: color)
                    next.isPermanent.toggle()
                    model.setHighlight(next)
                })
            if own != nil {
                menu.addItem(MenuAction("Przywróć podświetlenie ze stylu") { [model] in model.setHighlight(nil) })
            }
            if word > 0 {
                menu.addItem(MenuAction("Podziel napis przed tym słowem") { [model] in model.split(id, beforeWord: word) })
            }
            menu.addItem(.separator())
        case .captionBody(let caption), .captionStart(let caption), .captionEnd(let caption):
            index = caption
        }
        let id = content.captions[index].id
        model.selection = id
        menu.addItem(MenuAction("Popraw tekst") { [model] in model.editingID = id })
        if model.canMerge(id) { menu.addItem(MenuAction("Połącz z następnym") { [model] in model.mergeWithNext(id) }) }
        menu.addItem(MenuAction("Usuń napis") { [model] in model.delete(id) })
        return menu
    }
}

private final class MenuAction: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) nie jest używany") }

    @objc private func run() { handler() }
}

private extension RGBA {
    var isLight: Bool { 0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.45 }
}

/// Miniatury klatek, generowane dopiero dla widocznego fragmentu.
@MainActor
private final class FilmStrip {
    var onImage: () -> Void = {}
    private var generator: AVAssetImageGenerator?
    private var images: [Int: CGImage] = [:]
    private var failed: Set<Int> = []
    private var wanted: [Int] = []
    private var worker: Task<Void, Never>?

    func load(_ url: URL?) {
        worker?.cancel()
        worker = nil
        images = [:]
        failed = []
        wanted = []
        generator = url.map {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: $0))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 240, height: 96)
            generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 4)
            generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 4)
            return generator
        }
    }

    func draw(lane: CGRect, visible: ClosedRange<Double>, duration: Double, scale: Double, x: (Double) -> CGFloat) {
        guard let context = NSGraphicsContext.current else { return }
        let step = [0.5, 1, 2, 5, 10, 30, 60, 120, 300].first { $0 * scale >= 60 } ?? 600
        let end = min(x(duration), lane.maxX)
        context.saveGraphicsState()
        NSBezierPath(
            roundedRect: CGRect(x: x(0), y: lane.minY, width: x(duration) - x(0), height: lane.height), xRadius: 5, yRadius: 5
        ).addClip()
        NSColor.black.withAlphaComponent(0.35).setFill()
        lane.fill()
        var missing: [Int] = []
        for tile in Int(visible.lowerBound / step)...Int(visible.upperBound / step) {
            let time = Double(tile) * step
            let key = Int((time * 10).rounded())
            let left = x(time)
            let right = min(x(time + step), end)
            guard right > left else { continue }
            guard let image = images[key] else {
                if !failed.contains(key) { missing.append(key) }
                continue
            }
            context.saveGraphicsState()
            CGRect(x: left, y: lane.minY, width: right - left, height: lane.height).clip()
            let width = lane.height * CGFloat(image.width) / CGFloat(image.height)
            var position = left
            while position < right {
                NSImage(cgImage: image, size: .zero).draw(
                    in: CGRect(x: position, y: lane.minY, width: width, height: lane.height), from: .zero,
                    operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
                position += width + 1
            }
            context.restoreGraphicsState()
        }
        context.restoreGraphicsState()
        wanted = missing
        startWorker()
    }

    private func startWorker() {
        guard worker == nil, !wanted.isEmpty, let generator else { return }
        worker = Task { [weak self] in
            while !Task.isCancelled, let key = self?.wanted.first {
                let result = try? await generator.image(at: CMTime(seconds: Double(key) / 10 + 0.01, preferredTimescale: 600))
                guard !Task.isCancelled, let self else { return }
                if let image = result?.image { self.images[key] = image } else { self.failed.insert(key) }
                if self.images.count > 600 { self.images = self.images.filter { self.wanted.contains($0.key) || $0.key == key } }
                self.wanted.removeAll { $0 == key }
                self.onImage()
            }
            if !Task.isCancelled { self?.worker = nil }
        }
    }
}
