import AVFoundation
import NapisyCore
import SwiftUI

struct PreviewView: NSViewRepresentable {
    @Environment(AppModel.self) private var model

    func makeNSView(context: Context) -> PreviewNSView { PreviewNSView(player: model.player) }

    func updateNSView(_ view: PreviewNSView, context: Context) {
        let caption = model.captions.first { $0.id == model.activeCaptionID }
        let word = caption?.activeWordIndex(at: model.clock.time)
        view.show(caption, activeWord: word, style: model.style, canvas: model.canvas)
    }
}

final class PreviewNSView: NSView {
    private struct Content: Equatable {
        var caption: Caption?
        var word: Int?
        var style: SubtitleStyle
        var canvas: CGSize
    }

    private let playerLayer: AVPlayerLayer
    private let overlay = CALayer()
    private var content: Content?

    init(player: AVPlayer) {
        playerLayer = AVPlayerLayer(player: player)
        super.init(frame: .zero)
        let root = CALayer()
        root.backgroundColor = NSColor.black.cgColor
        root.masksToBounds = true
        layer = root
        wantsLayer = true
        playerLayer.videoGravity = .resizeAspect
        overlay.anchorPoint = .zero
        root.addSublayer(playerLayer)
        root.addSublayer(overlay)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) nie jest używany") }

    func show(_ caption: Caption?, activeWord: Int?, style: SubtitleStyle, canvas: CGSize) {
        let next = Content(caption: caption, word: activeWord, style: style, canvas: canvas)
        guard next != content else { return }
        let resized = canvas != content?.canvas
        content = next
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay.sublayers = caption.map {
            [CaptionLayers.layer(for: $0, style: style, canvas: canvas, timing: .still(activeWord: activeWord))]
        }
        CATransaction.commit()
        if resized { needsLayout = true }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        if let canvas = content?.canvas, bounds.width > 0, bounds.height > 0 {
            let rect = AVMakeRect(aspectRatio: canvas, insideRect: bounds)
            overlay.bounds = CGRect(origin: .zero, size: canvas)
            overlay.position = rect.origin
            overlay.setAffineTransform(CGAffineTransform(scaleX: rect.width / canvas.width, y: rect.height / canvas.height))
        }
        CATransaction.commit()
    }
}
