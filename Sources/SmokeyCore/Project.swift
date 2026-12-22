import Foundation

public struct Project: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version = Project.currentVersion
    public var videoPath: String
    public var videoRelativePath: String?
    public var language: String?
    public var segmentation: SegmentationOptions
    public var style: SubtitleStyle
    public var captions: [Caption]

    public init(
        video: URL, language: String?, segmentation: SegmentationOptions, style: SubtitleStyle, captions: [Caption]
    ) {
        videoPath = video.path(percentEncoded: false)
        self.language = language
        self.segmentation = segmentation
        self.style = style
        self.captions = captions
    }

    public func save(to url: URL) throws {
        var copy = self
        let folder = url.deletingLastPathComponent().standardizedFileURL.path(percentEncoded: false)
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        let video = URL(filePath: videoPath).standardizedFileURL.path(percentEncoded: false)
        copy.videoRelativePath = video.hasPrefix(prefix) ? String(video.dropFirst(prefix.count)) : nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(copy).write(to: url, options: .atomic)
    }

    public static func load(from url: URL) throws -> Project {
        struct Header: Decodable { var version: Int }
        let data = try Data(contentsOf: url)
        let version = try JSONDecoder().decode(Header.self, from: data).version
        guard version <= currentVersion else { throw SmokeyError.unsupportedProject(version) }
        return try JSONDecoder().decode(Project.self, from: data)
    }

    /// The relative path wins, so a folder with both the video and the project can be moved as a whole.
    public func locateVideo(projectURL: URL) -> URL? {
        let folder = projectURL.deletingLastPathComponent()
        let candidates = [
            videoRelativePath.map { folder.appending(path: $0) },
            URL(filePath: videoPath),
            folder.appending(path: URL(filePath: videoPath).lastPathComponent),
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }
}
