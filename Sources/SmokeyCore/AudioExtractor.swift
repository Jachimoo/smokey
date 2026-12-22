import AVFoundation

public enum AudioExtractor {
    static let sampleRate = 16_000.0

    /// Dekoduje dźwięk do mono 16 kHz z zachowaniem przesunięcia ścieżki względem początku filmu.
    public static func samples(from url: URL) async throws -> [Float] {
        var samples: [Float] = []
        try await read(url) { position, chunk in
            if position > samples.count {
                samples.append(contentsOf: repeatElement(0, count: position - samples.count))
            }
            samples.append(contentsOf: chunk)
        }
        guard !samples.isEmpty else { throw SmokeyError.noAudioTrack }
        return samples
    }

    /// Głośność w równych odcinkach czasu, znormalizowana do 0–1, do rysowania przebiegu dźwięku.
    public static func peaks(from url: URL, perSecond: Int) async throws -> [Float] {
        let window = Int(sampleRate) / perSecond
        var peaks: [Float] = []
        var written = 0
        try await read(url) { position, chunk in
            written = max(written, position)
            for value in chunk {
                let slot = written / window
                if slot >= peaks.count {
                    peaks.append(contentsOf: repeatElement(0, count: slot - peaks.count + 1))
                }
                peaks[slot] = max(peaks[slot], abs(value))
                written += 1
            }
        }
        let top = max(peaks.max() ?? 0, 0.01)
        return peaks.map { $0 / top }
    }

    private static func read(_ url: URL, onChunk: (_ position: Int, _ samples: [Float]) -> Void) async throws {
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

        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let position = Int((CMSampleBufferGetPresentationTimeStamp(buffer).seconds * sampleRate).rounded())
            let bytes = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: bytes / MemoryLayout<Float>.size)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: &chunk)
            onChunk(position, chunk)
        }
        if reader.status == .failed {
            throw reader.error ?? SmokeyError.unreadableFile(url.lastPathComponent)
        }
    }
}
