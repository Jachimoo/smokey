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
                Picker("Zmieniaj styl", selection: $model.styleScope) {
                    Text("Cały film").tag(StyleScope.film)
                    Text("Ten napis").tag(StyleScope.caption)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(model.selectedCaption == nil)
                scopeNote
            }
            Section("Styl") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(StylePreset.all) { PresetButton(preset: $0) }
                }
            }
            Section("Podświetlenie") {
                Picker("Aktualne słowo", selection: binding(\.highlight)) {
                    ForEach(HighlightMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if model.editedStyle.highlight != .none {
                    ColorPicker("Kolor", selection: color(\.highlightColor))
                }
            }
            WordSection()
            Section("Tekst") {
                Picker("Font", selection: binding(\.fontFamily)) {
                    ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                }
                slider("Rozmiar", \.fontSize, 24...160)
                slider("Wysokość w kadrze", \.verticalPosition, 0...1)
                Toggle("Pogrubienie", isOn: binding(\.bold))
                Toggle("Wielkie litery", isOn: binding(\.uppercase))
                ColorPicker("Kolor", selection: color(\.textColor))
            }
            Section("Obrys, cień i tło") {
                slider("Grubość obrysu", \.outlineWidth, 0...16)
                ColorPicker("Kolor obrysu", selection: color(\.outlineColor))
                slider("Cień", \.shadow, 0...1)
                Toggle("Tło", isOn: binding(\.backgroundEnabled))
                if model.editedStyle.backgroundEnabled {
                    Picker("Kształt tła", selection: binding(\.backgroundShape)) {
                        Text("Jeden blok").tag(BackgroundShape.block)
                        Text("Osobne wiersze").tag(BackgroundShape.lines)
                    }
                    ColorPicker("Kolor tła", selection: color(\.backgroundColor))
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var scopeNote: some View {
        if let caption = model.selectedCaption {
            if caption.style != nil {
                HStack {
                    Text(model.styleScope == .film ? "Zaznaczony napis ma własny styl i się nie zmieni." : "Własny styl napisu")
                    Spacer()
                    Button("Usuń własny") { model.resetCaptionStyle() }
                        .help("Napis wróci do stylu filmu")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            } else if model.styleScope == .caption {
                Text("Zmiany obejmą tylko „\(caption.text)”.").font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
        } else {
            Text("Zaznacz napis na osi czasu, aby zmienić tylko jego styl.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func slider(
        _ title: String, _ keyPath: WritableKeyPath<SubtitleStyle, Double>, _ range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Slider(value: binding(keyPath), in: range).labelsHidden().accessibilityLabel(title)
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

    private var isActive: Bool { model.editedStyle == preset.style }

    var body: some View {
        Button {
            model.apply(preset)
        } label: {
            VStack(spacing: 4) {
                Image(nsImage: PresetSample.image(for: preset))
                    .resizable()
                    .scaledToFit()
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Color(red: 0.33, green: 0.42, blue: 0.47))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(isActive ? Color.accentColor : .clear, lineWidth: 2)
                    }
                Text(preset.name).font(.caption)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Styl \(preset.name)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// Podświetlenie jednego słowa wybranego na osi czasu.
struct WordSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section("Wybrane słowo") {
            if let word = model.highlightedWord {
                Text(word.text).font(.headline)
                Picker("Podświetlenie", selection: mode) {
                    Text("Jak w stylu").tag(HighlightMode?.none)
                    Divider()
                    ForEach(HighlightMode.allCases.filter { $0 != .reveal }, id: \.self) {
                        Text($0.title).tag(HighlightMode?.some($0))
                    }
                }
                if word.highlight?.mode != HighlightMode.none {
                    ColorPicker("Kolor", selection: color)
                    Toggle("Przez cały napis", isOn: permanent)
                }
            } else {
                Text("Kliknij słowo na osi czasu, aby zmienić tylko jego podświetlenie.")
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
        case .none: "Brak"
        case .color: "Kolor"
        case .box: "Ramka"
        case .marker: "Zakreślacz"
        case .reveal: "Stopniowo"
        }
    }
}

extension RGBA {
    init?(_ color: Color) {
        guard let color = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self.init(color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent)
    }
}

/// Miniatura rysowana tym samym kodem co podgląd i eksport. Musi być obrazkiem:
/// NSView osadzony w etykiecie przycisku przechwytuje kliknięcia myszy.
@MainActor
private enum PresetSample {
    private static var cache: [String: NSImage] = [:]

    static func image(for preset: StylePreset) -> NSImage {
        if let image = cache[preset.id] { return image }
        var style = preset.style
        style.verticalPosition = 0.5
        let canvas = CGSize(width: 640, height: 220)
        let zoom = 1.75 * 1080 / canvas.height
        style.fontSize *= zoom
        style.outlineWidth *= zoom
        let caption = Caption(
            start: 0, end: 1,
            words: [CaptionWord("Żółta", start: 0, end: 0.5), CaptionWord("łódź", start: 0.5, end: 1)])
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
