import AVFoundation
import AppKit
import SmokeyCore
import Observation
import UniformTypeIdentifiers

/// A separate object, so a clock tick refreshes only the transport bar and not the whole window.
@MainActor @Observable
final class PlaybackClock {
    var time = 0.0
    var isPlaying = false
}

struct Activity {
    var title: LocalizedStringResource
    var fraction: Double?
}

/// Text being typed on the timeline: a whole caption or one of its words.
struct TextEditing: Equatable {
    var caption: Caption.ID
    var word: Int?
}

enum StyleScope {
    case film, caption
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var videoURL: URL?
    private(set) var info: VideoInfo?
    private(set) var captions: [Caption] = []
    private(set) var style = SubtitleStyle.default
    private(set) var activity: Activity?
    private(set) var activeCaptionID: Caption.ID?
    private(set) var exportedURL: URL?
    var segmentation = SegmentationOptions()
    var language: String? = SpeechLanguage.initial
    var selection: Caption.ID? {
        didSet {
            guard selection != oldValue else { return }
            selectedWord = nil
            lastStyleChange = .distantPast
            styleScope = selectedCaption?.style == nil ? .film : .caption
        }
    }
    /// The size of the preview relative to the video's pixels, or nil to fit the window.
    var previewZoom: Double?
    var styleScope = StyleScope.film { didSet { lastStyleChange = .distantPast } }
    private(set) var selectedWord: Int?
    private(set) var editing: TextEditing?
    private(set) var peaks: [Float] = []
    /// Timeline scale in points per second.
    var timelineScale = 170.0
    var errorMessage: String?

    let clock = PlaybackClock()
    @ObservationIgnored let player = AVPlayer()

    @ObservationIgnored private let transcriber = Transcriber()
    @ObservationIgnored private let history = UndoManager()
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var jobID = 0
    @ObservationIgnored private var projectURL: URL?
    @ObservationIgnored private var savedState: Snapshot?
    @ObservationIgnored private var textEdit: (baseline: Caption, registered: Bool)?
    @ObservationIgnored private var isPlacementRegistered = false
    @ObservationIgnored private var drag: (baseline: [Caption], registered: Bool)?
    @ObservationIgnored private var peaksTask: Task<Void, Never>?
    @ObservationIgnored private var lastStyleChange = Date.distantPast
    @ObservationIgnored private var seekTarget: Double?
    @ObservationIgnored private var isSeeking = false

    private struct Snapshot: Equatable {
        var captions: [Caption]
        var style: SubtitleStyle
    }

    private init() {
        player.actionAtItemEnd = .pause
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
    }

    var isBusy: Bool { activity != nil }
    var canExport: Bool { !captions.isEmpty && !isBusy }
    var duration: Double { info?.duration.seconds ?? 0 }
    var canvas: CGSize { info?.displaySize ?? CGSize(width: 1920, height: 1080) }
    var selectedIndex: Int? { captions.firstIndex { $0.id == selection } }
    var selectedCaption: Caption? { selectedIndex.map { captions[$0] } }

    /// Set by the preview, which alone knows the size that fits the window.
    @ObservationIgnored var shownZoom: () -> Double = { 1 }

    func stepZoom(_ direction: Int) {
        let shown = previewZoom ?? shownZoom()
        let levels = PreviewNSView.zoomLevels
        let next = direction > 0 ? levels.first { $0 > shown + 0.001 } : levels.last { $0 < shown - 0.001 }
        if let next { previewZoom = next }
    }

    // MARK: Playback

    private func tick(_ time: Double) {
        clock.isPlaying = player.rate != 0
        guard seekTarget == nil else { return }
        clock.time = time
        updateActiveCaption()
    }

    private func updateActiveCaption() {
        let active = captions.index(at: clock.time).map { captions[$0].id }
        if active != activeCaptionID { activeCaptionID = active }
    }

    func togglePlayback() {
        if player.rate != 0 {
            player.pause()
        } else {
            if clock.time >= duration - 0.05 { seek(to: 0) }
            player.play()
        }
        clock.isPlaying = player.rate != 0
    }

    /// Newer requests replace older ones, which keeps scrubbing smooth.
    func seek(to time: Double) {
        let target = min(max(0, time), max(0, duration - 0.01))
        clock.time = target
        seekTarget = target
        updateActiveCaption()
        performSeek()
    }

