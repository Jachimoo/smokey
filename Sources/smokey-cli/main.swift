import AVFoundation
import Foundation
import SmokeyCore

setvbuf(stdout, nil, _IOLBF, 0)
let args = Array(CommandLine.arguments.dropFirst())

let usage = """
    użycie:
      smokey-cli transcribe <film> <transkrypcja.json> [auto]
      smokey-cli export <film> <transkrypcja.json> <wynik.mp4> [preset] [styl pierwszego napisu]
      smokey-cli verify <film> <transkrypcja.json> <wynik.mp4> [preset] [styl pierwszego napisu]
      smokey-cli sample <landscape|portrait|hdr|silent> <wynik.mp4> [mowa.aiff]
      smokey-cli style <preset> <landscape|portrait> <wynik.png>
      smokey-cli patches <hdr.mp4> <wynik.mp4>
    """

func file(_ index: Int) -> URL { URL(filePath: args[index]) }

func preset(_ index: Int) -> SubtitleStyle {
    guard args.count > index, let match = StylePreset.all.first(where: { $0.name == args[index] }) else { return .default }
    return match.style
}

func captions(_ transcriptURL: URL, video: URL, style: SubtitleStyle) async throws -> [Caption] {
    let transcript = try JSONDecoder().decode(Transcript.self, from: Data(contentsOf: transcriptURL))
    let size = try await VideoInfo.load(video).displaySize
    var captions = Segmenter.segment(transcript.words) {
        CaptionLayout(words: $0, style: style, canvas: size).lineCount
    }
    if args.count > 5, !captions.isEmpty { captions[0].style = preset(5) }
    return captions
}

do {
    switch args.first {
    case "transcribe" where args.count >= 3:
        let started = Date()
        let transcript = try await Transcriber().transcribe(
            url: file(1), language: args.count > 3 && args[3] == "auto" ? nil : "pl"
        ) { print("etap: \($0)") }
        try JSONEncoder().encode(transcript).write(to: file(2))
        print("język: \(transcript.language), słów: \(transcript.words.count), \(Int(Date().timeIntervalSince(started))) s")
        print(transcript.words.map(\.text).joined(separator: " "))
    case "export" where args.count >= 4:
        let style = preset(4)
        let items = try await captions(file(2), video: file(1), style: style)
        let started = Date()
        try await Exporter.export(video: file(1), captions: items, style: style, to: file(3)) { _ in }
        try SRT.write(items, to: file(3).deletingPathExtension().appendingPathExtension("srt"))
        print("wyeksportowano \(items.count) napisów w \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
    case "verify" where args.count >= 4:
        let style = preset(4)
        let items = try await captions(file(2), video: file(1), style: style)
        let ok = try await FrameCheck.verify(
            source: file(1), output: file(3), captions: items, style: style, prefix: file(3).deletingPathExtension())
        print(ok ? "WYNIK: OK" : "WYNIK: BŁĄD")
        exit(ok ? 0 : 1)
    case "sample" where args.count >= 3:
        guard let kind = SampleKind(rawValue: args[1]) else { fallthrough }
        let audio = args.count > 3 ? file(3) : nil
        var seconds = 3.0
        if let audio { seconds = try await AVURLAsset(url: audio).load(.duration).seconds }
        try await SampleVideo.write(kind: kind, audio: audio, to: file(2), seconds: seconds)
    case "patches" where args.count >= 3:
        let source = Bitmap(try await FrameCheck.image(file(1), at: 0.1))
        let result = Bitmap(try await FrameCheck.image(file(2), at: 0.1))
        let width = source.width / SampleVideo.hdrPatches.count
        for (index, patch) in SampleVideo.hdrPatches.enumerated() {
            let (x, y) = (index * width + width / 2, source.height / 3)
            print("\(patch.name): źródło w SDR \(source.rgb(x, y)) → eksport \(result.rgb(x, y))")
        }
    case "style" where args.count >= 4:
        let canvas = args[2] == "portrait" ? CGSize(width: 1080, height: 1920) : CGSize(width: 1920, height: 1080)
        try FrameCheck.save(FrameCheck.sample(style: preset(1), canvas: canvas), file(3))
    default:
        print(usage)
        exit(64)
    }
} catch {
    FileHandle.standardError.write(Data("błąd: \(error.localizedDescription)\n".utf8))
    exit(1)
}
