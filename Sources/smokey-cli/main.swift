import AVFoundation
import Foundation
import SmokeyCore

setvbuf(stdout, nil, _IOLBF, 0)
let args = Array(CommandLine.arguments.dropFirst())

let usage = """
    usage:
      smokey-cli transcribe <video> <transcript.json> [language|auto]
      smokey-cli export <video> <transcript.json> <output.mp4> [preset] [preset of the first caption]
      smokey-cli verify <video> <transcript.json> <output.mp4> [preset] [preset of the first caption]
      smokey-cli sample <landscape|portrait|hdr|silent> <output.mp4> [speech.aiff]
      smokey-cli style <preset> <landscape|portrait> <output.png>
      smokey-cli patches <hdr.mp4> <output.mp4>
    A preset can carry a placement: Neon@horizontal,vertical,rotation, such as Neon@0.3,0.6,-15
    """

func file(_ index: Int) -> URL { URL(filePath: args[index]) }

func preset(_ index: Int) -> SubtitleStyle {
    guard args.count > index else { return .default }
    let parts = args[index].split(separator: "@")
    var style = StylePreset.all.first { $0.name == parts[0] }?.style ?? .default
    let numbers = parts.dropFirst().first?.split(separator: ",").compactMap { Double($0) } ?? []
    if numbers.count == 3 { style.placement = Placement(horizontal: numbers[0], vertical: numbers[1], rotation: numbers[2]) }
    return style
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
            url: file(1), language: args.count > 3 && args[3] != "auto" ? args[3] : nil
        ) { print("stage: \($0)") }
        try JSONEncoder().encode(transcript).write(to: file(2))
        print("language: \(transcript.language), words: \(transcript.words.count), \(Int(Date().timeIntervalSince(started))) s")
        print(transcript.words.map(\.text).joined(separator: " "))
    case "export" where args.count >= 4:
        let style = preset(4)
        let items = try await captions(file(2), video: file(1), style: style)
        let started = Date()
        try await Exporter.export(video: file(1), captions: items, style: style, to: file(3)) { _ in }
        try SRT.write(items, to: file(3).deletingPathExtension().appendingPathExtension("srt"))
        print("exported \(items.count) captions in \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
    case "verify" where args.count >= 4:
        let style = preset(4)
        let items = try await captions(file(2), video: file(1), style: style)
        let ok = try await FrameCheck.verify(
            source: file(1), output: file(3), captions: items, style: style, prefix: file(3).deletingPathExtension())
        print(ok ? "RESULT: OK" : "RESULT: FAILED")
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
            print("\(patch.name): source in SDR \(source.rgb(x, y)) → export \(result.rgb(x, y))")
        }
    case "style" where args.count >= 4:
        let canvas = args[2] == "portrait" ? CGSize(width: 1080, height: 1920) : CGSize(width: 1920, height: 1080)
        try FrameCheck.save(FrameCheck.sample(style: preset(1), canvas: canvas), file(3))
    default:
        print(usage)
        exit(64)
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
