import SmokeyCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var isTargeted = false

    var body: some View {
        @Bindable var model = model
        Group {
            if model.videoURL == nil { WelcomeView(isTargeted: isTargeted) } else { EditorView() }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, !model.isBusy else { return false }
            model.open(url)
            return true
        } isTargeted: {
            isTargeted = $0
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { StatusBar() }
        .navigationTitle(model.videoURL?.lastPathComponent ?? "smokey")
        .toolbar { ToolbarView() }
        .alert(
            "Coś poszło nie tak",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

struct ToolbarView: ToolbarContent {
    @Environment(AppModel.self) private var model

    static let languages: [(code: String, name: String)] = [
        ("pl", "Polski"), ("en", "Angielski"), ("de", "Niemiecki"), ("fr", "Francuski"), ("es", "Hiszpański"),
        ("it", "Włoski"), ("pt", "Portugalski"), ("uk", "Ukraiński"), ("cs", "Czeski"), ("sk", "Słowacki"),
        ("ru", "Rosyjski"), ("nl", "Niderlandzki"), ("sv", "Szwedzki"), ("ja", "Japoński"),
    ]

    var body: some ToolbarContent {
        @Bindable var model = model
        ToolbarItem(placement: .navigation) {
            Button("Otwórz", systemImage: "folder") { model.chooseFile() }
                .help("Otwórz film lub projekt")
                .disabled(model.isBusy)
        }
        if model.videoURL != nil {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Język", selection: $model.language) {
                    Text("Wykryj język").tag(String?.none)
                    Divider()
                    ForEach(Self.languages, id: \.code) { Text($0.name).tag(String?.some($0.code)) }
                }
                .help("Język mowy w filmie")
                Button("Transkrybuj", systemImage: "waveform") { model.transcribe() }
                    .labelStyle(.titleAndIcon)
                    .help("Rozpoznaj mowę i utwórz napisy")
                Menu("Eksportuj", systemImage: "square.and.arrow.up") {
                    Button("Film MP4 z napisami…") { model.exportVideo() }
                    Button("Plik SRT…") { model.exportSRT() }
                }
                .labelStyle(.titleAndIcon)
                .disabled(model.captions.isEmpty)
            }
        }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    let isTargeted: Bool

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "captions.bubble")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
            Text("Upuść tutaj film").font(.title2.weight(.semibold))
            Text("MP4 lub MOV. Wszystko dzieje się na tym Macu.").foregroundStyle(.secondary)
            Button("Wybierz plik…") { model.chooseFile() }
                .controlSize(.large)
                .disabled(model.isBusy)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(
                    isTargeted ? Color.accentColor : .secondary.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(28)
        }
    }
}

struct EditorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HSplitView {
            CaptionListView().frame(minWidth: 300, idealWidth: 350, maxWidth: 520)
            VStack(spacing: 0) {
                PreviewView()
                TransportBar()
            }
            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
            StyleInspector().frame(minWidth: 260, idealWidth: 280, maxWidth: 340)
        }
    }
}

struct TransportBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Button {
                model.togglePlayback()
            } label: {
                Image(systemName: model.clock.isPlaying ? "pause.fill" : "play.fill").frame(width: 18)
            }
            .buttonStyle(.borderless)
            .help("Odtwórz lub wstrzymaj (spacja)")
            .accessibilityLabel(model.clock.isPlaying ? "Wstrzymaj" : "Odtwórz")
            Slider(
                value: Binding(get: { min(model.clock.time, model.duration) }, set: { model.seek(to: $0) }),
                in: 0...max(0.1, model.duration)
            )
            .accessibilityLabel("Pozycja w filmie")
            Text("\(TimeText.format(model.clock.time)) / \(TimeText.format(model.duration))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let activity = model.activity {
            bar {
                if let fraction = activity.fraction {
                    Text(activity.title)
                    ProgressView(value: fraction).frame(maxWidth: 320)
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                    Text(activity.title)
                }
                Spacer()
                Button("Anuluj") { model.cancel() }
            }
        } else if let url = model.exportedURL {
            bar {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Zapisano „\(url.lastPathComponent)”").lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Pokaż w Finderze") { model.revealExport() }
                Button("Zamknij") { model.dismissExport() }
            }
        }
    }

    private func bar(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 12, content: content)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
    }
}

enum TimeText {
    static func format(_ seconds: Double) -> String {
        let total = Int((max(0, seconds) * 100).rounded())
        return String(format: "%d:%02d,%02d", total / 6000, total / 100 % 60, total % 100)
    }

    static func parse(_ text: String) -> Double? {
        let parts = text.replacingOccurrences(of: ",", with: ".").split(separator: ":").map {
            Double($0.trimmingCharacters(in: .whitespaces))
        }
        guard (1...3).contains(parts.count), parts.allSatisfy({ $0 != nil && $0! >= 0 && $0!.isFinite }) else { return nil }
        return parts.reduce(0) { $0 * 60 + $1! }
    }
}
