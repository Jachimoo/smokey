import AVFoundation
@preconcurrency import WhisperKit

public struct Transcript: Codable, Sendable {
    public var language: String
    public var words: [CaptionWord]

    public init(language: String, words: [CaptionWord]) {
        self.language = language
        self.words = words
    }
}

public enum TranscriptionStage: Sendable, Equatable {
    case downloadingModel(Double)
    case loadingModel
    case extractingAudio
    case detectingLanguage
    case transcribing(Double)
}

/// WhisperKit is not declared Sendable; the Transcriber actor serializes access to it.
private struct KitBox: @unchecked Sendable {
    let kit: WhisperKit
}

public actor Transcriber {
    public typealias StageHandler = @Sendable (TranscriptionStage) -> Void

    static let repo = "argmaxinc/whisperkit-coreml"
    static let variant = "large-v3-v20240930_turbo"
    static let approximateModelBytes = 1_638_500_000.0

    private var kit: WhisperKit?
    private var loading: Task<KitBox, Error>?
    private let baseFolder: URL

    public static var defaultModelFolder: URL {
        URL.applicationSupportDirectory.appending(path: "smokey/Models", directoryHint: .isDirectory)
    }

    public init(modelFolder: URL = Transcriber.defaultModelFolder) {
        baseFolder = modelFolder
    }

    private var repoFolder: URL { baseFolder.appending(path: "models/\(Self.repo)") }
    private var installedMarker: URL { baseFolder.appending(path: "\(Self.variant).installed") }

    public func transcribe(
        url: URL, language: String?, onStage: @escaping StageHandler
    ) async throws -> Transcript {
        onStage(.extractingAudio)
        let samples = try await AudioExtractor.samples(from: url)

        let kit = try await loadKit(onStage: onStage)
        try Task.checkCancellation()

        var resolvedLanguage = language
        if resolvedLanguage == nil {
            onStage(.detectingLanguage)
            let head = Array(samples.prefix(30 * WhisperKit.sampleRate))
            resolvedLanguage = try await kit.detectLangauge(audioArray: head).language
        }

        onStage(.transcribing(0))
        let options = DecodingOptions(
            task: .transcribe, language: resolvedLanguage, skipSpecialTokens: true, wordTimestamps: true)
        let box = KitBox(kit: kit)
        let poll = Task {
            while !Task.isCancelled {
                onStage(.transcribing(min(1, max(0, box.kit.progress.fractionCompleted))))
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { poll.cancel() }

        let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        try Task.checkCancellation()

        let timings = results.flatMap(\.segments).flatMap { $0.words ?? [] }
        let duration = Double(samples.count) / Double(WhisperKit.sampleRate)
        let words = Self.assemble(
            timings.map { ($0.word, Double($0.start), Double($0.end)) }, duration: duration)
        guard !words.isEmpty else { throw SmokeyError.noSpeech }
        return Transcript(language: resolvedLanguage ?? results.first?.language ?? "en", words: words)
    }

    /// Whisper marks the start of a word with a space; a piece without one belongs to the previous word.
    static func assemble(_ raw: [(text: String, start: Double, end: Double)], duration: Double) -> [CaptionWord] {
        var words: [CaptionWord] = []
        for item in raw {
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let isPunctuation = !text.contains { $0.isLetter || $0.isNumber }
            let continues = item.text.first?.isWhitespace == false
            if var last = words.last, continues || (isPunctuation && text != "-" && text != "–") {
                last.text += text
                last.end = max(last.end, min(item.end, duration))
                words[words.count - 1] = last
            } else {
                let start = min(max(item.start, words.last?.start ?? 0), duration)
                words.append(CaptionWord(text, start: start, end: max(start, min(item.end, duration))))
            }
        }
        return words
    }

    /// Loading a model cannot be interrupted, so after a cancel it finishes in the background and serves the next attempt.
    private func loadKit(onStage: @escaping StageHandler) async throws -> WhisperKit {
        if let kit { return kit }
        let folder = try await ensureModel(onStage: onStage)
        try Task.checkCancellation()
        onStage(.loadingModel)
        let task = loading ?? Task { [baseFolder] in
            KitBox(
                kit: try await WhisperKit(
                    WhisperKitConfig(
                        modelFolder: folder.path, tokenizerFolder: baseFolder,
                        verbose: false, logLevel: .none, load: true, download: false)))
        }
        loading = task
        defer { loading = nil }
        do {
            let kit = try await task.value.kit
            self.kit = kit
            return kit
        } catch {
            // Without the marker, the next attempt verifies and completes the model files.
            try? FileManager.default.removeItem(at: installedMarker)
            throw SmokeyError.modelLoad(error.localizedDescription)
        }
    }

    private func ensureModel(onStage: @escaping StageHandler) async throws -> URL {
        let local = repoFolder.appending(path: "openai_whisper-\(Self.variant)")
        if FileManager.default.fileExists(atPath: installedMarker.path),
            FileManager.default.fileExists(atPath: local.appending(path: "AudioEncoder.mlmodelc").path) {
            return local
        }
        try FileManager.default.createDirectory(at: baseFolder, withIntermediateDirectories: true)

        onStage(.downloadingModel(0))
        let root = repoFolder
        let poll = Task {
            while !Task.isCancelled {
                onStage(.downloadingModel(min(0.99, Self.size(of: root) / Self.approximateModelBytes)))
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        defer { poll.cancel() }

        do {
            let folder = try await WhisperKit.download(
                variant: Self.variant, downloadBase: baseFolder, from: Self.repo)
            try Task.checkCancellation()
            try Data().write(to: installedMarker)
            return folder
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw SmokeyError.modelDownload(error.localizedDescription)
        }
    }

    private static func size(of folder: URL) -> Double {
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        else { return 0 }
        return files.compactMap { ($0 as? URL)?.resourceSize }.reduce(0, +)
    }
}

private extension URL {
    var resourceSize: Double? {
        (try? resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Double.init)
    }
}
