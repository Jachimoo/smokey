import SmokeyCore
import SwiftUI

@main
struct SmokeyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("smokey", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 1040, minHeight: 700)
                .onOpenURL { model.open($0) }
        }
        .defaultSize(width: 1280, height: 860)
        .commands { AppCommands(model: model) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { Self.handleKey(event) == nil } ? nil : event
        }
    }

    @MainActor static func handleKey(_ event: NSEvent) -> NSEvent? {
        let model = AppModel.shared
        let plain = event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        // Panele, takie jak próbnik kolorów, przepuszczają skróty; okna zapisu i pola tekstowe nie.
        guard plain, model.videoURL != nil, model.editing == nil, NSApp.modalWindow == nil, event.window?.attachedSheet == nil,
            !(event.window?.firstResponder is NSText), !(event.window is NSSavePanel)
        else { return event }
        switch event.keyCode {
        case 49: if !event.isARepeat { model.togglePlayback() }
        case 123: model.step(frames: -1)
        case 124: model.step(frames: 1)
        case 126: model.selectNeighbour(-1)
        case 125: model.selectNeighbour(1)
        case 11 where !(event.window is NSPanel): model.cut()
        case 53 where model.selection != nil: model.selection = nil
        case 51 where model.selection != nil && !(event.window is NSPanel),
            117 where model.selection != nil && !(event.window is NSPanel):
            model.deleteSelection()
        case 36:
            guard let selection = model.selection else { return event }
            model.edit(selection, word: model.selectedWord)
        default: return event
        }
        return nil
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if AppModel.shared.confirmDiscard() { return .terminateNow }
        sender.windows.first { $0.identifier?.rawValue == "main" }?.makeKeyAndOrderFront(nil)
        return .terminateCancel
    }
}

struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Otwórz film lub projekt…") { model.chooseFile() }
                .keyboardShortcut("o")
                .disabled(model.isBusy)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Zapisz projekt") { model.saveProject() }
                .keyboardShortcut("s")
                .disabled(model.videoURL == nil)
            Button("Zapisz projekt jako…") { model.saveProject(asNew: true) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(model.videoURL == nil)
        }
        CommandGroup(replacing: .importExport) {
            Button("Eksportuj film MP4…") { model.exportVideo() }
                .keyboardShortcut("e")
                .disabled(!model.canExport)
            Button("Eksportuj napisy SRT…") { model.exportSRT() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model.captions.isEmpty)
        }
        CommandMenu("Napis") {
            Button("Dodaj przy głowicy") { model.addCaption(at: model.clock.time) }
                .keyboardShortcut("n")
                .disabled(!model.canAddCaption(at: model.clock.time))
            Divider()
            Button("Zacznij w miejscu odtwarzania") {
                if let id = model.selection { model.setTimes(id, start: model.clock.time) }
            }
            .keyboardShortcut("[")
            Button("Zakończ w miejscu odtwarzania") {
                if let id = model.selection { model.setTimes(id, end: model.clock.time) }
            }
            .keyboardShortcut("]")
            Divider()
            Button("Tnij przy głowicy") { model.cut() }.keyboardShortcut("b").disabled(!model.canCut)
            Button("Połącz z następnym") { if let id = model.selection { model.mergeWithNext(id) } }.keyboardShortcut("j")
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Cofnij") { model.undo() }.keyboardShortcut("z")
            Button("Ponów") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
    }
}
