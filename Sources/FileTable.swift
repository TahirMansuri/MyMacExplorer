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
    final class Coordinator: FileListController, NSTableViewDataSource, NSTableViewDelegate {
        weak var table: ExplorerTable?
        private var widthObserver: NSObjectProtocol?

        deinit { if let observer = widthObserver { NotificationCenter.default.removeObserver(observer) } }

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

        override var listView: NSView? { return table }
        override func reloadList() { table?.reloadData() }
        override func scroll(to row: Int) { table?.scrollRowToVisible(row) }

        override func select(_ rows: [Int]) {
            if table?.selectedRowIndexes != IndexSet(rows) { table?.selectRowIndexes(IndexSet(rows), byExtendingSelection: false) }
        }

        override func nameField(at row: Int) -> NSTextField? {
            guard let table = table else { return nil }
            let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier(SortKey.name.rawValue))
            return (table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField
        }

        override func prepareUpdate() {
            guard let table = table else { return }
            let folderColumn = table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(SortKey.folder.rawValue))
            if folderColumn?.isHidden != !tab.isSearching {
                folderColumn?.isHidden = !tab.isSearching
                fitNameColumn()
            }
            let order = [NSSortDescriptor(key: tab.sort.key.rawValue, ascending: tab.sort.ascending)]
            if table.sortDescriptors != order { table.sortDescriptors = order }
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
            cell.alphaValue = isDimmed(item) ? 0.5 : 1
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
            if let table = table { selectionChanged(Array(table.selectedRowIndexes)) }
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? {
            return column?.identifier.rawValue == SortKey.name.rawValue ? shown[row].name : nil
        }

        @objc func doubleClicked() { if let row = table?.clickedRow { open(row) } }

        // MARK: Dragging

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            return shown[row].url as NSURL
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
            let onFolder = operation == .on && shown.indices.contains(row) && shown[row].isFolder
            if !onFolder { tableView.setDropRow(-1, dropOperation: .on) }
            return dropOperation(info, on: dropFolder(onFolder ? row : nil))
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation operation: NSTableView.DropOperation) -> Bool {
            return acceptDrop(info, on: dropFolder(operation == .on ? row : nil))
        }
    }
}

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
        takeKeyboard()
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if window?.firstResponder !== self, currentEditor() == nil { window?.makeFirstResponder(self) }
    }

    override func keyDown(with event: NSEvent) {
        if coordinator?.handleKey(event) != true { super.keyDown(with: event) }
    }

    // The Edit menu sends these.
    @objc func cut(_ sender: Any?) { coordinator?.browser.copy(cutting: true) }
    @objc func copy(_ sender: Any?) { coordinator?.browser.copy() }
    @objc func paste(_ sender: Any?) { coordinator?.browser.paste() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(cut(_:)) || item.action == #selector(copy(_:)) { return coordinator?.tab.selection.isEmpty == false }
        if item.action == #selector(paste(_:)) { return !Clipboard.urls.isEmpty }
        return true
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { return true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = coordinator }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }
}

extension NSView {
    /// Makes this view receive the keys, unless something is being typed.
    func takeKeyboard() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let window = self.window, !(window.firstResponder is NSTextView) else { return }
            window.makeFirstResponder(self)
        }
    }
}
