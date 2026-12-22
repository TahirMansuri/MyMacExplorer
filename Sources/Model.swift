// What the windows show, and the actions behind every button and menu.

import AppKit
import SwiftUI

struct FileItem: Identifiable, Equatable {
    let url: URL
    let name: String
    let isFolder: Bool          // apps and other packages count as files
    let modified: Date?
    let size: Int64?
    let kind: String

    var id: String { return url.path }

    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey,
        .localizedTypeDescriptionKey
    ]

    init(_ url: URL) {
        let values = try? url.resourceValues(forKeys: Set(FileItem.keys))
        var folder = values?.isDirectory == true && values?.isPackage != true
        if values?.isSymbolicLink == true { folder = FileOps.isPlainFolder(url.resolvingSymlinksInPath()) }
        self.url = url
        name = url.lastPathComponent
        isFolder = folder
        modified = values?.contentModificationDate
        size = folder || values?.isDirectory == true ? nil : values?.fileSize.map(Int64.init)
        kind = folder ? "Folder" : (values?.localizedTypeDescription ?? "File")
    }
}

enum SortKey: String { case name, modified, kind, size, folder }

struct SortOrder: Equatable {
    var key = SortKey.name
    var ascending = true

    func apply(_ items: [FileItem]) -> [FileItem] {
        func byName(_ a: FileItem, _ b: FileItem) -> ComparisonResult { return a.name.localizedStandardCompare(b.name) }
        func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
            return a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
        }
        return items.sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }       // folders first, always
            var result: ComparisonResult
            switch key {
            case .name: result = byName(a, b)
            case .modified: result = compare(a.modified ?? .distantPast, b.modified ?? .distantPast)
            case .kind: result = a.kind.localizedStandardCompare(b.kind)
            case .size: result = compare(a.size ?? -1, b.size ?? -1)
            case .folder: result = a.url.deletingLastPathComponent().path
                .localizedStandardCompare(b.url.deletingLastPathComponent().path)
            }
            if result == .orderedSame { return byName(a, b) == .orderedAscending }
            return (result == .orderedAscending) == ascending
        }
    }
}

