// What the list view and the icon view share: renaming, dropping, keys and the right-click menu.

import AppKit
import QuickLookThumbnailing
import QuickLookUI

@MainActor
class FileListController: NSObject, NSTextFieldDelegate, QLPreviewPanelDataSource {
    let tab: BrowserTab
    let browser: Browser
    private(set) var shown: [FileItem] = []
    private(set) var isUpdating = false
    private var editing: FileItem?
    private var cancelled = false
    private var observer: NSObjectProtocol?
    private var typed = ""
    private var typedAt = Date.distantPast

    init(tab: BrowserTab, browser: Browser) {
        self.tab = tab
        self.browser = browser
        super.init()
        // Items that were cut are dimmed.
        observer = NotificationCenter.default.addObserver(forName: .clipboardChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.redraw() }
        }
    }

    deinit { if let observer = observer { NotificationCenter.default.removeObserver(observer) } }

    // The two views fill these in.
    var listView: NSView? { return nil }
    func reloadList() {}
    func select(_ rows: [Int]) {}
    func scroll(to row: Int) {}
    func nameField(at row: Int) -> NSTextField? { return nil }
    func prepareUpdate() {}

    private func selectRows() { select(shown.indices.filter { tab.selection.contains(shown[$0].id) }) }

    func redraw() {
        guard editing == nil else { return }
        isUpdating = true
        reloadList()
        selectRows()
        isUpdating = false
    }

    func update() {
        guard listView != nil, editing == nil else { return }
        isUpdating = true
        prepareUpdate()
        let isNew = shown != tab.items
        if isNew {
            shown = tab.items
            reloadList()
        }
        selectRows()
        isUpdating = false
        if isNew, let row = shown.firstIndex(where: { tab.selection.contains($0.id) }) { scroll(to: row) }
        if let path = tab.renaming {
            // Changing published state is not allowed during a view update.
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.tab.renaming == path else { return }
                self.tab.renaming = nil
                if let row = self.shown.firstIndex(where: { $0.id == path }) { self.beginRename(row) }
            }
        }
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible,
           QLPreviewPanel.shared().dataSource === self {
            QLPreviewPanel.shared().reloadData()
        }
    }

    func selectionChanged(_ rows: [Int]) {
        guard !isUpdating else { return }
        tab.selection = Set(rows.compactMap { shown.indices.contains($0) ? shown[$0].id : nil })
    }

    func open(_ row: Int) {
        guard shown.indices.contains(row) else { return }
        browser.open(tab.selection.contains(shown[row].id) ? tab.selected : [shown[row]])
    }

    func isDimmed(_ item: FileItem) -> Bool { return Clipboard.isCut(item.url) || item.name.hasPrefix(".") }

    // MARK: Renaming

    func renameSelected() {
        guard !tab.isTrash, let row = shown.firstIndex(where: { tab.selection.contains($0.id) }) else { return }
        beginRename(row)
    }

    private func beginRename(_ row: Int) {
        guard shown.indices.contains(row) else { return }
        scroll(to: row)
        guard let field = nameField(at: row) else { return }
        let item = shown[row]
        editing = item
        cancelled = false
        field.delegate = self
        field.isEditable = true
        guard field.window?.makeFirstResponder(field) == true else {
            editing = nil
            field.isEditable = false
            return
        }
        // Leave the file ending out of the selection, as people rarely want to change it.
        let base = item.isFolder ? item.name : (item.name as NSString).deletingPathExtension
        field.currentEditor()?.selectedRange = NSRange(location: 0, length: (base as NSString).length)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.cancelOperation(_:)) else { return false }
        cancelled = true
        listView?.window?.makeFirstResponder(listView)
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let item = editing, let field = notification.object as? NSTextField else { return }
        editing = nil
        field.isEditable = false
        let name = field.stringValue
        field.stringValue = item.name
        // Return ends the editing without moving the keyboard back to the list.
        if (notification.userInfo?["NSTextMovement"] as? Int) == NSTextMovement.return.rawValue {
            DispatchQueue.main.async { [weak self] in self?.listView?.window?.makeFirstResponder(self?.listView) }
        }
        if !cancelled, name != item.name { browser.rename(item, to: name) }
        update()
    }

    // MARK: Dropping

    /// The folder under the pointer, or else the folder that is open.
    func dropFolder(_ row: Int?) -> URL? {
        if tab.isTrash { return nil }
        if let row = row, shown.indices.contains(row), shown[row].isFolder { return shown[row].url }
        return tab.isSearching ? nil : tab.folder
    }

    func draggedURLs(_ info: NSDraggingInfo) -> [URL] {
        return info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                   options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    func dropOperation(_ info: NSDraggingInfo, on folder: URL?) -> NSDragOperation {
        let urls = draggedURLs(info)
        guard let folder = folder, let first = urls.first, !urls.contains(where: { $0.path == folder.path }) else { return [] }
        let allowed = info.draggingSourceOperationMask
        if NSEvent.modifierFlags.contains(.option) || !allowed.contains(.move) {
            return allowed.contains(.copy) ? .copy : []
        }
        // As in Windows: move on the same disk, copy to another.
        guard FileOps.onSameVolume(first, folder) else { return .copy }
        return urls.allSatisfy { FileOps.sameFolder($0.deletingLastPathComponent(), folder) } ? [] : .move
    }

    func acceptDrop(_ info: NSDraggingInfo, on folder: URL?) -> Bool {
        let operation = dropOperation(info, on: folder), urls = draggedURLs(info)
        guard let folder = folder, operation != [] else { return false }
        // Let the drag finish before a question can appear.
        DispatchQueue.main.async { self.browser.drop(urls, on: folder, copying: operation == .copy) }
        return true
    }

    // MARK: Quick Look

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { return tab.selected.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        let items = tab.selected
        return items.indices.contains(index) ? items[index].url as NSURL : nil
    }

    func togglePreview() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { panel.orderOut(nil) } else if !tab.selection.isEmpty { panel.makeKeyAndOrderFront(nil) }
    }

    // MARK: Keys

    /// The Windows keys (F2, Delete, Backspace, Ctrl+C…) next to the usual Mac ones.
    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == .control {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": browser.copy()
            case "x": browser.copy(cutting: true)
            case "v": browser.paste()
            case "a": listView?.perform(#selector(NSResponder.selectAll(_:)), with: nil)
            case "z": Worker.shared.undo()
            case "t": browser.newTab()
            case "w": browser.close(tab)
            default: return false
            }
            return true
        }
        switch (event.keyCode, flags) {
        case (36, []), (76, []), (125, .command): if !tab.selected.isEmpty { browser.open(tab.selected) }   // Return
        case (120, _): renameSelected()                                     // F2
        case (96, _): tab.reload()                                          // F5
        case (117, _), (51, .command): browser.trash()                      // Delete
        case (51, []), (123, .option): tab.goBack()                         // Backspace
        case (49, []) where typed.isEmpty || Date().timeIntervalSince(typedAt) > 1: togglePreview()     // Space
        case (124, .option): tab.goForward()
        case (126, .option), (126, .command): tab.goUp()
        default: return false
        }
        return true
    }

    /// Typing the start of a name selects it. The table has this built in; the icon view does not.
    func typeSelect(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let text = event.characters, let first = text.unicodeScalars.first,
              !CharacterSet.controlCharacters.contains(first), !(0xF700...0xF8FF).contains(first.value) else { return false }
        typed = Date().timeIntervalSince(typedAt) > 1 ? text : typed + text
        typedAt = Date()
        if let row = shown.firstIndex(where: { $0.name.range(of: typed, options: [.anchored, .caseInsensitive]) != nil }) {
            tab.selection = [shown[row].id]
            scroll(to: row)
        }
        return true
    }

    // MARK: Right-click menu

    func menu(forRow row: Int) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String? = nil, enabled: Bool = true, to target: NSMenu? = nil, _ action: @escaping () -> Void) {
            let item = ActionMenuItem(title, action)
            item.isEnabled = enabled
            if let symbol = symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            (target ?? menu).addItem(item)
        }
        func line() { menu.addItem(.separator()) }
        let browser = self.browser, tab = self.tab
        let canPaste = !Clipboard.urls.isEmpty

        if tab.isTrash {
            let known = shown.indices.contains(row)
            if known {
                add("Put Back", "arrow.uturn.backward") { browser.putBack() }
                add("Cut", "scissors") { browser.copy(cutting: true) }
                line()
                add("Properties", "info.circle") { browser.showProperties() }
                line()
            }
            add("Empty Trash…", "trash.slash", enabled: !shown.isEmpty) { browser.emptyTrash() }
            return menu
        }
        guard shown.indices.contains(row) else {
            add("New Folder", "folder.badge.plus") { browser.newFolder() }
            add("New Text File", "doc.badge.plus") { browser.newTextFile() }
            line()
            add("Paste", "doc.on.clipboard", enabled: canPaste) { browser.paste() }
            line()
            add("Refresh", "arrow.clockwise") { tab.reload() }
            add("Open in Terminal", "terminal") { browser.openInTerminal() }
            add("Copy as Path", "link") { browser.copyPath() }
            line()
            add("Properties", "info.circle") { browser.showProperties() }
            return menu
        }
        let item = shown[row]
        let items = tab.selected
        add("Open", "arrow.up.forward.square") { browser.open(items) }
        if items.count == 1, item.isFolder {
            add("Open in New Tab", "plus.square.on.square") { browser.newTab(.folder(item.url)) }
            let pinned = Library.shared.pins.contains(item.url.path)
            add(pinned ? "Unpin from Quick Access" : "Pin to Quick Access", pinned ? "pin.slash" : "pin") {
                Library.shared.togglePin(item.url)
            }
        } else if items.count == 1 {
            let apps = NSWorkspace.shared.urlsForApplications(toOpen: item.url).prefix(12)
            if !apps.isEmpty {
                let submenu = NSMenu()
                for app in apps {
                    add(app.deletingPathExtension().lastPathComponent, to: submenu) {
                        NSWorkspace.shared.open([item.url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                    }
                }
                let parent = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
                parent.submenu = submenu
                menu.addItem(parent)
            }
        }
        if tab.isSearching, items.count == 1 {
            add("Open File Location", "folder") {
                tab.go(.folder(item.url.deletingLastPathComponent()))
                tab.reveal([item.url])
            }
        }
        line()
        add("Cut", "scissors") { browser.copy(cutting: true) }
        add("Copy", "doc.on.doc") { browser.copy() }
        add("Paste", "doc.on.clipboard", enabled: canPaste) {
            browser.paste(into: items.count == 1 && item.isFolder ? item.url : nil)
        }
        line()
        add("Rename", "pencil", enabled: items.count == 1) { [weak self] in self?.renameSelected() }
        add("Delete", "trash") { browser.trash() }
        line()
        add("Compress to ZIP", "archivebox") { browser.compress() }
        add("Copy as Path", "link") { browser.copyPath() }
        add("Show in Finder", "macwindow") { NSWorkspace.shared.activateFileViewerSelecting(items.map { $0.url }) }
        line()
        add("Properties", "info.circle") { browser.showProperties() }
        return menu
    }
}

final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() { handler() }
}

// MARK: - Thumbnails

/// Small pictures of files, made by the system and kept in memory.
@MainActor
enum Thumbnails {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 600
        return cache
    }()

    /// Calls back at once with a remembered picture, or later with a new one. Not at all if there is none.
    static func load(_ item: FileItem, side: CGFloat, _ done: @escaping (NSImage) -> Void) {
        guard !item.isFolder else { return }
        let key = "\(item.url.path)|\(item.modified?.timeIntervalSince1970 ?? 0)|\(Int(side))" as NSString
        if let image = cache.object(forKey: key) { return done(image) }
        let request = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: side, height: side),
                                                   scale: NSScreen.main?.backingScaleFactor ?? 2,
                                                   representationTypes: .thumbnail)
        // Documents get a page edge, or a white page would vanish on the white background.
        let kind = FileKind.of(item.name)
        request.iconMode = kind != .images && kind != .videos
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { result, _ in
            guard let image = result?.nsImage else { return }
            DispatchQueue.main.async {
                cache.setObject(image, forKey: key)
                done(image)
            }
        }
    }
}
