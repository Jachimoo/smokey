import AppKit
import SmokeyCore
import SwiftUI

struct StyleInspector: View {
    @Environment(AppModel.self) private var model
    private static let families = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Apply style to", selection: $model.styleScope) {
                    Text("Whole video").tag(StyleScope.film)
                    Text("This caption").tag(StyleScope.caption)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(model.selectedCaption == nil)
                scopeNote
            }
            Section("Style") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 8) {
                    ForEach(StylePreset.all) { PresetButton(preset: $0) }
                }
            }
            Section("Highlight") {
                Picker("Current word", selection: binding(\.highlight)) {
                    ForEach(HighlightMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if model.editedStyle.highlight != .none {
                    ColorPicker("Color", selection: color(\.highlightColor))
                }
            }
            WordSection()
            Section("Text") {
                Picker("Font", selection: binding(\.fontFamily)) {
                    ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                }
                slider("Size", \.fontSize, 24...160)
                Toggle("Bold", isOn: binding(\.bold))
                Toggle("All caps", isOn: binding(\.uppercase))
                ColorPicker("Color", selection: color(\.textColor))
            }
            Section("Position") {
                slider("Left or right", \.horizontalPosition, 0...1) { abs($0 - 0.5) < 0.012 ? 0.5 : $0 }
                slider("Height in frame", \.verticalPosition, 0...1)
                slider("Rotation: \(Int(model.editedStyle.rotation.rounded()))°", \.rotation, -180...180) {
                    PreviewNSView.snapped(rotation: $0, coarse: false)
                }
                HStack {
                    Text("You can also drag captions on the video.").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Center") { model.resetPlacement() }
                        .help("Center the caption horizontally and straighten it")
                        .disabled(model.editedStyle.horizontalPosition == 0.5 && model.editedStyle.rotation == 0)
                }
            }
            Section("Outline, shadow and background") {
                slider("Outline width", \.outlineWidth, 0...16)
                ColorPicker("Outline color", selection: color(\.outlineColor))
                slider("Shadow", \.shadow, 0...1)
                Toggle("Background", isOn: binding(\.backgroundEnabled))
                if model.editedStyle.backgroundEnabled {
                    Picker("Background shape", selection: binding(\.backgroundShape)) {
                        Text("One block").tag(BackgroundShape.block)
                        Text("Separate lines").tag(BackgroundShape.lines)
                        Text("Separate words").tag(BackgroundShape.words)
                    }
                    ColorPicker("Background color", selection: color(\.backgroundColor))
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var scopeNote: some View {
        if let caption = model.selectedCaption {
            if caption.style != nil {
                HStack {
                    Text(model.styleScope == .film ? "The selected caption has its own style and won’t change." : "Caption’s own style")
                    Spacer()
                    Button("Remove") { model.resetCaptionStyle() }
                        .help("Return this caption to the video’s style")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            } else if model.styleScope == .caption {
                Text("Changes apply only to “\(caption.text)”.").font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
        } else {
            Text("Select a caption on the timeline to change only its style.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func slider(
        _ title: LocalizedStringKey, _ keyPath: WritableKeyPath<SubtitleStyle, Double>, _ range: ClosedRange<Double>,
        snap: @escaping (Double) -> Double = { $0 }
    ) -> some View {
        let value = binding(keyPath)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = snap($0) }), in: range).labelsHidden().accessibilityLabel(title)
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<SubtitleStyle, Value>) -> Binding<Value> {
        Binding(get: { model.editedStyle[keyPath: keyPath] }, set: { model.setStyle(keyPath, $0) })
    }

    private func color(_ keyPath: WritableKeyPath<SubtitleStyle, RGBA>) -> Binding<Color> {
        Binding(
            get: { Color(cgColor: model.editedStyle[keyPath: keyPath].cgColor) },
            set: { value in if let color = RGBA(value) { model.setStyle(keyPath, color) } })
    }
}

struct PresetButton: View {
    @Environment(AppModel.self) private var model
    let preset: StylePreset

    private var isActive: Bool { model.editedStyle.matches(preset) }

    var body: some View {
        Button {
            model.apply(preset)
        } label: {
            VStack(spacing: 4) {
                Image(nsImage: PresetSample.image(for: preset))
                    .resizable()
                    .scaledToFit()
                    .padding(.horizontal, 3)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(Color(red: 0.33, green: 0.42, blue: 0.47))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(isActive ? Color.accentColor : .clear, lineWidth: 2)
                    }
                Text(preset.title).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(preset.title) style")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// The highlight of the one word selected on the timeline.
struct WordSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section("Selected word") {
            if let word = model.highlightedWord {
                Text(word.text).font(.headline)
                Picker("Highlight", selection: mode) {
                    Text("Same as style").tag(HighlightMode?.none)
                    Divider()
                    ForEach(HighlightMode.allCases.filter { $0 != .reveal }, id: \.self) {
                        Text($0.title).tag(HighlightMode?.some($0))
                    }
                }
                if word.highlight?.mode != HighlightMode.none {
                    ColorPicker("Color", selection: color)
                    Toggle("For the whole caption", isOn: permanent)
                }
            } else {
                Text("Click a word on the timeline to change only its highlight.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var current: WordHighlight { model.wordHighlight }

    private var mode: Binding<HighlightMode?> {
        Binding(
            get: { model.highlightedWord?.highlight?.mode },
            set: { mode in
                guard let mode else { return model.setHighlight(nil) }
                var next = current
                next.mode = mode
                model.setHighlight(next)
            })
    }

    private var color: Binding<Color> {
        Binding(
            get: { Color(cgColor: current.color.cgColor) },
            set: { value in
                guard let color = RGBA(value), color != current.color else { return }
                var next = current
                next.color = color
                model.setHighlight(next)
            })
    }

    private var permanent: Binding<Bool> {
        Binding(
            get: { model.highlightedWord?.highlight?.isPermanent ?? false },
            set: { value in
                var next = current
                next.isPermanent = value
                model.setHighlight(next)
            })
    }
}

extension HighlightMode {
    var title: String {
        switch self {
        case .none: String(localized: "None")
        case .color: String(localized: "Color")
        case .box: String(localized: "Box")
        case .marker: String(localized: "Marker")
        case .reveal: String(localized: "Gradual")
        }
    }
}

extension StylePreset {
    var title: String {
        switch name {
        case "Lantern": String(localized: "Lantern")
        case "Neon": String(localized: "Neon")
        case "Paper": String(localized: "Paper")
        case "Cinema": String(localized: "Cinema")
        case "Headline": String(localized: "Headline")
        case "Classic": String(localized: "Classic")
        case "Stickers": String(localized: "Stickers")
        case "Bubble": String(localized: "Bubble")
        case "News": String(localized: "News")
        case "Typewriter": String(localized: "Typewriter")
        case "Terminal": String(localized: "Terminal")
        case "Magazine": String(localized: "Magazine")
        case "Handwriting": String(localized: "Handwriting")
        case "Candy": String(localized: "Candy")
        default: name
        }
    }
}

extension RGBA {
    init?(_ color: Color) {
        guard let color = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self.init(color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent)
    }
}

/// A sample drawn by the same code as the preview and the export. It has to be an image:
/// an NSView inside a button label swallows mouse clicks.
@MainActor
private enum PresetSample {
    private static var cache: [String: NSImage] = [:]

    static func image(for preset: StylePreset) -> NSImage {
        if let image = cache[preset.id] { return image }
        var style = preset.style
        style.placement = Placement(horizontal: 0.5, vertical: 0.5, rotation: 0)
        let canvas = CGSize(width: 640, height: 220)
        let zoom = 1.75 * 1080 / canvas.height
        style.fontSize *= zoom
        style.outlineWidth *= zoom
        let words = String(localized: "Yellow boat").split(separator: " ").map(String.init)
        let caption = Caption(start: 0, end: 1, words: words.map { CaptionWord($0, start: 0, end: 1) })
        while CaptionLayout(words: caption.words, style: style, canvas: canvas).lineCount > 1 { style.fontSize *= 0.92 }
        let context = CGContext(
            data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        CaptionLayers.layer(
            for: caption, style: style, canvas: canvas, activeWord: style.highlight == .reveal ? 0 : 1
        ).render(in: context)
        let image = NSImage(cgImage: context.makeImage()!, size: CGSize(width: 160, height: 55))
        cache[preset.id] = image
        return image
    }
}
