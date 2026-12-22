import Foundation

public enum NapisyError: LocalizedError, Equatable {
    case noAudioTrack
    case noVideoTrack
    case noSpeech
    case unreadableFile(String)
    case modelDownload(String)
    case exportFailed(String)
    case sameFile
    case unsupportedProject(Int)

    public var errorDescription: String? {
        switch self {
        case .noAudioTrack:
            return "Ten film nie ma ścieżki audio, więc nie ma czego transkrybować."
        case .noVideoTrack:
            return "Ten plik nie zawiera ścieżki wideo."
        case .noSpeech:
            return "Nie wykryto mowy w tym filmie."
        case .unreadableFile(let name):
            return "Nie można odczytać pliku „\(name)”. Obsługiwane są filmy MP4 i MOV."
        case .modelDownload(let reason):
            return "Nie udało się pobrać modelu mowy. Sprawdź połączenie z internetem i spróbuj ponownie. (\(reason))"
        case .exportFailed(let reason):
            return "Eksport nie powiódł się: \(reason)"
        case .sameFile:
            return "Wybierz inną nazwę: eksport nie może nadpisać filmu źródłowego."
        case .unsupportedProject(let version):
            return "Projekt zapisano w nowszej wersji aplikacji (format \(version))."
        }
    }
}