func sizeText(_ bytes: Int64) -> String { return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

enum ViewMode: String, CaseIterable, Identifiable {
    case details, medium, large, huge

    var id: String { return rawValue }
    var title: String {
        switch self {
        case .details: return "Details"
        case .medium: return "Medium Icons"
        case .large: return "Large Icons"
        case .huge: return "Extra Large Icons"
        }
    }
    /// The size of a picture; nil for the list.
    var side: CGFloat? {
        switch self {
        case .details: return nil
        case .medium: return 56
        case .large: return 104
        case .huge: return 200
        }
    }
}

// MARK: - Drives, pinned folders and settings

@MainActor
final class Library: ObservableObject {
    static let shared = Library()

    struct Disk: Identifiable, Equatable {
        let url: URL
        let name: String
        let total: Int64
        let free: Int64
        let canEject: Bool
        var id: String { return url.path }
    }

    @Published var drives: [Drive] { didSet { save(drives, "drives") } }
    @Published var pins: [String] { didSet { UserDefaults.standard.set(pins, forKey: "pins") } }
    @Published var showHidden: Bool {
        didSet {
            UserDefaults.standard.set(showHidden, forKey: "showHidden")
            NotificationCenter.default.post(name: .filesChanged, object: nil)
        }
    }
    @Published var viewMode: ViewMode { didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: "viewMode") } }
    @Published var showPreview: Bool { didSet { UserDefaults.standard.set(showPreview, forKey: "showPreview") } }
    @Published var waiting: [URL] = []          // folders to open in the next window that looks
    @Published private(set) var used: [String: Int64] = [:]     // by drive path
    @Published private(set) var disks: [Disk] = []

    let userHome = FileManager.default.homeDirectoryForCurrentUser
    var trash: URL { return userHome.appendingPathComponent(".Trash", isDirectory: true) }
    private var measuredAt: [String: Date] = [:]
    private var measuring: Set<String> = []

    private init() {
        let store = UserDefaults.standard
        drives = store.data(forKey: "drives").flatMap { try? JSONDecoder().decode([Drive].self, from: $0) } ?? []
        pins = store.stringArray(forKey: "pins") ?? []
        showHidden = store.bool(forKey: "showHidden")
        viewMode = store.string(forKey: "viewMode").flatMap(ViewMode.init) ?? .details
        showPreview = store.bool(forKey: "showPreview")
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Library.shared.refreshDisks() }
            }
        }
        refreshDisks()
        protectDrives()
    }

    /// Keeps Finder and other apps from deleting the C and D folders themselves.
    private func protectDrives() {
        let urls = drives.filter { $0.unprotected != true }.map { $0.url }
        DispatchQueue.global(qos: .utility).async { for url in urls { FileOps.setProtected(url, true) } }
    }

    func setProtected(_ drive: Drive, _ on: Bool) {
        guard let index = drives.firstIndex(where: { $0.id == drive.id }) else { return }
        if let problem = FileOps.setProtected(drive.url, on) { return showProblems([problem]) }
        drives[index].unprotected = on ? nil : true
    }

    /// Shows another folder as this drive.
    func use(_ url: URL, for drive: Drive) {
        guard let index = drives.firstIndex(where: { $0.id == drive.id }) else { return }
        let old = drive.url
        drives[index].path = url.standardizedFileURL.path
        if !drives.contains(where: { $0.path == old.path }) { FileOps.setProtected(old, false) }
        protectDrives()
        measure(force: true)
    }

    private func save(_ value: [Drive], _ key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    var standardFolders: [(name: String, symbol: String, url: URL)] {
        return [("Desktop", "menubar.dock.rectangle"), ("Downloads", "arrow.down.circle"), ("Documents", "doc.text"),
                ("Pictures", "photo"), ("Music", "music.note"), ("Movies", "film")]
            .map { ($0.0, $0.1, userHome.appendingPathComponent($0.0, isDirectory: true)) }
    }

    /// Makes C and D in the home folder. A folder that is already there is used as it is.
    func setUpDrives() -> [String] {
        var problems: [String] = []
        var made: [Drive] = []
        for letter in ["C", "D"] {
            let url = userHome.appendingPathComponent(letter, isDirectory: true)
            if !FileOps.exists(url) {
                do {
                    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
                } catch {
                    problems.append(error.localizedDescription)
                    continue
                }
            } else if !FileOps.isPlainFolder(url) {
                problems.append("“\(letter)” in your home folder is not a folder.")
                continue
            }
            made.append(Drive(letter: letter, label: "Local Disk", path: url.path))
        }
        drives = made
        protectDrives()
        measure()
        return problems
    }

    func relabel(_ drive: Drive, _ label: String) {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, let index = drives.firstIndex(where: { $0.id == drive.id }) { drives[index].label = text }
    }

    func refreshDisks() {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
                                         .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey]
        let list = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys),
                                                         options: .skipHiddenVolumes) ?? []
        disks = list.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys), let total = values.volumeTotalCapacity,
                  total > 0 else { return nil }
            var free = values.volumeAvailableCapacityForImportantUsage ?? 0
            if free <= 0 { free = Int64(values.volumeAvailableCapacity ?? 0) }
            return Disk(url: url, name: values.volumeName ?? url.lastPathComponent, total: Int64(total), free: free,
                        canEject: url.path != "/" && (values.volumeIsEjectable == true || values.volumeIsRemovable == true
                                                      || values.volumeIsInternal != true))
        }
    }

    func eject(_ disk: Disk) {
        DispatchQueue.global(qos: .userInitiated).async {
            var problem: String?
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: disk.url) } catch { problem = error.localizedDescription }
            let result = problem
            DispatchQueue.main.async {
                self.refreshDisks()
                if let text = result { showProblems(["“\(disk.name)” could not be ejected. \(text)"]) }
            }
        }
    }

    func free(for drive: Drive) -> Int64? {
        // The longest matching mount point is the disk that the folder is on.
        return disks.filter { $0.url.path == "/" || drive.path == $0.url.path || FileOps.isInside(drive.path, $0.url.path) }
            .max { $0.url.path.count < $1.url.path.count }?.free
    }

    /// Adds up the drives in the background, at most once a minute unless something changed.
    func measure(force: Bool = false) {
        for drive in drives where !measuring.contains(drive.path) {
            if !force, let last = measuredAt[drive.path], Date().timeIntervalSince(last) < 60 { continue }
            let path = drive.path, url = drive.url
            measuring.insert(path)
            DispatchQueue.global(qos: .utility).async {
                let total = FileOps.measure(url)
                DispatchQueue.main.async {
                    self.measuring.remove(path)
                    self.measuredAt[path] = Date()
                    if let bytes = total?.bytes { self.used[path] = bytes }
                }
            }
        }
    }

    func togglePin(_ url: URL) {
        if let index = pins.firstIndex(of: url.path) { pins.remove(at: index) } else { pins.append(url.path) }
    }
}

