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
    private var isEditing: Bool { model.editingID == caption.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(TimeText.format(caption.start))
                Text("\(caption.end - caption.start, format: .number.precision(.fractionLength(1))) s")
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                if isSelected { actions }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            // Pole istnieje tylko podczas edycji, dzięki czemu poza nią spacja zawsze steruje odtwarzaniem.
            if isEditing {
                TextField("Tekst napisu", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit { model.editingID = nil }
                    .onExitCommand { model.editingID = nil }
                    .onAppear {
                        draft = caption.text
                        model.beginTextEdit(caption.id)
                        isFocused = true
                    }
                    .onDisappear { model.endTextEdit() }
            } else {
                Text(caption.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isEditing else { return }
            model.endEditing()
            model.select(caption.id)
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.editingID = caption.id })
        .help("Kliknij dwukrotnie, aby poprawić tekst")
        .contextMenu {
            Button("Popraw tekst") {
                model.select(caption.id)
                model.editingID = caption.id
            }
            Button("Podziel") { model.split(caption.id) }.disabled(!model.canSplit(caption.id))
            Button("Połącz z następnym") { model.mergeWithNext(caption.id) }.disabled(!model.canMerge(caption.id))
            Divider()
            Button("Usuń", role: .destructive) { model.delete(caption.id) }
        }
        .onChange(of: caption.text) { _, text in
            // Podczas pisania różnią się tylko odstępami; inna treść oznacza podział, łączenie albo cofnięcie.
            if draft.split(whereSeparator: \.isWhitespace).joined(separator: " ") != text { draft = text }
        }
        .onChange(of: draft) { _, text in if isEditing { model.updateText(caption.id, text) } }
        .onChange(of: isFocused) { _, focused in if !focused, isEditing { model.editingID = nil } }
    }

    private var background: Color {
        if isSelected { return .accentColor.opacity(0.22) }
        return model.activeCaptionID == caption.id ? .primary.opacity(0.09) : .clear
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button("Popraw tekst", systemImage: "pencil") { model.editingID = caption.id }
                .help("Popraw tekst (Return)")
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
