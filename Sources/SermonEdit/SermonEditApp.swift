import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct SermonEditApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = EditorModel()

    init() {
        Brand.registerFonts()   // Marcellus and Josefin Sans, before any view draws
    }

    var body: some Scene {
        Window("SermonEdit", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 1100, minHeight: 720)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onAppear { KeyboardShortcuts.install(model: model) }
        }
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Video…") { presentOpenPanel(model: model) }
                    .keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { model.saveNow() }
                    .keyboardShortcut("s")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched straight from `swift run` (no app bundle).
        NSApp.setActivationPolicy(.regular)
        // Dark navy editor (brand colours), with a neutral surround around the picture.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
func presentOpenPanel(model: EditorModel) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.movie, .audiovisualContent]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.message = "Choose a sermon recording (for example from ProPresenter’s recordings folder)"
    if panel.runModal() == .OK, let url = panel.url {
        Task { await model.open(url) }
    }
}

/// Editor keys. Ignored while typing in a text field.
@MainActor
enum KeyboardShortcuts {
    private static var monitor: Any?
    private static weak var model: EditorModel?

    static func install(model m: EditorModel) {
        model = m
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { handle(event) ? nil : event }
        }
    }

    private static func handle(_ event: NSEvent) -> Bool {
        guard let model, model.hasVideo else { return false }
        if NSApp.keyWindow?.firstResponder is NSText { return false }
        if event.window?.sheetParent != nil || NSApp.keyWindow?.attachedSheet != nil { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control])
        guard mods.isEmpty else { return false }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 123: shift ? model.step(seconds: -1) : model.stepFrames(-1); return true   // ←
        case 124: shift ? model.step(seconds: 1) : model.stepFrames(1); return true     // →
        case 49: model.togglePlay(); return true                                        // space
        case 53 where model.colorPick != nil: model.cancelColorPick(); return true      // esc
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "j": model.step(seconds: -5)
        case "k": model.pause()
        case "l": model.step(seconds: 5)
        case "i": model.setTrimStart()
        case "o": model.setTrimEnd()
        case "x": model.markCut()
        case "c": model.compareOriginal.toggle()
        default: return false
        }
        return true
    }
}
