// The list of files. An AppKit table, because it handles keys, dragging and renaming in place.

import AppKit
import QuickLookUI
import SwiftUI

struct FileTable: NSViewRepresentable {
    @ObservedObject var tab: BrowserTab
    let browser: Browser

    func makeCoordinator() -> Coordinator { return Coordinator(tab: tab, browser: browser) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = ExplorerTable()
        table.coordinator = context.coordinator
        for (key, title, width) in [(SortKey.name, "Name", 340.0), (.modified, "Date modified", 160),
                                    (.kind, "Type", 170), (.size, "Size", 90), (.folder, "Folder", 260)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key.rawValue))
            column.title = title
            column.width = width
            column.minWidth = 60
            column.sortDescriptorPrototype = NSSortDescriptor(key: key.rawValue, ascending: key == .name || key == .kind || key == .folder)
            if key == .size { column.headerCell.alignment = .right }
            column.isHidden = key == .folder
            table.addTableColumn(column)
        }
        table.style = .fullWidth
        table.rowHeight = 28
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = false
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.intercellSpacing = NSSize(width: 10, height: 0)
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked)
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        table.setAccessibilityLabel("Files")
        context.coordinator.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        table.backgroundColor = .clear
        context.coordinator.followWidth(of: scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.update() }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate,
                             QLPreviewPanelDataSource {
        let tab: BrowserTab
        let browser: Browser
        weak var table: ExplorerTable?
        private var shown: [FileItem] = []
        private var isUpdating = false
        private var editing: FileItem?
        private var cancelled = false
        private var observer: NSObjectProtocol?
        private var widthObserver: NSObjectProtocol?

        init(tab: BrowserTab, browser: Browser) {
            self.tab = tab
            self.browser = browser
            super.init()
            // Items that were cut are dimmed.
            observer = NotificationCenter.default.addObserver(forName: .clipboardChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRows() }
            }
        }

        deinit {
            for item in [observer, widthObserver].compactMap({ $0 }) { NotificationCenter.default.removeObserver(item) }
        }

        func followWidth(of scroll: NSScrollView) {
            scroll.contentView.postsFrameChangedNotifications = true
            widthObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fitNameColumn() }
            }
        }

        /// The name gets the room that the other columns leave.
        private func fitNameColumn() {
            guard let table = table, let space = table.enclosingScrollView?.contentView.bounds.width, space > 0 else { return }
            let columns = table.tableColumns.filter { !$0.isHidden }
            guard let name = columns.first else { return }
            let others = columns.dropFirst().reduce(0) { $0 + $1.width }
            let gaps = CGFloat(columns.count) * table.intercellSpacing.width
            name.width = max(200, space - others - gaps - 4)
        }

        private func refreshRows() {
            guard editing == nil, let table = table else { return }
            isUpdating = true
            table.reloadData()
            selectRows()
            isUpdating = false
        }

        private func selectRows() {
            let rows = IndexSet(shown.indices.filter { tab.selection.contains(shown[$0].id) })
            if table?.selectedRowIndexes != rows { table?.selectRowIndexes(rows, byExtendingSelection: false) }
        }

        func update() {
            guard let table = table, editing == nil else { return }
            isUpdating = true
            let folderColumn = table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(SortKey.folder.rawValue))
            if folderColumn?.isHidden != !tab.isSearching {
                folderColumn?.isHidden = !tab.isSearching
                fitNameColumn()
            }
            let order = [NSSortDescriptor(key: tab.sort.key.rawValue, ascending: tab.sort.ascending)]
            if table.sortDescriptors != order { table.sortDescriptors = order }
            let isNew = shown != tab.items
            if isNew {
                shown = tab.items
                table.reloadData()
            }
            selectRows()
            isUpdating = false
            if isNew, let row = table.selectedRowIndexes.first { table.scrollRowToVisible(row) }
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

        // MARK: Rows

        func numberOfRows(in tableView: NSTableView) -> Int { return shown.count }

        private static let dates: DateFormatter = {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return formatter
        }()

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column = column, let key = SortKey(rawValue: column.identifier.rawValue),
                  shown.indices.contains(row) else { return nil }
            let item = shown[row]
            let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? NSTableCellView
                ?? makeCell(column.identifier, withIcon: key == .name)
            let text: String
            switch key {
            case .name:
                text = item.name
                cell.imageView?.image = NSWorkspace.shared.icon(forFile: item.url.path)
                cell.textField?.isEditable = false
                cell.textField?.delegate = self
            case .modified: text = item.modified.map { Coordinator.dates.string(from: $0) } ?? ""
            case .kind: text = item.kind
            case .size: text = item.size.map(sizeText) ?? ""
            case .folder: text = Paths.text(for: item.url.deletingLastPathComponent(), drives: Library.shared.drives)
            }
            cell.textField?.stringValue = text
            cell.textField?.alignment = key == .size ? .right : .left
            cell.textField?.textColor = key == .name ? .labelColor : .secondaryLabelColor
            cell.toolTip = key == .name || key == .folder ? text : nil
            cell.alphaValue = Clipboard.isCut(item.url) || item.name.hasPrefix(".") ? 0.5 : 1
            return cell
        }

        private func makeCell(_ id: NSUserInterfaceItemIdentifier, withIcon: Bool) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = id
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingMiddle
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            var left = cell.leadingAnchor
            if withIcon {
                let icon = NSImageView()
                icon.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(icon)
                cell.imageView = icon
                NSLayoutConstraint.activate([
                    icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                    icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    icon.widthAnchor.constraint(equalToConstant: 20), icon.heightAnchor.constraint(equalToConstant: 20)
                ])
                left = icon.trailingAnchor
            }
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: left, constant: withIcon ? 6 : 0),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
            guard !isUpdating, let first = tableView.sortDescriptors.first, let key = first.key.flatMap(SortKey.init) else { return }
            tab.sort = SortOrder(key: key, ascending: first.ascending)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, let table = table else { return }
            tab.selection = Set(table.selectedRowIndexes.compactMap { shown.indices.contains($0) ? shown[$0].id : nil })
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? {
            return column?.identifier.rawValue == SortKey.name.rawValue ? shown[row].name : nil
        }

        @objc func doubleClicked() {
            guard let row = table?.clickedRow, shown.indices.contains(row) else { return }
            browser.open(tab.selection.contains(shown[row].id) ? tab.selected : [shown[row]])
        }

        // MARK: Renaming

        func renameSelected() {
            if let row = table?.selectedRowIndexes.first { beginRename(row) }
        }

        private func beginRename(_ row: Int) {
            guard let table = table, shown.indices.contains(row) else { return }
            let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier(SortKey.name.rawValue))
            table.scrollRowToVisible(row)
            guard let cell = table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView,
                  let field = cell.textField else { return }
            let item = shown[row]
            editing = item
            cancelled = false
            field.isEditable = true
            guard table.window?.makeFirstResponder(field) == true else {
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
            table?.window?.makeFirstResponder(table)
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
                DispatchQueue.main.async { [weak self] in self?.table?.window?.makeFirstResponder(self?.table) }
            }
            if !cancelled, name != item.name { browser.rename(item, to: name) }
            update()
        }

        // MARK: Dragging

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            return shown[row].url as NSURL
        }

        private func dropFolder(_ row: Int, _ operation: NSTableView.DropOperation) -> URL? {
            if operation == .on, shown.indices.contains(row), shown[row].isFolder { return shown[row].url }
            return tab.isSearching ? nil : tab.folder
        }

        private func draggedURLs(_ info: NSDraggingInfo) -> [URL] {
            return info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }

        private func operation(_ info: NSDraggingInfo, _ urls: [URL], _ folder: URL) -> NSDragOperation {
            let allowed = info.draggingSourceOperationMask
            if NSEvent.modifierFlags.contains(.option) || !allowed.contains(.move) {
                return allowed.contains(.copy) ? .copy : []
            }
            // As in Windows: move on the same disk, copy to another.
            return FileOps.onSameVolume(urls[0], folder) ? .move : .copy
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
            let urls = draggedURLs(info)
            guard !urls.isEmpty, let folder = dropFolder(row, operation) else { return [] }
            if !(operation == .on && shown.indices.contains(row) && shown[row].isFolder) {
                tableView.setDropRow(-1, dropOperation: .on)
            }
            if urls.contains(where: { $0.path == folder.path }) { return [] }
            let result = self.operation(info, urls, folder)
            if result == .move, urls.allSatisfy({ FileOps.sameFolder($0.deletingLastPathComponent(), folder) }) { return [] }
            return result
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            let urls = draggedURLs(info)
            guard !urls.isEmpty, let folder = dropFolder(row, dropOperation) else { return false }
            let copying = operation(info, urls, folder) == .copy
            // Let the drag finish before a question can appear.
            DispatchQueue.main.async { self.browser.drop(urls, on: folder, copying: copying) }
            return true
        }

        // MARK: Quick Look

        func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { return tab.selected.count }
        func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
            let items = tab.selected
            return items.indices.contains(index) ? items[index].url as NSURL : nil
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

