import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct SermonEditApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = EditorModel()

    init() {
        Brand.registerFonts()   // Cormorant Garamond, before any view draws
    }

    var body: some Scene {
        Window("SermonEdit", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 1100, minHeight: 720)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onAppear {
                    KeyboardShortcuts.install(model: model)
                    appDelegate.attach(model)
                }
                .task { await UpdateChecker.shared.checkAtLaunchIfDue() }
        }
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { openSettings() }
            }
            CommandGroup(replacing: .newItem) {
                Button("New Project from Video…") { presentNewProjectPanel(model: model) }
                    .keyboardShortcut("n")
                Button("Open Project…") { presentOpenProjectPanel(model: model) }
                    .keyboardShortcut("o")
                Menu("Open Recent") {
                    ForEach(model.recentProjects, id: \.self) { url in
                        Button(url.deletingPathExtension().lastPathComponent) {
                            Task { await model.openProject(at: url) }
                        }
                    }
                    if !model.recentProjects.isEmpty { Divider() }
                    Button("Clear Menu") { model.clearRecentProjects() }
                        .disabled(model.recentProjects.isEmpty)
                }
            }
            CommandGroup(replacing: .help) {
                Button("SermonEdit Help") { NSWorkspace.shared.open(URL(string: "https://github.com/\(UpdateChecker.repository)#readme")!) }
                Button("Release Notes") { UpdateChecker.shared.openReleasePage() }
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { model.save() }
                    .keyboardShortcut("s")
                    .disabled(!model.hasVideo)
                Button("Save As…") { model.saveAs() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(!model.hasVideo)
            }
        }

        Settings {
            SettingsView()
        }
    }

    /// Opens SermonEdit ▸ Settings… (the Updates section).
    private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private weak var model: EditorModel?
    /// Files opened before the window was ready (double-clicked to launch the app).
    private var pending: [URL] = []

    @MainActor
    func attach(_ model: EditorModel) {
        self.model = model
        let urls = pending
        pending = []
        if let url = urls.last { Task { await model.open(url) } }
    }

    /// Double-clicking a .sermonedit project (or dropping a video on the Dock icon).
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            guard let url = urls.last else { return }
            if let model { Task { await model.open(url) } } else { pending.append(url) }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched straight from `swift run` (no app bundle).
        NSApp.setActivationPolicy(.regular)
        // Dark green editor (brand colours), with a neutral surround around the picture.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
func presentNewProjectPanel(model: EditorModel) {
    let panel = NSOpenPanel()
    panel.title = "New Project"
    panel.allowedContentTypes = [.movie, .audiovisualContent]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.message = "Choose a sermon recording (for example from ProPresenter’s recordings folder)"
    if panel.runModal() == .OK, let url = panel.url {
        Task { await model.newProject(fromVideo: url) }
    }
}

@MainActor
func presentOpenProjectPanel(model: EditorModel) {
    let panel = NSOpenPanel()
    panel.title = "Open Project"
    panel.allowedContentTypes = [.sermonEditProject]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.directoryURL = model.projectURL?.deletingLastPathComponent() ?? ProjectFile.defaultFolder
    panel.message = "Choose a SermonEdit project"
    if panel.runModal() == .OK, let url = panel.url {
        Task { await model.openProject(at: url) }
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
