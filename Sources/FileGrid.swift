// The icon view, with thumbnails of pictures, videos and documents.

import AppKit
import QuickLookUI
import SwiftUI

struct FileGrid: NSViewRepresentable {
    @ObservedObject var tab: BrowserTab
    let browser: Browser
    let side: CGFloat               // of the picture

    func makeCoordinator() -> Coordinator { return Coordinator(tab: tab, browser: browser) }

    func makeNSView(context: Context) -> NSScrollView {
        let layout = NSCollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 6
        layout.minimumLineSpacing = 8
        layout.sectionInset = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        let grid = ExplorerGrid()
        grid.coordinator = context.coordinator
        grid.collectionViewLayout = layout
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.backgroundColors = [.clear]
        grid.register(GridItem.self, forItemWithIdentifier: GridItem.id)
        grid.dataSource = context.coordinator
        grid.delegate = context.coordinator
        grid.registerForDraggedTypes([.fileURL])
        grid.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        grid.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        grid.setAccessibilityLabel("Files")
        context.coordinator.grid = grid

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.setSide(side)
        context.coordinator.update()
    }

    @MainActor
    final class Coordinator: FileListController, NSCollectionViewDataSource, NSCollectionViewDelegate {
        weak var grid: ExplorerGrid?
        private var side: CGFloat = 0

        func setSide(_ value: CGFloat) {
            guard value != side, let layout = grid?.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
            side = value
            layout.itemSize = NSSize(width: max(96, value + 24), height: value + 52)
            redraw()
        }

        override var listView: NSView? { return grid }
        override func reloadList() { grid?.reloadData() }

        override func select(_ rows: [Int]) {
            let paths = Set(rows.map { IndexPath(item: $0, section: 0) })
            if grid?.selectionIndexPaths != paths { grid?.selectionIndexPaths = paths }
        }

        override func scroll(to row: Int) {
            grid?.layoutSubtreeIfNeeded()
            grid?.scrollToItems(at: [IndexPath(item: row, section: 0)], scrollPosition: .nearestHorizontalEdge)
        }

        override func nameField(at row: Int) -> NSTextField? {
            grid?.layoutSubtreeIfNeeded()
            return grid?.item(at: IndexPath(item: row, section: 0))?.textField
        }

        func collectionView(_ view: NSCollectionView, numberOfItemsInSection section: Int) -> Int { return shown.count }

        func collectionView(_ view: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
            let cell = view.makeItem(withIdentifier: GridItem.id, for: path)
            if let cell = cell as? GridItem, shown.indices.contains(path.item) {
                let item = shown[path.item]
                cell.show(item, side: side, dimmed: isDimmed(item))
            }
            return cell
        }

        private func changed(_ view: NSCollectionView) { selectionChanged(view.selectionIndexPaths.map { $0.item }) }
        func collectionView(_ view: NSCollectionView, didSelectItemsAt paths: Set<IndexPath>) { changed(view) }
        func collectionView(_ view: NSCollectionView, didDeselectItemsAt paths: Set<IndexPath>) { changed(view) }

        // MARK: Dragging

        func collectionView(_ view: NSCollectionView, pasteboardWriterForItemAt path: IndexPath) -> NSPasteboardWriting? {
            return shown[path.item].url as NSURL
        }

        private func folderRow(_ info: NSDraggingInfo) -> Int? {
            guard let grid = grid, let row = grid.indexPathForItem(at: grid.convert(info.draggingLocation, from: nil))?.item,
                  shown.indices.contains(row), shown[row].isFolder else { return nil }
            return row
        }

        func collectionView(_ view: NSCollectionView, validateDrop info: NSDraggingInfo,
                            proposedIndexPath path: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                            dropOperation operation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
            let row = folderRow(info)
            if let row = row {
                path.pointee = NSIndexPath(forItem: row, inSection: 0)
                operation.pointee = .on
            }
            return dropOperation(info, on: dropFolder(row))
        }

        func collectionView(_ view: NSCollectionView, acceptDrop info: NSDraggingInfo, indexPath: IndexPath,
                            dropOperation: NSCollectionView.DropOperation) -> Bool {
            return acceptDrop(info, on: dropFolder(folderRow(info)))
        }
    }
}

final class GridItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("GridItem")
    private var path = ""
    private var pictureSide: NSLayoutConstraint?

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 8
        let icon = NSImageView()
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.unregisterDraggedTypes()
        let label = NSTextField(labelWithString: "")
        label.alignment = .center
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byWordWrapping
        label.cell?.truncatesLastVisibleLine = true
        for part in [icon, label] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        let side = icon.heightAnchor.constraint(equalToConstant: 64)
        pictureSide = side
        NSLayoutConstraint.activate([
            icon.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            icon.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            icon.widthAnchor.constraint(equalTo: icon.heightAnchor), side,
            label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 4),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4)
        ])
        imageView = icon
        textField = label
    }

    func show(_ item: FileItem, side: CGFloat, dimmed: Bool) {
        path = item.url.path
        pictureSide?.constant = side
        textField?.isEditable = false
        textField?.stringValue = item.name
        view.toolTip = item.name
        view.alphaValue = dimmed ? 0.5 : 1
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: side, height: side)
        imageView?.image = icon
        let wanted = path
        Thumbnails.load(item, side: side) { [weak self] image in
            if self?.path == wanted { self?.imageView?.image = image }      // the cell may show another file by now
        }
    }

    private func updateLook() {
        let on = isSelected || highlightState == .asDropTarget || highlightState == .forSelection
        view.layer?.backgroundColor = on ? NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor : nil
    }

    override var isSelected: Bool { didSet { updateLook() } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { updateLook() } }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2, let grid = collectionView as? ExplorerGrid, let row = grid.indexPath(for: self)?.item {
            grid.coordinator?.open(row)
        }
    }
}

final class ExplorerGrid: NSCollectionView, NSMenuItemValidation {
    weak var coordinator: FileGrid.Coordinator?

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let path = indexPathForItem(at: convert(event.locationInWindow, from: nil))
        if let path = path {
            if !selectionIndexPaths.contains(path) { selectionIndexPaths = [path] }
        } else {
            selectionIndexPaths = []
        }
        coordinator?.selectionChanged(selectionIndexPaths.map { $0.item })
        return coordinator?.menu(forRow: path?.item ?? -1)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        takeKeyboard()
    }

    override func keyDown(with event: NSEvent) {
        if coordinator?.handleKey(event) != true, coordinator?.typeSelect(event) != true { super.keyDown(with: event) }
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
