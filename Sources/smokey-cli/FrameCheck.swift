import AVFoundation
import AppKit
import SmokeyCore

struct Bitmap {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init(_ image: CGImage) {
        self.init(width: image.width, height: image.height) {
            $0.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    init(width: Int, height: Int, draw: (CGContext) -> Void) {
        self.width = width
        self.height = height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        data.withUnsafeMutableBytes {
            draw(
                CGContext(
                    data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpace(name: CGColorSpace.itur_709)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!)
        }
        pixels = data
    }

    func rgb(_ x: Int, _ y: Int) -> [Int] { (0..<3).map { Int(pixels[(y * width + x) * 4 + $0]) } }
}

/// Luminancja zamiast kanałów RGB: ponowne próbkowanie chrominancji 4:2:0 zmienia kolor na ostrych krawędziach.
func luma(_ rgb: [Int]) -> Int { (rgb[0] * 54 + rgb[1] * 183 + rgb[2] * 19) / 256 }

enum FrameCheck {
    static func image(_ url: URL, at time: Double) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try await generator.image(at: CMTime(seconds: time, preferredTimescale: 30000)).image
    }

    static func save(_ image: CGImage, _ url: URL) throws {
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    static func sample(style: SubtitleStyle, canvas: CGSize) -> CGImage {
        let texts = ["Źdźbło", "trawy", "kołysze", "się", "na", "wietrze"]
        let words = texts.enumerated().map { CaptionWord($1, start: Double($0), end: Double($0 + 1)) }
        let context = CGContext(
            data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let gradient = CGGradient(
            colorsSpace: nil, colors: [CGColor(red: 0.1, green: 0.16, blue: 0.2, alpha: 1), CGColor(red: 0.85, green: 0.78, blue: 0.66, alpha: 1)] as CFArray,
            locations: nil)!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: canvas.width, y: 0), options: [])
        CaptionLayers.layer(
            for: Caption(start: 0, end: 6, words: words), style: style, canvas: canvas, activeWord: 2
        ).render(in: context)
        return context.makeImage()!
    }

    /// Porównuje klatkę eksportu z klatką źródła, na którą nałożono warstwę z podglądu.
    static func verify(
        source: URL, output: URL, captions: [Caption], style: SubtitleStyle, prefix: URL
    ) async throws -> Bool {
        let info = try await VideoInfo.load(source)
        let result = try await VideoInfo.load(output)
        let size = info.displaySize
        var ok = true
        func check(_ condition: Bool, _ message: String) {
            print(condition ? "  OK   \(message)" : "  BŁĄD \(message)")
            ok = ok && condition
        }
        check(result.displaySize == size, "rozdzielczość \(result.displaySize)")
        check(abs(result.frameRate - info.frameRate) < 0.02, "fps \(info.frameRate) → \(result.frameRate)")
        check(abs(result.duration.seconds - info.duration.seconds) < 0.1, "czas \(info.duration.seconds) → \(result.duration.seconds)")
        check(result.hasAudio == info.hasAudio, "audio zachowane")

        let sampled = captions.count <= 4 ? captions : [0, captions.count / 3, 2 * captions.count / 3, captions.count - 1].map { captions[$0] }
        for (number, caption) in sampled.enumerated() {
            let word = caption.words.count / 2
            let window = caption.highlightWindow(for: word)
            let time = (window.lowerBound + window.upperBound) / 2
            let frame = try await image(output, at: time)
            let before = Bitmap(try await image(source, at: time))
            let after = Bitmap(frame)
            let layer = CaptionLayers.layer(
                for: caption, style: style, canvas: size, activeWord: caption.activeWordIndex(at: time))
            let overlay = Bitmap(width: before.width, height: before.height) { layer.render(in: $0) }
            try save(frame, prefix.appendingPathExtension("\(number).png"))

            let bounds = CaptionLayout(words: caption.words, style: caption.style ?? style, canvas: size).bounds
            var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
            var inside = 0, error = 0
            for y in 0..<before.height {
                for x in 0..<before.width {
                    let a = before.rgb(x, y), b = after.rgb(x, y), p = (y * before.width + x) * 4
                    if abs(luma(a) - luma(b)) > 40 {
                        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                    }
                    let alpha = Int(overlay.pixels[p + 3])
                    if alpha > 0 {
                        inside += 1
                        for c in 0..<3 {
                            let expected = Int(overlay.pixels[p + c]) + a[c] * (255 - alpha) / 255
                            error += abs(expected - b[c])
                        }
                    }
                }
            }
            print("  napis „\(caption.text)” t=\(String(format: "%.2f", time))")
            check(maxX > 0, "napis widoczny")
            guard maxX > 0 else { continue }
            let box = CGRect(x: minX, y: before.height - 1 - maxY, width: maxX - minX, height: maxY - minY)
            check(bounds.insetBy(dx: -12, dy: -12).contains(box), "położenie \(box.integral) w \(bounds.integral)")
            check(abs(box.midX - size.width / 2) < size.width * 0.03, "wyśrodkowany")
            let mean = Double(error) / Double(max(1, inside * 3))
            check(mean < 12, "zgodność z podglądem: średnia różnica \(String(format: "%.1f", mean))/255")
        }

        if let gap = zip(captions, captions.dropFirst()).first(where: { $1.start - $0.end > 0.3 }) {
            let time = (gap.0.end + gap.1.start) / 2
            let a = Bitmap(try await image(source, at: time)), b = Bitmap(try await image(output, at: time))
            let changed = (0..<a.width * a.height).filter {
                abs(luma(a.rgb($0 % a.width, $0 / a.width)) - luma(b.rgb($0 % a.width, $0 / a.width))) > 40
            }.count
            check(changed < 100, "brak napisu w przerwie t=\(String(format: "%.2f", time)) (\(changed) px)")
        }
        return ok
    }
}
