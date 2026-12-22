// The window around the list: tabs, buttons, address bar, side panel, "This Mac" and dialogs.

import AppKit
import SwiftUI

struct ExplorerWindow: View {
    @StateObject private var browser = Browser()

    var body: some View {
        VStack(spacing: 0) {
            TabStrip(browser: browser)
            BrowserPane(browser: browser, tab: browser.tab)
                .id(browser.current)
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 720, minHeight: 420)
        .focusedSceneObject(browser)
        .onReceive(Library.shared.$waiting) { _ in
            // The value is published just before it is set, so look a moment later.
            DispatchQueue.main.async {
                let folders = Library.shared.waiting
                guard !folders.isEmpty else { return }
                Library.shared.waiting = []
                for url in folders { browser.newTab(.folder(url)) }
            }
        }
        .sheet(isPresented: Binding(get: { browser.properties != nil }, set: { if !$0 { browser.properties = nil } })) {
            PropertiesView(items: browser.properties ?? []) { browser.properties = nil }
        }
        .sheet(isPresented: Binding(get: { browser.tidying != nil }, set: { if !$0 { browser.tidying = nil } })) {
            if let folder = browser.tidying { TidyView(folder: folder) { browser.tidying = nil } }
        }
    }
}

struct BrowserPane: View {
    @ObservedObject var browser: Browser
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var library = Library.shared

    var body: some View {
        VStack(spacing: 0) {
            AddressRow(browser: browser, tab: tab)
            CommandRow(browser: browser, tab: tab)
            Divider()
            HSplitView {
                SidePanel(tab: tab, browser: browser)
                    .frame(minWidth: 170, idealWidth: 200, maxWidth: 250)
                Group {
                    if tab.location == .home { HomeView(browser: browser, tab: tab) } else { FolderView(browser: browser, tab: tab) }
                }
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
                if library.showPreview, tab.folder != nil {
                    PreviewPane(tab: tab).frame(minWidth: 190, idealWidth: 240, maxWidth: 340)
                }
            }
            Divider()
            StatusRow(tab: tab)
        }
    }
}

// MARK: - Top rows

struct TabStrip: View {
    @ObservedObject var browser: Browser

    var body: some View {
        HStack(spacing: 4) {
            ForEach(browser.tabs) { tab in
                TabButton(tab: tab, isCurrent: tab.id == browser.current,
                          select: { browser.current = tab.id }, close: { browser.close(tab) })
            }
            IconButton("plus", "New tab") { browser.newTab() }
            Spacer(minLength: 0)
        }
        .padding(.leading, 82)          // room for the window's own buttons
        .padding(.trailing, 8)
        .frame(height: 40)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct TabButton: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var library = Library.shared
    let isCurrent: Bool
    let select: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: select) {
                HStack(spacing: 6) {
                    Image(systemName: tab.location == .home ? "laptopcomputer" : "folder.fill")
                        .foregroundStyle(tab.location == .home ? Color.secondary : Color.yellow)
                    Text(tab.title).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close tab")
                .accessibilityLabel("Close tab")
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 90, maxWidth: 200, minHeight: 30, maxHeight: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(isCurrent ? Color(nsColor: .textBackgroundColor) : .clear))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

struct IconButton: View {
    let symbol: String
    let title: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ symbol: String, _ title: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 28, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isEnabled ? Color.primary : Color.secondary.opacity(0.4))
        .help(title)
        .accessibilityLabel(title)
    }
}