// MARK: - Clipboard

/// Files travel on the Mac's own clipboard, so copying from and to Finder works.
@MainActor
enum Clipboard {
    private static var cutCount = -1
    private static var cut: Set<String> = []

    static func put(_ urls: [URL], cutting: Bool) {
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects(urls as [NSURL])
        cutCount = cutting ? board.changeCount : -1
        cut = cutting ? Set(urls.map { $0.path }) : []
        NotificationCenter.default.post(name: .clipboardChanged, object: nil)
    }

    static var isCut: Bool { return cutCount == NSPasteboard.general.changeCount }
    static func isCut(_ url: URL) -> Bool { return isCut && cut.contains(url.path) }

    static var urls: [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    static func clearAfterMove() {
        NSPasteboard.general.clearContents()
        cutCount = -1
        cut = []
        NotificationCenter.default.post(name: .clipboardChanged, object: nil)
    }
}

extension Notification.Name {
    static let clipboardChanged = Notification.Name("clipboardChanged")
    static let filesChanged = Notification.Name("filesChanged")
}

// MARK: - Trash

/// Where deleted items came from, so that they can be put back even after the app was closed.
@MainActor
enum TrashLog {
    private static let key = "trashLog"

    static func record(_ changes: [Change]) {
        var log = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        for case .trashed(let original, let inTrash) in changes {
            // The file number tells a later item with the same name apart from this one.
            if let number = FileOps.fileNumber(inTrash) { log[inTrash.path] = "\(number)|" + original.path }
        }
        if log.count > 2000 { log = log.filter { FileOps.exists(URL(fileURLWithPath: $0.key)) } }
        UserDefaults.standard.set(log, forKey: key)
    }

    static func original(of url: URL) -> URL? {
        guard let entry = (UserDefaults.standard.dictionary(forKey: key) as? [String: String])?[url.path],
              let bar = entry.firstIndex(of: "|"), let number = FileOps.fileNumber(url),
              entry[..<bar] == String(number) else { return nil }
        return URL(fileURLWithPath: String(entry[entry.index(after: bar)...]))
    }
}

// MARK: - Running changes

/// Runs changes one after another in the background and remembers them for Undo.
@MainActor
final class Worker: ObservableObject {
    static let shared = Worker()
    @Published private(set) var running: [String] = []
    @Published private(set) var history: [(name: String, changes: [Change])] = []
    /// How much of a copy to another disk is done, from 0 to 1.
    @Published private(set) var progress: Double?
    private let queue = DispatchQueue(label: "files", qos: .userInitiated)
    private var progressTimer: Timer?

    func run(_ title: String, undoName: String, _ work: @escaping () -> Outcome,
             done: @escaping (Outcome) -> Void = { _ in }) {
        running.append(title)
        queue.async {
            let outcome = work()
            DispatchQueue.main.async {
                self.finish(title)
                TrashLog.record(outcome.changes)
                if !outcome.changes.isEmpty {
                    self.history.append((undoName, outcome.changes))
                    if self.history.count > 50 { self.history.removeFirst() }
                }
                done(outcome)
                showProblems(outcome.problems)
            }
        }
    }

