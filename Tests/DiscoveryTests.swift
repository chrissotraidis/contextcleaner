import Foundation
@main struct DiscoveryTests {
    @MainActor static func main() throws {
        var count = 0
        func check(_ condition: Bool, _ message: String) { precondition(condition, message); count += 1; print("PASS " + message) }
        let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString)
        let storage = try AppendStore(root: root.appendingPathComponent("store"))
        let home = root.appendingPathComponent("home").path
        let discovered = Classifier.profile(path: home + "/new-build-output", home: home, readMetadata: false)
        let selected = home + "/selected-but-not-scanned"
        try storage.saveDiscovery(Discovery(profiles: [discovered], notes: ["Fixture discovery"] ))
        let firstFile = try FileManager.default.contentsOfDirectory(at: storage.root.appendingPathComponent("discoveries"), includingPropertiesForKeys: nil)[0]
        let firstBytes = try Data(contentsOf: firstFile)
        let later = Classifier.profile(path: home + "/later-location", home: home, readMetadata: false)
        try storage.saveDiscovery(Discovery(profiles: [later], notes: ["Fixture later limited discovery"]))
        var prefs = Preferences(); prefs.customRoots = [selected]; prefs.lastDiscovery = Date(); prefs.dailyWhileOpen = false
        try storage.save(prefs)
        let reloaded = CleanerModel(home: home, dataRoot: storage.root)
        check(reloaded.records.isEmpty, "discovery does not fabricate a scan record")
        check(Set(reloaded.discovery.profiles.map(\.path)) == Set([discovered.path,later.path,selected]), "discovered and selected unmeasured locations survive model restart")
        check(reloaded.rows.allSatisfy { $0.measurement.state == .pending && $0.bytes == -1 && $0.status == "Not scanned" }, "unmeasured locations have no size or measured status")
        check(reloaded.rows.allSatisfy { historyPoints($0.id, records: reloaded.records).isEmpty }, "discovery never invents measurement history")
        reloaded.selection = [discovered.path, later.path]
        reloaded.search = "new-build-output"; reloaded.retainVisibleSelection()
        check(reloaded.selection == [discovered.path] && reloaded.selected == discovered.path, "filtering a multi-selection retains only visible rows and updates the inspector")
        reloaded.section = .watching; reloaded.retainVisibleSelection()
        check(reloaded.selection.isEmpty && reloaded.selected == nil && !reloaded.canRescanSelection, "switching views clears hidden selection and disables rescan")
        reloaded.search = ""
        reloaded.section = .needsAttention
        check(reloaded.rows.isEmpty && reloaded.attentionCount == 0, "unscanned folders are not scan errors")
        check(reloaded.overview.pendingCount == 3, "unscanned folders have a separate overview count")
        reloaded.section = .locations; reloaded.locationFilter = .unscanned
        check(reloaded.rows.count == 3, "unscanned folders remain available in their own filter")
        reloaded.policy(selected) { $0.excluded = true; $0.note = "Fixture exclusion" }
        check(!reloaded.rows.contains { $0.id == selected }, "exclusion still governs persisted discovery")
        let second = CleanerModel(home: home, dataRoot: storage.root)
        check(second.preferences.excluded(selected) && second.preferences.policy(selected).note == "Fixture exclusion", "policy edits survive alongside preserved discovery")
        check(try Data(contentsOf: firstFile) == firstBytes, "a later discovery never overwrites the earlier inventory")
        check(try FileManager.default.contentsOfDirectory(atPath: storage.root.appendingPathComponent("discoveries").path).count == 2, "discovery snapshots append without pruning")
        let token = Cancellation(); token.cancel()
        var callbacks = 0
        let cancelled = Inventory.discover(home: home, preferences: prefs, cancellation: token) { _ in callbacks += 1 }
        check(cancelled.complete == false && callbacks == 0, "pre-cancelled discovery avoids filesystem progress and records incompleteness")
        let before = second.discovery.profiles.count
        second.acceptDiscovery(Discovery(profiles: [], notes: ["Cancelled fixture"], complete: false))
        check(second.discovery.profiles.count == before, "partial discovery retains previously known locations")
        let date = second.preferences.lastDiscovery
        second.recordDiscovery()
        check(second.preferences.lastDiscovery == date, "partial discovery does not delay the next scheduled rediscovery")
        second.setAppearance("Light")
        let appearanceRestart = CleanerModel(home: home, dataRoot: storage.root)
        check(appearanceRestart.preferences.appearance == "Light", "appearance survives actual model restart")
        appearanceRestart.setAppearance("Unexpected")
        check(appearanceRestart.preferences.appearance == "Light", "unrecognized appearance does not corrupt saved preference")
        check(appearanceRestart.preferences.excluded(selected), "appearance update preserves unrelated exclusions")
        let grower = Classifier.profile(path: home + "/grower", home: home, readMetadata: false)
        let steady = Classifier.profile(path: home + "/steady", home: home, readMetadata: false)
        let expected = Classifier.profile(path: home + "/expected", home: home, readMetadata: false)
        func measure(_ profile: FolderProfile, _ bytes: Int64, _ date: Date) -> FolderMeasurement {
            var m = FolderMeasurement(profile: profile, observedAt: date, state: .measured, allocatedBytes: bytes, fileCount: 1, processes: [], activityCheckAvailable: true, elapsedSeconds: 0)
            m.scopeID = "metadata-v1:"; return m
        }
        let t0 = Date().addingTimeInterval(-86400), t1 = Date()
        let watchModel = CleanerModel(home: home, dataRoot: storage.root)
        watchModel.policy(expected.path) { $0.expected = true }
        let baseline = ScanRecord(id: "auto-baseline", startedAt: t0, finishedAt: t0, scope: "fixture", complete: true, measurements: [measure(grower, 1_000_000_000, t0), measure(steady, 5_000_000_000, t0), measure(expected, 1_000_000_000, t0)], discoveryNotes: [])
        let laterScan = ScanRecord(id: "auto-later", startedAt: t1, finishedAt: t1, scope: "fixture", complete: true, measurements: [measure(grower, 3_000_000_000, t1), measure(steady, 5_000_000_100, t1), measure(expected, 9_000_000_000, t1)], discoveryNotes: [])
        watchModel.records = [baseline, laterScan]
        watchModel.autoWatch(after: laterScan)
        check(watchModel.preferences.policy(grower.path).watched && watchModel.preferences.policy(grower.path).autoWatched == true, "a location that grew about 2 GB across comparable scans is watched automatically")
        check(watchModel.preferences.policy(grower.path).autoWatchedBytes == 2_000_000_000, "the growth that triggered watching is recorded")
        check(!watchModel.preferences.policy(steady.path).watched, "tiny growth below the floor is not auto-watched")
        check(!watchModel.preferences.policy(expected.path).watched, "expected growth is never auto-watched")
        watchModel.undoAutoWatch(grower.path)
        check(!watchModel.preferences.policy(grower.path).watched && watchModel.preferences.policy(grower.path).autoWatched == nil, "undo removes the automatic watch")
        let reopened = CleanerModel(home: home, dataRoot: storage.root)
        check(!reopened.preferences.policy(grower.path).watched && reopened.preferences.policy(expected.path).expected, "undo and expected flags persist across restart")
        // Warm each cache, then mutate data without changing the record or profile count.
        _ = watchModel.rows; _ = watchModel.overview; _ = watchModel.history(grower.path)
        watchModel.records[1].measurements[0].allocatedBytes = 4_000_000_000
        check(watchModel.latest.first { $0.profile.path == grower.path }?.allocatedBytes == 4_000_000_000, "same-count record updates invalidate latest measurements")
        check(watchModel.growthSummary(grower.path).delta == 3_000_000_000, "same-count updates invalidate cached growth")
        check(watchModel.history(grower.path).last?.bytes == 4_000_000_000, "same-count updates invalidate cached history")
        check(watchModel.rows.first { $0.id == grower.path }?.bytes == 4_000_000_000, "same-count updates invalidate table rows")
        check(watchModel.overview.measuredBySize.first { $0.profile.path == grower.path }?.allocatedBytes == 4_000_000_000, "same-count updates invalidate Overview")
        watchModel.discovery = Discovery(profiles: [discovered], notes: [])
        _ = watchModel.rows
        watchModel.discovery = Discovery(profiles: [later], notes: [])
        check(watchModel.rows.contains { $0.id == later.path } && !watchModel.rows.contains { $0.id == discovered.path }, "same-count discovery replacements invalidate rows")
        watchModel.running = true
        watchModel.partial = [measure(grower, 6_000_000_000, t1)]
        _ = watchModel.latest
        watchModel.partial[0].allocatedBytes = 7_000_000_000
        check(watchModel.latest.first { $0.profile.path == grower.path }?.allocatedBytes == 7_000_000_000, "same-count partial updates invalidate live measurements")
        watchModel.running = false
        check(watchModel.latest.first { $0.profile.path == grower.path }?.allocatedBytes == 4_000_000_000, "stopping a scan drops partial cache values")
        watchModel.selection = [grower.path]
        check(watchModel.canRescanSelection, "single included selection enables a folder rescan")
        watchModel.selection = [grower.path, steady.path]
        check(!watchModel.canRescanSelection, "multi-selection cannot accidentally rescan its first folder")
        watchModel.selection = [grower.path]
        watchModel.policy(grower.path) { $0.excluded = true }
        check(!watchModel.canRescanSelection, "excluded selection disables a folder rescan")
        watchModel.setAppearance("Dark"); watchModel.toggleAppearance()
        check(watchModel.preferences.appearance == "Light", "menu appearance toggle honors explicit dark preference")
        watchModel.toggleAppearance()
        check(watchModel.preferences.appearance == "Dark", "menu appearance toggle switches back to dark")
        var entry = Coverage.entries[0]; entry.relativePath = "store"
        check(Coverage.presence(entry, home: root.path) == .present, "coverage detects a present fixture directory")
        entry.relativePath = "absent-fixture"
        check(Coverage.presence(entry, home: root.path) == .missing, "coverage distinguishes a missing directory")
        entry.relativePath = String(repeating: "x", count: 300)
        check(Coverage.presence(entry, home: root.path) == .unavailable, "filesystem errors are never reported as a missing directory")
        var legacyWatch = LocationPolicy(recurring: true)
        check(legacyWatch.isWatched, "legacy Recurring preferences participate in Watching")
        legacyWatch.isWatched = false
        check(!legacyWatch.watched && !legacyWatch.recurring, "Stop Watching clears both legacy and current watch flags")
        legacyWatch.isWatched = true
        check(legacyWatch.watched && !legacyWatch.recurring, "new watch choices use one canonical stored flag")
        var failed = measure(steady, 0, t1); failed.state = .inaccessible; failed.allocatedBytes = nil
        var stoppedFolder = measure(expected, 0, t1); stoppedFolder.state = .cancelled; stoppedFolder.allocatedBytes = nil
        watchModel.records = [ScanRecord(id: "issue-test", startedAt: t1, finishedAt: t1, scope: "fixture", complete: false, measurements: [failed, stoppedFolder], discoveryNotes: [])]
        watchModel.section = .needsAttention
        check(watchModel.attentionCount == 1 && watchModel.rows.map(\.id) == [steady.path], "scan issues include access failures but not pending or user-stopped folders")
        // A quick scheduled check that can't finish a big folder keeps the size a full scan found; a full scan's failure still shows.
        var tooBig = measure(steady, 0, t1.addingTimeInterval(60)); tooBig.state = .limited; tooBig.allocatedBytes = nil
        let full = ScanRecord(id: "full", startedAt: t0, finishedAt: t0, scope: "Known and selected locations", complete: true, measurements: [measure(steady, 5_000_000_000, t0)], discoveryNotes: [])
        watchModel.records = [full, ScanRecord(id: "quick", startedAt: t1, finishedAt: t1.addingTimeInterval(60), scope: "Priority locations (up to 12)", complete: true, measurements: [tooBig], discoveryNotes: [])]
        check(watchModel.latest.first { $0.profile.path == steady.path }?.allocatedBytes == 5_000_000_000 && watchModel.attentionCount == 0, "a scheduled check that hits its limit keeps the full scan's size")
        watchModel.records = [full, ScanRecord(id: "full-later", startedAt: t1, finishedAt: t1.addingTimeInterval(60), scope: "Known and selected locations", complete: true, measurements: [tooBig], discoveryNotes: [])]
        check(watchModel.attentionCount == 1, "a full scan that hits its limit still shows under Couldn't Scan")
        // Hourly capacity readings: a timestamp and two numbers, appended, never removed.
        let capacityModel = CleanerModel(home: home, dataRoot: storage.root)
        let startCount = capacityModel.capacity.count
        let base = Date(timeIntervalSince1970: 2_000_000_000)
        capacityModel.volume = VolumeSnapshot(date: base, total: 1_000, free: 400)
        capacityModel.recordCapacityIfDue()
        check(capacityModel.capacity.last == CapacityReading(date: base, total: 1_000, free: 400) && capacityModel.capacity.count == startCount + 1, "a capacity reading stores its time, total and free space")
        capacityModel.volume = VolumeSnapshot(date: base.addingTimeInterval(600), total: 1_000, free: 390)
        capacityModel.recordCapacityIfDue()
        check(capacityModel.capacity.count == startCount + 1, "a second reading within the hour is not stored")
        capacityModel.volume = VolumeSnapshot(date: base.addingTimeInterval(CleanerModel.capacityInterval), total: 1_000, free: 380)
        capacityModel.recordCapacityIfDue()
        check(capacityModel.capacity.count == startCount + 2, "the next reading is stored about an hour later")
        let capacityFiles = try FileManager.default.contentsOfDirectory(atPath: storage.root.appendingPathComponent("capacity").path)
        check(capacityFiles.count == capacityModel.capacity.count, "each reading is its own new file and none is removed")
        let capacityRestart = CleanerModel(home: home, dataRoot: storage.root)
        check(capacityRestart.capacity == capacityModel.capacity, "readings reload after a restart without being rewritten")
        check(capacityRestart.usage.contains { $0.date == base && $0.used == 600 }, "stored readings appear on the Space used chart")
        capacityRestart.volume = VolumeSnapshot(date: base.addingTimeInterval(7200), total: 1_000, free: 350)
        capacityRestart.lastResult = nil
        capacityRestart.open(grower.path)
        check(capacityRestart.section == .locations && capacityRestart.selected == grower.path && capacityRestart.locationFilter == .all, "opening a folder from Overview shows it selected in Folders")
        // Can I remove it? Safe folders are totalled and filtered; gone folders drop out of both.
        let verdictModel = CleanerModel(home: home, dataRoot: storage.root)
        var buildProfile = Classifier.profile(path: home + "/verdict/DerivedData", home: home, readMetadata: false); buildProfile.category = .buildOutput
        var oldBuild = measure(buildProfile, 5_000_000_000, t0); oldBuild.latestModifiedAt = Date().addingTimeInterval(-30 * 86400)
        var libraryProfile = Classifier.profile(path: home + "/verdict/Library", home: home, readMetadata: false); libraryProfile.category = .appData
        verdictModel.records = [ScanRecord(id: "verdicts", startedAt: t0, finishedAt: t0, scope: "fixture", complete: true, measurements: [oldBuild, measure(libraryProfile, 9_000_000_000, t0)], discoveryNotes: [])]
        verdictModel.gone = []
        check(verdictModel.overview.safe.map(\.profile.path) == [buildProfile.path] && verdictModel.overview.safeBytes == 5_000_000_000, "the Overview totals only folders that are safe to remove")
        // A project build folder waits for git activity before it can be called safe.
        let heldModel = CleanerModel(home: home, dataRoot: storage.root)
        var projectBuild = Classifier.profile(path: home + "/GitHub/held/build", home: home, readMetadata: false); projectBuild.category = .buildOutput
        var oldProjectBuild = measure(projectBuild, 2_000_000_000, t0); oldProjectBuild.latestModifiedAt = Date().addingTimeInterval(-30 * 86400)
        let held = heldModel.adviceFor(oldProjectBuild)
        check(!heldModel.projectsRead && held.verdict == .check && held.short == "Checking git…", "a project build folder isn't called safe until its git activity has been read")
        verdictModel.section = .locations; verdictModel.locationFilter = .safe
        check(verdictModel.rows.map(\.id) == [buildProfile.path], "Safe to remove lists safe folders only")
        verdictModel.locationFilter = .keep
        check(verdictModel.rows.map(\.id) == [libraryProfile.path] && verdictModel.rows.first?.advice.verdict == .keep, "app libraries are listed under Keep")
        verdictModel.gone = [buildProfile.path]
        check(verdictModel.overview.safe.isEmpty && !verdictModel.overview.measuredBySize.contains { $0.profile.path == buildProfile.path }, "a folder that's gone leaves the Overview's totals")
        verdictModel.locationFilter = .all
        check(!verdictModel.rows.contains { $0.id == buildProfile.path } && verdictModel.gone.contains(buildProfile.path), "a folder that's no longer on disk is hidden from the list and counted as hidden")
        verdictModel.locationFilter = .safe
        check(verdictModel.rows.isEmpty, "a gone folder is never offered as safe to remove")
        // Keep: one choice takes a folder out of every suggestion and into Kept, with its size.
        verdictModel.gone = []
        verdictModel.policy(buildProfile.path) { $0.isKept = true }
        check(verdictModel.rows.isEmpty && verdictModel.overview.safe.isEmpty, "a kept folder is never suggested")
        verdictModel.section = .kept
        check(verdictModel.rows.first { $0.id == buildProfile.path }?.status == "Ignored" && verdictModel.rows.allSatisfy { $0.policy.isKept || $0.policy.excluded }
              && verdictModel.keptSummary.keptBytes == 5_000_000_000 && verdictModel.keptSummary.kept.map(\.profile.path) == [buildProfile.path],
              "kept and turned-off folders share their own view, and kept ones have their own total")
        verdictModel.policy(buildProfile.path) { $0.isKept = false }
        verdictModel.section = .locations
        check(verdictModel.rows.map(\.id) == [buildProfile.path], "stopping keeping brings the suggestion back")
        verdictModel.locationFilter = .all
        let byScore = [KeyPathComparator(\FolderRow.idleScore, order: .reverse)], byName = [KeyPathComparator(\FolderRow.name)]
        check(verdictModel.sortedRows(byScore).map(\.id) == verdictModel.rows.sorted(using: byScore).map(\.id)
              && verdictModel.sortedRows(byName).map(\.id) == verdictModel.rows.sorted(using: byName).map(\.id)
              && verdictModel.sortedRows(byScore).map(\.id) == verdictModel.rows.sorted(using: byScore).map(\.id),
              "the cached table order matches a fresh sort, for the default order and after switching orders")
        // Back and Forward: opening a folder from the Overview, then going up, can be walked back step by step.
        let navModel = CleanerModel(home: home, dataRoot: storage.root)
        navModel.records = verdictModel.records
        navModel.section = .overview
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        // The app opens on the Overview; count steps from here.
        let startSteps = navModel.backStack.count
        navModel.open(buildProfile.path)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        navModel.selected = libraryProfile.path
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let afterClicks = navModel.backStack.count - startSteps
        navModel.goBack()
        check(afterClicks == 1 && navModel.section == .overview && navModel.selected == nil && navModel.forwardStack.count == 1,
              "Back returns to the Overview in one step; clicking between listed rows isn't a separate step")
        navModel.goForward()
        check(navModel.section == .locations && navModel.selected == libraryProfile.path, "Forward returns to the folder")
        let legacyPolicy = try? JSONDecoder().decode(LocationPolicy.self, from: Data(#"{"watched":false,"recurring":false,"expected":false,"excluded":false,"tags":[],"note":""}"#.utf8))
        check(legacyPolicy?.isKept == false, "preferences saved before Keep existed still load")
        // Gone folders are not problems to fix.
        var goneProfile = Classifier.profile(path: home + "/verdict/Removed", home: home, readMetadata: false); goneProfile.category = .appData
        var goneItem = measure(goneProfile, 1_000, t0); goneItem.state = .missing
        verdictModel.records.append(ScanRecord(id: "missing", startedAt: t0, finishedAt: t0.addingTimeInterval(1), scope: "fixture", complete: false, measurements: [goneItem], discoveryNotes: []))
        verdictModel.gone = [goneProfile.path]
        verdictModel.section = .needsAttention
        check(verdictModel.rows.isEmpty && verdictModel.attentionCount == 0, "a folder that's gone never shows up as a scan problem")
        // Default order: big folders you haven't used lately come first.
        let fresh = FolderRow(measurement: measure(libraryProfile, 50_000_000_000, t0), policy: LocationPolicy(), change: GrowthSummary(), advice: Advice(verdict: .check, reason: "", howTo: "", command: nil, lastUsed: Date()))
        let idle = FolderRow(measurement: measure(buildProfile, 10_000_000_000, t0), policy: LocationPolicy(), change: GrowthSummary(), advice: Advice(verdict: .check, reason: "", howTo: "", command: nil, lastUsed: Date().addingTimeInterval(-120 * 86400)))
        check(idle.idleScore > fresh.idleScore * 100, "a 10 GB folder unused for four months outranks a 50 GB folder used today")
        // Git activity, read from a real throwaway repository inside the fixture folder.
        let repo = root.appendingPathComponent("gitfixture"), tree = root.appendingPathComponent("gitfixture-feature")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        func git(_ arguments: [String]) {
            let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", repo.path, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.com", "-c", "commit.gpgsign=false"] + arguments
            process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            try? process.run(); process.waitUntilExit()
        }
        git(["init", "-q", "-b", "main"])
        try Data("one".utf8).write(to: repo.appendingPathComponent("file.txt"))
        git(["add", "file.txt"]); git(["commit", "-qm", "one"])
        let clean = readProjectActivity(repo.path)
        check(clean.branch == "main" && clean.uncommitted == 0 && clean.lastCommit != nil && !clean.isWorktree && clean.active(), "git activity reads the branch, a fresh commit and a clean tree")
        try Data("two".utf8).write(to: repo.appendingPathComponent("file.txt"))
        check(readProjectActivity(repo.path).uncommitted == 1, "uncommitted changes are counted")
        git(["worktree", "add", "-q", "-b", "feature", tree.path])
        let worktree = readProjectActivity(tree.path)
        check(worktree.isWorktree && worktree.registered == true && worktree.merged == true && worktree.mainRepository == repo.path && worktree.branch == "feature",
              "a worktree is recognized, with its main repository and merge state")
        check(repositoryRoot(for: tree.path + "/build/intermediates", home: root.path) == tree.path && repositoryRoot(for: root.path + "/elsewhere", home: root.path) == nil, "a folder finds its project by looking for .git above it")
        // 0.19: Codex worktrees are measured whole, and a worktree folder that wraps its repository (name/repo/.git) is looked inside.
        let codexHome = root.appendingPathComponent("codex-home").path
        let fm = FileManager.default
        for folder in [".codex/worktrees/flat/build", ".codex/worktrees/wrapped/app/build", ".codex/tasks/task-a/work/run-1"] {
            try fm.createDirectory(atPath: codexHome + "/" + folder, withIntermediateDirectories: true)
        }
        try writeNew(Data("gitdir: /nowhere/.git/worktrees/flat\n".utf8), to: URL(fileURLWithPath: codexHome + "/.codex/worktrees/flat/.git"))
        try writeNew(Data("gitdir: /nowhere/.git/worktrees/b\n".utf8), to: URL(fileURLWithPath: codexHome + "/.codex/worktrees/wrapped/app/.git"))
        try writeNew(Data(), to: URL(fileURLWithPath: codexHome + "/.codex/worktrees/wrapped/.codex-worktree-name"))
        let found = Set(Inventory.discover(home: codexHome, preferences: Preferences()).profiles.map(\.path))
        let expectedPaths = [".codex/worktrees/flat", ".codex/worktrees/flat/build", ".codex/worktrees/wrapped", ".codex/worktrees/wrapped/app/build", ".codex/tasks/task-a", ".codex/tasks/task-a/work"].map { codexHome + "/" + $0 }
        check(expectedPaths.allSatisfy(found.contains), "worktrees and task folders are measured whole, with the build and work folders of the repository inside, nested or not")
        check(worktreeRepository(codexHome + "/.codex/worktrees/wrapped") == codexHome + "/.codex/worktrees/wrapped/app" && worktreeRepository(codexHome + "/.codex/worktrees/flat") == codexHome + "/.codex/worktrees/flat"
              && worktreeRepository(codexHome + "/.codex/tasks/task-a") == nil, "a worktree folder's repository is itself or the one repository it wraps")
        // 0.30: app caches, Rust toolchains and what Codex tasks left in ~/.codex are found; Apple's caches and Codex's own folders aren't.
        for folder in ["Library/Caches/Counterpart/models", "Library/Caches/com.apple.Safari/x", ".rustup/toolchains/stable-aarch64-apple-darwin/lib", ".codex/release-work/run1/x", ".codex/memories/m1/x"] {
            try fm.createDirectory(atPath: codexHome + "/" + folder, withIntermediateDirectories: true)
        }
        let wider = Set(Inventory.discover(home: codexHome, preferences: Preferences()).profiles.map(\.path))
        check(["Library/Caches/Counterpart", ".rustup/toolchains/stable-aarch64-apple-darwin", ".codex/release-work/run1"].map { codexHome + "/" + $0 }.allSatisfy(wider.contains)
              && !wider.contains(codexHome + "/Library/Caches/com.apple.Safari") && !wider.contains(codexHome + "/.codex/memories/m1"),
              "app caches, Rust toolchains and Codex task folders are scanned; Apple's caches and Codex's own folders aren't")
        // Real git: a worktree is clean only while nothing in it exists only there.
        let gitRoot = root.appendingPathComponent("git").path, mainRepo = gitRoot + "/main", wtree = gitRoot + "/wtree"
        try fm.createDirectory(atPath: mainRepo + "/ref", withIntermediateDirectories: true)
        func runGit(_ arguments: [String]) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git"); p.arguments = arguments; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try? p.run(); p.waitUntilExit() }
        try writeNew(Data("ref/\nbuild/\n".utf8), to: URL(fileURLWithPath: mainRepo + "/.gitignore"))
        try writeNew(Data("input".utf8), to: URL(fileURLWithPath: mainRepo + "/ref/game.bin"))
        runGit(["-C", mainRepo, "init", "-q"]); runGit(["-C", mainRepo, "add", ".gitignore"])
        runGit(["-C", mainRepo, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "init"])
        runGit(["-C", mainRepo, "worktree", "add", "-q", "-b", "codex/t", wtree])
        try fm.createDirectory(atPath: wtree + "/build", withIntermediateDirectories: true)
        try writeNew(Data("out".utf8), to: URL(fileURLWithPath: wtree + "/build/a.o"))
        check(readRepoBackup(wtree).keepsEverything && readRepoBackup(wtree).mainRepository.map { URL(fileURLWithPath: $0).lastPathComponent } == "main", "a fresh worktree holding only build output keeps nothing unique")
        try fm.createDirectory(atPath: wtree + "/ref", withIntermediateDirectories: true)
        try writeNew(Data("input".utf8), to: URL(fileURLWithPath: wtree + "/ref/game.bin"))
        let copied = readRepoBackup(wtree)
        check(copied.keepsEverything && copied.copiedIgnored == ["ref/"], "an ignored ref/ that matches the main checkout's, file for file, is a copy")
        try writeNew(Data("save".utf8), to: URL(fileURLWithPath: wtree + "/ref/save.dat"))
        check(!readRepoBackup(wtree).keepsEverything && readRepoBackup(wtree).unkeptIgnored == ["ref/"], "a new file inside an ignored folder makes the worktree hold something only it has")
        try writeNew(Data("x".utf8), to: URL(fileURLWithPath: wtree + "/notes.txt"))
        check(readRepoBackup(wtree).changes == 1 && !readRepoBackup(wtree).keepsEverything, "an untracked file counts as uncommitted")
        // 0.22: big folders git ignores are found and measured on their own, and APFS clones count once.
        let sonicHome = root.appendingPathComponent("sonic-home").path, sonic = sonicHome + "/GitHub/sonicpad"
        for run in 1...4 { try fm.createDirectory(atPath: sonic + "/docs/artifacts/run-\(run)", withIntermediateDirectories: true) }
        try fm.createDirectory(atPath: sonic + "/build-macos", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: sonic + "/docs/small-ignored", withIntermediateDirectories: true)
        try writeNew(Data("docs/artifacts/\nbuild-*/\ndocs/small-ignored/\n".utf8), to: URL(fileURLWithPath: sonic + "/.gitignore"))
        try writeNew(Data("notes".utf8), to: URL(fileURLWithPath: sonic + "/docs/small-ignored/notes.txt"))
        let payload = sonic + "/docs/artifacts/run-1/payload.bin"
        try writeNew(Data(repeating: 7, count: 200 << 20), to: URL(fileURLWithPath: payload))
        for copy in ["docs/artifacts/run-2/payload.bin", "docs/artifacts/run-3/payload.bin", "docs/artifacts/run-4/payload.bin", "build-macos/a.bin", "build-macos/b.bin", "build-macos/c.bin"] {
            guard clonefile(payload, sonic + "/" + copy, 0) == 0 else { preconditionFailure("Cannot clone the fixture payload") }
        }
        runGit(["-C", sonic, "init", "-q"])
        // 0.31: PadMint test builds kept with a release's files, a few folders down; not ones inside a package.
        let kept = sonic + "/docs/artifacts/release-1.0/verification/padmint-player-check.Ab12Cd"
        for path in [kept + "/source/ref/upstream", sonic + "/docs/artifacts/node_modules/padmint-player-check.Zz99Yy"] { try fm.createDirectory(atPath: path, withIntermediateDirectories: true) }
        let sonicProfiles = Inventory.discover(home: sonicHome, preferences: Preferences()).profiles
        guard let artifacts = sonicProfiles.first(where: { $0.path == sonic + "/docs/artifacts" }), let buildMac = sonicProfiles.first(where: { $0.path == sonic + "/build-macos" }) else {
            preconditionFailure("big folders git ignores were not discovered")
        }
        check(!sonicProfiles.contains { $0.path == sonic + "/docs/small-ignored" }, "big folders git ignores are discovered; small ones are left out")
        let measuredArtifacts = TreeMeasure.measure(artifacts, preferences: Preferences(), cancellation: Cancellation(), activity: [], activityAvailable: false)
        let measuredBuild = TreeMeasure.measure(buildMac, preferences: Preferences(), cancellation: Cancellation(), activity: [], activityAvailable: false)
        let artifactsMiB = (measuredArtifacts.allocatedBytes ?? 0) >> 20, buildMiB = (measuredBuild.allocatedBytes ?? 0) >> 20
        check(measuredArtifacts.state == .measured && artifactsMiB >= 195 && artifactsMiB < 260 && buildMiB >= 195 && buildMiB < 260,
              "a 200 MB file and three APFS clones of it measure about 200 MB, not 800 MB (measured \(artifactsMiB) and \(buildMiB) MiB)")
        let testBuilds = sonicProfiles.filter { isPlayerCheck(($0.path as NSString).lastPathComponent) }
        check(testBuilds.map(\.path) == [kept] && testBuilds[0].category == .temporary && testBuilds[0].project == "sonicpad", "a PadMint test build kept in a release folder is found and scanned on its own")
        // Clones give their space back only when the last one goes.
        let bothFolders = [artifacts.path: measuredArtifacts, buildMac.path: measuredBuild]
        let freedMiB = { (paths: [String]) in freedBytes(paths.map { ($0, bothFolders[$0]?.allocatedBytes ?? 0) }) { bothFolders[$0] } >> 20 }
        check(measuredArtifacts.sharedCopies?.first.map { $0.here == 4 && $0.all == 7 } == true && freedMiB([artifacts.path]) < 5 && freedMiB([buildMac.path]) < 5 && (195..<260).contains(freedMiB([artifacts.path, buildMac.path])),
              "folders sharing APFS clones give nothing back alone and the file's size once together (\(freedMiB([artifacts.path])) and \(freedMiB([artifacts.path, buildMac.path])) MiB)")
        check(freedBytes([("/x", 7)]) { _ in nil } == 7, "an item no scan measured this way counts its size")
        var sonicProject = readProjectActivity(sonic)
        sonicProject.ignored = ignoredByGit(sonic, paths: [artifacts.path, buildMac.path])
        let artifactsAdvice = advice(for: measuredArtifacts, policy: LocationPolicy(), devices: [:], project: sonicProject)
        let buildAdvice = advice(for: measuredBuild, policy: LocationPolicy(), devices: [:], project: sonicProject)
        check(artifactsAdvice.verdict == .check && artifactsAdvice.short == "Not in git" && artifactsAdvice.reason.hasPrefix("Git ignores it") && buildAdvice.verdict == .rebuild,
              "a folder git ignores is Review first, Not in git; an ignored build-macos is Rebuildable")
        // 0.27: folders Codex made right in your home folder, recognized by macOS's record of their maker.
        let madeHome = root.appendingPathComponent("made-home").path
        let codexID: [UInt8] = [0x01, 0x02, 0x00, 0x1C, 0xDD, 0x42, 0x81, 0x1B, 0x84, 0x6A, 0xD8], otherID: [UInt8] = [0x01, 0x02, 0x00, 0x7E, 0x43, 0x27, 0x6D, 0xDA, 0xFF, 0x87, 0x0D]
        // macOS stamps every folder this test makes with the test's own maker, so the makers are given here instead.
        var makers: [String: [UInt8]] = [:]
        readProvenance = { makers[$0] }
        func folder(_ base: String, _ relative: String, _ id: [UInt8]?) {
            let path = base + "/" + relative
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            if let id { makers[path] = id }
        }
        for task in ["a", "b", "c"] { folder(madeHome, ".codex/worktrees/" + task, codexID) }
        for (name, id) in [("BlueWake-0.12-check", codexID), ("KartPad Device Backups", codexID), ("ComfyUI-Shared", otherID), ("Movies", codexID), ("go", codexID), (".tool", codexID), ("plain", nil), ("project", codexID)] as [(String, [UInt8]?)] {
            folder(madeHome, name, id)
        }
        folder(madeHome, "project/.git", nil); folder(madeHome, "BlueWake-0.12-check/checks", nil); folder(madeHome, "KartPad Device Backups/2026-09-03-iPhone", nil)
        let made = codexMadeHomeFolders(home: madeHome)
        check(made == [madeHome + "/BlueWake-0.12-check", madeHome + "/KartPad Device Backups"],
              "folders Codex made in your home folder are found; ones another app or you made, macOS's own, tool homes, hidden folders and git projects aren't (found \(made.map { ($0 as NSString).lastPathComponent }))")
        let checkProfile = Classifier.profile(path: made[0], home: madeHome), backupProfile = Classifier.profile(path: made[1], home: madeHome)
        let otherProfile = Classifier.profile(path: madeHome + "/ComfyUI-Shared", home: madeHome)
        let checkIsCodex = checkProfile.associatedApp == codexHomeApp && checkProfile.category == FolderCategory.workspace
        let backupIsCodex = backupProfile.associatedApp == codexHomeApp && backupProfile.category == FolderCategory.backup
        check(checkIsCodex && backupIsCodex && otherProfile.associatedApp != codexHomeApp,
              "they're classified as Codex's, a backup folder as backups")
        check(Set(made).isSubset(of: Set(Inventory.discover(home: madeHome, preferences: Preferences()).profiles.map(\.path))), "a scan discovers them")
        let fewHome = root.appendingPathComponent("few-home").path
        for task in ["a", "b"] { folder(fewHome, ".codex/worktrees/" + task, codexID) }
        folder(fewHome, "Stray", codexID)
        check(codexMadeHomeFolders(home: fewHome).isEmpty, "Codex's mark is learned only when at least three of its own folders agree")
        // Free Up Space offers what inside has sat untouched, item by item, never the folder itself.
        func codexItem(_ profile: FolderProfile, _ children: [ChildSummary], idle days: Double) -> FolderMeasurement {
            var m = FolderMeasurement(profile: profile, observedAt: Date(), state: .measured, allocatedBytes: children.reduce(Int64(0)) { $0 + $1.bytes }, fileCount: 10, processes: [], activityCheckAvailable: true, elapsedSeconds: 0)
            m.latestModifiedAt = Date().addingTimeInterval(-days * 86400)
            m.contents = FolderContents(children: children, fileTypes: [], listedChildren: children.count, retainedLimit: 512, omittedEntries: 0)
            return m
        }
        let old = Date().addingTimeInterval(-40 * 86400), recent = Date().addingTimeInterval(-3600)
        let checkFolder = codexItem(checkProfile, [ChildSummary(name: "checks", directory: true, identity: "1", bytes: 2 << 30, modifiedAt: old),
                                                   ChildSummary(name: "menu-test", directory: true, identity: "2", bytes: 500 << 20, modifiedAt: recent)], idle: 0.05)
        let backupFolder = codexItem(backupProfile, [ChildSummary(name: "2026-09-03-iPhone", directory: true, identity: "3", bytes: 1 << 30, modifiedAt: old)], idle: 40)
        let codexAdvice = advice(for: checkFolder, policy: LocationPolicy(), devices: [:])
        let backupAdvice = advice(for: backupFolder, policy: LocationPolicy(), devices: [:])
        let saysWhat = codexAdvice.reason.contains("A release check of BlueWake 0.12")
        check(codexAdvice.verdict == Verdict.check && codexAdvice.short == "Made by Codex" && saysWhat && backupAdvice.short == "Backups by Codex",
              "their answer is Review first, says Codex made them and what they are")
        let offered = suggestions([checkFolder, backupFolder], advice: { advice(for: $0, policy: LocationPolicy(), devices: [:]) }, gone: [], quiet: 7 * 86400,
                                  itemized: [checkFolder.profile.path, backupFolder.profile.path])
        let folderOffered = offered.contains { (s: Suggestion) in s.path == checkFolder.profile.path || s.path == backupFolder.profile.path }
        let checksOffered = offered.contains { (s: Suggestion) in s.name == "checks" && s.why.hasPrefix("Left by a Codex task") && s.cost == Verdict.check && !s.backup }
        let backupOffered = offered.contains { (s: Suggestion) in s.name == "2026-09-03-iPhone" && s.backup }
        check(offered.count == 2 && !folderOffered && checksOffered && backupOffered,
              "Free Up Space lists their untouched items, a backup's never ticked for you, and never the folders themselves")
        let codexModel = CleanerModel(home: madeHome, dataRoot: try AppendStore(root: root.appendingPathComponent("codex-store")).root)
        check(!codexModel.mayTrashWhole(checkFolder) && !codexModel.mayTrashWhole(backupFolder), "a command never moves a folder Codex made in your home folder whole")
        // The apps in a test device, by bundle identifier, for its card.
        let device = root.appendingPathComponent("sim/Devices/0A1B2C3D-0000-1111-2222-333344445555").path
        func container(_ kind: String, _ id: String, _ bundle: String, file: String, bytes: Int) throws {
            let path = device + "/data/Containers/" + kind + "/" + id
            try FileManager.default.createDirectory(atPath: path + "/" + (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["MCMMetadataIdentifier": bundle], format: .binary, options: 0).write(to: URL(fileURLWithPath: path + "/.com.apple.mobile_container_manager.metadata.plist"))
            try Data(repeating: 1, count: bytes).write(to: URL(fileURLWithPath: path + "/" + file))
        }
        try container("Bundle/Application", "U1", "com.x.game", file: "Game.app/Game", bytes: 3 << 20)
        try container("Data/Application", "U2", "com.x.game", file: "Documents/save.bin", bytes: 2 << 20)
        try container("Data/Application", "U3", "com.apple.tiny", file: "Library/a", bytes: 1000)
        let apps = readSimApps(device: device, preferences: Preferences())
        let game = apps.first
        let named = apps.count == 1 && game?.name == "Game" && game?.bundle == "com.x.game"
        let appSize = (game?.appBytes ?? 0) >> 20, dataSize = (game?.dataBytes ?? 0) >> 20
        check(named && appSize == 3 && dataSize == 2,
              "a test device's apps are read with their installed build and data together, named by the app; tiny ones are left out")
        print("SUCCESS: \(count) discovery/model checks. Preserved fixture: \(root.path)")
    }
}
