import AVFoundation
import SmokeyCore
import SwiftUI

struct PreviewView: NSViewRepresentable {
    @Environment(AppModel.self) private var model

    func makeNSView(context: Context) -> PreviewNSView { PreviewNSView(model: model) }

    func updateNSView(_ view: PreviewNSView, context: Context) {
        let caption = model.captions.first { $0.id == model.activeCaptionID }
        view.zoom = model.previewZoom
        view.show(
            PreviewNSView.Content(
                caption: caption, word: caption?.activeWordIndex(at: model.clock.time), style: model.style,
                canvas: model.canvas, isSelected: caption != nil && caption?.id == model.selection,
                isPlaying: model.clock.isPlaying))
    }
}

/// Shows the video with its caption, which can be dragged and rotated in place.
final class PreviewNSView: NSView {
    struct Content: Equatable {
        var caption: Caption?
        var word: Int?
        var style: SubtitleStyle
        var canvas: CGSize
        var isSelected: Bool
        var isPlaying: Bool
    }

    static let zoomLevels = [0.125, 0.25, 0.5, 1, 1.5, 2]

    private enum Part { case caption, handle }

    private struct Gesture {
        var part: Part
        var start: CGPoint
        var placement: Placement
        var center: CGPoint
        var hasMoved = false
    }

    private let model: AppModel
    private let playerLayer: AVPlayerLayer
    private let overlay = CALayer()
    private let guides = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let handle = CAShapeLayer()
    private var content: Content?
    private var captionLayout: CaptionLayout?
    private var video = CGRect.zero
    private var hovered: Part?
    private var gesture: Gesture?
    /// The point of the video in the middle of the view, from 0 to 1.
    private var focus = CGPoint(x: 0.5, y: 0.5)
    private var pan: (start: CGPoint, focus: CGPoint, hasMoved: Bool)?
    private var pinch: CGFloat = 0

    var zoom: Double? {
        didSet {
            guard zoom != oldValue else { return }
            if zoom == nil { focus = CGPoint(x: 0.5, y: 0.5) }
            needsLayout = true
        }
    }

