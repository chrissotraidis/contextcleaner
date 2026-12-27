import Foundation
import Darwin

/// Moving to the Trash, putting back, and everything checked before either. Uses real git, the real Trash and small
/// fixture files, and puts back every file it moves.
@main struct TrashTests {
    static var checks = 0
    static func check(_ value: Bool, _ description: String, _ found: @autoclosure () -> Any = "") {
        guard value else { print("FAIL \(description) \(found())"); fflush(stdout); exit(1) }
        checks += 1; print("PASS \(description)")
    }
    @MainActor static func wait(_ what: String, seconds: TimeInterval = 60, until done: () -> Bool) {
        let limit = Date().addingTimeInterval(seconds)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        check(done(), what)
    }
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default, home = root.appendingPathComponent("home").path
        func put(_ path: String, _ text: String) {
            try! fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try! Data(text.utf8).write(to: URL(fileURLWithPath: path))
        }
        func text(_ path: String) -> String? { fm.contents(atPath: path).map { String(decoding: $0, as: UTF8.self) } }
        func git(_ folder: String, _ arguments: [String]) {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-C", folder, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.com", "-c", "commit.gpgsign=false"] + arguments
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try! p.run(); p.waitUntilExit()
        }

        // One item at a time.
        let one = root.appendingPathComponent("plain/one").path
        put(one + "/file.txt", "first")
        let first = moveToTrash(one, identity: fileIdentity(one)!)
        guard case .success(let moved) = first else { print("FAIL a folder moves to the Trash: \(first)"); exit(1) }
        check(fileIdentity(one) == nil && fileIdentity(moved.trash) == moved.identity && trashedState(moved) == .inTrash, "a moved folder is the same folder on disk, now in the Trash")
        put(one + "/new.txt", "something new")
        check(putBack(moved) == "Something else is in its place now" && text(one + "/new.txt") == "something new" && trashedState(moved) == .inTrash, "putting back never replaces what's there now")
        check(rename(one, one + "-new") == 0 && putBack(moved) == nil && text(one + "/file.txt") == "first" && trashedState(moved) == .back, "once the place is free, it's put back whole")
        check(putBack(moved) == nil, "putting back something already back changes nothing")
        check(moveToTrash(one, identity: "0:0") == .failure(TrashError("Replaced since you reviewed it")) && text(one + "/file.txt") == "first", "a folder that isn't the one reviewed is never moved")
        check(moveToTrash(one + "-missing", identity: "0:0") == .failure(TrashError("Already gone")), "a missing folder is reported, not moved")
        let link = root.appendingPathComponent("plain/link").path
        symlink(root.appendingPathComponent("plain").path, link)
        check(moveToTrash(link + "/one", identity: fileIdentity(one)!) == .failure(TrashError("Reached through a link")), "nothing is moved through a link")
        guard case .success(let deep) = moveToTrash(one, identity: fileIdentity(one)!) else { print("FAIL second move"); exit(1) }
        check(rename(root.appendingPathComponent("plain").path, root.appendingPathComponent("plain-away").path) == 0 && putBack(deep) == nil && text(one + "/file.txt") == "first", "a folder it sat in that's gone is made again")
        let never = Trashed(path: root.path + "/never", trash: moved.trash + "-not-here", identity: "1:1")
        check(trashedState(never) == .emptied && putBack(never) == "It's no longer in the Trash", "something emptied from the Trash says so")

        // What depends on an item.
        let links = [ProjectLink(project: "/h/GitHub/a", link: "/h/GitHub/a/ref", target: "/h/w/x/ref"), ProjectLink(project: "/h/GitHub/b", link: "/h/GitHub/b/latest", target: "/h/GitHub/b/build/1")]
        check(linkedInto(["/h/w/x", "/h/w/y"], links: links) == ["/h/w/x"], "a worktree another project links into is held back")
        check(linkedInto(["/h/w/x", "/h/GitHub/a"], links: links).isEmpty, "unless the project linking to it goes too")
        check(linkedInto(["/h/GitHub/b/build"], links: links).isEmpty, "a project's link to its own build output holds nothing back")
        put(root.path + "/same/a/f", "12345"); put(root.path + "/same/b/f", "12345"); put(root.path + "/same/b/more", "x"); put(root.path + "/same/c/f", "12346")
        check(sameBytes(root.path + "/same/a", in: root.path + "/same/b") && !sameBytes(root.path + "/same/a", in: root.path + "/same/c") && !containedFiles(root.path + "/same/b", in: root.path + "/same/a"),
              "a copy has the same bytes, may be missing files the original has, and never holds one of its own")

        // Suggestions from agents.
        check(parseProposal(["--from", "Codex", "--note", "old builds", "/a/b", "/c/d"], input: { Data() })?.items == [.init(path: "/a/b", note: "old builds"), .init(path: "/c/d", note: "old builds")], "paths can be suggested with a reason")
        let json = parseProposal([], input: { Data(#"{"from":"Claude","items":[{"path":"/a/b","note":"why"},{"path":"/c"}]}"#.utf8) })
        check(json?.from == "Claude" && json?.items == [.init(path: "/a/b", note: "why"), .init(path: "/c", note: nil)], "or as JSON, with a reason each")
        check(parseProposal(["/a/b"], input: { Data() }) == nil && parseProposal(["--from", "x"], input: { Data("no".utf8) }) == nil && parseProposal(["--from"], input: { Data() }) == nil, "a suggestion without a name, items or valid JSON is refused")

        // The whole way: a project and its worktrees, scanned, reviewed, moved and put back.
        let main = home + "/GitHub/proj"
        put(main + "/.gitignore", "ref/\nbuild/\n"); put(main + "/ref/game.bin", "game data"); put(main + "/source.txt", "source")
        git(main, ["init", "-q", "-b", "main"]); git(main, ["add", ".gitignore", "source.txt"]); git(main, ["commit", "-qm", "one"])
        let names = ["clean", "copy", "differs", "swapped", "later", "linked", "second"]
        func tree(_ name: String) -> String { home + "/.codex/worktrees/" + name }
        for name in names { git(main, ["worktree", "add", "-q", "-b", "codex/" + name, tree(name)]); put(tree(name) + "/build/a.o", "built") }
        put(tree("copy") + "/ref/game.bin", "game data"); put(tree("differs") + "/ref/game.bin", "GAME DATA")
        try fm.createDirectory(atPath: home + "/GitHub/other", withIntermediateDirectories: true)
        symlink(tree("linked") + "/build", home + "/GitHub/other/shared")
        let store = try AppendStore(root: root.appendingPathComponent("store"))
        let measured = names.map { name -> FolderMeasurement in
            var m = FolderMeasurement(profile: Classifier.profile(path: tree(name), home: home), observedAt: Date(), state: .measured, allocatedBytes: 4096, fileCount: 3, processes: [], activityCheckAvailable: true, elapsedSeconds: 0)
            m.latestModifiedAt = Date(); return m
        }
        try store.append(ScanRecord(id: "trash-scan", startedAt: Date(), finishedAt: Date(), scope: "Known and selected locations", complete: true, measurements: measured, discoveryNotes: []))
        let model = CleanerModel(home: home, dataRoot: store.root, watching: false)
        wait("git and the folders are read") { model.answersReady }
        model.startReview(names.map(tree))
        check(model.review?.stage == .checking && names.allSatisfy { fm.fileExists(atPath: tree($0)) }, "a review starts by checking, with nothing moved")
        wait("the check ends in a review") { model.review?.stage == .ready }
        let reviewed = Set(model.review!.items.map(\.path))
        check(reviewed == Set(["clean", "copy", "swapped", "later", "second"].map(tree)), "clean worktrees, and one whose ref folder is a copy of its checkout's, may go", model.review!.leftOut)
        check(model.review!.leftOut[tree("differs")] != nil && model.review!.leftOut[tree("linked")] == .linked, "one whose ref folder has other bytes in it stays, though names and sizes match; so does one another project links into")
        check(model.review!.items.allSatisfy { $0.losesNothing && $0.identity == fileIdentity($0.path) && !$0.why.isEmpty }, "each says why it's listed and what's lost, and which folder on disk was looked at")
        check(names.allSatisfy { fm.fileExists(atPath: tree($0)) } && model.cleanups.isEmpty, "a review alone moves nothing")
        // After the review: one is replaced by another folder, one gets a new file, one is unticked.
        check(rename(tree("swapped"), tree("swapped") + "-away") == 0, "fixture: a folder is swapped")
        put(tree("swapped") + "/mine.txt", "not reviewed")
        put(tree("later") + "/work.txt", "new work")
        model.review!.items[model.review!.items.firstIndex { $0.path == tree("second") }!].ticked = false
        model.moveReviewed()
        wait("the move ends with a result") { model.review?.stage == .done }
        let done = model.cleanups[0]
        func status(_ name: String) -> Cleanup.Item? { model.cleanups[0].items.first { $0.path == tree(name) } }
        check(status("clean")?.status == .moved && status("copy")?.status == .moved && !fm.fileExists(atPath: tree("clean")) && !fm.fileExists(atPath: tree("copy")), "what passed every check is in the Trash")
        check(status("swapped")?.status != .moved && text(tree("swapped") + "/mine.txt") == "not reviewed", "a folder that took a reviewed one's place is never moved")
        check(status("later")?.status != .moved && text(tree("later") + "/work.txt") == "new work", "new work after the review keeps a worktree in place")
        check(status("second") == nil && fm.fileExists(atPath: tree("second")), "what you untick stays")
        check(text(main + "/ref/game.bin") == "game data" && fm.fileExists(atPath: main + "/source.txt"), "the project itself is untouched")
        check(store.cleanups().contains { $0.id == done.id && $0.items.contains { $0.path == tree("clean") && $0.canPutBack } }, "where each went is saved, so it can be put back after a restart")
        // Still in the Trash: git keeps knowing it, so nothing is forgotten early.
        let known = { gitOutput(main, ["worktree", "list", "--porcelain"]) ?? "" }
        let another = CleanerModel(home: home, dataRoot: store.root, watching: false)
        another.followTrash(); RunLoop.main.run(until: Date().addingTimeInterval(2))
        check(known().contains(tree("clean")) && another.cleanups[0].items.first { $0.path == tree("clean") }?.canPutBack == true, "while it's in the Trash, git still knows the worktree")
        check(model.trashCommandText([tree("second")], id: "x", shell: "/bin/zsh")?.contains("worktree prune") == false, "a copied command doesn't make git forget worktrees you may put back")
        // Put back from a fresh start, as after quitting the app.
        another.putBackItems(done.id)
        wait("putting back ends") { !another.puttingBack }
        check(another.putBackProblems.isEmpty && another.cleanups[0].count(.putBack) == 2 && text(tree("copy") + "/ref/game.bin") == "game data", "everything moved is put back, file for file")
        check(readRepoBackup(tree("clean")).keepsEverything && gitOutput(tree("clean"), ["status", "--porcelain"]) == "", "a worktree put back still works in git")
        // Gone for good: only that worktree is forgotten.
        check(rename(tree("clean"), root.path + "/clean-gone") == 0, "fixture: a worktree goes for good")
        forgetWorktree(tree("clean"), repository: main); forgetWorktree(tree("copy"), repository: main)
        check(!known().contains(tree("clean")) && known().contains(tree("copy")) && fm.fileExists(atPath: tree("copy")), "once it's gone for good git forgets it, and only it")
        // An agent's suggestion.
        model.closeReview()
        check(model.review == nil, "a finished review closes")
        try fm.createDirectory(atPath: home + "/Documents/taxes", withIntermediateDirectories: true)
        let proposal = Proposal(from: "Codex", items: [.init(path: tree("second"), note: "merged"), .init(path: main, note: "trust me"), .init(path: home + "/Documents/taxes", note: "junk"), .init(path: home + "/Documents/no-such-folder", note: "old")])
        try store.append(proposal); model.loadProposals()
        wait("a suggestion reaches the app") { model.proposals == [proposal] }
        model.review(model.proposals[0])
        wait("a suggestion is checked like anything else") { model.review?.stage == .ready }
        check(model.review!.items.map(\.path) == [tree("second")] && model.review!.items[0].note == "merged", "what the app would offer itself is shown with the agent's reason")
        check(model.review!.leftOut[main] == .unsafe && model.review!.leftOut[home + "/Documents/taxes"] == .unsafe, "what it wouldn't is refused, whatever the agent says")
        check(model.review!.leftOut[home + "/Documents/no-such-folder"] == .gone, "and one that isn't there says so")
        model.closeReview(); model.dismiss(proposal)
        check(store.proposals().isEmpty && fm.fileExists(atPath: tree("second")), "a dismissed suggestion is gone from the list and moves nothing")
        // PadMint test builds kept in a release folder: copies of the project, unless someone worked in one.
        let release = home + "/GitHub/proj/private/release-1.0", builds = ["clean1", "clean2", "edited", "commit", "extra", "ownrom"]
        func build(_ name: String) -> String { release + "/verification/padmint-player-check." + name }
        for name in builds {
            put(build(name) + "/padmint/tool.bin", "tool"); git(home, ["clone", "-q", main, build(name) + "/source"])
            // PadMint downloads the original project into the copy's ref folder, a git copy of its own.
            put(build(name) + "/source/ref/upstream/code.c", "code"); git(build(name) + "/source/ref", ["clone", "-q", main, "lib"])
        }
        put(build("edited") + "/source/ref/lib/source.txt", "a fix"); put(build("extra") + "/notes.txt", "notes")
        put(build("commit") + "/source/more.txt", "more"); git(build("commit") + "/source", ["add", "more.txt"]); git(build("commit") + "/source", ["commit", "-qm", "mine"])
        try Data(repeating: 1, count: 64 << 10).write(to: URL(fileURLWithPath: build("ownrom") + "/source/ref/upstream/mine.iso"))
        check(onlyInPlayerCheck(build("clean1")) == nil && onlyInPlayerCheck(build("edited")) == "1 file was changed or added in its source" && onlyInPlayerCheck(build("commit"))?.hasPrefix("Commits") == true && onlyInPlayerCheck(build("extra"))?.contains("notes.txt") == true,
              "a test build is known to be only copies, or what someone changed in it is found, in git copies inside it too", builds.map { onlyInPlayerCheck(build($0)) as Any })
        try? fm.removeItem(atPath: build("clean1") + "/source/source.txt")
        check(onlyInPlayerCheck(build("clean1")) == nil && changedItems("M a b.txt\u{0}?? c\u{0} M d") == ["a b.txt", "c", "d"], "a file missing from the copy isn't work")
        let days = Date().addingTimeInterval(-9 * 86400)
        for case let p as String in fm.enumerator(atPath: release)! { try? fm.setAttributes([.modificationDate: days], ofItemAtPath: release + "/" + p) }
        let buildStore = try AppendStore(root: root.appendingPathComponent("build-store"))
        try buildStore.append(ScanRecord(id: "build-scan", startedAt: Date(), finishedAt: Date(), scope: "Known and selected locations", complete: true, measurements: builds.map { name in
            var m = TreeMeasure.measure(Classifier.profile(path: build(name), home: home), preferences: Preferences(), cancellation: Cancellation(), activity: [], activityAvailable: true)
            m.allocatedBytes = 1 << 30; return m
        }, discoveryNotes: []))
        let second = CleanerModel(home: home, dataRoot: buildStore.root, watching: false)
        second.quietHours = 24
        wait("test builds are read by git") { second.answersReady }
        let listed = Dictionary(second.suggestionList.map { ($0.path, $0.losesNothing) }, uniquingKeysWith: { a, _ in a })
        check(listed == [build("clean1"): true, build("clean2"): true, build("edited"): false, build("commit"): false, build("extra"): false], "untouched test builds lose nothing; ones someone worked in are Review first; one with a game file isn't offered", listed)
        second.startReview(builds.map(build))
        wait("test builds are checked") { second.review?.stage == .ready }
        check(second.review!.leftOut == [build("ownrom"): .gameFiles] && Set(second.review!.items.filter(\.losesNothing).map(\.path)) == [build("clean1"), build("clean2")], "a ref folder inside a test build doesn't hold it back; a game file does", second.review!.leftOut)
        // Someone starts working in one after the review, without changing its dates.
        put(build("clean2") + "/source/source.txt", "late work")
        for p in ["/source/source.txt", "/source"] { try? fm.setAttributes([.modificationDate: days], ofItemAtPath: build("clean2") + p) }
        for index in second.review!.items.indices { second.review!.items[index].ticked = second.review!.items[index].losesNothing }
        second.moveReviewed()
        wait("test builds are moved") { second.review?.stage == .done }
        check(!fm.fileExists(atPath: build("clean1")) && text(build("clean2") + "/source/source.txt") == "late work", "the untouched one is in the Trash; the one worked in since stays")
        second.putBackItems(second.cleanups[0].id)
        wait("test builds are put back") { !second.puttingBack }
        check(text(build("clean1") + "/padmint/tool.bin") == "tool" && fm.fileExists(atPath: build("clean1") + "/source/.git"), "and it's put back whole")
        print("SUCCESS: \(checks) Trash checks. Everything moved was put back. Preserved fixture: \(root.path)")
    }
}
