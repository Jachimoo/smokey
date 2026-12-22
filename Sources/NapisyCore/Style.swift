import CoreGraphics
import Foundation

public struct RGBA: Codable, Hashable, Sendable {
    public var red, green, blue, alpha: Double

    public init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(hex: UInt32, alpha: Double = 1) {
        self.init(
            Double(hex >> 16 & 0xFF) / 255, Double(hex >> 8 & 0xFF) / 255, Double(hex & 0xFF) / 255, alpha)
    }

    public var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

public enum HighlightMode: String, Codable, CaseIterable, Sendable {
    case none, color, box
}

/// Wymiary podane są dla krótszego boku kadru równego 1080 i skalują się z rozdzielczością.
public struct SubtitleStyle: Codable, Hashable, Sendable {
    public var fontFamily: String
    public var bold: Bool
    public var fontSize: Double
    public var uppercase: Bool
    public var textColor: RGBA
    public var outlineColor: RGBA
    public var outlineWidth: Double
    public var backgroundEnabled: Bool
    public var backgroundColor: RGBA
    /// Środek bloku napisów: 0 to dół kadru, 1 to góra.
    public var verticalPosition: Double
    public var highlight: HighlightMode
    public var highlightColor: RGBA

    public init(
        fontFamily: String, bold: Bool, fontSize: Double, uppercase: Bool = false, textColor: RGBA,
        outlineColor: RGBA, outlineWidth: Double, backgroundEnabled: Bool = false,
        backgroundColor: RGBA = RGBA(0, 0, 0, 0.7), verticalPosition: Double = 0.14,
        highlight: HighlightMode, highlightColor: RGBA
    ) {
        self.fontFamily = fontFamily
        self.bold = bold
        self.fontSize = fontSize
        self.uppercase = uppercase
        self.textColor = textColor
        self.outlineColor = outlineColor
        self.outlineWidth = outlineWidth
        self.backgroundEnabled = backgroundEnabled
        self.backgroundColor = backgroundColor
        self.verticalPosition = verticalPosition
        self.highlight = highlight
        self.highlightColor = highlightColor
    }
}

public struct StylePreset: Identifiable, Sendable {
    public let name: String
    public let style: SubtitleStyle
    public var id: String { name }

    public static let all: [StylePreset] = [
        StylePreset(
            name: "Latarnia",
            style: SubtitleStyle(
                fontFamily: "Avenir Next", bold: true, fontSize: 68, textColor: RGBA(hex: 0xFFFFFF),
                outlineColor: RGBA(hex: 0x10131A), outlineWidth: 6, highlight: .color,
                highlightColor: RGBA(hex: 0xFFC53D))),
        StylePreset(
            name: "Neon",
            style: SubtitleStyle(
                fontFamily: "Futura", bold: true, fontSize: 78, uppercase: true, textColor: RGBA(hex: 0xFFFFFF),
                outlineColor: RGBA(hex: 0x1B0B3B), outlineWidth: 9, verticalPosition: 0.3, highlight: .box,
                highlightColor: RGBA(hex: 0xE0337B))),
        StylePreset(
            name: "Kartka",
            style: SubtitleStyle(
                fontFamily: "Helvetica Neue", bold: true, fontSize: 56, textColor: RGBA(hex: 0x23211C),
                outlineColor: RGBA(hex: 0x23211C), outlineWidth: 0, backgroundEnabled: true,
                backgroundColor: RGBA(hex: 0xF6EFDD, alpha: 0.96), highlight: .color,
                highlightColor: RGBA(hex: 0xC2410C))),
        StylePreset(
            name: "Kino",
            style: SubtitleStyle(
                fontFamily: "Georgia", bold: false, fontSize: 54, textColor: RGBA(hex: 0xF7F2E4),
                outlineColor: RGBA(hex: 0x000000), outlineWidth: 2, backgroundEnabled: true,
                backgroundColor: RGBA(hex: 0x000000, alpha: 0.45), verticalPosition: 0.1, highlight: .none,
                highlightColor: RGBA(hex: 0xF7D774))),
    ]
}

public extension SubtitleStyle {
    static let `default` = StylePreset.all[0].style
}
