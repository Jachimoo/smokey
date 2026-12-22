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
    /// `marker` is a highlighter stroke behind the word; `reveal` brightens words as they are spoken.
    case none, color, box, marker, reveal
}

public enum BackgroundShape: String, Codable, CaseIterable, Sendable {
    case block, lines
}

/// Sizes assume a frame whose shorter side is 1080 and scale with the resolution.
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
    /// The center of the caption block: 0 is the bottom of the frame, 1 is the top.
    public var verticalPosition: Double
    public var highlight: HighlightMode
    public var highlightColor: RGBA
    public var backgroundShape: BackgroundShape
    /// Strength of the soft shadow, from 0 to 1.
    public var shadow: Double
    /// The center of the caption block: 0 is the left edge of the frame, 1 is the right one.
    public var horizontalPosition: Double
    /// Clockwise degrees around the center of the caption block.
    public var rotation: Double

    public init(
        fontFamily: String, bold: Bool, fontSize: Double, uppercase: Bool = false, textColor: RGBA,
        outlineColor: RGBA, outlineWidth: Double, backgroundEnabled: Bool = false,
        backgroundColor: RGBA = RGBA(0, 0, 0, 0.7), verticalPosition: Double = 0.14,
        highlight: HighlightMode, highlightColor: RGBA,
        backgroundShape: BackgroundShape = .block, shadow: Double = 0, horizontalPosition: Double = 0.5,
        rotation: Double = 0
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
        self.backgroundShape = backgroundShape
        self.shadow = shadow
        self.horizontalPosition = horizontalPosition
        self.rotation = rotation
    }

    /// The last four fields were added later, so older projects lack them.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            fontFamily: try values.decode(String.self, forKey: .fontFamily),
            bold: try values.decode(Bool.self, forKey: .bold),
            fontSize: try values.decode(Double.self, forKey: .fontSize),
            uppercase: try values.decode(Bool.self, forKey: .uppercase),
            textColor: try values.decode(RGBA.self, forKey: .textColor),
            outlineColor: try values.decode(RGBA.self, forKey: .outlineColor),
            outlineWidth: try values.decode(Double.self, forKey: .outlineWidth),
            backgroundEnabled: try values.decode(Bool.self, forKey: .backgroundEnabled),
            backgroundColor: try values.decode(RGBA.self, forKey: .backgroundColor),
            verticalPosition: try values.decode(Double.self, forKey: .verticalPosition),
            highlight: try values.decode(HighlightMode.self, forKey: .highlight),
            highlightColor: try values.decode(RGBA.self, forKey: .highlightColor),
            backgroundShape: try values.decodeIfPresent(BackgroundShape.self, forKey: .backgroundShape) ?? .block,
            shadow: try values.decodeIfPresent(Double.self, forKey: .shadow) ?? 0,
            horizontalPosition: try values.decodeIfPresent(Double.self, forKey: .horizontalPosition) ?? 0.5,
            rotation: try values.decodeIfPresent(Double.self, forKey: .rotation) ?? 0)
    }
}

public struct StylePreset: Identifiable, Sendable {
    public let name: String
    public let style: SubtitleStyle
    public var id: String { name }

    public static let all: [StylePreset] = [
        StylePreset(
            name: "Lantern",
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
            name: "Paper",
            style: SubtitleStyle(
                fontFamily: "Rockwell", bold: true, fontSize: 62, textColor: RGBA(hex: 0x1E1B18),
                outlineColor: RGBA(hex: 0x1E1B18), outlineWidth: 0, backgroundEnabled: true,
                backgroundColor: RGBA(hex: 0xFBF8F1), verticalPosition: 0.16, highlight: .marker,
                highlightColor: RGBA(hex: 0xFFD83D), backgroundShape: .lines, shadow: 0.35)),
        StylePreset(
            name: "Cinema",
            style: SubtitleStyle(
                fontFamily: "Gill Sans", bold: false, fontSize: 66, textColor: RGBA(hex: 0xFFF3CF),
                outlineColor: RGBA(hex: 0x14100A), outlineWidth: 2.5, verticalPosition: 0.11, highlight: .reveal,
                highlightColor: RGBA(hex: 0xFFF3CF), shadow: 0.9)),
    ]
}

public struct Placement: Hashable, Sendable {
    public var horizontal, vertical, rotation: Double

    public init(horizontal: Double, vertical: Double, rotation: Double) {
        self.horizontal = horizontal
        self.vertical = vertical
        self.rotation = rotation
    }
}

public extension SubtitleStyle {
    var placement: Placement {
        get { Placement(horizontal: horizontalPosition, vertical: verticalPosition, rotation: rotation) }
        set { (horizontalPosition, verticalPosition, rotation) = (newValue.horizontal, newValue.vertical, newValue.rotation) }
    }

    /// A placement set by hand survives a change of the preset.
    func applying(_ preset: StylePreset) -> SubtitleStyle {
        var new = preset.style
        if !StylePreset.all.contains(where: { $0.style.placement == placement }) { new.placement = placement }
        return new
    }

    func matches(_ preset: StylePreset) -> Bool {
        var other = preset.style
        other.placement = placement
        return self == other
    }

    static let `default` = StylePreset.all[0].style
}