struct AddressRow: View {
    let browser: Browser
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var library = Library.shared
    @State private var isTyping = false
    @State private var typed = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            IconButton("arrow.left", "Back") { tab.goBack() }.disabled(tab.back.isEmpty)
            IconButton("arrow.right", "Forward") { tab.goForward() }.disabled(tab.forward.isEmpty)
            IconButton("arrow.up", "Up") { tab.goUp() }.disabled(tab.location == .home)
            IconButton("arrow.clockwise", "Refresh") { tab.reload() }
            address
            if tab.location != .home {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search \(tab.title)", text: $tab.search).textFieldStyle(.plain)
                    if !tab.search.isEmpty {
                        Button { tab.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
                    }
                }
                .modifier(FieldLook())
                .frame(width: 210)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(nsColor: .textBackgroundColor))
    }

    @ViewBuilder private var address: some View {
        if isTyping {
            TextField("Path", text: $typed)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit(openTyped)
                .onExitCommand { isTyping = false }
                .onChange(of: focused) { _, now in if !now { isTyping = false } }
                .modifier(FieldLook())
                .onAppear { focused = true }
        } else {
            HStack(spacing: 2) {
                let crumbs = Paths.crumbs(for: tab.location, drives: library.drives, userHome: library.userHome.path)
                // A deep path shows its start and its last folders.
                let visible = crumbs.count > 5 ? [crumbs[0]] + crumbs.suffix(4) : crumbs
                ForEach(visible) { crumb in
                    if crumb.id > 0 {
                        Image(systemName: crumbs.count > 5 && crumb.id == visible[1].id ? "ellipsis" : "chevron.right")
                            .font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                    Button(crumb.title) { tab.go(crumb.location) }
                        .buttonStyle(.plain).lineLimit(1).padding(.horizontal, 4).padding(.vertical, 3)
                }
                Color.clear.contentShape(Rectangle())
                    .onTapGesture(perform: startTyping)
                    .accessibilityLabel("Type a path")
                    .accessibilityAddTraits(.isButton)
            }
            .modifier(FieldLook())
        }
    }

    private func startTyping() {
        typed = tab.folder.map { Paths.text(for: $0, drives: library.drives) } ?? ""
        isTyping = true
    }

    private func openTyped() {
        let text = typed.trimmingCharacters(in: .whitespaces)
        isTyping = false
        if text.isEmpty || text.lowercased() == "this mac" { return tab.go(.home) }
        guard let url = Paths.parse(text, drives: library.drives), FileOps.exists(url) else {
            let alert = NSAlert()
            alert.messageText = "“\(text)” was not found"
            alert.informativeText = "Check the spelling, or type a path such as C:\\Projects or ~/Downloads."
            alert.runModal()
            return
        }
        if FileItem(url).isFolder { tab.go(.folder(url)) } else { NSWorkspace.shared.open(url) }
    }
}

struct FieldLook: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
    }
}

struct CommandRow: View {
    @ObservedObject var browser: Browser
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var worker = Worker.shared
    @ObservedObject private var library = Library.shared

