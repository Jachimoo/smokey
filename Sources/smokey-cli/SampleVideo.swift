import AVFoundation
import VideoToolbox
import CoreText
import SmokeyCore

enum SampleKind: String {
    case landscape, portrait, hdr, silent
}

/// Syntetyczne filmy testowe. `portrait` zapisuje leżące klatki z obrotem 90° jak iPhone.
enum SampleVideo {
    static func write(kind: SampleKind, audio: URL?, to url: URL, seconds: Double) async throws {
        try? FileManager.default.removeItem(at: url)
        let hdr = kind == .hdr
        let coded = CGSize(width: 1920, height: 1080)
        let writer = try AVAssetWriter(outputURL: url, fileType: url.pathExtension.lowercased() == "mov" ? .mov : .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: hdr ? AVVideoCodecType.hevc : .h264,
                AVVideoWidthKey: coded.width, AVVideoHeightKey: coded.height,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: hdr ? AVVideoColorPrimaries_ITU_R_2020 : AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: hdr
                        ? AVVideoTransferFunction_ITU_R_2100_HLG : AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
                AVVideoCompressionPropertiesKey: hdr
                    ? [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String]
                    : [AVVideoAverageBitRateKey: 6_000_000],
            ])
        if kind == .portrait {
            input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: coded.height, ty: 0)
        }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: hdr
                    ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: coded.width, kCVPixelBufferHeightKey as String: coded.height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ])
        writer.add(input)

        var audioPair: (AVAssetReader, AVAssetReaderTrackOutput, AVAssetWriterInput)?
        if let audio, kind != .silent {
            let asset = AVURLAsset(url: audio)
            let track = try await asset.loadTracks(withMediaType: .audio)[0]
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(
                track: track,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
                    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
                ])
            reader.add(output)
            let audioInput = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 128_000,
                ])
            writer.add(audioInput)
            reader.startReading()
            audioPair = (reader, output, audioInput)
        }

        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let frames = Int(seconds * 30000 / 1001)
        let still = try makeFrame(kind: kind, size: coded, pool: adaptor.pixelBufferPool!)
        var frame = 0
        var audioDone = audioPair == nil
        while frame < frames || !audioDone {
            if frame < frames, input.isReadyForMoreMediaData {
                adaptor.append(still, withPresentationTime: CMTime(value: CMTimeValue(frame * 1001), timescale: 30000))
                frame += 1
                if frame == frames { input.markAsFinished() }
            } else if let (_, output, audioInput) = audioPair, !audioDone, audioInput.isReadyForMoreMediaData {
                if let buffer = output.copyNextSampleBuffer() {
                    audioInput.append(buffer)
                } else {
                    audioInput.markAsFinished()
                    audioDone = true
                }
            } else {
                try await Task.sleep(for: .milliseconds(1))
            }
        }
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }

    static let hdrPatches: [(name: String, rgb: [Float])] = [
        ("szary 18%", [0.38, 0.38, 0.38]), ("biel 75%", [0.75, 0.75, 0.75]), ("szczyt", [1, 1, 1]),
        ("czerwony", [0.70, 0.25, 0.20]), ("zielony", [0.35, 0.65, 0.25]), ("niebieski", [0.20, 0.30, 0.70]),
    ]

    private static func makeFrame(kind: SampleKind, size: CGSize, pool: CVPixelBufferPool) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer else { throw SmokeyError.exportFailed("brak bufora") }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!
        let stride = CVPixelBufferGetBytesPerRow(buffer)

        if kind == .hdr {
            CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
            CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
            CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
            fillHLGPatches(buffer)
            return buffer
        }

        let context = CGContext(
            data: base, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: stride,
            space: CGColorSpace(name: CGColorSpace.itur_709)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        var canvas = size
        if kind == .portrait {
            canvas = CGSize(width: size.height, height: size.width)
            context.translateBy(x: size.width, y: 0)
            context.rotate(by: .pi / 2)
        }
        let gradient = CGGradient(
            colorsSpace: nil,
            colors: [CGColor(red: 0.16, green: 0.32, blue: 0.42, alpha: 1), CGColor(red: 0.55, green: 0.62, blue: 0.5, alpha: 1)] as CFArray,
            locations: nil)!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: canvas.height), options: [])
        context.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 40, y: canvas.height - 160, width: 120, height: 120))
        let label = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: "GÓRA ↑",
                attributes: [
                    kCTFontAttributeName as NSAttributedString.Key: CTFontCreateWithName("Helvetica-Bold" as CFString, 90, nil),
                    kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 1, alpha: 1),
                ]))
        context.textPosition = CGPoint(x: 200, y: canvas.height - 130)
        CTLineDraw(label, context)
        return buffer
    }

    /// Sygnał HLG zapisany wprost jako 10-bitowe YCbCr BT.2020, bez konwersji po drodze.
    private static func fillHLGPatches(_ buffer: CVPixelBuffer) {
        let codes = hdrPatches.map { patch -> (y: UInt16, cb: UInt16, cr: UInt16) in
            let (r, g, b) = (patch.rgb[0], patch.rgb[1], patch.rgb[2])
            let y = 0.2627 * r + 0.6780 * g + 0.0593 * b
            let code = { (value: Float) in UInt16(value.rounded()) << 6 }
            return (code(64 + 876 * y), code(512 + 896 * (b - y) / 1.8814), code(512 + 896 * (r - y) / 1.4746))
        }
        for plane in 0..<2 {
            let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!
            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
            let columns = CVPixelBufferGetWidthOfPlane(buffer, plane)
            for y in 0..<CVPixelBufferGetHeightOfPlane(buffer, plane) {
                let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt16.self)
                for x in 0..<columns {
                    let code = codes[min(x * codes.count / columns, codes.count - 1)]
                    if plane == 0 {
                        row[x] = code.y
                    } else {
                        row[2 * x] = code.cb
                        row[2 * x + 1] = code.cr
                    }
                }
            }
        }
    }
}
