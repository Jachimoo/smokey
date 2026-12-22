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
                .frame(minWidth: 1040, minHeight: 620)
                .onOpenURL { model.open($0) }
        }
        .defaultSize(width: 1280, height: 780)
        .commands { AppCommands(model: model) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let space = event.charactersIgnoringModifiers == " "
            let plain = event.modifierFlags.intersection([.command, .option, .control]).isEmpty
            guard space, plain, AppModel.shared.videoURL != nil, event.window?.attachedSheet == nil,
                event.window is NSPanel == false, !(event.window?.firstResponder is NSText)
            else { return event }
            AppModel.shared.togglePlayback()
            return nil
        }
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
        CommandGroup(replacing: .undoRedo) {
            Button("Cofnij") { model.undo() }.keyboardShortcut("z")
            Button("Ponów") { model.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
    }
}
