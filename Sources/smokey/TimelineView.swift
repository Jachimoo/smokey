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
                selectedWord: model.selectedWord, editing: model.editing, peaks: model.peaks, duration: model.duration,
                scale: model.timelineScale),
            time: model.clock.time, isPlaying: model.clock.isPlaying)
    }
}

/// Draws only the visible part, so the length of the video does not affect smoothness.
final class TimelineNSView: NSView {
    struct Content: Equatable {
        var video: URL?
        var captions: [Caption] = []
        var selection: Caption.ID?
        var selectedWord: Int?
        var editing: TextEditing?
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
        static let captions = CGRect(x: 0, y: 100, width: 0, height: 38)
        static let words = CGRect(x: 0, y: 142, width: 0, height: 30)
    }

    static let height: CGFloat = 194
    static let captionsHeight: CGFloat = 72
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
    private var caretPoint: CGPoint?
    private var captionElements: [CaptionElement] = []
    private var hovered: Target?
    private let playhead = CALayer()
    private let scroller = NSScroller(frame: CGRect(x: 0, y: 0, width: 200, height: 14))
    private let film = FilmStrip()
    private let editor = InlineEditor()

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
        editor.isHidden = true
        editor.onChange = { [weak model] in model?.updateText($0) }
        editor.onCommand = { [weak self, weak model] command in
            switch command {
            case .commit:
                model?.endEditing()
                self?.window?.makeFirstResponder(self)
            case .cancel:
                model?.cancelEditing()
                self?.window?.makeFirstResponder(self)
            case .next: model?.editNeighbour(1)
            case .previous: model?.editNeighbour(-1)
            }
        }
        addSubview(editor)
        film.onImage = { [weak self] in self?.needsDisplay = true }
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Timeline"))
        setAccessibilityHelp(
            String(localized: "The up and down arrows choose a caption, Return opens its text, and the Caption menu sets its start and end."))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: State

