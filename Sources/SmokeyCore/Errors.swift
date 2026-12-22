import Foundation

public enum SmokeyError: LocalizedError, Equatable {
    case noAudioTrack
    case noVideoTrack
    case noSpeech
    case unreadableFile(String)
    case modelDownload(String)
    case modelLoad(String)
    case exportFailed(String)
    case sameFile
    case unsupportedProject(Int)

    public var errorDescription: String? {
        switch self {
        case .noAudioTrack:
            return String(localized: "This video has no audio track, so there is nothing to transcribe.")
        case .noVideoTrack:
            return String(localized: "This file has no video track.")
        case .noSpeech:
            return String(localized: "No speech was found in this video.")
        case .unreadableFile(let name):
            return String(localized: "Could not read “\(name)”. MP4 and MOV videos are supported.")
        case .modelDownload(let reason):
            return String(localized: "Could not download the speech model. Check your internet connection and try again. (\(reason))")
        case .modelLoad(let reason):
            return String(localized: "Could not load the speech model. Try again and any missing files will be downloaded. (\(reason))")
        case .exportFailed(let reason):
            return String(localized: "Export failed: \(reason)")
        case .sameFile:
            return String(localized: "Choose another name. The export cannot overwrite the original video.")
        case .unsupportedProject(let version):
            return String(localized: "This project was saved by a newer version of smokey (format \(version)).")
        }
    }
}