    var body: some View {
        let inFolder = tab.folder != nil && !tab.isTrash
        let some = !tab.selection.isEmpty
        HStack(spacing: 2) {
            Menu {
                Button("Folder") { browser.newFolder() }
                Button("Text File") { browser.newTextFile() }
            } label: { Label("New", systemImage: "plus.circle") }
                .menuStyle(.borderlessButton).fixedSize().disabled(!inFolder).padding(.horizontal, 6)
            Divider().frame(height: 18)
            IconButton("scissors", "Cut (⌘X)") { browser.copy(cutting: true) }.disabled(!some)
            IconButton("doc.on.doc", "Copy (⌘C)") { browser.copy() }.disabled(!some)
            IconButton("doc.on.clipboard", "Paste (⌘V)") { browser.paste() }.disabled(!inFolder)
            IconButton("pencil", "Rename (F2)") { tab.renaming = tab.selection.first }.disabled(tab.selection.count != 1 || tab.isTrash)
            IconButton("trash", "Delete (⌘⌫)") { browser.trash() }.disabled(!some || tab.isTrash)
            IconButton("arrow.uturn.backward", worker.history.last.map { "Undo " + $0.name } ?? "Undo") { worker.undo() }
                .disabled(worker.history.isEmpty)
            Divider().frame(height: 18)
            Menu {
                Picker("Sort by", selection: $tab.sort.key) {
                    Text("Name").tag(SortKey.name)
                    Text("Date modified").tag(SortKey.modified)
                    Text("Type").tag(SortKey.kind)
                    Text("Size").tag(SortKey.size)
                }
                .pickerStyle(.inline)
                Picker("Order", selection: $tab.sort.ascending) {
                    Text("Ascending").tag(true)
                    Text("Descending").tag(false)
                }
                .pickerStyle(.inline)
            } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }
                .menuStyle(.borderlessButton).fixedSize().disabled(tab.folder == nil).padding(.horizontal, 6)
            Menu {
                Picker("View", selection: $library.viewMode) {
                    ForEach(ViewMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Toggle("Preview Pane", isOn: $library.showPreview)
                Toggle("Hidden Files", isOn: $library.showHidden)
            } label: { Label("View", systemImage: "square.grid.2x2") }
                .menuStyle(.borderlessButton).fixedSize().disabled(tab.folder == nil).padding(.horizontal, 6)
            Spacer()
            if tab.isTrash {
                Button { browser.putBack() } label: { Label("Put Back", systemImage: "arrow.uturn.backward") }.disabled(!some)
                Button { browser.emptyTrash() } label: { Label("Empty Trash…", systemImage: "trash.slash") }.disabled(tab.items.isEmpty)
            } else if let folder = tab.folder {
                Button { browser.tidying = folder } label: { Label("Tidy Up…", systemImage: "wand.and.stars") }
                    .help("Sort the loose files here into folders by kind")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 38)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

struct StatusRow: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var worker = Worker.shared

    var body: some View {
        HStack(spacing: 14) {
            if tab.folder != nil {
                Text("\(tab.items.count) item\(tab.items.count == 1 ? "" : "s")")
                if !tab.selection.isEmpty {
                    let bytes = tab.selected.compactMap { $0.size }.reduce(0, +)
                    Text("\(tab.selection.count) selected" + (bytes > 0 ? "  \(sizeText(bytes))" : ""))
                }
            }
            Spacer()
            if let title = worker.running.first {
                if let progress = worker.progress {
                    ProgressView(value: progress).frame(width: 140)
                    Text("\(Int(progress * 100))%").monospacedDigit()
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(title).lineLimit(1)
            } else if tab.isLoading {
                ProgressView().controlSize(.small)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Side panel

struct SidePanel: View {
    @ObservedObject var tab: BrowserTab
    let browser: Browser
    @ObservedObject private var library = Library.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(library.standardFolders, id: \.url) { folder in
                    row(folder.name, folder.symbol, folder.url)
                }
                ForEach(library.pins, id: \.self) { path in
                    row((path as NSString).lastPathComponent, "pin", URL(fileURLWithPath: path, isDirectory: true))
                        .contextMenu {
                            Button("Unpin from Quick Access") { library.togglePin(URL(fileURLWithPath: path)) }
                        }
                }
                Divider().padding(.vertical, 8)
                SideRow(title: "This Mac", symbol: "laptopcomputer", isCurrent: tab.location == .home) { tab.go(.home) }
                ForEach(library.drives) { drive in
                    TreeRow(title: drive.title, symbol: "internaldrive", url: drive.url, depth: 1, tab: tab, browser: browser)
                }
                Divider().padding(.vertical, 8)
                SideRow(title: "Trash", symbol: "trash", isCurrent: tab.isTrash) { tab.go(.folder(library.trash)) }
            }
            .padding(8)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func row(_ title: String, _ symbol: String, _ url: URL) -> some View {
        SideRow(title: title, symbol: symbol, isCurrent: tab.folder?.path == url.path) { tab.go(.folder(url)) }
            .dropDestination(for: URL.self) { urls, _ in drop(urls, url, browser) }
    }
}

@MainActor
private func drop(_ urls: [URL], _ folder: URL, _ browser: Browser) -> Bool {
    let files = urls.filter { $0.isFileURL }
    guard let first = files.first else { return false }
    let copying = NSEvent.modifierFlags.contains(.option) || !FileOps.onSameVolume(first, folder)
    DispatchQueue.main.async { browser.drop(files, on: folder, copying: copying) }
    return true
}

struct SideRow: View {
    let title: String
    let symbol: String
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .frame(height: 27)
            .background(RoundedRectangle(cornerRadius: 6).fill(isCurrent ? Color.accentColor.opacity(0.16) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// A folder in the tree. Its subfolders are read when it is opened.
struct TreeRow: View {
    let title: String
    let symbol: String
    let url: URL
    let depth: Int
    @ObservedObject var tab: BrowserTab
    let browser: Browser
    @State private var isOpen = false
    @State private var children: [URL] = []

    var body: some View {
        HStack(spacing: 0) {
            Button {
                isOpen.toggle()
                load()
            } label: {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold)).frame(width: 16, height: 27).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(isOpen ? "Close \(title)" : "Open \(title)")
            SideRow(title: title, symbol: symbol, isCurrent: tab.folder?.path == url.path) { tab.go(.folder(url)) }
                .dropDestination(for: URL.self) { urls, _ in drop(urls, url, browser) }
        }
        .padding(.leading, CGFloat(depth - 1) * 12)
        .onReceive(NotificationCenter.default.publisher(for: .filesChanged)) { _ in load() }
        if isOpen {
            ForEach(children, id: \.path) { child in
                TreeRow(title: child.lastPathComponent, symbol: "folder", url: child, depth: depth + 1, tab: tab, browser: browser)
            }
        }
    }

    private func load() {
        guard isOpen else { return }
        let url = self.url, hidden = Library.shared.showHidden
        DispatchQueue.global(qos: .userInitiated).async {
            let found = ((try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: hidden ? [] : .skipsHiddenFiles)) ?? [])
                .filter { FileOps.isPlainFolder($0) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            DispatchQueue.main.async { children = found }
        }
    }
}

// MARK: - This Mac

struct HomeView: View {
    let browser: Browser
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var library = Library.shared
    @State private var renaming: Drive?
    @State private var newLabel = ""

    private let wide = [GridItem(.adaptive(minimum: 250, maximum: 360), spacing: 14)]
    private let narrow = [GridItem(.adaptive(minimum: 160, maximum: 240), spacing: 10)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                heading("Drives")
                if library.drives.isEmpty { setup } else {
                    LazyVGrid(columns: wide, alignment: .leading, spacing: 14) {
                        ForEach(library.drives) { drive in driveTile(drive) }
                    }
                }
                heading("Folders").padding(.top, 12)
                LazyVGrid(columns: narrow, alignment: .leading, spacing: 10) {
                    ForEach(library.standardFolders, id: \.url) { folder in
                        Tile { tab.go(.folder(folder.url)) } content: {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: folder.url.path)).resizable().frame(width: 34, height: 34)
                            Text(folder.name)
                        }
                    }
                }
                heading("Disks").padding(.top, 12)
                LazyVGrid(columns: wide, alignment: .leading, spacing: 14) {
                    ForEach(library.disks) { disk in
                        Tile { tab.go(.folder(disk.url)) } content: {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: disk.url.path)).resizable().frame(width: 44, height: 44)
                            SpaceBar(title: disk.name, used: disk.total - disk.free, total: disk.total,
                                     note: "\(sizeText(disk.free)) free of \(sizeText(disk.total))")
                        }
                        .overlay(alignment: .topTrailing) {
                            if disk.canEject { IconButton("eject", "Eject \(disk.name)") { library.eject(disk) } }
                        }
                        .contextMenu {
                            Button("Open in New Tab") { browser.newTab(.folder(disk.url)) }
                            if disk.canEject { Button("Eject") { library.eject(disk) } }
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            library.refreshDisks()
            library.measure()
        }
        .alert("Name of drive \(renaming?.letter ?? ""):", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newLabel)
            Button("Rename") { if let drive = renaming { library.relabel(drive, newLabel) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func heading(_ text: String) -> some View { Text(text).font(.headline) }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Set up your C and D drives").font(.title3.weight(.semibold))
            Text("This makes two folders named C and D in your home folder and shows them here as drives. Your existing files are not touched.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Create C and D") { showProblems(library.setUpDrives()) }
                .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .frame(maxWidth: 520, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.1)))
    }

    private func driveTile(_ drive: Drive) -> some View {
        let isThere = FileOps.isPlainFolder(drive.url)
        let used = library.used[drive.path], free = library.free(for: drive) ?? 0
        return Tile {
            if isThere { tab.go(.folder(drive.url)) } else { choose(drive) }
        } content: {
            Image(systemName: "internaldrive.fill").font(.system(size: 32)).foregroundStyle(Color.accentColor).frame(width: 44)
            if !isThere {
                VStack(alignment: .leading, spacing: 3) {
                    Text(drive.title)
                    Text("Its folder is missing. Choose it again.").font(.callout).foregroundStyle(.red)
                }
            } else {
                SpaceBar(title: drive.title, used: used ?? 0, total: (used ?? 0) + free,
                         note: used.map { "\(sizeText($0)) used, \(sizeText(free)) free" } ?? "Adding up the size…")
            }
        }
        .dropDestination(for: URL.self) { urls, _ in isThere && drop(urls, drive.url, browser) }
        .contextMenu {
            Button("Open in New Tab") { browser.newTab(.folder(drive.url)) }.disabled(!isThere)
            Button("Rename Drive…") {
                newLabel = drive.label
                renaming = drive
            }
            Button("Use Another Folder…") { choose(drive) }
            Toggle("Protect from Deletion", isOn: Binding(get: { drive.unprotected != true },
                                                          set: { library.setProtected(drive, $0) }))
                .disabled(!isThere)
            Divider()
            Button("Properties") { browser.properties = [FileItem(drive.url)] }.disabled(!isThere)
        }
    }

    private func choose(_ drive: Drive) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = "Choose the folder to show as \(drive.letter):"
        if panel.runModal() == .OK, let url = panel.url { library.use(url, for: drive) }
    }
}

struct Tile<Content: View>: View {
    let open: () -> Void
    @ViewBuilder let content: Content
    @State private var isHovering = false

    init(open: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.open = open
        self.content = content()
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) { content }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(isHovering ? Color.accentColor.opacity(0.12) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

struct SpaceBar: View {
    let title: String
    let used: Int64
    let total: Int64
    let note: String

    var body: some View {
        let part = total > 0 ? min(1, max(0, Double(used) / Double(total))) : 0
        VStack(alignment: .leading, spacing: 4) {
            Text(title).lineLimit(1)
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color(nsColor: .quaternaryLabelColor))
                    Rectangle().fill(part > 0.9 ? Color.red : Color.accentColor).frame(width: space.size.width * part)
                }
            }
            .frame(height: 12)
            .accessibilityHidden(true)
            Text(note).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

// MARK: - A folder

struct FolderView: View {
    let browser: Browser
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var library = Library.shared

    var body: some View {
        ZStack(alignment: tab.items.isEmpty ? .center : .bottom) {
            if let side = library.viewMode.side {
                FileGrid(tab: tab, browser: browser, side: side)
            } else {
                FileTable(tab: tab, browser: browser)
            }
            if let message = tab.message {
                VStack(spacing: 10) {
                    Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if tab.isDenied {
                        Button("Open Privacy Settings") {
                            let pane = tab.isTrash ? "Privacy_AllFiles" : "Privacy_FilesAndFolders"
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        if tab.isTrash { Button("Open the Trash in Finder") { NSWorkspace.shared.open(library.trash) } }
                    }
                }
                .padding(12)
                .background(tab.items.isEmpty ? AnyShapeStyle(.clear) : AnyShapeStyle(.regularMaterial), in: RoundedRectangle(cornerRadius: 8))
                .padding(12)
                .allowsHitTesting(tab.isDenied)
            }
        }
    }
}

/// A large picture and the main facts of the selected item.
struct PreviewPane: View {
    @ObservedObject var tab: BrowserTab
    @State private var picture: NSImage?
    @State private var shown = ""

    var body: some View {
        let items = tab.selected
        VStack(alignment: .leading, spacing: 10) {
            if items.count == 1, let item = items.first {
                Image(nsImage: shown == item.id ? picture ?? icon(item) : icon(item))
                    .resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 220)
                Text(item.name).font(.headline).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Group {
                    Text(item.kind)
                    if let size = item.size { Text(sizeText(size)) }
                    if let date = item.modified { Text("Modified \(date.formatted(date: .abbreviated, time: .shortened))") }
                }
                .foregroundStyle(.secondary)
            } else {
                Text(items.isEmpty ? "Select a file to preview it." : "\(items.count) items selected")
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear(perform: load)
        .onChange(of: tab.selection) { load() }
    }

    private func icon(_ item: FileItem) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: item.url.path)
        image.size = NSSize(width: 128, height: 128)
        return image
    }

    private func load() {
        guard tab.selection.count == 1, let item = tab.selected.first else { return }
        shown = item.id
        picture = nil
        Thumbnails.load(item, side: 320) { if shown == item.id { picture = $0 } }
    }
}

// MARK: - Dialogs

struct PropertiesView: View {
    let items: [FileItem]
    let close: () -> Void
    @State private var total: FileOps.Total?
    @State private var stop = Flag()

    /// Tells the background count that the window was closed.
    final class Flag { var isSet = false }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if let first = items.first {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: first.url.path)).resizable().frame(width: 44, height: 44)
                }
                Text(items.count == 1 ? items[0].name : "\(items.count) items").font(.headline).lineLimit(2).textSelection(.enabled)
            }
            Divider()
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                if items.count == 1 {
                    line("Type", items[0].kind)
                    line("Location", Paths.text(for: items[0].url.deletingLastPathComponent(), drives: Library.shared.drives))
                    line("Mac path", items[0].url.path)
                }
                line("Size on disk", total.map { sizeText($0.bytes) } ?? "Adding up…")
                if let total = total, items.count > 1 || items[0].isFolder {
                    line("Contains", "\(total.files) files, \(total.folders) folders")
                }
                if items.count == 1 {
                    let values = try? items[0].url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
                    if let date = values?.creationDate { line("Created", date.formatted(date: .long, time: .shortened)) }
                    if let date = values?.contentModificationDate { line("Modified", date.formatted(date: .long, time: .shortened)) }
                }
            }
            HStack {
                Spacer()
                Button("OK", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear(perform: count)
        .onDisappear { stop.isSet = true }
    }

    private func line(_ name: String, _ value: String) -> some View {
        GridRow {
            Text(name).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func count() {
        let urls = items.map { $0.url }, stop = self.stop
        DispatchQueue.global(qos: .userInitiated).async {
            var sum = FileOps.Total()
            for url in urls {
                guard let one = FileOps.measure(url, isCancelled: { stop.isSet }) else { return }
                sum.bytes += one.bytes
                sum.files += one.files
                sum.folders += one.folders
            }
            let result = sum
            DispatchQueue.main.async { total = result }
        }
    }
}

struct TidyView: View {
    let folder: URL
    let close: () -> Void
    @ObservedObject private var library = Library.shared
    @State private var plan: [FileKind: [URL]] = [:]
    @State private var chosen: Set<FileKind> = []
    @State private var target = ""          // "" is the folder itself, otherwise a drive letter
    @State private var problem: String?

    var body: some View {
        let count = chosen.reduce(0) { $0 + (plan[$1]?.count ?? 0) }
        VStack(alignment: .leading, spacing: 14) {
            Text("Tidy up “\(folder.lastPathComponent)”").font(.headline)
            Text("Loose files move into a folder for their kind. Folders, unfinished downloads and unknown files stay where they are. You can undo it afterwards.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem = problem {
                Text(problem).foregroundStyle(.red)
            } else if plan.isEmpty {
                Text("There are no loose files to sort here.")
            } else {
                Picker("Move into", selection: $target) {
                    Text("This folder").tag("")
                    ForEach(library.drives.filter { FileOps.isPlainFolder($0.url) }) { Text($0.title).tag($0.letter) }
                }
                .fixedSize()
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(FileKind.allCases.filter { plan[$0] != nil }) { kind in
                            DisclosureGroup {
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(plan[kind] ?? [], id: \.path) { url in
                                        Text(url.lastPathComponent).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 24)
                            } label: {
                                Toggle(isOn: Binding(get: { chosen.contains(kind) },
                                                     set: { if $0 { chosen.insert(kind) } else { chosen.remove(kind) } })) {
                                    Label("\(kind.rawValue) (\(plan[kind]?.count ?? 0))", systemImage: kind.symbol)
                                }
                            }
                        }
                    }
                }
                .frame(height: 260)
            }
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Move \(count) File\(count == 1 ? "" : "s")") { run() }
                    .keyboardShortcut(.defaultAction).disabled(count == 0)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            do {
                plan = try Tidy.plan(folder)
                chosen = Set(plan.keys)
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func run() {
        let files = plan.filter { chosen.contains($0.key) }
        let destination = library.drives.first { $0.letter == target }?.url ?? folder
        Worker.shared.run("Tidying up…", undoName: "Tidy Up", { Tidy.run(files, into: destination) })
        close()
    }
}
