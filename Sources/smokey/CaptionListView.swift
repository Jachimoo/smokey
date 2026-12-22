import SmokeyCore
import SwiftUI

struct CaptionListView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.captions.isEmpty {
            ContentUnavailableView {
                Label("Brak napisów", systemImage: "waveform")
            } description: {
                Text("Transkrypcja utworzy napisy z mowy w filmie.")
            } actions: {
                Button("Transkrybuj") { model.transcribe() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy)
            }
            .frame(maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(model.captions) { CaptionRow(caption: $0) }
                        }
                        .padding(8)
                    }
                    .onChange(of: model.activeCaptionID) { _, id in
                        if model.clock.isPlaying, let id { withAnimation { proxy.scrollTo(id) } }
                    }
                }
                Divider()
                SegmentationBar()
            }
        }
    }
}

struct CaptionRow: View {
    @Environment(AppModel.self) private var model
    let caption: Caption
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    private var isSelected: Bool { model.selection == caption.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TimeField(label: "Początek", value: caption.start) { model.setTimes(caption.id, start: $0) }
                Text("–").foregroundStyle(.secondary)
                TimeField(label: "Koniec", value: caption.end) { model.setTimes(caption.id, end: $0) }
                Spacer(minLength: 0)
                if isSelected { actions }
            }
            TextField("Tekst napisu", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body)
                .focused($isFocused)
                .onSubmit { isFocused = false }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { model.select(caption.id) }
        .contextMenu {
            Button("Podziel") { model.split(caption.id) }.disabled(!model.canSplit(caption.id))
            Button("Połącz z następnym") { model.mergeWithNext(caption.id) }.disabled(!model.canMerge(caption.id))
            Divider()
            Button("Usuń", role: .destructive) { model.delete(caption.id) }
        }
        .onAppear { draft = caption.text }
        .onChange(of: caption.text) { _, text in
            // Podczas pisania różnią się tylko odstępami; inna treść oznacza podział, łączenie albo cofnięcie.
            let typed = draft.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !isFocused || typed != text { draft = text }
        }
        .onChange(of: draft) { _, text in if isFocused { model.updateText(caption.id, text) } }
        .onChange(of: isFocused) { _, focused in
            if focused {
                model.select(caption.id)
                model.beginTextEdit(caption.id)
            } else {
                model.endTextEdit()
                draft = model.captions.first { $0.id == caption.id }?.text ?? draft
            }
        }
    }

    private var background: Color {
        if isSelected { return .accentColor.opacity(0.22) }
        return model.activeCaptionID == caption.id ? .primary.opacity(0.09) : .clear
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button("Podziel", systemImage: "scissors") { model.split(caption.id) }
                .disabled(!model.canSplit(caption.id))
                .help("Podziel przy głowicy odtwarzania lub w połowie")
            Button("Połącz z następnym", systemImage: "arrow.down.to.line") { model.mergeWithNext(caption.id) }
                .disabled(!model.canMerge(caption.id))
                .help("Połącz z następnym napisem")
            Button("Usuń", systemImage: "trash") { model.delete(caption.id) }
                .help("Usuń napis")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }
}

struct TimeField: View {
    let label: String
    let value: Double
    let commit: (Double) -> Void
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(label, text: $draft)
            .textFieldStyle(.plain)
            .font(.caption.monospacedDigit())
            .foregroundStyle(isFocused ? .primary : .secondary)
            .frame(width: 58)
            .focused($isFocused)
            .help("\(label) napisu, np. 0:04,50")
            .accessibilityLabel(label)
            .onSubmit { isFocused = false }
            .onAppear { draft = TimeText.format(value) }
            .onChange(of: value) { _, value in if !isFocused { draft = TimeText.format(value) } }
            .onChange(of: isFocused) { _, focused in
                guard !focused else { return }
                if draft != TimeText.format(value), let parsed = TimeText.parse(draft) {
                    commit(parsed)
                    // Model może ograniczyć czas do sąsiadów i zostawić starą wartość.
                    Task { @MainActor in draft = TimeText.format(value) }
                } else {
                    draft = TimeText.format(value)
                }
            }
    }
}

struct SegmentationBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 14) {
            Stepper("Słowa: \(model.segmentation.maxWords)", value: $model.segmentation.maxWords, in: 1...12)
                .help("Najwięcej słów w jednym napisie")
            Stepper("Linie: \(model.segmentation.maxLines)", value: $model.segmentation.maxLines, in: 1...3)
                .help("Najwięcej linii w jednym napisie")
            Spacer(minLength: 0)
            Button("Podziel") { model.resegment() }
                .help("Podziel wszystkie napisy od nowa według tych ustawień. Poprawki tekstu zostają.")
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
    }
}
