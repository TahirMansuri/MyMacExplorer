import AppKit
import SwiftUI

@main
struct ExplorerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            ExplorerWindow()
        }
        .handlesExternalEvents(matching: [])        // folders open as tabs, not as new windows
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 680)
        .commands { ExplorerCommands() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false       // the app has its own tabs
    }

    /// Folders dropped on the app's Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        let folders = urls.filter { FileOps.isPlainFolder($0) }
        MainActor.assumeIsolated { Library.shared.waiting += folders }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { return true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let busy = MainActor.assumeIsolated { Worker.shared.running.first }
        guard let title = busy else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Files are still being changed"
        alert.informativeText = title + "\nQuitting now can leave a copy unfinished."
        alert.addButton(withTitle: "Keep Working")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
}

struct ExplorerCommands: Commands {
    @FocusedObject private var browser: Browser?
    @ObservedObject private var library = Library.shared
    @ObservedObject private var worker = Worker.shared

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Tab") { browser?.newTab() }.keyboardShortcut("t")
            Button("New Folder") { browser?.newFolder() }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("New Text File") { browser?.newTextFile() }
        }
        CommandGroup(replacing: .saveItem) {
            Button("Close Tab") {
                if let browser = browser { browser.close(browser.tab) } else { NSApp.keyWindow?.performClose(nil) }
            }
            .keyboardShortcut("w")
            Divider()
            Button("Properties") { browser?.showProperties() }.keyboardShortcut("i")
        }
        CommandGroup(replacing: .undoRedo) {
            Button(worker.history.last.map { "Undo " + $0.name } ?? "Undo") {
                // While a name is being typed, ⌘Z belongs to the text.
                if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
                    text.undoManager?.undo()
                } else {
                    worker.undo()
                }
            }
            .keyboardShortcut("z")
        }
        CommandGroup(before: .toolbar) {
            Toggle("Show Hidden Files", isOn: $library.showHidden)
                .keyboardShortcut(".", modifiers: [.command, .shift])
            Picker("View", selection: $library.viewMode) {
                ForEach(ViewMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            Toggle("Show Preview Pane", isOn: $library.showPreview)
                .keyboardShortcut("p", modifiers: [.command, .option])
            Button("Refresh") { browser?.tab.reload() }.keyboardShortcut("r")
            Divider()
        }
        CommandMenu("Go") {
            Button("Back") { browser?.tab.goBack() }.keyboardShortcut("[")
            Button("Forward") { browser?.tab.goForward() }.keyboardShortcut("]")
            Button("Up") { browser?.tab.goUp() }.keyboardShortcut(.upArrow, modifiers: .command)
            Divider()
            Button("This Mac") { browser?.tab.go(.home) }.keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Next Tab") { browser?.switchTab(1) }.keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { browser?.switchTab(-1) }.keyboardShortcut("[", modifiers: [.command, .shift])
        }
    }
}