/// Adds the Windows keys (F2, Delete, Backspace, Ctrl+C…) next to the usual Mac ones.
final class ExplorerTable: NSTableView, NSMenuItemValidation {
    weak var coordinator: FileTable.Coordinator?

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        window?.makeFirstResponder(self)
        if row < 0 {
            deselectAll(nil)
        } else if !selectedRowIndexes.contains(row) {
            selectRowIndexes([row], byExtendingSelection: false)
        }
        return coordinator?.menu(forRow: row)
    }

    /// The keyboard goes to the list as soon as a folder opens.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let window = self.window, !(window.firstResponder is NSTextView) else { return }
            window.makeFirstResponder(self)
        }
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if window?.firstResponder !== self, currentEditor() == nil { window?.makeFirstResponder(self) }
    }

    override func keyDown(with event: NSEvent) {
        guard let coordinator = coordinator else { return super.keyDown(with: event) }
        let browser = coordinator.browser, tab = coordinator.tab
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == .control {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": return browser.copy()
            case "x": return browser.copy(cutting: true)
            case "v": return browser.paste()
            case "a": return selectAll(nil)
            case "z": return Worker.shared.undo()
            case "t": return browser.newTab()
            case "w": return browser.close(tab)
            default: break
            }
        }
        switch (event.keyCode, flags) {
        case (36, []), (76, []):
            if !tab.selected.isEmpty { browser.open(tab.selected) }         // Return
        case (120, _): coordinator.renameSelected()                         // F2
        case (96, _): tab.reload()                                          // F5
        case (117, _), (51, .command): browser.trash()                      // Delete
        case (51, []): tab.goBack()                                         // Backspace
        case (49, []): togglePreview()                                      // Space
        case (123, .option): tab.goBack()
        case (124, .option): tab.goForward()
        case (126, .option), (126, .command): tab.goUp()
        case (125, .command):
            if !tab.selected.isEmpty { browser.open(tab.selected) }
        default: super.keyDown(with: event)
        }
    }

    // The Edit menu sends these.
    @objc func cut(_ sender: Any?) { coordinator?.browser.copy(cutting: true) }
    @objc func copy(_ sender: Any?) { coordinator?.browser.copy() }
    @objc func paste(_ sender: Any?) { coordinator?.browser.paste() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(cut(_:)) || item.action == #selector(copy(_:)) { return selectedRow >= 0 }
        if item.action == #selector(paste(_:)) { return !Clipboard.urls.isEmpty }
        return true
    }

    private func togglePreview() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { panel.orderOut(nil) } else if selectedRow >= 0 { panel.makeKeyAndOrderFront(nil) }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { return true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = coordinator }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }
}
