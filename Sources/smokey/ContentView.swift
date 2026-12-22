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
            "Something went wrong",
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

    var body: some ToolbarContent {
        @Bindable var model = model
        ToolbarItem(placement: .navigation) {
            Button("Open", systemImage: "folder") { model.chooseFile() }
                .help("Open a video or project")
                .disabled(model.isBusy)
        }
        if model.videoURL != nil {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Spoken language", selection: $model.language) {
                    Text("Detect language").tag(String?.none)
                    Divider()
                    ForEach(SpeechLanguage.codes, id: \.self) { Text(SpeechLanguage.name($0)).tag(String?.some($0)) }
                }
                .help("Language spoken in the video")
                Button("Transcribe", systemImage: "waveform") { model.transcribe() }
                    .labelStyle(.titleAndIcon)
                    .help("Recognize speech and create captions")
                Menu("Export", systemImage: "square.and.arrow.up") {
                    Button("MP4 Video with Captions…") { model.exportVideo() }
                    Button("SRT File…") { model.exportSRT() }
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
            Text("Drop a video here").font(.title2.weight(.semibold))
            Text("MP4 or MOV. Everything happens on this Mac.").foregroundStyle(.secondary)
            Button("Choose File…") { model.chooseFile() }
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
                            Text("No captions yet. Create them from speech, or double-click here to write your own.")
                                .foregroundStyle(.secondary)
                                .allowsHitTesting(false)
                            Button("Transcribe") { model.transcribe() }.buttonStyle(.borderedProminent)
                        }
                        .frame(height: TimelineNSView.captionsHeight)
                        .padding(.bottom, 18)
                    }
                }
        }
    }
}

/// Tools for the selected caption.
struct EditTools: View {
    @Environment(AppModel.self) private var model
    @State private var showsSegmentation = false

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 12) {
            Button("Add", systemImage: "plus") { model.addCaption(at: model.clock.time) }
                .disabled(!model.canAddCaption(at: model.clock.time))
                .help("Add a caption at the playhead (⌘N)")
            Button("Cut", systemImage: "scissors") { model.cut() }
                .disabled(!model.canCut)
                .help("Cut the caption at the playhead (B)")
            Button("Merge", systemImage: "arrow.triangle.merge") {
                if let id = model.selection { model.mergeWithNext(id) }
            }
            .disabled(!(model.selection.map(model.canMerge) ?? false))
            .help("Merge the selected caption with the next one (⌘J)")
            Button("Delete", systemImage: "trash") { model.deleteSelection() }
                .disabled(model.selectedCaption == nil)
                .help("Delete the selected word or caption (⌫)")
            Button("Split…", systemImage: "text.alignleft") { showsSegmentation = true }
                .disabled(model.captions.isEmpty)
                .help("How many words and lines one caption can have")
                .popover(isPresented: $showsSegmentation) {
                    VStack(alignment: .leading, spacing: 12) {
                        Stepper("Words per caption: \(model.segmentation.maxWords)", value: $model.segmentation.maxWords, in: 1...12)
                        Stepper("Lines per caption: \(model.segmentation.maxLines)", value: $model.segmentation.maxLines, in: 1...3)
                        Button("Split All Again") {
                            model.resegment()
                            showsSegmentation = false
                        }
                        Text("Your text edits and styles stay.").font(.caption).foregroundStyle(.secondary)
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
            .help("Play or pause (space)")
            .accessibilityLabel(model.clock.isPlaying ? "Pause" : "Play")
            Text(verbatim: "\(TimeText.format(model.clock.time)) / \(TimeText.format(model.duration))")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
            Picker("Preview size", selection: $model.previewZoom) {
                Text("Fit").tag(Double?.none)
                Divider()
                ForEach(PreviewNSView.zoomLevels, id: \.self) { level in
                    Text(verbatim: level.formatted(.percent.precision(.fractionLength(0...1)))).tag(Double?.some(level))
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .help("Preview size. At 100% one pixel of the video is one pixel of the screen.")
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
            .help("Timeline zoom. You can also pinch on the trackpad.")
            .accessibilityLabel("Timeline zoom")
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
                Button("Cancel") { model.cancel() }
            }
        } else if let url = model.exportedURL {
            bar {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Saved “\(url.lastPathComponent)”").lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Show in Finder") { model.revealExport() }
                Button("Close") { model.dismissExport() }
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
    static let separator = Locale.current.decimalSeparator ?? "."

    static func format(_ seconds: Double) -> String {
        let total = Int((max(0, seconds) * 100).rounded())
        return String(format: "%d:%02d%@%02d", total / 6000, total / 100 % 60, separator, total % 100)
    }
}
