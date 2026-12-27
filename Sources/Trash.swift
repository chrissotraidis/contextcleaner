import Foundation
import Darwin

// Moving to the Trash and back. Nothing here deletes a file, empties the Trash or replaces anything: every move is a
// rename that keeps the same file on disk, checked before and after.

/// Which file on disk a path is, whatever it's called or wherever it sits: its disk and file number. Links aren't followed.
func fileIdentity(_ path: String) -> String? {
    var st = stat()
    return lstat(path, &st) == 0 ? "\(st.st_dev):\(st.st_ino)" : nil
}
/// Where one file or folder went, so exactly that one can be put back.
struct Trashed: Codable, Equatable { var path: String; var trash: String; var identity: String }

struct TrashError: Error, Equatable { let reason: String; init(_ reason: String) { self.reason = reason } }
/// Moves one item to the Trash, only if it's still the very item that was reviewed, then makes sure it left its place.
func moveToTrash(_ path: String, identity: String) -> Result<Trashed, TrashError> {
    guard let now = fileIdentity(path) else { return .failure(TrashError("Already gone")) }
    guard now == identity else { return .failure(TrashError("Replaced since you reviewed it")) }
    guard MetadataReader.hasNoSymlinkComponents(path) else { return .failure(TrashError("Reached through a link")) }
    var result: NSURL?
    do { try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &result) }
    catch { return .failure(TrashError(error.localizedDescription)) }
    guard fileIdentity(path) != identity else { return .failure(TrashError("macOS left it in place")) }
    return .success(Trashed(path: path, trash: result?.path ?? "", identity: identity))
}
/// Where something moved to the Trash is now. Unknown when macOS doesn't allow looking.
enum TrashedState: Equatable { case inTrash, back, emptied, unknown }
func trashedState(_ item: Trashed) -> TrashedState {
    if fileIdentity(item.path) == item.identity { return .back }
    var st = stat()
    guard !item.trash.isEmpty else { return .unknown }
    if lstat(item.trash, &st) == 0 { return "\(st.st_dev):\(st.st_ino)" == item.identity ? .inTrash : .emptied }
    return errno == ENOENT ? .emptied : .unknown
}
/// Puts one item back where it was. Never replaces anything: if something new sits there, it stays in the Trash.
/// Returns nil when it's back, or why it isn't.
func putBack(_ item: Trashed) -> String? {
    switch trashedState(item) {
    case .back: return nil
    case .emptied: return "It's no longer in the Trash"
    case .unknown: return "macOS didn't allow it. Open the Trash, right-click it and choose Put Back"
    case .inTrash: break
    }
    if fileIdentity(item.path) != nil { return "Something else is in its place now" }
    let parent = (item.path as NSString).deletingLastPathComponent
    do { try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true) } catch { return "Its folder couldn't be made again" }
    guard MetadataReader.hasNoSymlinkComponents(parent) else { return "Its folder is a link now" }
    guard renamex_np(item.trash, item.path, UInt32(RENAME_EXCL)) == 0 else {
        return errno == EEXIST ? "Something else is in its place now" : "macOS didn't allow it. Open the Trash, right-click it and choose Put Back"
    }
    return fileIdentity(item.path) == item.identity ? nil : "It couldn't be found after it was put back"
}

// MARK: - What depends on an item

/// Links near the top of projects and worktrees that lead into another folder: a worktree often links to another's
/// downloads or ref folder rather than copying them. Only names are read, three folders deep.
struct ProjectLink { let project: String, link: String, target: String }
func projectLinks(home: String) -> [ProjectLink] {
    var folders: [String] = []
    for root in Coverage.projectRoots.map({ home + "/" + $0 }) + [home + "/.codex/worktrees"] { folders += folderNames(root).map { root + "/" + $0 } }
    return parallelMap(folders) { folder -> [ProjectLink] in
        var found: [ProjectLink] = [], level = [folder]
        for _ in 0..<3 {
            var next: [String] = []
            for parent in level {
                for name in folderNames(parent) where ![".git", "node_modules"].contains(name) {
                    let path = parent + "/" + name
                    var st = stat()
                    guard lstat(path, &st) == 0 else { continue }
                    if (st.st_mode & S_IFMT) == S_IFLNK {
                        if let real = realpath(path, nil) { found.append(ProjectLink(project: folder, link: path, target: String(cString: real))); free(real) }
                    } else if (st.st_mode & S_IFMT) == S_IFDIR { next.append(path) }
                }
            }
            level = next
        }
        return found
    }.flatMap { $0 }
}
private func folderNames(_ path: String) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] }
/// Items that something staying behind links into: moving one would leave that link leading nowhere.
/// Links inside the items themselves go along with them, and a project's link to its own build output comes back with it.
func linkedInto(_ items: [String], links: [ProjectLink]) -> Set<String> {
    let moving = Set(items)
    return Set(links.filter { !hasAncestor(in: moving, $0.link) }.compactMap { link in items.first { containsPath($0, link.target) && !containsPath(link.project, $0) } })
}
/// Whether every file in a worktree's folder is also in the same place in the checkout it came from, with the same
/// bytes: a copy, so nothing is lost with it. thorough reads the files in full; otherwise names and sizes decide.
func keptInCheckout(_ path: String, home: String = NSHomeDirectory(), thorough: Bool) -> Bool {
    let root = home + "/.codex/worktrees/"
    guard path.hasPrefix(root), let name = path.dropFirst(root.count).split(separator: "/").first,
          let repository = worktreeRepository(root + name), path.hasPrefix(repository + "/"),
          let main = mainCheckout(repository), main != repository else { return false }
    let kept = main + path.dropFirst(repository.count)
    guard containedFiles(path, in: kept) else { return false }
    return !thorough || sameBytes(path, in: kept)
}
/// Whether every file in a has the same bytes as the one in the same place in b.
func sameBytes(_ a: String, in b: String) -> Bool {
    guard let files = fileSizes(a) else { return false }
    return parallelMap(files.filter { $0.value >= 0 }.map(\.key)) { relative -> Bool in
        let path = relative.isEmpty ? a : a + "/" + relative, other = relative.isEmpty ? b : b + "/" + relative
        guard let x = FileHandle(forReadingAtPath: path), let y = FileHandle(forReadingAtPath: other) else { return false }
        defer { try? x.close(); try? y.close() }
        do {
            while true {
                let same: Bool? = try autoreleasepool {
                    let p = try x.read(upToCount: 4 << 20) ?? Data(), q = try y.read(upToCount: 4 << 20) ?? Data()
                    return p != q ? false : p.isEmpty ? true : nil
                }
                if let same { return same }
            }
        } catch { return false }
    }.allSatisfy { $0 }
}
/// Once a worktree has been emptied from the Trash, tells its repository to forget it, so its branch can be used again.
/// Until then the repository still knows it, so putting it back gives a working worktree. Does nothing if it exists.
func forgetWorktree(_ worktree: String, repository: String) {
    guard fileIdentity(worktree) == nil else { return }
    _ = gitOutput(repository, ["worktree", "remove", worktree])
}

// MARK: - Suggestions from agents and scripts

/// Items an agent or script suggests removing, with its reasons. It's only ever a suggestion: the app checks each item
/// by the same rules as its own list, shows them all, and nothing moves until you choose to.
struct Proposal: Codable, Identifiable, Equatable {
    struct Item: Codable, Equatable { var path: String; var note: String? = nil }
    var id = UUID().uuidString
    var at = Date()
    var from: String
    var items: [Item]
}