    func update(_ next: Content, time: Double, isPlaying: Bool) {
        if next != content {
            let wasEditing = content.editing
            let blocksChanged = next.captions != content.captions || next.selection != content.selection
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
            if blocksChanged { updateCaptionElements() }
            clampOffset()
            if next.editing != wasEditing { showEditor() }
            placeEditor()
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
        placeEditor()
        needsDisplay = true
    }

    private func follow(isPlaying: Bool) {
        guard target == nil, content.editing == nil else { return }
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
        placeEditor()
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

    // MARK: Drawing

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
                ? String(format: "%d:%02d%@%d", Int(time) / 60, seconds, TimeText.separator, Int((time * 10).rounded()) % 10)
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

    /// Marks a caption with its own style.
    private static let styleIcon = NSImage(systemSymbolName: "paintpalette.fill", accessibilityDescription: String(localized: "Own style"))?
        .withSymbolConfiguration(
            .init(pointSize: 11, weight: .medium).applying(.init(paletteColors: [.white])))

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
        let duration = String(format: "%.1f s", locale: .current, caption.end - caption.start)
        let labelWidth: CGFloat = isSelected && block.width > 110 ? 40 : 0
        var textArea = block.insetBy(dx: 10, dy: 0).divided(atDistance: labelWidth, from: .maxXEdge).remainder
        if caption.style != nil, textArea.width > 30, let icon = Self.styleIcon {
            let left = max(textArea.minX, 6)
            icon.draw(
                in: CGRect(x: left, y: block.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            textArea = CGRect(x: left + 18, y: block.minY, width: max(0, textArea.maxX - left - 18), height: block.height)
        }
        drawText(caption.text, in: textArea, color: isSelected ? .white : .labelColor, size: 13)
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
        drawText(caption.words[word].text, in: block.insetBy(dx: min(5, block.width * 0.12), dy: 0), color: textColor, size: 12)
    }

    private func drawText(_ text: String, in rect: CGRect, color: NSColor, size: CGFloat) {
        guard rect.width > 8 else { return }
        // The text of a long block stays in the visible part.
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

    // MARK: Typing

    private func editedBlock() -> CGRect? {
        guard let editing = content.editing, let caption = content.captions.first(where: { $0.id == editing.caption })
        else { return nil }
        guard let word = editing.word else { return rect(caption.start...caption.end, Lane.captions) }
        guard caption.words.indices.contains(word) else { return nil }
        return rect(caption.highlightWindow(for: word), Lane.words)
    }

    private func showEditor() {
        guard let editing = content.editing, let block = editedBlock(),
            let caption = content.captions.first(where: { $0.id == editing.caption })
        else {
            editor.isHidden = true
            return
        }
        if block.minX < 0 || block.maxX > bounds.width { scroll(by: block.minX - bounds.width * 0.25) }
        editor.isHidden = false
        editor.begin(editing.word.map { caption.words[$0].text } ?? caption.text)
        placeEditor()
        let selectsAll = editing.word != nil || caption.text == AppModel.newCaptionText
        editor.placeCaret(selectsAll ? .all : caretPoint.map { .at(convert($0, to: editor.field)) } ?? .end)
        caretPoint = nil
    }

    /// The field sticks to its block and grows with the text when the block is short.
    private func placeEditor() {
        guard !editor.isHidden else { return }
        let lane = content.editing?.word == nil ? Lane.captions : Lane.words
        let left = editedBlock()?.minX ?? editor.frame.minX
        let width = min(max(editedBlock()?.width ?? 0, editor.idealWidth), bounds.width - 12)
        editor.frame = CGRect(
            x: min(max(left, 6), bounds.width - width - 6), y: lane.minY, width: width, height: lane.height)
    }

    // MARK: Accessibility

    override func accessibilityChildren() -> [Any]? { captionElements + (super.accessibilityChildren() ?? []) }

    /// The system holds these elements weakly, so they have to live as long as the captions.
    private func updateCaptionElements() {
        captionElements = content.captions.map { caption in
            CaptionElement(caption, isSelected: caption.id == content.selection, in: self) { [weak self] in
                guard let self else { return .zero }
                return self.rect(caption.start...caption.end, Lane.captions)
            } onPress: { [weak model] in
                model?.endEditing()
                model?.select(caption.id)
            }
        }
        NSAccessibility.post(element: self, notification: .layoutChanged)
    }

    // MARK: Mouse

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
        case .background:
            if point.y >= Lane.captions.minY { model.selection = nil }
            model.seek(to: pressedTime)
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
            case .word(let index, let word), .wordStart(let index, let word):
                guard content.captions.indices.contains(index) else { break }
                let id = content.captions[index].id
                if event.clickCount == 2 { model.edit(id, word: word) } else { model.selectWord(word, in: id) }
            case .captionBody(let index), .captionStart(let index), .captionEnd(let index):
                guard content.captions.indices.contains(index) else { break }
                if event.clickCount == 2 {
                    caretPoint = pressed
                    model.edit(content.captions[index].id)
                } else if case .captionBody = target {
                    model.seek(to: pressedTime)
                }
            case .background:
                if event.clickCount == 2, pressed.y >= Lane.captions.minY { model.addCaption(at: pressedTime) }
            }
        }
        needsDisplay = true
    }

    /// An edge snaps to the playhead.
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
        case .background:
            let time = timeAt(convert(event.locationInWindow, from: nil).x)
            guard model.canAddCaption(at: time) else { return nil }
            menu.addItem(MenuAction("Add Caption Here") { [model] in model.addCaption(at: time) })
            return menu
        case .word(let caption, let word), .wordStart(let caption, let word):
            index = caption
            let id = content.captions[index].id
            model.selectWord(word, in: id)
            let own = content.captions[index].words[word].highlight
            menu.addItem(MenuAction("Edit Word") { [model] in model.edit(id, word: word) })
            menu.addItem(
                MenuAction(own?.isPermanent == true ? "Highlight Only When Spoken" : "Highlight for Whole Caption") { [model] in
                    var next = model.wordHighlight
                    next.isPermanent.toggle()
                    model.setHighlight(next)
                })
            if own != nil {
                menu.addItem(MenuAction("Restore Highlight from Style") { [model] in model.setHighlight(nil) })
            }
            if word > 0 {
                menu.addItem(MenuAction("Split Caption Before This Word") { [model] in model.split(id, beforeWord: word) })
            }
            menu.addItem(.separator())
        case .captionBody(let caption), .captionStart(let caption), .captionEnd(let caption):
            index = caption
        }
        let id = content.captions[index].id
        model.selection = id
        menu.addItem(MenuAction("Edit Text") { [model] in model.edit(id) })
        if model.canMerge(id) { menu.addItem(MenuAction("Merge with Next") { [model] in model.mergeWithNext(id) }) }
        menu.addItem(MenuAction("Delete Caption") { [model] in model.delete(id) })
        return menu
    }
}