    /// Watches the free space of the target disk shrink; the system does not report copying itself.
    func watchProgress(of sources: [URL], to folder: URL) {
        guard progressTimer == nil, let start = FileOps.freeBytes(folder) else { return }
        DispatchQueue.global(qos: .utility).async {
            let total = sources.compactMap { FileOps.measure($0)?.bytes }.reduce(0, +)
            DispatchQueue.main.async {
                guard total > 20_000_000, !self.running.isEmpty, self.progressTimer == nil else { return }
                self.progress = 0
                self.progressTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                    MainActor.assumeIsolated {
                        guard let free = FileOps.freeBytes(folder) else { return }
                        self.progress = min(0.99, max(self.progress ?? 0, Double(start - free) / Double(total)))
                    }
                }
            }
        }
    }

    func undo() {
        guard let last = history.popLast() else {
            NSSound.beep()
            return
        }
        let title = "Undoing \(last.name)…"
        running.append(title)
        queue.async {
            let problems = FileOps.undo(last.changes)
            DispatchQueue.main.async {
                self.finish(title)
                showProblems(problems)
            }
        }
    }

    private func finish(_ title: String) {
        if let index = running.firstIndex(of: title) { running.remove(at: index) }
        if running.isEmpty {
            progressTimer?.invalidate()
            progressTimer = nil
            progress = nil
        }
        NotificationCenter.default.post(name: .filesChanged, object: nil)
        Library.shared.refreshDisks()
        Library.shared.measure(force: true)
    }
}

@MainActor
func showProblems(_ problems: [String]) {
    guard !problems.isEmpty else { return }
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = problems.count == 1 ? "One item could not be changed" : "\(problems.count) items could not be changed"
    alert.informativeText = problems.prefix(8).joined(separator: "\n") + (problems.count > 8 ? "\n…" : "")
    alert.runModal()
}

/// Asks about each item whose name is taken. Nil when the user cancels everything.
@MainActor
func askAboutConflicts(_ sources: [URL], in folder: URL) -> [String: ConflictChoice]? {
    let conflicts = FileOps.conflicts(sources, in: folder)
    var choices: [String: ConflictChoice] = [:]
    for (index, url) in conflicts.enumerated() {
        let left = conflicts.count - index - 1
        let alert = NSAlert()
        alert.messageText = "“\(url.lastPathComponent)” is already in “\(folder.lastPathComponent)”"
        alert.informativeText = "Replace moves the item that is there now to the Trash."
        for title in ["Keep Both", "Replace", "Skip", "Cancel"] { alert.addButton(withTitle: title) }
        alert.showsSuppressionButton = left > 0
        alert.suppressionButton?.title = "Do the same for the other \(left)"
        let choice: ConflictChoice
        switch alert.runModal() {
        case .alertFirstButtonReturn: choice = .keepBoth
        case .alertSecondButtonReturn: choice = .replace
        case .alertThirdButtonReturn: choice = .skip
        default: return nil
        }
        choices[url.path] = choice
        if left > 0, alert.suppressionButton?.state == .on {
            for other in conflicts[(index + 1)...] { choices[other.path] = choice }
            break
        }
    }
    return choices
}

@MainActor
func transferFiles(_ sources: [URL], to folder: URL, move: Bool, done: @escaping (Outcome) -> Void = { _ in }) {
    guard !sources.isEmpty, let choices = askAboutConflicts(sources, in: folder) else { return }
    let count = sources.count == 1 ? "“\(sources[0].lastPathComponent)”" : "\(sources.count) items"
    Worker.shared.run((move ? "Moving " : "Copying ") + count + "…", undoName: move ? "Move" : "Copy", {
        // An item that appeared after the question was asked gets a number instead.
        FileOps.transfer(sources, to: folder, move: move) { choices[$0.path] ?? .keepBoth }
    }, done: done)
    if !FileOps.onSameVolume(sources[0], folder) { Worker.shared.watchProgress(of: sources, to: folder) }
}

// MARK: - Tabs

@MainActor
final class BrowserTab: ObservableObject, Identifiable {
    let id = UUID()
    @Published private(set) var location: Location
    @Published private(set) var items: [FileItem] = []
    @Published private(set) var message: String?
    @Published private(set) var isDenied = false
    @Published private(set) var isLoading = false
    @Published var selection: Set<String> = []
    @Published var renaming: String?                    // path of the item being renamed
    @Published var search = "" { didSet { if search != oldValue { searchChanged() } } }
    @Published var sort = SortOrder() { didSet { items = sort.apply(items) } }
    @Published private(set) var back: [Location] = []
    @Published private(set) var forward: [Location] = []

