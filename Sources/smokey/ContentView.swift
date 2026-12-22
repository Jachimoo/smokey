import SmokeyCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var isTargeted = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            if model.videoURL == nil { WelcomeView(isTargeted: isTargeted) } else { EditorView() }
            StatusBar()
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, !model.isBusy else { return false }
            model.open(url)
            return true
        } isTargeted: {
            isTargeted = $0
        }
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
        VStack(spacing: 0) {
            HSplitView {
                PreviewView()
                    .onTapGesture {
                        model.endEditing()
                        model.togglePlayback()
                    }
                    .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                StyleInspector().frame(minWidth: 280, idealWidth: 300, maxWidth: 340)
            }
            Divider()
            TransportBar()
            TimelineView()
                .frame(height: TimelineNSView.height)
                .overlay(alignment: .bottom) {
                    if model.captions.isEmpty, !model.isBusy {
                        HStack(spacing: 12) {
                            Text("Brak napisów. Utwórz je z mowy albo kliknij tu dwukrotnie i wpisz własny.")
                                .foregroundStyle(.secondary)
                                .allowsHitTesting(false)
                            Button("Transkrybuj") { model.transcribe() }.buttonStyle(.borderedProminent)
                        }
                        .frame(height: TimelineNSView.captionsHeight)
                        .padding(.bottom, 18)
                    }
                }
        }
    }
}

/// Narzędzia działające na zaznaczonym napisie.
struct EditTools: View {
    @Environment(AppModel.self) private var model
    @State private var showsSegmentation = false

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 12) {
            Button("Dodaj", systemImage: "plus") { model.addCaption(at: model.clock.time) }
                .disabled(!model.canAddCaption(at: model.clock.time))
                .help("Dodaj napis przy głowicy (⌘N)")
            Button("Tnij", systemImage: "scissors") { model.cut() }
                .disabled(!model.canCut)
                .help("Przetnij napis przy głowicy (B)")
            Button("Połącz", systemImage: "arrow.triangle.merge") {
                if let id = model.selection { model.mergeWithNext(id) }
            }
            .disabled(!(model.selection.map(model.canMerge) ?? false))
            .help("Połącz zaznaczony napis z następnym (⌘J)")
            Button("Usuń", systemImage: "trash") { model.deleteSelection() }
                .disabled(model.selectedCaption == nil)
                .help("Usuń zaznaczone słowo lub napis (Backspace)")
            Button("Podział…", systemImage: "text.alignleft") { showsSegmentation = true }
                .disabled(model.captions.isEmpty)
                .help("Ile słów i linii ma mieć jeden napis")
                .popover(isPresented: $showsSegmentation) {
                    VStack(alignment: .leading, spacing: 12) {
                        Stepper("Słowa w napisie: \(model.segmentation.maxWords)", value: $model.segmentation.maxWords, in: 1...12)
                        Stepper("Linie w napisie: \(model.segmentation.maxLines)", value: $model.segmentation.maxLines, in: 1...3)
                        Button("Podziel wszystkie od nowa") {
                            model.resegment()
                            showsSegmentation = false
                        }
                        Text("Poprawki tekstu i style zostają.").font(.caption).foregroundStyle(.secondary)
                    }
                    .monospacedDigit()
                    .padding(16)
                }
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(.borderless)
        .fixedSize()
    }
}

struct TransportBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 14) {
            Button {
                model.endEditing()
                model.togglePlayback()
            } label: {
                Image(systemName: model.clock.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 26, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Odtwórz lub wstrzymaj (spacja)")
            .accessibilityLabel(model.clock.isPlaying ? "Wstrzymaj" : "Odtwórz")
            Text("\(TimeText.format(model.clock.time)) / \(TimeText.format(model.duration))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
            Spacer()
            EditTools()
            Spacer()
            Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            Slider(
                value: Binding(get: { log2(model.timelineScale) }, set: { model.timelineScale = pow(2, $0) }),
                in: log2(TimelineNSView.scaleRange.lowerBound)...log2(TimelineNSView.scaleRange.upperBound)
            )
            .controlSize(.small)
            .frame(width: 130)
            .help("Powiększenie osi czasu. Możesz też rozsunąć palce na gładziku.")
            .accessibilityLabel("Powiększenie osi czasu")
            Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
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
}