    private func performSeek() {
        guard !isSeeking, let target = seekTarget else { return }
        isSeeking = true
        player.seek(to: CMTime(seconds: target, preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero) {
            [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSeeking = false
                if self.seekTarget == target { self.seekTarget = nil } else { self.performSeek() }
            }
        }
    }

    func select(_ id: Caption.ID) {
        selection = id
        guard let index = selectedIndex, !captions[index].contains(clock.time) else { return }
        player.pause()
        seek(to: captions[index].start + 0.001)
    }

    func selectWord(_ word: Int, in id: Caption.ID) {
        selection = id
        guard let index = selectedIndex, captions[index].words.indices.contains(word) else { return }
        if word != selectedWord { lastStyleChange = .distantPast }
        selectedWord = word
        if player.rate == 0 { seek(to: captions[index].highlightWindow(for: word).lowerBound + 0.001) }
    }

    func step(frames: Int) {
        player.pause()
        seek(to: clock.time + Double(frames) / Double(max(1, info?.frameRate ?? 30)))
    }

    // MARK: Files

    static let videoTypes: [UTType] = [.mpeg4Movie, .quickTimeMovie]

    func chooseFile() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.videoTypes + [.json]
        panel.message = String(localized: "Choose an MP4 or MOV video, or a saved JSON project")
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        guard !isBusy else { return }
        guard let type = UTType(filenameExtension: url.pathExtension),
            type == .json || Self.videoTypes.contains(where: type.conforms)
        else {
            errorMessage = SmokeyError.unreadableFile(url.lastPathComponent).localizedDescription
            return
        }
        guard confirmDiscard() else { return }
        if type == .json { openProject(url) } else { load(video: url, project: nil, projectURL: nil) }
    }

    private func openProject(_ url: URL) {
        do {
            let project = try Project.load(from: url)
            if let video = project.locateVideo(projectURL: url) {
                load(video: video, project: project, projectURL: url)
                return
            }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = Self.videoTypes
            panel.message = String(localized: "Could not find the video “\(URL(filePath: project.videoPath).lastPathComponent)”. Show where it is now.")
            if panel.runModal() == .OK, let video = panel.url { load(video: video, project: project, projectURL: url) }
        } catch let error as SmokeyError {
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = String(localized: "“\(url.lastPathComponent)” is not a valid project.")
        }
    }

