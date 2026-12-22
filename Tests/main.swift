// Runs the file operations on real files in a temporary folder.

import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    print((ok ? "ok    " : "FAIL  ") + what + (ok ? "" : " (line \(line))"))
    if !ok { failures += 1 }
}

let files = FileManager.default
let root = files.temporaryDirectory.appendingPathComponent("explorer-tests-" + UUID().uuidString)
var count = 0
func freshFolder() -> URL {
    count += 1
    let url = root.appendingPathComponent("t\(count)")
    try! files.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
@discardableResult func write(_ text: String, _ url: URL) -> URL {
    try! files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: url)
    return url
}
func read(_ url: URL) -> String? { return try? String(contentsOf: url, encoding: .utf8) }
func names(_ url: URL) -> [String] { return ((try? files.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }

do {    // copy and move
    let t = freshFolder(), a = t.appendingPathComponent("a"), b = t.appendingPathComponent("b")
    write("1", a.appendingPathComponent("x.txt")); try! files.createDirectory(at: b, withIntermediateDirectories: true)
    let copy = FileOps.transfer([a.appendingPathComponent("x.txt")], to: b, move: false) { _ in .skip }
    check(copy.problems.isEmpty && read(a.appendingPathComponent("x.txt")) == "1"
          && read(b.appendingPathComponent("x.txt")) == "1", "copy keeps the original")
    let again = FileOps.transfer([a.appendingPathComponent("x.txt")], to: a, move: false) { _ in .skip }
    check(names(a) == ["x - Copy.txt", "x.txt"] && again.problems.isEmpty, "copy in the same folder")
    let still = FileOps.transfer([a.appendingPathComponent("x.txt")], to: a, move: true) { _ in .replace }
    check(still.changes.isEmpty && read(a.appendingPathComponent("x.txt")) == "1", "move to the same folder does nothing")
}
do {    // conflicts
    let t = freshFolder(), b = t.appendingPathComponent("b")
    let x = write("new", t.appendingPathComponent("x.txt")); write("old", b.appendingPathComponent("x.txt"))
    check(FileOps.conflicts([x], in: b) == [x], "conflict is found")
    let skip = FileOps.transfer([x], to: b, move: true) { _ in .skip }
    check(skip.changes.isEmpty && read(b.appendingPathComponent("x.txt")) == "old" && read(x) == "new", "skip changes nothing")
    let both = FileOps.transfer([x], to: b, move: true) { _ in .keepBoth }
    check(read(b.appendingPathComponent("x.txt")) == "old" && read(b.appendingPathComponent("x (2).txt")) == "new", "keep both")
    check(FileOps.undo(both.changes).isEmpty && read(x) == "new" && names(b) == ["x.txt"], "undo a move")
    let replace = FileOps.transfer([x], to: b, move: true) { _ in .replace }
    check(replace.problems.isEmpty && read(b.appendingPathComponent("x.txt")) == "new", "replace")
    check(FileOps.undo(replace.changes).isEmpty && read(b.appendingPathComponent("x.txt")) == "old" && read(x) == "new",
          "undo a replace brings both files back")
}
do {    // dangerous folder moves
    let t = freshFolder(), a = t.appendingPathComponent("a")
    write("deep", a.appendingPathComponent("a/keep.txt")); write("top", a.appendingPathComponent("top.txt"))
    let into = FileOps.transfer([a], to: a.appendingPathComponent("a"), move: true) { _ in .replace }
    check(into.changes.isEmpty && !into.problems.isEmpty && read(a.appendingPathComponent("top.txt")) == "top",
          "a folder cannot go into itself")
    let out = FileOps.transfer([a.appendingPathComponent("a")], to: t, move: true) { _ in .replace }
    check(out.changes.isEmpty && !out.problems.isEmpty && read(a.appendingPathComponent("a/keep.txt")) == "deep",
          "a folder cannot replace the one it is in")
    write("other", t.appendingPathComponent("ab/f.txt"))
    let near = FileOps.transfer([a], to: t.appendingPathComponent("ab"), move: true) { _ in .skip }
    check(near.problems.isEmpty && read(t.appendingPathComponent("ab/a/top.txt")) == "top", "a name that only starts the same is fine")
}
do {    // rename
    let t = freshFolder()
    let x = write("x", t.appendingPathComponent("x.txt")); write("y", t.appendingPathComponent("y.txt"))
    check(!FileOps.rename(x, to: "y.txt").problems.isEmpty && read(t.appendingPathComponent("y.txt")) == "y", "rename never overwrites")
    check(!FileOps.rename(x, to: "a/b").problems.isEmpty, "slash is refused")
    let upper = FileOps.rename(x, to: "X.txt")
    check(upper.problems.isEmpty && names(t).contains("X.txt") && read(t.appendingPathComponent("X.txt")) == "x", "change only the case")
    check(FileOps.undo(upper.changes).isEmpty && names(t).contains("x.txt"), "undo a change of case")
}
do {    // trash and new items
    let t = freshFolder(), x = write("x", t.appendingPathComponent("x.txt"))
    let gone = FileOps.trash([x])
    check(gone.problems.isEmpty && !FileOps.exists(x), "delete goes to the Trash")
    check(FileOps.undo(gone.changes).isEmpty && read(x) == "x", "undo a delete")
    _ = FileOps.newFolder("New Folder", in: t); _ = FileOps.newFolder("New Folder", in: t); _ = FileOps.newTextFile(in: t)
    check(names(t) == ["New Folder", "New Folder (2)", "New Text File.txt", "x.txt"], "new items get free names")
}
do {    // tidy
    let t = freshFolder()
    for name in ["a.jpg", "b.PDF", "c.mp4", "d.mp3", "e.zip", "f.dmg", "g.crdownload", "h.unknownkind", ".hidden.pdf"] {
        write(name, t.appendingPathComponent(name))
    }
    write("in", t.appendingPathComponent("folder/a.jpg")); write("there", t.appendingPathComponent("Images/a.jpg"))
    let before = names(t)
    let plan = try! Tidy.plan(t)
    check(plan.values.reduce(0) { $0 + $1.count } == 6, "tidy plans only loose, known files")
    let done = Tidy.run(plan, into: t)
    check(done.problems.isEmpty && read(t.appendingPathComponent("Images/a.jpg")) == "there"
          && read(t.appendingPathComponent("Images/a (2).jpg")) == "a.jpg", "tidy keeps both files of one name")
    check(names(t) == [".hidden.pdf", "Archives", "Documents", "Images", "Installers", "Music", "Videos", "folder",
                       "g.crdownload", "h.unknownkind"], "tidy leaves the rest alone")
    check(FileOps.undo(done.changes).isEmpty && names(t) == before, "undo puts everything back")
}
do {    // paths
    let drives = [Drive(letter: "C", label: "Work", path: "/Users/t/C"), Drive(letter: "D", label: "Own", path: "/Users/t/D")]
    let app = URL(fileURLWithPath: "/Users/t/C/Projects/App")
    check(Paths.text(for: app, drives: drives) == "C:\\Projects\\App", "path is shown with its drive")
    check(Paths.parse("c:\\Projects\\App", drives: drives)?.path == app.path, "typed drive path")
    check(Paths.parse("C:", drives: drives)?.path == "/Users/t/C", "typed drive letter")
    check(Paths.parse("Z:\\x", drives: drives) == nil && Paths.parse("hello", drives: drives) == nil, "unknown text is refused")
    let crumbs = Paths.crumbs(for: .folder(app), drives: drives, userHome: "/Users/t")
    check(crumbs.map { $0.title } == ["This Mac", "Work (C:)", "Projects", "App"], "crumbs in a drive")
    let other = Paths.crumbs(for: .folder(URL(fileURLWithPath: "/Users/t/Cat")), drives: drives, userHome: "/Users/t")
    check(other.map { $0.title } == ["This Mac", "t", "Cat"], "a folder named like a drive is not in it")
    let sys = Paths.crumbs(for: .folder(URL(fileURLWithPath: "/Library/Fonts")), drives: drives, userHome: "/Users/t")
    check(sys.map { $0.title } == ["This Mac", "Mac disk", "Library", "Fonts"], "crumbs on the Mac disk")
}
do {    // put back
    let t = freshFolder(), x = write("x", t.appendingPathComponent("deep/x.txt"))
    let number = FileOps.fileNumber(x)
    guard case .trashed(let original, let inTrash)? = FileOps.trash([x]).changes.first else { fatalError("not trashed") }
    check(number != nil && FileOps.fileNumber(inTrash) == number, "an item is recognised in the Trash")
    try! files.removeItem(at: t.appendingPathComponent("deep"))
    check(FileOps.putBack([(inTrash, original)]).problems.isEmpty && read(x) == "x", "put back makes a missing folder again")
    guard case .trashed(_, let second)? = FileOps.trash([x]).changes.first else { fatalError("not trashed") }
    write("newer", x)
    check(FileOps.putBack([(second, x)]).problems.isEmpty && read(x) == "newer"
          && read(t.appendingPathComponent("deep/x (2).txt")) == "x", "put back never overwrites")
    let trash = Paths.crumbs(for: .folder(URL(fileURLWithPath: "/Users/t/.Trash/a")), drives: [], userHome: "/Users/t")
    check(trash.map { $0.title } == ["This Mac", "Trash", "a"], "the Trash is shown by name")
}
do {    // protection
    let t = freshFolder(), c = t.appendingPathComponent("C")
    let inside = write("x", c.appendingPathComponent("x.txt"))
    check(FileOps.setProtected(c, true) == nil && FileOps.isProtected(c), "protect a drive folder")
    check(!FileOps.trash([c]).problems.isEmpty && FileOps.exists(c), "a protected folder cannot go to the Trash")
    check((try? files.removeItem(at: c)) == nil && FileOps.exists(c), "or be deleted outright")
    write("x", inside)
    check(!FileOps.rename(c, to: "Z").problems.isEmpty && FileOps.exists(c), "or be renamed")
    let sub = FileOps.newFolder("sub", in: c).results[0]
    check(FileOps.transfer([inside], to: sub, move: true) { _ in .skip }.problems.isEmpty
          && FileOps.trash([sub]).problems.isEmpty, "everything inside it still works")
    check(FileOps.setProtected(c, false) == nil && !FileOps.isProtected(c) && FileOps.trash([c]).problems.isEmpty,
          "without protection it can be deleted")
}
do {    // sizes
    let t = freshFolder(); write(String(repeating: "x", count: 10_000), t.appendingPathComponent("a/b.txt"))
    let total = FileOps.measure(t)
    check(total?.files == 1 && total?.folders == 1 && (total?.bytes ?? 0) >= 10_000, "folder size")
}
try? files.removeItem(at: root)
print(failures == 0 ? "All tests passed." : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
