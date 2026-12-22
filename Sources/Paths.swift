// The C and D drives, and turning paths into what people read and type.

import Foundation

/// A folder that is shown as a drive.
struct Drive: Codable, Equatable, Identifiable {
    var letter: String
    var label: String
    var path: String
    var unprotected: Bool?      // true when the user has switched the protection off

    var id: String { return letter }
    var title: String { return "\(label) (\(letter):)" }
    var url: URL { return URL(fileURLWithPath: path, isDirectory: true) }
}

enum Location: Equatable {
    case home                   // the "This Mac" page
    case folder(URL)

    var url: URL? {
        if case .folder(let url) = self { return url }
        return nil
    }
}

struct Crumb: Identifiable, Equatable {
    let id: Int
    let title: String
    let location: Location
}

enum Paths {
    static func drive(for path: String, in drives: [Drive]) -> Drive? {
        return drives.first { path == $0.path || FileOps.isInside(path, $0.path) }
    }

    private static func parts(of path: String, below base: String) -> [String] {
        return path.dropFirst(base.count).split(separator: "/").map(String.init)
    }

    static func crumbs(for location: Location, drives: [Drive], userHome: String) -> [Crumb] {
        var crumbs = [Crumb(id: 0, title: "This Mac", location: .home)]
        guard let url = location.url else { return crumbs }
        let path = url.standardizedFileURL.path
        var base: String
        var title: String
        if let drive = drive(for: path, in: drives) {
            (base, title) = (drive.path, drive.title)
        } else if path == userHome + "/.Trash" || FileOps.isInside(path, userHome + "/.Trash") {
            (base, title) = (userHome + "/.Trash", "Trash")
        } else if path == userHome || FileOps.isInside(path, userHome) {
            (base, title) = (userHome, (userHome as NSString).lastPathComponent)
        } else if path.hasPrefix("/Volumes/"), let name = parts(of: path, below: "/Volumes").first {
            (base, title) = ("/Volumes/" + name, name)
        } else {
            (base, title) = ("/", "Mac disk")
        }
        crumbs.append(Crumb(id: 1, title: title, location: .folder(URL(fileURLWithPath: base, isDirectory: true))))
        for part in parts(of: path, below: base) {
            base = (base as NSString).appendingPathComponent(part)
            crumbs.append(Crumb(id: crumbs.count, title: part,
                                location: .folder(URL(fileURLWithPath: base, isDirectory: true))))
        }
        return crumbs
    }

    /// "C:\Projects\App" inside a drive, the normal path elsewhere.
    static func text(for url: URL, drives: [Drive]) -> String {
        let path = url.standardizedFileURL.path
        guard let drive = drive(for: path, in: drives) else { return path }
        return drive.letter + ":\\" + parts(of: path, below: drive.path).joined(separator: "\\")
    }

    /// Reads "C:\Projects", "c:/projects", "~/Downloads" and "/Users/…". Nil if it is none of these.
    static func parse(_ typed: String, drives: [Drive]) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        if text.count >= 2, text[text.index(after: text.startIndex)] == ":" {
            let letter = text.prefix(1).uppercased()
            guard let drive = drives.first(where: { $0.letter == letter }) else { return nil }
            let rest = text.dropFirst(2).replacingOccurrences(of: "\\", with: "/")
            return drive.url.appendingPathComponent(rest).standardizedFileURL
        }
        if text.hasPrefix("~") || text.hasPrefix("/") {
            return URL(fileURLWithPath: (text as NSString).expandingTildeInPath).standardizedFileURL
        }
        return nil
    }
}
