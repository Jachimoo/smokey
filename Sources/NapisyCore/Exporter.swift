import AVFoundation
import QuartzCore

public enum Exporter {
    public static func export(
        video url: URL, captions: [Caption], style: SubtitleStyle, to destination: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard url.resolvingSymlinksInPath().standardizedFileURL != destination.resolvingSymlinksInPath().standardizedFileURL
        else { throw NapisyError.sameFile }

        let info = try await VideoInfo.load(url)
        let asset = AVURLAsset(url: url)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw NapisyError.noVideoTrack
        }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        let audioFormat = try await audioTrack?.load(.formatDescriptions).first

        let size = info.displaySize
        let composition = info.composition(track: videoTrack)
        let frame = CGRect(origin: .zero, size: size)
        let parent = CALayer()
        let videoLayer = CALayer()
        parent.frame = frame
        videoLayer.frame = frame
        parent.addSublayer(videoLayer)
        parent.addSublayer(CaptionLayers.timeline(captions: captions, style: style, canvas: size))
        composition.animationTool = AVVideoCompositionCoreAnimationTool(
            postProcessingAsVideoLayer: videoLayer, in: parent)
        CATransaction.flush()

        let temporary = FileManager.default.temporaryDirectory.appending(path: "napisy-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }

        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [videoTrack],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        videoOutput.videoComposition = composition
        videoOutput.alwaysCopiesSampleData = false
        reader.add(videoOutput)

        let writer = try AVAssetWriter(outputURL: temporary, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings(info))
        videoInput.expectsMediaDataInRealTime = false
        videoInput.mediaTimeScale = try await videoTrack.load(.naturalTimeScale)
        writer.add(videoInput)
        var pipes = [Pipe(output: videoOutput, input: videoInput, label: "video")]

        if let audioTrack {
            let pipe = audioPipe(track: audioTrack, format: audioFormat, writer: writer)
            guard reader.canAdd(pipe.output), writer.canAdd(pipe.input) else {
                throw NapisyError.exportFailed("nieobsługiwany format dźwięku")
            }
            reader.add(pipe.output)
            writer.add(pipe.input)
            pipes.append(pipe)
        }

        guard writer.startWriting() else { throw failure(writer.error) }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw failure(reader.error)
        }
        writer.startSession(atSourceTime: .zero)

        let duration = info.duration.seconds
        let job = Job(reader: reader, writer: writer)
        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                for (index, pipe) in pipes.enumerated() {
                    group.addTask {
                        await pipe.run(job: job) { time in
                            if index == 0, duration > 0 { onProgress(min(1, max(0, time / duration))) }
                        }
                    }
                }
            }
        } onCancel: {
            job.cancel()
        }

        if job.isCancelled || Task.isCancelled {
            reader.cancelReading()
            writer.cancelWriting()
            throw CancellationError()
        }
        if reader.status == .failed || writer.status == .failed {
            reader.cancelReading()
            let error = reader.error ?? writer.error
            if writer.status == .writing { writer.cancelWriting() }
            throw failure(error)
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw failure(writer.error) }

        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        onProgress(1)
    }

    private static func failure(_ error: Error?) -> NapisyError {
        .exportFailed(error?.localizedDescription ?? "nieznany błąd")
    }

    private static func videoSettings(_ info: VideoInfo) -> [String: Any] {
        let size = info.displaySize
        let fps = Double(info.frameRate > 0 ? info.frameRate : 30)
        let hevc = info.isHEVC || max(size.width, size.height) > 4096
        let floor = Double(size.width * size.height) * fps * (hevc ? 0.08 : 0.12)
        return [
            AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(max(Double(info.dataRate) * 1.2, floor, 1_000_000)),
                AVVideoExpectedSourceFrameRateKey: Int(fps.rounded(.up)),
            ],
        ]
    }

    private static func audioPipe(
        track: AVAssetTrack, format: CMFormatDescription?, writer: AVAssetWriter
    ) -> Pipe {
        if let format, CMFormatDescriptionGetMediaSubType(format) == kAudioFormatMPEG4AAC {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
            if writer.canAdd(input) {
                return Pipe(
                    output: AVAssetReaderTrackOutput(track: track, outputSettings: nil), input: input, label: "audio")
            }
        }
        let description = format.flatMap(CMAudioFormatDescriptionGetStreamBasicDescription)?.pointee
        let rate = min(48_000, max(44_100, description?.mSampleRate ?? 48_000))
        let channels = min(2, max(1, Int(description?.mChannelsPerFrame ?? 2)))
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
        let input = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: 128_000 * channels,
            ])
        return Pipe(output: output, input: input, label: "audio")
    }
}

private final class Job: @unchecked Sendable {
    let reader: AVAssetReader
    let writer: AVAssetWriter
    private let lock = NSLock()
    private var cancelled = false

    init(reader: AVAssetReader, writer: AVAssetWriter) {
        self.reader = reader
        self.writer = writer
    }

    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

private final class Pipe: @unchecked Sendable {
    let output: AVAssetReaderOutput
    let input: AVAssetWriterInput
    private let queue: DispatchQueue
    private var finished = false

    init(output: AVAssetReaderOutput, input: AVAssetWriterInput, label: String) {
        self.output = output
        self.input = input
        queue = DispatchQueue(label: "napisy.export.\(label)", qos: .userInitiated)
    }

    func run(job: Job, onSample: @escaping @Sendable (Double) -> Void) async {
        await withCheckedContinuation { continuation in
            input.requestMediaDataWhenReady(on: queue) { [self] in
                while !finished, input.isReadyForMoreMediaData {
                    guard !job.isCancelled, let buffer = output.copyNextSampleBuffer() else {
                        finish(continuation)
                        return
                    }
                    onSample(CMSampleBufferGetPresentationTimeStamp(buffer).seconds)
                    if !input.append(buffer) {
                        finish(continuation)
                        return
                    }
                }
            }
            // Gdy zapis się nie powiedzie, isReadyForMoreMediaData może już nigdy nie wrócić na true.
            watch(job: job, continuation: continuation)
        }
    }

    private func watch(job: Job, continuation: CheckedContinuation<Void, Never>) {
        queue.asyncAfter(deadline: .now() + 0.25) { [self] in
            guard !finished else { return }
            if job.isCancelled || job.reader.status == .failed || job.writer.status == .failed {
                finish(continuation)
            } else {
                watch(job: job, continuation: continuation)
            }
        }
    }

    private func finish(_ continuation: CheckedContinuation<Void, Never>) {
        guard !finished else { return }
        finished = true
        input.markAsFinished()
        continuation.resume()
    }
}
