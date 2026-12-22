import AppKit
import SmokeyCore
import SwiftUI

struct StyleInspector: View {
    @Environment(AppModel.self) private var model
    private static let families = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }

    var body: some View {
        Form {
            Section("Styl") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(StylePreset.all) { PresetButton(preset: $0) }
                }
            }
            Section("Tekst") {
                Picker("Font", selection: binding(\.fontFamily)) {
                    ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                }
                slider("Rozmiar", \.fontSize, 24...160)
                Toggle("Pogrubienie", isOn: binding(\.bold))
                Toggle("Wielkie litery", isOn: binding(\.uppercase))
                ColorPicker("Kolor", selection: color(\.textColor))
            }
            Section("Obrys i tło") {
                slider("Grubość obrysu", \.outlineWidth, 0...16)
                ColorPicker("Kolor obrysu", selection: color(\.outlineColor))
                Toggle("Tło", isOn: binding(\.backgroundEnabled))
                if model.style.backgroundEnabled { ColorPicker("Kolor tła", selection: color(\.backgroundColor)) }
            }
            Section("Pozycja") {
                slider("Wysokość w kadrze", \.verticalPosition, 0...1)
            }
            Section("Aktualne słowo") {
                Picker("Podświetlenie", selection: binding(\.highlight)) {
                    Text("Brak").tag(HighlightMode.none)
                    Text("Kolor").tag(HighlightMode.color)
                    Text("Ramka").tag(HighlightMode.box)
                }
                if model.style.highlight != .none {
                    ColorPicker("Kolor", selection: color(\.highlightColor))
                }
            }
        }
        .formStyle(.grouped)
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
        Binding(get: { model.style[keyPath: keyPath] }, set: { model.setStyle(keyPath, $0) })
    }

    private func color(_ keyPath: WritableKeyPath<SubtitleStyle, RGBA>) -> Binding<Color> {
        Binding(
            get: { Color(cgColor: model.style[keyPath: keyPath].cgColor) },
            set: { value in
                guard let color = NSColor(value).usingColorSpace(.sRGB) else { return }
                model.setStyle(
                    keyPath,
                    RGBA(color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent))
            })
    }
}

struct PresetButton: View {
    @Environment(AppModel.self) private var model
    let preset: StylePreset

    private var isActive: Bool { model.style == preset.style }

    var body: some View {
        Button {
            model.apply(preset)
        } label: {
            VStack(spacing: 4) {
                PresetSample(style: preset.style)
                    .frame(height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(isActive ? Color.accentColor : .clear, lineWidth: 2)
                    }
                Text(preset.name).font(.caption)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Styl \(preset.name)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// Miniatura rysowana tym samym kodem co podgląd i eksport.
private struct PresetSample: NSViewRepresentable {
    let style: SubtitleStyle

    func makeNSView(context: Context) -> NSView {
        let view = SampleView()
        view.style = style
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    final class SampleView: NSView {
        var style = SubtitleStyle.default

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            wantsLayer = true
            guard bounds.width > 0 else { return }
            layer?.backgroundColor = CGColor(srgbRed: 0.33, green: 0.42, blue: 0.47, alpha: 1)
            var sample = style
            sample.verticalPosition = 0.5
            let caption = Caption(
                start: 0, end: 1,
                words: [CaptionWord("Żółta", start: 0, end: 0.5), CaptionWord("łódź", start: 0.5, end: 1)])
            // Miniatura pokazuje font w naturalnej proporcji, a pomniejsza go tylko, gdy tekst nie mieści się w wierszu.
            var zoom = 3.4
            var canvas = CGSize.zero
            repeat {
                canvas = CGSize(width: bounds.width * zoom, height: bounds.height * zoom)
                sample.fontSize = style.fontSize * 1080 / canvas.height
                sample.outlineWidth = style.outlineWidth * 1080 / canvas.height
                zoom *= 1.1
            } while CaptionLayout(words: caption.words, style: sample, canvas: canvas).lineCount > 1 && zoom < 12
            zoom /= 1.1
            let content = CaptionLayers.layer(for: caption, style: sample, canvas: canvas, activeWord: 1)
            content.anchorPoint = .zero
            content.position = .zero
            content.setAffineTransform(CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom))
            layer?.sublayers = [content]
        }
    }
}
