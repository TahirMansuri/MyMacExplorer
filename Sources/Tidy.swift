// Sorting loose files into folders by kind. Only plans; FileOps does the moving.

import Foundation
import UniformTypeIdentifiers

enum FileKind: String, CaseIterable, Identifiable {
    case images = "Images"
    case documents = "Documents"
    case videos = "Videos"
    case music = "Music"
    case archives = "Archives"
    case installers = "Installers"
    case code = "Code"

    var id: String { return rawValue }
    var symbol: String {
        switch self {
        case .images: return "photo"
        case .documents: return "doc.text"
        case .videos: return "film"
        case .music: return "music.note"
        case .archives: return "archivebox"
        case .installers: return "shippingbox"
        case .code: return "chevron.left.forwardslash.chevron.right"
        }
    }

    private static let endings: [(FileKind, Set<String>)] = [
        (.installers, ["dmg", "pkg", "mpkg", "iso", "exe", "msi", "apk"]),
        (.archives, ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"]),
        (.documents, ["pdf", "doc", "docx", "xls", "xlsx", "csv", "ppt", "pptx", "txt", "md", "rtf", "odt",
                      "ods", "odp", "pages", "numbers", "key", "epub"]),
        (.code, ["java", "py", "js", "ts", "c", "cpp", "h", "swift", "php", "sql", "json", "xml", "yml", "yaml",
                 "html", "css", "sh", "ipynb", "jar"]),
        (.images, ["svg", "psd", "ai", "webp"])
    ]

    /// Nil for a kind of file that is best left where it is.
    static func of(_ name: String) -> FileKind? {
        let ending = (name as NSString).pathExtension.lowercased()
        guard !ending.isEmpty else { return nil }
        for (kind, list) in endings where list.contains(ending) { return kind }
        guard let type = UTType(filenameExtension: ending) else { return nil }
        if type.conforms(to: .image) { return .images }
        if type.conforms(to: .movie) { return .videos }
        if type.conforms(to: .audio) { return .music }
        return nil
    }
}

enum Tidy {
    private static let unfinished: Set<String> = ["crdownload", "download", "part", "partial", "tmp"]

    /// The loose files in `folder`, by kind. Folders, hidden files and unfinished downloads stay out.
    static func plan(_ folder: URL) throws -> [FileKind: [URL]] {
        let list = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)
        var plan: [FileKind: [URL]] = [:]
        for url in list.sorted(by: { $0.path.localizedStandardCompare($1.path) == .orderedAscending }) {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  !unfinished.contains(url.pathExtension.lowercased()),
                  let kind = FileKind.of(url.lastPathComponent) else { continue }
            plan[kind, default: []].append(url)
        }
        return plan
    }

    /// Moves each kind into its own folder inside `destination`. Same names get a number.
    static func run(_ plan: [FileKind: [URL]], into destination: URL) -> Outcome {
        var outcome = Outcome()
        for kind in FileKind.allCases {
            guard let files = plan[kind], !files.isEmpty else { continue }
            var folder = destination.appendingPathComponent(kind.rawValue, isDirectory: true)
            if !FileOps.exists(folder) || !FileOps.isPlainFolder(folder) {
                let made = FileOps.newFolder(kind.rawValue, in: destination)
                outcome.problems += made.problems
                guard let url = made.results.first else { continue }
                outcome.changes += made.changes
                folder = url
            }
            let moved = FileOps.transfer(files, to: folder, move: true) { _ in .keepBoth }
            outcome.changes += moved.changes
            outcome.problems += moved.problems
        }
        return outcome
    }
}