private final class CaptionElement: NSAccessibilityElement {
    private weak var view: NSView?
    private let block: () -> CGRect
    private let onPress: () -> Void

    init(_ caption: Caption, isSelected: Bool, in view: NSView, block: @escaping () -> CGRect, onPress: @escaping () -> Void) {
        self.view = view
        self.block = block
        self.onPress = onPress
        super.init()
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityEnabled(true)
        setAccessibilityLabel(caption.text)
        setAccessibilityValue(String(localized: "from \(TimeText.format(caption.start)) to \(TimeText.format(caption.end))"))
        setAccessibilitySelected(isSelected)
        setAccessibilityParent(view)
    }

    override func accessibilityFrame() -> NSRect {
        view.map { NSAccessibility.screenRect(fromView: $0, rect: block()) } ?? .zero
    }

    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }
}

/// The text field that sits on a timeline block.
final class InlineEditor: NSView, NSTextFieldDelegate {
    enum Command {
        case commit, cancel, next, previous
    }

    var onChange: (String) -> Void = { _ in }
    var onCommand: (Command) -> Void = { _ in }
    let field = NSTextField()

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 2
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13, weight: .medium)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel(String(localized: "Caption text"))
        addSubview(field)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func mouseDown(with event: NSEvent) {}

    override func updateLayer() {
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        layer?.borderColor = NSColor.controlAccentColor.cgColor
    }

    var idealWidth: CGFloat {
        let text = field.stringValue as NSString
        return max(90, text.size(withAttributes: [.font: field.font as Any]).width + 32)
    }

    func begin(_ text: String) {
        field.stringValue = text
        window?.makeFirstResponder(field)
    }

    enum Caret {
        case all, end
        case at(CGPoint)
    }

    func placeCaret(_ caret: Caret) {
        layoutSubtreeIfNeeded()
        guard let text = field.currentEditor() as? NSTextView else { return }
        switch caret {
        case .all: text.selectAll(nil)
        case .end: text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0))
        case .at(let point):
            let position = text.characterIndexForInsertion(at: text.convert(point, from: field))
            text.setSelectedRange(NSRange(location: position, length: 0))
        }
    }

    override func layout() {
        super.layout()
        let height = field.intrinsicContentSize.height
        field.frame = CGRect(x: 7, y: (bounds.height - height) / 2, width: bounds.width - 14, height: height)
    }

    func controlTextDidChange(_ notification: Notification) { onChange(field.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): onCommand(.commit)
        case #selector(NSResponder.cancelOperation(_:)): onCommand(.cancel)
        case #selector(NSResponder.insertTab(_:)): onCommand(.next)
        case #selector(NSResponder.insertBacktab(_:)): onCommand(.previous)
        default: return false
        }
        return true
    }
}

private final class MenuAction: NSMenuItem {
    private let handler: () -> Void

    init(_ title: LocalizedStringResource, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: String(localized: title), action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func run() { handler() }
}

private extension RGBA {
    var isLight: Bool { 0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.45 }
}

/// Frame thumbnails, generated only for the visible part.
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
