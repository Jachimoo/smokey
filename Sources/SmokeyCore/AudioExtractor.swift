import AVFoundation

public enum AudioExtractor {
    static let sampleRate = 16_000.0

    /// Dekoduje dźwięk do mono 16 kHz z zachowaniem przesunięcia ścieżki względem początku filmu.
    public static func samples(from url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let track: AVAssetTrack?
        do {
            track = try await asset.loadTracks(withMediaType: .audio).first
        } catch {
            throw SmokeyError.unreadableFile(url.lastPathComponent)
        }
        guard let track else { throw SmokeyError.noAudioTrack }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? SmokeyError.unreadableFile(url.lastPathComponent)
        }

        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let position = Int((CMSampleBufferGetPresentationTimeStamp(buffer).seconds * sampleRate).rounded())
            if position > samples.count {
                samples.append(contentsOf: repeatElement(0, count: position - samples.count))
            }
            let bytes = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: bytes / MemoryLayout<Float>.size)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: &chunk)
            samples.append(contentsOf: chunk)
        }
        if reader.status == .failed {
            throw reader.error ?? SmokeyError.unreadableFile(url.lastPathComponent)
        }
        guard !samples.isEmpty else { throw SmokeyError.noAudioTrack }
        return samples
    }
}