    private var round = 0
    private var wanted: [String] = []                   // to select once they are listed
    private var wantsRename = false
    private var watcher: DispatchSourceFileSystemObject?
    private var reloadTimer: DispatchWorkItem?
    private var observer: NSObjectProtocol?

    init(_ location: Location) {
        self.location = location
        observer = NotificationCenter.default.addObserver(forName: .filesChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        arrived()
    }

    deinit {
        if let observer = observer { NotificationCenter.default.removeObserver(observer) }
        watcher?.cancel()
    }

    var title: String {
        return Paths.crumbs(for: location, drives: Library.shared.drives,
                            userHome: Library.shared.userHome.path).last?.title ?? "This Mac"
    }
    var folder: URL? { return location.url }
    var isTrash: Bool {
        let trash = Library.shared.trash.path
        return folder.map { $0.path == trash || FileOps.isInside($0.path, trash) } ?? false
    }
    var isSearching: Bool { return !search.trimmingCharacters(in: .whitespaces).isEmpty && folder != nil }
    var selected: [FileItem] { return items.filter { selection.contains($0.id) } }

    // MARK: Going places

    func go(_ target: Location) {
        guard target != location else {
            reload()
            return
        }
        back.append(location)
        forward = []
        location = target
        arrived()
    }

    func goBack() {
        guard let target = back.popLast() else { return }
        forward.append(location)
        location = target
        arrived()
    }

    func goForward() {
        guard let target = forward.popLast() else { return }
        back.append(location)
        location = target
        arrived()
    }

    func goUp() {
        guard let url = folder else { return }
        let crumbs = Paths.crumbs(for: location, drives: Library.shared.drives, userHome: Library.shared.userHome.path)
        guard crumbs.count > 1 else { return }
        go(crumbs[crumbs.count - 2].location)
        wanted = [url.path]
    }

    private func arrived() {
        selection = []
        items = []
        renaming = nil
        wanted = []
        wantsRename = false
        search = ""
        watch()
        reload()
    }

    // MARK: Reading the folder

    /// Selects items as soon as they are listed; optionally starts renaming the first.
    func reveal(_ urls: [URL], rename: Bool = false) {
        wanted = urls.map { $0.path }
        wantsRename = rename
        reload()
    }

    private func searchChanged() {
        reloadTimer?.cancel()
        let timer = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.reload() } }
        reloadTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: timer)
    }

    func reload() {
        round += 1
        guard let url = folder else {
            items = []
            message = nil
            isLoading = false
            Library.shared.refreshDisks()
            Library.shared.measure()
            return
        }
        let current = round, order = sort, hidden = Library.shared.showHidden
        let text = isSearching ? search.trimmingCharacters(in: .whitespaces) : nil
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var found: [FileItem] = []
            var problem: Error?
            var limited = false
            if let text = text {
                (found, limited) = BrowserTab.find(text, in: url, hidden: hidden)
            } else {
                do {
                    found = try FileManager.default.contentsOfDirectory(
                        at: url, includingPropertiesForKeys: FileItem.keys,
                        options: hidden ? [] : .skipsHiddenFiles).map { FileItem($0) }
                } catch {
                    problem = error
                }
            }
            let sorted = order.apply(found)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.show(sorted, problem, limited, current) }
            }
        }
    }

    private nonisolated static func find(_ text: String, in folder: URL, hidden: Bool) -> ([FileItem], Bool) {
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !hidden { options.insert(.skipsHiddenFiles) }
        let list = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: options,
                                                  errorHandler: { _, _ in true })
        var found: [FileItem] = []
        let end = Date().addingTimeInterval(20)
        while let url = list?.nextObject() as? URL {
            if url.lastPathComponent.localizedStandardContains(text) { found.append(FileItem(url)) }
            if found.count >= 2000 || Date() > end { return (found, true) }
        }
        return (found, false)
    }

    private func show(_ found: [FileItem], _ problem: Error?, _ limited: Bool, _ from: Int) {
        guard from == round else { return }
        isLoading = false
        if found != items { items = found }
        isDenied = false
        message = nil
        if let error = problem as NSError? {
            isDenied = error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError
            message = isDenied && isTrash
                ? "macOS shows the Trash only to apps with Full Disk Access.\nTurn it on for My Mac Explorer, then open the app again."
                : isDenied ? "My Mac Explorer is not allowed to open this folder." : error.localizedDescription
        } else if limited {
            message = "Showing the first \(found.count) results. Type more of the name to narrow them down."
        } else if found.isEmpty {
            message = isSearching ? "Nothing found." : isTrash ? "The Trash is empty." : "This folder is empty."
        }
        let present = Set(found.map { $0.id })
        selection.formIntersection(present)
        let matches = wanted.filter { present.contains($0) }
        if !matches.isEmpty {
            selection = Set(matches)
            if wantsRename { renaming = matches[0] }
            wanted = []
            wantsRename = false
        }
    }

    /// Reloads when another app changes the folder.
    private func watch() {
        watcher?.cancel()
        watcher = nil
        guard let url = folder else { return }
        let handle = open(url.path, O_EVTONLY)
        guard handle >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: handle, eventMask: [.write, .delete, .rename],
                                                               queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.searchChanged() } }
        source.setCancelHandler { close(handle) }
        source.resume()
        watcher = source
    }
}