    private func load(video url: URL, project: Project?, projectURL: URL?) {
        run("Opening video…") { [self] _ in
            let info = try await VideoInfo.load(url)
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw SmokeyError.noVideoTrack
            }
            try Task.checkCancellation()
            let item = AVPlayerItem(asset: asset)
            item.videoComposition = info.composition(track: track)
            player.replaceCurrentItem(with: item)
            self.info = info
            videoURL = url
            self.projectURL = projectURL
            captions = project?.captions ?? []
            if let project {
                style = project.style
                segmentation = project.segmentation
                language = project.language
            }
            exportedURL = nil
            selection = nil
            textEdit = nil
            editing = nil
            loadPeaks(url)
            history.removeAllActions()
            savedState = Snapshot(captions: captions, style: style)
            seek(to: 0)
        }
    }

    private func loadPeaks(_ url: URL) {
        peaks = []
        peaksTask?.cancel()
        peaksTask = Task {
            let loaded = await Task.detached(priority: .utility) {
                (try? await AudioExtractor.peaks(from: url, perSecond: Self.peaksPerSecond)) ?? []
            }.value
            if !Task.isCancelled, videoURL == url { peaks = loaded }
        }
    }

    nonisolated static let peaksPerSecond = 100

    func saveProject(asNew: Bool = false) {
        endEditing()
        guard let videoURL else { return }
        var target = asNew ? nil : projectURL
        if target == nil { target = askForDestination(type: .json, suffix: "", folder: videoURL) }
        guard let target else { return }
        do {
            try Project(video: videoURL, language: language, segmentation: segmentation, style: style, captions: captions)
                .save(to: target)
            projectURL = target
            savedState = Snapshot(captions: captions, style: style)
        } catch {
            errorMessage = String(localized: "Could not save the project: \(error.localizedDescription)")
        }
    }

    func confirmDiscard() -> Bool {
        endEditing()
        guard videoURL != nil, !captions.isEmpty, savedState != Snapshot(captions: captions, style: style) else { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "Your captions have unsaved changes")
        alert.informativeText = String(localized: "If you don’t save the project, the changes will be lost.")
        alert.addButton(withTitle: String(localized: "Save Project"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Don’t Save"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            saveProject()
            return savedState == Snapshot(captions: captions, style: style)
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    private(set) var isRestarting = false

    func offerRestart() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Restart smokey to change the language")
        if videoURL != nil { alert.informativeText = String(localized: "The current video will open again.") }
        alert.addButton(withTitle: String(localized: "Restart Now"))
        alert.addButton(withTitle: String(localized: "Later"))
        guard alert.runModal() == .alertFirstButtonReturn, confirmDiscard() else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        let finish: @Sendable (NSRunningApplication?, Error?) -> Void = { _, error in
            Task { @MainActor in
                if let error {
                    self.errorMessage = error.localizedDescription
                } else {
                    self.isRestarting = true
                    NSApp.terminate(nil)
                }
            }
        }
        if let file = projectURL ?? videoURL {
            NSWorkspace.shared.open(
                [file], withApplicationAt: Bundle.main.bundleURL, configuration: configuration, completionHandler: finish)
        } else {
            NSWorkspace.shared.openApplication(
                at: Bundle.main.bundleURL, configuration: configuration, completionHandler: finish)
        }
    }

    private func askForDestination(type: UTType, suffix: String, folder video: URL) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.directoryURL = video.deletingLastPathComponent()
        panel.nameFieldStringValue = video.deletingPathExtension().lastPathComponent + suffix
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    // MARK: Background work

    private func run(
        _ title: LocalizedStringResource, fraction: Double? = nil,
        _ work: @escaping @MainActor (_ report: @escaping @Sendable (Activity) -> Void) async throws -> Void
    ) {
        let previous = job
        jobID += 1
        let id = jobID
        activity = Activity(title: title, fraction: fraction)
        exportedURL = nil
        job = Task {
            await previous?.value
            do {
                try Task.checkCancellation()
                try await work { update in
                    Task { @MainActor in
                        guard self.jobID == id, self.activity != nil else { return }
                        self.activity = update
                    }
                }
            } catch {
                if self.jobID == id, !Task.isCancelled, !(error is CancellationError) {
                    errorMessage = error.localizedDescription
                }
            }
            if self.jobID == id { activity = nil }
        }
    }

    func cancel() {
        job?.cancel()
        jobID += 1
        activity = nil
    }

    func transcribe() {
        guard let videoURL, !isBusy else { return }
        endEditing()
        player.pause()
        let language = language
        SpeechLanguage.remember(language)
        run("Preparing audio…") { [self] report in
            let transcript = try await transcriber.transcribe(url: videoURL, language: language) { stage in
                report(Self.activity(for: stage))
            }
            try Task.checkCancellation()
            mutate {
                self.captions = self.segment(transcript.words)
            }
            selection = nil
        }
    }

    nonisolated private static func activity(for stage: TranscriptionStage) -> Activity {
        switch stage {
        case .extractingAudio: Activity(title: "Preparing audio…")
        case .downloadingModel(let value):
            Activity(title: "Downloading the speech model (1.6 GB, first time only)", fraction: value)
        case .loadingModel: Activity(title: "Loading the model. The first time can take a few minutes…")
        case .detectingLanguage: Activity(title: "Detecting language…")
        case .transcribing(let value): Activity(title: "Transcribing", fraction: value)
        }
    }

    func exportVideo() {
        endEditing()
        guard let videoURL, canExport,
            let target = askForDestination(type: .mpeg4Movie, suffix: " – " + String(localized: "captions"), folder: videoURL)
        else { return }
        player.pause()
        let captions = captions
        let style = style
        run("Exporting video", fraction: 0) { [self] report in
            try await Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                try await Exporter.export(video: videoURL, captions: captions, style: style, to: target) {
                    report(Activity(title: "Exporting video", fraction: $0))
                }
            }.cancellableValue
            exportedURL = target
        }
    }

    func exportSRT() {
        endEditing()
        guard let videoURL, !captions.isEmpty,
            let target = askForDestination(
                type: UTType(filenameExtension: "srt") ?? .plainText, suffix: "", folder: videoURL)
        else { return }
        do {
            try SRT.write(captions, to: target)
            exportedURL = target
        } catch {
            errorMessage = String(localized: "Could not save the captions: \(error.localizedDescription)")
        }
    }

    func revealExport() {
        if let exportedURL { NSWorkspace.shared.activateFileViewerSelecting([exportedURL]) }
    }

    func dismissExport() { exportedURL = nil }

    // MARK: Editing

    private func segment(_ words: [CaptionWord]) -> [Caption] {
        let style = style
        let canvas = canvas
        return Segmenter.segment(words, options: segmentation) {
            CaptionLayout(words: $0, style: style, canvas: canvas).lineCount
        }
    }

    private func mutate(_ change: () -> Void) {
        registerUndo()
        textEdit = nil
        change()
        updateActiveCaption()
    }

    private func registerUndo() {
        lastStyleChange = .distantPast
        let snapshot = Snapshot(captions: captions, style: style)
        history.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerUndo()
                model.textEdit = nil
                model.captions = snapshot.captions
                model.style = snapshot.style
                model.updateActiveCaption()
            }
        }
    }

    private var fieldUndoManager: UndoManager? {
        (window?.firstResponder as? NSTextView)?.undoManager
    }

    func undo() {
        if let field = fieldUndoManager, field.canUndo { return field.undo() }
        endEditing()
        if history.canUndo { history.undo() }
    }

    func redo() {
        if let field = fieldUndoManager, field.canRedo { return field.redo() }
        endEditing()
        if history.canRedo { history.redo() }
    }

    /// keyWindow is nil while the app is in the background, yet a text field can still be active.
    private var window: NSWindow? {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.identifier?.rawValue == "main" }
    }

    func endEditing() {
        window?.makeFirstResponder(nil)
        editing = nil
        textEdit = nil
    }

    func edit(_ id: Caption.ID, word: Int? = nil) {
        endEditing()
        guard let caption = captions.first(where: { $0.id == id }) else { return }
        player.pause()
        select(id)
        selectedWord = word
        textEdit = (caption, false)
        editing = TextEditing(caption: id, word: word)
    }

    /// Continues typing in the neighboring caption.
    func editNeighbour(_ offset: Int) {
        guard let editing, let index = captions.firstIndex(where: { $0.id == editing.caption }) else { return }
        endEditing()
        if captions.indices.contains(index + offset) { edit(captions[index + offset].id) }
    }

    /// Always starts from the state before the edit, so passing states while typing do not spoil the timing.
    func updateText(_ text: String) {
        guard let editing, let edit = textEdit,
            let index = captions.firstIndex(where: { $0.id == editing.caption })
        else { return }
        let updated = editing.word.map { Retimer.replaceWord(edit.baseline, index: $0, text: text) }
            ?? Retimer.retime(edit.baseline, text: text)
        guard updated != captions[index] else { return }
        if !edit.registered {
            registerUndo()
            textEdit?.registered = true
        }
        captions[index] = updated
    }

    func cancelEditing() {
        let changed = textEdit?.registered == true
        endEditing()
        if changed, history.canUndo { history.undo() }
    }

    func setTimes(_ id: Caption.ID, start: Double? = nil, end: Double? = nil) {
        guard let index = captions.firstIndex(where: { $0.id == id }) else { return }
        mutate { captions.resize(at: index, start: start, end: end, duration: duration) }
    }

    // MARK: Timeline

    /// Every move starts from the state before the drag, and the whole drag is one undo step.
    func beginDrag() {
        endEditing()
        drag = (captions, false)
    }

    func updateDrag(_ change: (inout [Caption]) -> Void) {
        guard let drag else { return }
        var updated = drag.baseline
        change(&updated)
        guard updated != captions else { return }
        if !drag.registered {
            registerUndo()
            self.drag?.registered = true
        }
        captions = updated
        updateActiveCaption()
    }

    func endDrag() { drag = nil }

    var highlightedWord: CaptionWord? {
        guard let caption = selectedCaption, let word = selectedWord, caption.words.indices.contains(word)
        else { return nil }
        return caption.words[word]
    }

    /// The word's own highlight, or the one a change starts from.
    var wordHighlight: WordHighlight {
        if let own = highlightedWord?.highlight { return own }
        let style = selectedCaption?.style ?? style
        let inherits = style.highlight != .none && style.highlight != .reveal
        return WordHighlight(mode: inherits ? style.highlight : .color, color: style.highlightColor)
    }

    func setHighlight(_ highlight: WordHighlight?) {
        guard let index = selectedIndex, let word = selectedWord, captions[index].words.indices.contains(word),
            captions[index].words[word].highlight != highlight
        else { return }
        registerContinuousUndo()
        captions[index].words[word].highlight = highlight
    }

    func split(_ id: Caption.ID, beforeWord word: Int) {
        guard let index = captions.firstIndex(where: { $0.id == id }) else { return }
        endEditing()
        mutate { captions.split(at: index, beforeWord: word) }
        selectedWord = nil
    }

    /// The selected caption, or the one under the playhead when that is a different one.
    private var cutIndex: Int? {
        if let index = selectedIndex, captions[index].contains(clock.time) { return index }
        return captions.index(at: clock.time) ?? selectedIndex
    }

    var canCut: Bool { cutIndex.map { captions[$0].words.count > 1 } ?? false }

    func cut() {
        endEditing()
        guard let index = cutIndex, let word = captions.splitPoint(at: index, time: clock.time) else { return }
        mutate { captions.split(at: index, beforeWord: word) }
        selection = captions[index + 1].id
        if !captions[index + 1].contains(clock.time) { select(captions[index + 1].id) }
    }

    static let newCaptionText = String(localized: "New caption")

    func addCaption(at time: Double) {
        endEditing()
        var updated = captions
        guard let index = updated.insert(text: Self.newCaptionText, at: time, duration: duration) else { return }
        mutate { captions = updated }
        edit(captions[index].id)
    }

    func canAddCaption(at time: Double) -> Bool {
        var copy = captions
        return copy.insert(text: "a", at: time, duration: duration) != nil
    }

    func selectNeighbour(_ offset: Int) {
        guard !captions.isEmpty else { return }
        let index: Int
        if let selected = selectedIndex {
            index = selected + offset
        } else if offset > 0 {
            index = captions.firstIndex { $0.end > clock.time } ?? captions.count - 1
        } else {
            index = captions.lastIndex { $0.start <= clock.time } ?? 0
        }
        guard captions.indices.contains(index) else { return }
        select(captions[index].id)
    }

    /// Deletes the selected word, or the whole caption when no word is selected.
    func deleteSelection() {
        guard let id = selection, let index = selectedIndex else { return }
        guard let word = selectedWord, captions[index].words.count > 1 else { return delete(id) }
        endEditing()
        mutate { captions.removeWord(word, at: index) }
        selectedWord = nil
    }

    func canMerge(_ id: Caption.ID) -> Bool { captions.last?.id != id }

    func mergeWithNext(_ id: Caption.ID) {
        endEditing()
        guard let index = captions.firstIndex(where: { $0.id == id }), index + 1 < captions.count else { return }
        mutate { captions.mergeWithNext(at: index) }
        selectedWord = nil
    }

    func delete(_ id: Caption.ID) {
        endEditing()
        guard let index = captions.firstIndex(where: { $0.id == id }) else { return }
        mutate { captions.remove(at: index) }
        selection = nil
    }

    func resegment() {
        endEditing()
        guard !captions.isEmpty else { return }
        mutate {
            let old = captions
            captions = segment(old.flatMap(\.words))
            captions.inheritStyles(from: old)
        }
        selection = nil
    }

    // MARK: Style

    /// The caption the style panel edits, or nil when it edits the whole video.
    private var styledIndex: Int? { styleScope == .caption ? selectedIndex : nil }

    var editedStyle: SubtitleStyle { styledIndex.flatMap { captions[$0].style } ?? style }

    private func setEditedStyle(_ new: SubtitleStyle) {
        if let index = styledIndex { captions[index].style = new } else { style = new }
    }

    func apply(_ preset: StylePreset) {
        endEditing()
        mutate { setEditedStyle(editedStyle.applying(preset)) }
    }

    func setStyle<Value>(_ keyPath: WritableKeyPath<SubtitleStyle, Value>, _ value: Value) {
        registerContinuousUndo()
        var new = editedStyle
        new[keyPath: keyPath] = value
        setEditedStyle(new)
    }

    func resetCaptionStyle() {
        guard let index = selectedIndex, captions[index].style != nil else { return }
        endEditing()
        mutate { captions[index].style = nil }
        styleScope = .film
    }

    /// Moves or rotates the caption on the video. The whole gesture is one undo step.
    func beginPlacement(_ id: Caption.ID) {
        endEditing()
        player.pause()
        clock.isPlaying = false
        if selection != id { select(id) }
        if selectedCaption?.style != nil { styleScope = .caption }
        isPlacementRegistered = false
    }

    func updatePlacement(_ placement: Placement) {
        guard placement != editedStyle.placement else { return }
        if !isPlacementRegistered {
            registerUndo()
            isPlacementRegistered = true
        }
        var new = editedStyle
        new.placement = placement
        setEditedStyle(new)
    }

    func resetPlacement() {
        endEditing()
        var new = editedStyle
        new.horizontalPosition = 0.5
        new.rotation = 0
        mutate { setEditedStyle(new) }
    }

    /// One continuous slider or color picker move is one undo step.
    private func registerContinuousUndo() {
        if Date().timeIntervalSince(lastStyleChange) > 0.7 { registerUndo() }
        lastStyleChange = Date()
    }
}

private extension Task where Failure == Error {
    var cancellableValue: Success {
        get async throws {
            try await withTaskCancellationHandler { try await value } onCancel: { cancel() }
        }
    }
}