    init(model: AppModel) {
        self.model = model
        playerLayer = AVPlayerLayer(player: model.player)
        super.init(frame: .zero)
        let root = CALayer()
        root.masksToBounds = true
        layer = root
        wantsLayer = true
        playerLayer.videoGravity = .resizeAspect
        overlay.anchorPoint = .zero
        for control in [guides, outline, handle] {
            control.fillColor = nil
            control.strokeColor = .white
            control.lineWidth = 1.5
            control.shadowOpacity = 0.6
            control.shadowRadius = 1.5
            control.shadowOffset = .zero
        }
        guides.strokeColor = NSColor.systemYellow.cgColor
        guides.lineWidth = 1
        handle.fillColor = NSColor.controlAccentColor.cgColor
        for sublayer in [playerLayer, overlay, guides, outline, handle] { root.addSublayer(sublayer) }
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        model.shownZoom = { [weak self] in self?.effectiveZoom ?? 1 }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Drawing

    func show(_ next: Content) {
        guard next != content else { return }
        let resized = next.canvas != content?.canvas
        content = next
        captionLayout = next.caption.flatMap {
            $0.words.isEmpty
                ? nil : CaptionLayout(words: $0.words, style: $0.style ?? next.style, canvas: next.canvas)
        }
        withoutAnimation {
            overlay.sublayers = next.caption.map {
                [CaptionLayers.layer(for: $0, style: next.style, canvas: next.canvas, activeWord: next.word)]
            }
            updateControls()
        }
        if resized { needsLayout = true }
    }

    override func layout() {
        super.layout()
        guard let canvas = content?.canvas, bounds.width > 0, bounds.height > 0 else { return }
        withoutAnimation {
            video = videoRect(canvas)
            playerLayer.frame = video
            overlay.bounds = CGRect(origin: .zero, size: canvas)
            overlay.position = video.origin
            overlay.setAffineTransform(CGAffineTransform(scaleX: video.width / canvas.width, y: video.height / canvas.height))
            updateControls()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    private var fitScale: CGFloat {
        guard let canvas = content?.canvas else { return 1 }
        return AVMakeRect(aspectRatio: canvas, insideRect: bounds.insetBy(dx: 12, dy: 12)).width / canvas.width
    }

    /// How large the video is now relative to its pixels, also when it fits the window.
    var effectiveZoom: Double { zoom ?? Double(fitScale * (window?.backingScaleFactor ?? 2)) }

    private func videoRect(_ canvas: CGSize) -> CGRect {
        let scale = zoom.map { CGFloat($0) / (window?.backingScaleFactor ?? 2) } ?? fitScale
        let size = CGSize(width: canvas.width * scale, height: canvas.height * scale)
        // The video can be panned only as far as its edges.
        let slack = CGSize(
            width: max(0, 0.5 - bounds.width / 2 / size.width), height: max(0, 0.5 - bounds.height / 2 / size.height))
        focus.x = min(max(focus.x, 0.5 - slack.width), 0.5 + slack.width)
        focus.y = min(max(focus.y, 0.5 - slack.height), 0.5 + slack.height)
        return CGRect(
            x: bounds.midX - focus.x * size.width, y: bounds.midY - focus.y * size.height,
            width: size.width, height: size.height)
    }

    private var canPan: Bool { video.width > bounds.width + 0.5 || video.height > bounds.height + 0.5 }

    private func moveVideo(from start: CGPoint, by offset: CGSize) {
        guard video.width > 0 else { return }
        focus = CGPoint(x: start.x - offset.width / video.width, y: start.y - offset.height / video.height)
        needsLayout = true
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    private var toView: CGAffineTransform {
        guard let canvas = content?.canvas, video.width > 0 else { return .identity }
        return CGAffineTransform(translationX: video.minX, y: video.minY)
            .scaledBy(x: video.width / canvas.width, y: video.height / canvas.height)
    }

    private var showsControls: Bool {
        guard let content, captionLayout != nil, !content.isPlaying else { return false }
        return content.isSelected || hovered != nil || gesture != nil
    }

    /// Above the caption, or below it when there is no room above.
    private var handleCenter: CGPoint? {
        guard let layout = captionLayout else { return nil }
        let angle = atan2(layout.transform.b, layout.transform.a)
        let center = layout.center.applying(toView)
        let distance = layout.bounds.height / 2 * toView.d + 20
        let above = CGPoint(x: center.x - sin(angle) * distance, y: center.y + cos(angle) * distance)
        let below = CGPoint(x: 2 * center.x - above.x, y: 2 * center.y - above.y)
        return bounds.insetBy(dx: 10, dy: 10).contains(above) ? above : below
    }

    private func updateControls() {
        let isVisible = showsControls
        outline.isHidden = !isVisible
        handle.isHidden = !isVisible
        guides.path = guidePath()
        guard isVisible, let layout = captionLayout, let grip = handleCenter else { return }
        var transform = layout.transform.concatenating(toView)
        let path = CGMutablePath()
        path.addPath(CGPath(rect: layout.bounds, transform: &transform))
        let center = layout.center.applying(toView)
        let length = hypot(grip.x - center.x, grip.y - center.y)
        let edge = layout.bounds.height / 2 * toView.d / length
        path.move(to: CGPoint(x: center.x + (grip.x - center.x) * edge, y: center.y + (grip.y - center.y) * edge))
        path.addLine(to: grip)
        outline.path = path
        handle.path = CGPath(ellipseIn: CGRect(x: grip.x - 6, y: grip.y - 6, width: 12, height: 12), transform: nil)
    }

    private func guidePath() -> CGPath? {
        guard let gesture, gesture.hasMoved, gesture.part == .caption else { return nil }
        let placement = model.editedStyle.placement
        let path = CGMutablePath()
        if placement.horizontal == 0.5 {
            path.addLines(between: [CGPoint(x: video.midX, y: video.minY), CGPoint(x: video.midX, y: video.maxY)])
        }
        if placement.vertical == 0.5 {
            path.addLines(between: [CGPoint(x: video.minX, y: video.midY), CGPoint(x: video.maxX, y: video.midY)])
        }
        return path
    }

    // MARK: Mouse

    private func part(at point: CGPoint) -> Part? {
        guard let layout = captionLayout else { return nil }
        if showsControls, let grip = handleCenter, hypot(point.x - grip.x, point.y - grip.y) < 12 { return .handle }
        let local = point.applying(layout.transform.concatenating(toView).inverted())
        return layout.bounds.contains(local) ? .caption : nil
    }

    override func mouseMoved(with event: NSEvent) { hover(part(at: convert(event.locationInWindow, from: nil))) }

    override func mouseExited(with event: NSEvent) { hover(nil) }

    private func hover(_ next: Part?) {
        switch next {
        case .caption: NSCursor.openHand.set()
        case .handle: NSCursor.crosshair.set()
        case nil: NSCursor.arrow.set()
        }
        guard next != hovered else { return }
        hovered = next
        withoutAnimation(updateControls)
    }

    override func mouseDown(with event: NSEvent) {
        model.endEditing()
        let point = convert(event.locationInWindow, from: nil)
        guard let part = part(at: point), let caption = content?.caption, let layout = captionLayout,
            let canvas = content?.canvas
        else {
            pan = (point, focus, false)
            return
        }
        model.beginPlacement(caption.id)
        // Starts from where the caption is drawn, which can differ from its setting near the edges.
        gesture = Gesture(
            part: part, start: point,
            placement: Placement(
                horizontal: layout.center.x / canvas.width, vertical: layout.center.y / canvas.height,
                rotation: model.editedStyle.rotation),
            center: layout.center.applying(toView))
        if part == .caption { NSCursor.closedHand.set() }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let pan {
            let offset = CGSize(width: point.x - pan.start.x, height: point.y - pan.start.y)
            guard pan.hasMoved || hypot(offset.width, offset.height) >= 3 else { return }
            self.pan?.hasMoved = true
            if canPan {
                NSCursor.closedHand.set()
                moveVideo(from: pan.focus, by: offset)
            }
            return
        }
        guard var gesture, video.width > 0 else { return }
        if !gesture.hasMoved, hypot(point.x - gesture.start.x, point.y - gesture.start.y) < 3 { return }
        gesture.hasMoved = true
        self.gesture = gesture
        var placement = gesture.placement
        switch gesture.part {
        case .caption:
            placement.horizontal = snapped(
                placement.horizontal + (point.x - gesture.start.x) / video.width, length: video.width)
            placement.vertical = snapped(
                placement.vertical + (point.y - gesture.start.y) / video.height, length: video.height)
        case .handle:
            func angle(_ point: CGPoint) -> Double { atan2(point.y - gesture.center.y, point.x - gesture.center.x) }
            let turned = placement.rotation - (angle(point) - angle(gesture.start)) * 180 / .pi
            placement.rotation = Self.snapped(rotation: turned, coarse: event.modifierFlags.contains(.shift))
        }
        model.updatePlacement(placement)
        withoutAnimation(updateControls)
    }

    override func mouseUp(with event: NSEvent) {
        if pan?.hasMoved == false { model.togglePlayback() }
        (gesture, pan) = (nil, nil)
        hover(part(at: convert(event.locationInWindow, from: nil)))
        withoutAnimation(updateControls)
    }

    override func scrollWheel(with event: NSEvent) {
        guard canPan else { return super.scrollWheel(with: event) }
        moveVideo(from: focus, by: CGSize(width: event.scrollingDeltaX, height: -event.scrollingDeltaY))
    }

    /// The preview has fixed sizes, so a pinch moves between them step by step.
    override func magnify(with event: NSEvent) {
        if event.phase == .began { pinch = 0 }
        pinch += event.magnification
        guard abs(pinch) > 0.25 else { return }
        model.stepZoom(pinch > 0 ? 1 : -1)
        pinch = 0
    }

    private func snapped(_ position: Double, length: CGFloat) -> Double {
        abs(position - 0.5) * length < 6 ? 0.5 : min(max(position, 0), 1)
    }

    /// Whole degrees between -180 and 180. Catches at right angles, or at every 15° with Shift.
    static func snapped(rotation: Double, coarse: Bool) -> Double {
        let turn = rotation.remainder(dividingBy: 360)
        if coarse { return (turn / 15).rounded() * 15 }
        let right = (turn / 90).rounded() * 90
        return abs(turn - right) < 4 ? right : turn.rounded()
    }
}