// MARK: - A window

@MainActor
final class Browser: ObservableObject {
    @Published var tabs: [BrowserTab]
    @Published var current: UUID
    @Published var properties: [FileItem]?
    @Published var tidying: URL?
    private let library = Library.shared

    init() {
        let first = BrowserTab(.home)
        tabs = [first]
        current = first.id
    }

    var tab: BrowserTab { return tabs.first { $0.id == current } ?? tabs[0] }

    func newTab(_ location: Location = .home) {
        let tab = BrowserTab(location)
        let index = tabs.firstIndex { $0.id == current } ?? tabs.count - 1
        tabs.insert(tab, at: index + 1)
        current = tab.id
    }

    func close(_ tab: BrowserTab) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == tab.id }) else {
            NSApp.keyWindow?.performClose(nil)
            return
        }
        tabs.remove(at: index)
        if current == tab.id { current = tabs[min(index, tabs.count - 1)].id }
    }

    func switchTab(_ step: Int) {
        let index = tabs.firstIndex { $0.id == current } ?? 0
        current = tabs[(index + step + tabs.count) % tabs.count].id
    }

    // MARK: Actions on the selected items

    func open(_ items: [FileItem]) {
        if items.count == 1, items[0].isFolder {
            tab.go(.folder(items[0].url))
            return
        }
        if items.count > 15 {
            let alert = NSAlert()
            alert.messageText = "Open \(items.count) items?"
            alert.addButton(withTitle: "Open")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() != .alertFirstButtonReturn { return }
        }
        for item in items {
            if item.isFolder { newTab(.folder(item.url)) } else { NSWorkspace.shared.open(item.url) }
        }
    }

    func copy(cutting: Bool = false) {
        let urls = tab.selected.map { $0.url }
        if !urls.isEmpty { Clipboard.put(urls, cutting: cutting) }
    }

    func paste(into target: URL? = nil) {
        let urls = Clipboard.urls
        guard let folder = target ?? tab.folder, !urls.isEmpty, !tab.isTrash else {
            NSSound.beep()
            return
        }
        let cutting = Clipboard.isCut
        let place = tab
        transferFiles(urls, to: folder, move: cutting) { outcome in
            if cutting, Clipboard.isCut, !outcome.changes.isEmpty { Clipboard.clearAfterMove() }
            if place.folder == folder { place.reveal(outcome.results) }
        }
    }

    func putBack() {
        let items = tab.selected
        let known = items.compactMap { item in TrashLog.original(of: item.url).map { (inTrash: item.url, original: $0) } }
        let missing = items.count - known.count
        if known.isEmpty {
            if missing > 0 {
                showProblems(["It was not deleted with My Mac Explorer, so its old place is unknown. Use Put Back in Finder, or cut it and paste it where you want it."])
            }
            return
        }
        Worker.shared.run("Putting back…", undoName: "Put Back", {
            var outcome = FileOps.putBack(known)
            if missing > 0 { outcome.problems.append("\(missing) of the items were not deleted with My Mac Explorer. Use Put Back in Finder for them.") }
            return outcome
        })
    }

    /// The only thing in the app that deletes for good. Finder does it, after a question here.
    func emptyTrash() {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Delete everything in the Trash for good?"
        alert.informativeText = "You cannot undo this."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Empty Trash").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        Worker.shared.run("Emptying the Trash…", undoName: "", {
            var outcome = Outcome()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", "tell application \"Finder\" to empty trash"]
            process.standardError = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 { outcome.problems.append("Finder did not empty the Trash. You can empty it in Finder.") }
            } catch {
                outcome.problems.append(error.localizedDescription)
            }
            return outcome
        })
    }

    func trash() {
        let urls = tab.selected.map { $0.url }
        guard !urls.isEmpty else { return }
        if tab.isTrash {
            showProblems(["These items are already in the Trash. Use Empty Trash to delete them for good."])
            return
        }
        if urls.contains(where: { url in library.drives.contains { $0.path == url.path || FileOps.isInside($0.path, url.path) } }) {
            showProblems(["This would delete your C or D drive. Delete the items inside it instead."])
            return
        }
        Worker.shared.run("Deleting…", undoName: "Delete", { FileOps.trash(urls) })
    }

    func rename(_ item: FileItem, to name: String) {
        let place = tab
        Worker.shared.run("Renaming…", undoName: "Rename", { FileOps.rename(item.url, to: name) }) { outcome in
            place.reveal(outcome.results)
            if case .moved(let from, let to)? = outcome.changes.first {
                self.library.drives = self.library.drives.map { drive in
                    var drive = drive
                    if drive.path == from.path { drive.path = to.path }
                    return drive
                }
            }
        }
    }

    func newFolder() { create { FileOps.newFolder("New Folder", in: $0) } }
    func newTextFile() { create { FileOps.newTextFile(in: $0) } }

    private func create(_ make: @escaping (URL) -> Outcome) {
        guard let folder = tab.folder, !tab.isTrash else { return }
        let place = tab
        Worker.shared.run("Creating…", undoName: "New Item", { make(folder) }) { outcome in
            place.reveal(outcome.results, rename: true)
        }
    }

    func drop(_ urls: [URL], on folder: URL, copying: Bool) {
        let place = tab
        transferFiles(urls, to: folder, move: !copying) { outcome in
            if place.folder == folder { place.reveal(outcome.results) }
        }
    }

    func compress() {
        let urls = tab.selected.map { $0.url }
        guard let first = urls.first else { return }
        let folder = first.deletingLastPathComponent()
        let names = urls.filter { FileOps.sameFolder($0.deletingLastPathComponent(), folder) }.map { "./" + $0.lastPathComponent }
        let base = urls.count == 1 ? first.deletingPathExtension().lastPathComponent : "Archive"
        let place = tab
        Worker.shared.run("Compressing…", undoName: "Compress", {
            var outcome = Outcome()
            let archive = FileOps.freeName(base + ".zip", in: folder, isFolder: false)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.arguments = ["-r", "-y", "-q", "./" + archive.lastPathComponent] + names
            process.currentDirectoryURL = folder
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                if FileOps.exists(archive) { outcome.changes.append(.created(archive)) }
                if process.terminationStatus != 0 { outcome.problems.append("The archive may be incomplete.") }
            } catch {
                outcome.problems.append(error.localizedDescription)
            }
            return outcome
        }) { place.reveal($0.results) }
    }

    func copyPath() {
        let urls = tab.selected.isEmpty ? [tab.folder].compactMap { $0 } : tab.selected.map { $0.url }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map { $0.path }.joined(separator: "\n"), forType: .string)
    }

    func openInTerminal() {
        guard let folder = tab.selected.first(where: { $0.isFolder })?.url ?? tab.folder,
              let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.open([folder], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    func showProperties() {
        if !tab.selected.isEmpty {
            properties = tab.selected
        } else if let folder = tab.folder {
            properties = [FileItem(folder)]
        }
    }
}
