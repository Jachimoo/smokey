import AVFoundation
import CoreImage
import QuartzCore

/// Draws the same layers on the frames that the preview shows.
/// AVVideoCompositionCoreAnimationTool is not an option: it returns all-white frames for HDR sources.
final class CaptionBurner: @unchecked Sendable {
    private struct Key: Equatable {
        var caption: Caption.ID
        var word: Int?
    }

    private let captions: [Caption]
    private let style: SubtitleStyle
    private let canvas: CGSize
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    // No color management: the frame and the caption are already BT.709, and blending matches Core Animation.
    private let context = CIContext(options: [
        .workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false,
    ])
    private var cached: (key: Key, image: CIImage)?

    init(captions: [Caption], style: SubtitleStyle, canvas: CGSize, input: AVAssetWriterInput) {
        self.captions = captions
        self.style = style
        self.canvas = canvas
        adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: canvas.width,
                kCVPixelBufferHeightKey as String: canvas.height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ])
    }

    func append(_ sample: CMSampleBuffer) -> Bool {
        guard let frame = CMSampleBufferGetImageBuffer(sample) else { return true }
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        guard let overlay = overlay(at: time.seconds, frame: frame) else { return adaptor.append(frame, withPresentationTime: time) }

        var output: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool,
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == kCVReturnSuccess, let output
        else { return false }
        CVBufferPropagateAttachments(frame, output)
        context.render(overlay.composited(over: CIImage(cvPixelBuffer: frame)), to: output)
        return adaptor.append(output, withPresentationTime: time)
    }

    private func overlay(at time: Double, frame: CVPixelBuffer) -> CIImage? {
        guard let index = captions.index(at: time), !captions[index].words.isEmpty else { return nil }
        let caption = captions[index]
        let key = Key(caption: caption.id, word: caption.activeWordIndex(at: time))
        if let cached, cached.key == key { return cached.image }
        // The frame's color space has the curve macOS uses to display video; CGColorSpace.itur_709 has a different one.
        let space = CVBufferCopyAttachments(frame, .shouldPropagate)
            .flatMap { CVImageBufferCreateColorSpaceFromAttachments($0)?.takeRetainedValue() }
            ?? CGColorSpace(name: CGColorSpace.itur_709)!
        guard let image = Self.render(caption, activeWord: key.word, style: style, canvas: canvas, space: space)
        else { return nil }
        cached = (key, image)
        return image
    }

    private static func render(
        _ caption: Caption, activeWord: Int?, style: SubtitleStyle, canvas: CGSize, space: CGColorSpace
    ) -> CIImage? {
        let style = caption.style ?? style
        let layout = CaptionLayout(words: caption.words, style: style, canvas: canvas)
        let reach = CGFloat(style.outlineWidth + style.fontSize) * layout.scale
        let region = layout.bounds.insetBy(dx: -reach, dy: -reach)
            .intersection(CGRect(origin: .zero, size: canvas)).integral
        guard !region.isEmpty,
            let bitmap = CGContext(
                data: nil, width: Int(region.width), height: Int(region.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        bitmap.translateBy(x: -region.minX, y: -region.minY)
        CaptionLayers.layer(for: caption, style: style, canvas: canvas, activeWord: activeWord).render(in: bitmap)
        guard let image = bitmap.makeImage() else { return nil }
        return CIImage(cgImage: image, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(translationX: region.minX, y: region.minY))
    }
}
