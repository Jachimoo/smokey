import AVFoundation

public struct VideoInfo: Sendable {
    public let url: URL
    public let duration: CMTime
    public let naturalSize: CGSize
    public let preferredTransform: CGAffineTransform
    public let frameRate: Float
    public let dataRate: Float
    public let isHDR: Bool
    public let isHEVC: Bool
    public let hasAudio: Bool

    /// Rozmiar po obrocie z preferredTransform, wyrównany do parzystych pikseli wymaganych przez kodek.
    public var displaySize: CGSize {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        return CGSize(width: Self.even(rect.width), height: Self.even(rect.height))
    }

    /// Transformacja, po której obrócony kadr zaczyna się w punkcie (0, 0).
    public var renderTransform: CGAffineTransform {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        return preferredTransform.concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }

    private static func even(_ value: CGFloat) -> CGFloat { max(2, (value.rounded() / 2).rounded(.down) * 2) }

    public static func load(_ url: URL) async throws -> VideoInfo {
        let asset = AVURLAsset(url: url)
        let videoTracks: [AVAssetTrack]
        let duration: CMTime
        let hasAudio: Bool
        do {
            videoTracks = try await asset.loadTracks(withMediaType: .video)
            hasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
            duration = try await asset.load(.duration)
        } catch {
            throw NapisyError.unreadableFile(url.lastPathComponent)
        }
        guard let track = videoTracks.first else { throw NapisyError.noVideoTrack }
        let (size, transform, rate, dataRate, formats) = try await track.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate, .formatDescriptions)
        let transfer = formats.first.flatMap {
            CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_TransferFunction)
        } as? String
        let hdr = [
            kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String,
            kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String,
        ]
        let codec = formats.first.map(CMFormatDescriptionGetMediaSubType)
        return VideoInfo(
            url: url, duration: duration, naturalSize: size, preferredTransform: transform,
            frameRate: rate, dataRate: dataRate, isHDR: transfer.map(hdr.contains) ?? false,
            isHEVC: codec == kCMVideoCodecType_HEVC || codec == kCMVideoCodecType_DolbyVisionHEVC,
            hasAudio: hasAudio)
    }

    /// Wspólna kompozycja dla podglądu i eksportu: obrót kadru i konwersja kolorów do SDR BT.709.
    public func composition(track: AVAssetTrack) -> AVMutableVideoComposition {
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(renderTransform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]

        let composition = AVMutableVideoComposition()
        composition.instructions = [instruction]
        composition.renderSize = displaySize
        composition.frameDuration = CMTime(
            value: 1000, timescale: CMTimeScale(((frameRate > 0 ? frameRate : 30) * 1000).rounded()))
        composition.sourceTrackIDForFrameTiming = track.trackID
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return composition
    }
}
