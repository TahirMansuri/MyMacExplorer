// Copying, moving, renaming and deleting. Two rules hold everywhere in this file:
// nothing is ever overwritten, and nothing is ever deleted for good (only moved to the Trash).

import Foundation

enum ConflictChoice { case replace, keepBoth, skip }

/// One finished change, with what is needed to undo it.
enum Change: Equatable {
    case moved(from: URL, to: URL)
    case created(URL)
    case trashed(original: URL, inTrash: URL)
}

struct Outcome {
    var changes: [Change] = []
    var problems: [String] = []

    /// Where the new or moved items are now.
    var results: [URL] {
        return changes.compactMap {
            switch $0 {
            case .moved(_, let to): return to
            case .created(let url): return url
            case .trashed: return nil
            }
        }
    }
}

enum FileOps {
    private static var files: FileManager { return FileManager.default }

    // MARK: Paths

    /// Also true for a broken symbolic link, which `fileExists` misses.
    static func exists(_ url: URL) -> Bool {
        return (try? files.attributesOfItem(atPath: url.path)) != nil
    }

    static func realPath(_ url: URL) -> String {
        // Resolve the parent only: an item that is itself a link must stay that link.
        return url.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent).standardizedFileURL.path
    }

    static func isInside(_ child: String, _ folder: String) -> Bool {
        let base = folder.hasSuffix("/") ? folder : folder + "/"
        return child.lowercased().hasPrefix(base.lowercased())
    }

    static func sameFolder(_ a: URL, _ b: URL) -> Bool {
        return a.resolvingSymlinksInPath().standardizedFileURL.path
            == b.resolvingSymlinksInPath().standardizedFileURL.path
    }

    static func onSameVolume(_ a: URL, _ b: URL) -> Bool {
        guard let first = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier,
              let second = try? b.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        else { return false }
        return first.isEqual(second)
    }

    private static func split(_ name: String, isFolder: Bool) -> (base: String, ending: String) {
        let ending = (name as NSString).pathExtension
        if isFolder || ending.isEmpty { return (name, "") }
        return ((name as NSString).deletingPathExtension, "." + ending)
    }

    static func isPlainFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }

    /// "Report.pdf", then "Report (2).pdf", "Report (3).pdf"…
    static func freeName(_ name: String, in folder: URL, isFolder: Bool) -> URL {
        let first = folder.appendingPathComponent(name)
        guard exists(first) else { return first }
        let (base, ending) = split(name, isFolder: isFolder)
        var number = 2
        while true {
            let url = folder.appendingPathComponent("\(base) (\(number))\(ending)")
            if !exists(url) { return url }
            number += 1
        }
    }

    /// The name for a copy next to its original: "Report - Copy.pdf".
    static func copyName(of source: URL) -> URL {
        let isFolder = isPlainFolder(source)
        let (base, ending) = split(source.lastPathComponent, isFolder: isFolder)
        return freeName(base + " - Copy" + ending, in: source.deletingLastPathComponent(), isFolder: isFolder)
    }

    // MARK: Changes

    /// The items that would meet another item of the same name in `folder`.
    static func conflicts(_ sources: [URL], in folder: URL) -> [URL] {
        return sources.filter {
            !sameFolder($0.deletingLastPathComponent(), folder)
                && exists(folder.appendingPathComponent($0.lastPathComponent))
        }
    }

    static func transfer(_ sources: [URL], to folder: URL, move: Bool,
                         choose: (URL) -> ConflictChoice) -> Outcome {
        var outcome = Outcome()
        let target = folder.resolvingSymlinksInPath().standardizedFileURL.path
        for source in sources {
            let name = source.lastPathComponent
            let path = realPath(source)
            guard exists(source) else {
                outcome.problems.append("“\(name)” is no longer there.")
                continue
            }
            if path.lowercased() == target.lowercased() || isInside(target, path) {
                outcome.problems.append("“\(name)” cannot go into itself.")
                continue
            }
            var destination = folder.appendingPathComponent(name)
            var replaced: Change?
            if sameFolder(source.deletingLastPathComponent(), folder) {
                if move { continue }
                destination = copyName(of: source)
            } else if exists(destination) {
                switch choose(source) {
                case .skip:
                    continue
                case .keepBoth:
                    destination = freeName(name, in: folder, isFolder: isPlainFolder(source))
                case .replace:
                    // Replacing D/a with D/a/a would send the source to the Trash with it.
                    if isInside(path, realPath(destination)) {
                        outcome.problems.append("“\(name)” cannot replace the folder it is in.")
                        continue
                    }
                    do {
                        replaced = try moveToTrash(destination)
                    } catch {
                        outcome.problems.append("“\(name)”: \(error.localizedDescription)")
                        continue
                    }
                }
            }
            do {
                // Both calls fail, rather than overwrite, if something is there by now.
                if move {
                    try files.moveItem(at: source, to: destination)
                } else {
                    try files.copyItem(at: source, to: destination)
                }
                if let change = replaced { outcome.changes.append(change) }
                outcome.changes.append(move ? .moved(from: source, to: destination) : .created(destination))
            } catch {
                outcome.problems.append("“\(name)”: \(error.localizedDescription)")
                // Put the item that was to be replaced back.
                if let change = replaced {
                    let failures = undo([change])
                    if !failures.isEmpty {
                        outcome.changes.append(change)
                        outcome.problems.append("The item it was to replace is in the Trash.")
                    }
                }
            }
        }
        return outcome
    }

    private static func moveToTrash(_ url: URL) throws -> Change {
        var result: NSURL?
        try files.trashItem(at: url, resultingItemURL: &result)
        guard let inTrash = result as URL? else { throw CocoaError(.fileWriteUnknown) }
        return .trashed(original: url, inTrash: inTrash)
    }

    static func trash(_ urls: [URL]) -> Outcome {
        var outcome = Outcome()
        for url in urls {
            do {
                outcome.changes.append(try moveToTrash(url))
            } catch {
                outcome.problems.append("“\(url.lastPathComponent)”: \(error.localizedDescription)")
            }
        }
        return outcome
    }

    static func rename(_ url: URL, to newName: String) -> Outcome {
        var outcome = Outcome()
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let old = url.lastPathComponent
        if name == old || name.isEmpty { return outcome }
        if name == "." || name == ".." || name.contains("/") || name.contains(":") {
            outcome.problems.append("A name cannot contain “/” or “:”.")
            return outcome
        }
        let destination = url.deletingLastPathComponent().appendingPathComponent(name)
        // "photo" to "Photo" is the same item on most Mac disks, so it "exists" already.
        let onlyCase = name.lowercased() == old.lowercased()
        if exists(destination) && !onlyCase {
            outcome.problems.append("“\(name)” already exists in this folder.")
            return outcome
        }
        do {
            if onlyCase {
                // RENAME_EXCL still refuses when a different item has that exact name.
                if renamex_np(url.path, destination.path, UInt32(RENAME_EXCL)) != 0 {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            } else {
                try files.moveItem(at: url, to: destination)
            }
            outcome.changes.append(.moved(from: url, to: destination))
        } catch {
            outcome.problems.append("“\(old)”: \(error.localizedDescription)")
        }
        return outcome
    }

    static func newFolder(_ name: String, in folder: URL) -> Outcome {
        return create(name, in: folder, isFolder: true) {
            try files.createDirectory(at: $0, withIntermediateDirectories: false)
        }
    }

    static func newTextFile(in folder: URL) -> Outcome {
        return create("New Text File.txt", in: folder, isFolder: false) {
            try Data().write(to: $0, options: .withoutOverwriting)
        }
    }

    private static func create(_ name: String, in folder: URL, isFolder: Bool,
                               _ make: (URL) throws -> Void) -> Outcome {
        var outcome = Outcome()
        let url = freeName(name, in: folder, isFolder: isFolder)
        do {
            try make(url)
            outcome.changes.append(.created(url))
        } catch {
            outcome.problems.append(error.localizedDescription)
        }
        return outcome
    }

    /// Takes changes back, the last one first. Returns what could not be undone.
    static func undo(_ changes: [Change]) -> [String] {
        var problems: [String] = []
        for change in changes.reversed() {
            do {
                switch change {
                case .moved(let from, let to):
                    if from.lastPathComponent.lowercased() == to.lastPathComponent.lowercased(),
                       sameFolder(from.deletingLastPathComponent(), to.deletingLastPathComponent()) {
                        problems += rename(to, to: from.lastPathComponent).problems
                    } else {
                        try files.moveItem(at: to, to: from)
                    }
                case .created(let url):
                    _ = try moveToTrash(url)
                case .trashed(let original, let inTrash):
                    try files.moveItem(at: inTrash, to: original)
                }
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        return problems
    }

    /// Moves items out of the Trash to where they were. A folder that is gone is made again,
    /// and an item gets a number if its old name has been taken.
    static func putBack(_ items: [(inTrash: URL, original: URL)]) -> Outcome {
        var outcome = Outcome()
        for item in items {
            let folder = item.original.deletingLastPathComponent()
            do {
                if !exists(folder) { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
                let destination = freeName(item.original.lastPathComponent, in: folder, isFolder: isPlainFolder(item.inTrash))
                try files.moveItem(at: item.inTrash, to: destination)
                outcome.changes.append(.moved(from: item.inTrash, to: destination))
            } catch {
                outcome.problems.append("“\(item.original.lastPathComponent)”: \(error.localizedDescription)")
            }
        }
        return outcome
    }

    /// Stays the same when an item is moved or renamed on its disk.
    static func fileNumber(_ url: URL) -> UInt64? {
        return (try? files.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? UInt64
    }

    static func freeBytes(_ url: URL) -> Int64? {
        return ((try? files.attributesOfFileSystem(forPath: url.path))?[.systemFreeSize] as? NSNumber)?.int64Value
    }

    // MARK: Protection

    /// The rule that macOS puts on Documents and Desktop. The folder itself cannot be deleted,
    /// moved or renamed; everything inside it can still be changed.
    private static let rule = "group:everyone deny delete"

    private static func output(_ tool: String, _ arguments: [String]) -> (ok: Bool, text: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (false, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus == 0, String(decoding: data, as: UTF8.self))
    }

    static func isProtected(_ url: URL) -> Bool {
        return output("/bin/ls", ["-lde", url.path]).text.contains(rule)
    }

    /// Returns what went wrong, if anything did.
    @discardableResult
    static func setProtected(_ url: URL, _ on: Bool) -> String? {
        guard isPlainFolder(url), isProtected(url) != on else { return nil }
        let result = output("/bin/chmod", [on ? "+a" : "-a", rule, url.path])
        return result.ok ? nil : result.text
    }

    // MARK: Sizes

    struct Total: Equatable {
        var bytes: Int64 = 0
        var files = 0
        var folders = 0
    }

    /// The space a file or a whole folder takes on disk. Nil when cancelled.
    static func measure(_ url: URL, isCancelled: () -> Bool = { false }) -> Total? {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        var total = Total()
        func add(_ item: URL) -> Bool {
            guard let values = try? item.resourceValues(forKeys: keys) else { return false }
            if values.isDirectory == true { return true }
            total.files += 1
            total.bytes += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            return false
        }
        guard add(url) else { return total }
        guard let list = files.enumerator(at: url, includingPropertiesForKeys: Array(keys),
                                          options: [], errorHandler: { _, _ in true }) else { return total }
        for case let item as URL in list {
            if isCancelled() { return nil }
            autoreleasepool { if add(item) { total.folders += 1 } }
        }
        return total
    }
}
