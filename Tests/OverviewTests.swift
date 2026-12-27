import Foundation
@main struct OverviewTests {
    static func main() {
        var count = 0
        func check(_ test: Bool, _ description: String) { precondition(test, description); count += 1; print("PASS " + description) }
        func item(_ path: String, _ category: FolderCategory, _ bytes: Int64?, _ state: MeasurementState = .measured) -> FolderMeasurement {
            var p = Classifier.profile(path: path, home: "/fixture", readMetadata: false); p.category = category
            return FolderMeasurement(profile: p, observedAt: Date(), state: state, allocatedBytes: bytes, fileCount: 0, processes: [], activityCheckAvailable: false, elapsedSeconds: 0)
        }
        let a = item("/fixture/work", .workspace, 100), child = item("/fixture/work/build", .buildOutput, 90), cache = item("/fixture/cache", .packageCache, 25)
        let input = [child, cache, a, item("/fixture/failed", .appData, 500, .failed), item("/fixture/unknown", .unknown, nil)]
        let groups = overviewGroups(input, preferences: Preferences())
        check(groups.reduce(0) { $0 + $1.bytes } == 125, "overview excludes nested, failed and unknown-size totals")
        check(groups.first?.category == .workspace && groups.first?.bytes == 100, "outer folder retains category and complete size")
        check(overviewGroups(input.reversed(), preferences: Preferences()).map(\.id) == groups.map(\.id), "aggregation ordering does not depend on input order")
        var prefs = Preferences(); prefs.locations["/fixture/work"] = LocationPolicy(excluded: true)
        check(overviewGroups(input, preferences: prefs).reduce(0) { $0 + $1.bytes } == 25, "excluded parents and descendants do not leak into dashboard")
        check(overviewGroups([a,a], preferences: Preferences()).first?.count == 1, "duplicate measurements cannot inflate location count")
        check(overviewGroups([item("/fixture/a", .buildOutput, 0)], preferences: Preferences()).first?.bytes == 0, "measured empty location remains a real zero")
        check(overviewGroups([a,item("/fixture/work2", .workspace, 30)], preferences: Preferences()).first?.bytes == 130, "similar path prefix is not mistaken for a child")
        check(overviewGroups([], preferences: Preferences()).isEmpty, "no data produces no fabricated category")
        if let volume = VolumeSnapshot.read() { check(volume.total > 0 && volume.free >= 0 && volume.used + volume.free == volume.total, "read-only capacity snapshot reconciles used free and total") }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let morning = Date(timeIntervalSince1970: 1_790_582_400)
        let start = calendar.startOfDay(for: morning)
        check(UsageRange.week.window(endingAt: start.addingTimeInterval(60), calendar: calendar) == UsageRange.week.window(endingAt: start.addingTimeInterval(40_000), calendar: calendar), "redraws within a calendar day keep the 7-day axis fixed")
        let week = UsageRange.week.window(endingAt: start, calendar: calendar)
        check(week.upperBound.timeIntervalSince(week.lowerBound) == 7 * 86400 && week.upperBound == start.addingTimeInterval(86400), "7-day range is seven whole days ending tonight")
        let month = UsageRange.month.window(endingAt: start, calendar: calendar)
        check(month.upperBound.timeIntervalSince(month.lowerBound) == 30 * 86400, "30-day range covers thirty whole days")
        let day = UsageRange.day.window(endingAt: start.addingTimeInterval(3700), calendar: calendar)
        check(day.upperBound == start.addingTimeInterval(7200) && day.lowerBound == start.addingTimeInterval(7200 - 86400), "24-hour range ends at the next whole hour")
        check(UsageRange.day.window(endingAt: start.addingTimeInterval(3601), calendar: calendar) == day, "24-hour axis is stable within an hour")
        let gib: Int64 = 1_073_741_824
        func reading(_ id: String, _ seconds: TimeInterval, used: Int64, total: Int64 = 4000) -> UsageReading {
            UsageReading(id: id, date: start.addingTimeInterval(seconds), used: used * gib, total: total * gib, isCurrent: false)
        }
        let fullAxis = usageAxis([reading("a", 0, used: 3380, total: 3720), reading("b", 60, used: 3530, total: 3720)])
        check(fullAxis.upperBound == 3720 && fullAxis.lowerBound < 3380 && fullAxis.lowerBound > 0, "a nearly full disk zooms the axis but still shows the capacity ceiling")
        check(usageAxis([reading("a", 0, used: 1000), reading("b", 60, used: 1200)]).lowerBound == 0, "a half-empty disk starts the axis at zero")
        check(usageAxis([]) == 0...1, "no readings produce a neutral axis")
        func record(_ id: String, _ measurements: [FolderMeasurement]) -> ScanRecord {
            ScanRecord(id: id, startedAt: start, finishedAt: start, scope: "fixture", complete: true, measurements: measurements, discoveryNotes: [])
        }
        let before = record("before", [a, child, cache])
        let after = record("after", [item("/fixture/work", .workspace, 150), item("/fixture/work/build", .buildOutput, 140), item("/fixture/cache", .packageCache, 10)])
        let changes = scanDelta(after, previous: before)!
        check(changes.grew.count == 1 && changes.grew.reduce(0) { $0 + $1.delta } == 50, "history growth totals count comparable nested folders once")
        check(changes.shrank.count == 1 && changes.shrank[0].delta == -15, "independent shrinkage remains visible alongside growth")
        let failedParent = record("partial", [item("/fixture/work", .workspace, nil, .failed), item("/fixture/work/build", .buildOutput, 120)])
        check(scanDelta(failedParent, previous: before)?.grew.first?.delta == 30, "an incomparable parent cannot hide a comparable child change")
        check(scanDelta(record("missing", [item("/fixture/other", .workspace, 200)]), previous: before) == nil, "disjoint scan coverage does not claim zero growth")
        var sampleA = before; sampleA.freeBytes = 250*gib; sampleA.finishedAt = start
        var sampleB = after; sampleB.freeBytes = 220*gib; sampleB.finishedAt = start.addingTimeInterval(3600)
        let live = VolumeSnapshot(date: start.addingTimeInterval(7200), total: 4000*gib, free: 125*gib)
        let hourly = [CapacityReading(date: start.addingTimeInterval(1800), total: 4000*gib, free: 240*gib)]
        let usage = usageReadings(records: [sampleB, sampleA], capacity: hourly, current: live)
        check(usage.map(\.used) == [3750*gib, 3760*gib, 3780*gib, 3875*gib] && usage.last!.isCurrent, "used space combines scans, hourly readings and the live reading in time order")
        check(usageReadings(records: [sampleA], capacity: [CapacityReading(date: live.date, total: 4000*gib, free: 1*gib)], current: live).last!.used == live.used, "the live reading wins over a duplicate timestamp")
        check(usageReadings(records: [], capacity: [], current: nil).isEmpty, "empty history never invents a reading")
        let spaced = [reading("a", 0, used: 10), reading("b", 3600, used: 11), reading("c", 36000, used: 12), reading("d", -90000, used: 9)]
        let series = usageSeries(spaced.sorted { $0.date < $1.date }, in: start...start.addingTimeInterval(86400), gapLimit: UsageRange.day.gapLimit)
        check(series.map(\.segment) == [0, 0, 1], "a gap longer than the range limit breaks the line; readings outside the window are left out")
        check(usageChange(usage, from: start, to: live.date)?.delta == 125*gib, "a span reports used space gained between its first and last readings")
        check(usageChange([reading("a", 0, used: 1)], from: start, to: live.date) == nil, "one reading cannot describe a change")
        let hourReadings = [reading("h0", 0, used: 100), reading("h0b", 1800, used: 110), reading("h1", 5400, used: 130), reading("h3", 12600, used: 150)]
        let buckets = usageBuckets(hourReadings, window: start...start.addingTimeInterval(4*3600), component: .hour, calendar: calendar)
        check(buckets.map { $0.delta.map { $0 / gib } } == [10, 20, nil, nil], "per-hour change uses the previous reading only when it is recent; empty hours stay empty")
        func itemAt(_ path: String, _ bytes: Int64, _ seconds: TimeInterval) -> FolderMeasurement {
            var m = item(path, path.hasSuffix("build") ? .buildOutput : .workspace, bytes); m.observedAt = start.addingTimeInterval(seconds); return m
        }
        let early = record("early", [itemAt("/fixture/work", 100, 0), itemAt("/fixture/work/build", 90, 0), itemAt("/fixture/cache", 25, 0)])
        let late = record("late", [itemAt("/fixture/work", 150, 3600), itemAt("/fixture/work/build", 140, 3600), itemAt("/fixture/cache", 10, 3600)])
        let names = Dictionary((early.measurements + late.measurements).map { ($0.profile.path, $0.profile) }, uniquingKeysWith: { a, _ in a })
        let grew = folderGrowth(history: historyIndex([early, late]), profile: { names[$0] }, from: start.addingTimeInterval(-60), to: start.addingTimeInterval(7200))
        check(grew.map(\.path) == ["/fixture/work"] && grew.first?.delta == 50, "what grew lists growing folders once, under their outermost parent, and omits shrinking ones")
        let stale = record("stale", [itemAt("/fixture/work", 100, -3 * 86400)])
        check(folderGrowth(history: historyIndex([stale, late]), profile: { names[$0] }, from: start, to: start.addingTimeInterval(7200)).isEmpty, "a baseline from days before the span is not treated as growth inside it")
        let sparkPoints = [10, 20].map { HistoryPoint(recordID: "r\($0)", path: "/p", date: start.addingTimeInterval(Double($0)), bytes: Int64($0), state: .measured, scopeID: "s") }
            + [HistoryPoint(recordID: "fail", path: "/p", date: start.addingTimeInterval(25), bytes: nil, state: .failed, scopeID: "s")]
            + [30, 40].map { HistoryPoint(recordID: "r\($0)", path: "/p", date: start.addingTimeInterval(Double($0)), bytes: Int64($0), state: .measured, scopeID: "s") }
            + [HistoryPoint(recordID: "stop", path: "/p", date: start.addingTimeInterval(50), bytes: nil, state: .cancelled, scopeID: "s")]
        check(sparklineValues(sparkPoints) == [30, 40], "sparklines show the latest comparable run and ignore stopped scans")
        var outcome = record("outcome", [cache, a, child, item("/fixture/locked", .appData, nil, .inaccessible)])
        check(scanOutcome(outcome, grew: 2) == "Scanned 3 folders · 2 grew · 1 couldn't be read", "scan result names folders scanned, grown and unreadable")
        outcome.complete = false; outcome.requestedCount = 9
        check(scanOutcome(outcome, grew: 0) == "Stopped after 3 of 9 folders", "a stopped scan says how far it got")
        var blocked = record("blocked", [item("/fixture/locked", .appData, nil, .inaccessible)]); blocked.complete = false; blocked.requestedCount = 1
        check(scanOutcome(blocked, grew: 0) == "1 folder couldn't be read" && blocked.resultSummary == "1 folder couldn't be read", "an unreadable folder is reported as unreadable, not as a stopped scan")
        var stoppedOne = record("stopped-one", [item("/fixture/a", .appData, nil, .cancelled)]); stoppedOne.complete = false; stoppedOne.requestedCount = 1
        check(scanOutcome(stoppedOne, grew: 0) == "Stopped after 0 of 1 folder", "a stopped one-folder scan uses the singular")
        let withGone = record("with-gone", [cache, item("/fixture/deleted", .appData, nil, .missing)])
        check(scanOutcome(withGone, grew: 0) == "Scanned 1 folder · 1 no longer on disk" && withGone.resultSummary == "1 folder scanned · 1 no longer on disk", "folders you deleted are reported plainly, never as problems")
        // Can I remove it?
        let now = start.addingTimeInterval(100 * 86400)
        func folder(_ path: String, _ category: FolderCategory, lastChanged daysAgo: Double?, project: String? = nil) -> FolderMeasurement {
            var m = item(path, category, 10 * gib); m.latestModifiedAt = daysAgo.map { now.addingTimeInterval(-$0 * 86400) }
            m.profile.project = project; return m
        }
        let staleBuild = advice(for: folder("/fixture/kartpad/build", .workspace, lastChanged: 20, project: "kartpad"), policy: LocationPolicy(), devices: [:], now: now)
        // Git evidence: an active project is never called safe; a finished worktree offers git's own removal.
        let activeProject = ProjectActivity(root: "/fixture/kartpad", isWorktree: false, mainRepository: nil, registered: nil, branch: "codex/x", defaultBranch: "main", lastCommit: now.addingTimeInterval(-86400), merged: false, uncommitted: 3)
        let activeAdvice = advice(for: folder("/fixture/kartpad/build", .workspace, lastChanged: 20, project: "kartpad"), policy: LocationPolicy(), devices: [:], project: activeProject, now: now)
        check(activeAdvice.verdict == .rebuild && activeAdvice.reason.contains("still working on") && activeAdvice.evidence.first?.contains("3 uncommitted changes") == true && activeAdvice.lastUsed == activeProject.lastCommit,
              "build output of an active project is rebuildable, with the git evidence; uncommitted work lives in tracked files")
        let busyBuild = advice(for: folder("/fixture/kartpad/app/build", .buildOutput, lastChanged: 1, project: "kartpad"), policy: LocationPolicy(), devices: [:], project: activeProject, now: now)
        check(busyBuild.verdict == .rebuild && busyBuild.howTo.contains("between builds") && busyBuild.short == "Used yesterday",
              "busy build output says to remove it between builds, with a short reason")
        var trackedProject = activeProject; trackedProject.ignored = ["/fixture/kartpad/build": false]
        let tracked = advice(for: folder("/fixture/kartpad/build", .workspace, lastChanged: 20, project: "kartpad"), policy: LocationPolicy(), devices: [:], project: trackedProject, now: now)
        check(tracked.verdict == .check && tracked.evidence.contains("Git tracks this folder."), "a build folder git tracks may be source, so it's your call")
        var ignoredProject = activeProject; ignoredProject.ignored = ["/fixture/kartpad/build": true]
        let ignoredBuild = advice(for: folder("/fixture/kartpad/build", .workspace, lastChanged: 1, project: "kartpad"), policy: LocationPolicy(), devices: [:], project: ignoredProject, now: now)
        check(ignoredBuild.verdict == .rebuild && ignoredBuild.evidence.contains { $0.contains("Git ignores this folder") }, "git-ignored build output says so as evidence")
        var experiments = folder("/fixture/wt/kartpad-x/build", .workspace, lastChanged: 0.5, project: "kartpad")
        experiments.contents = FolderContents(children: [
            ChildSummary(name: "evening-20260921", directory: true, identity: "1", bytes: 30 * gib, files: 10, modifiedAt: now.addingTimeInterval(-8 * 86400)),
            ChildSummary(name: "ios89", directory: true, identity: "2", bytes: 6 * gib, files: 10, modifiedAt: now.addingTimeInterval(-86400))],
            fileTypes: [], listedChildren: 2, retainedLimit: 512, omittedEntries: 0)
        let experimentAdvice = advice(for: experiments, policy: LocationPolicy(), devices: [:], project: activeProject, now: now)
        check(experimentAdvice.verdict == .rebuild && experimentAdvice.staleItems.map(\.name) == ["evening-20260921"] && experimentAdvice.staleDays == 7 && experimentAdvice.short == "30 GiB old inside",
              "a project build folder lists experiment builds untouched for a week, and leaves this week's alone")
        let finishedWorktree = ProjectActivity(root: "/fixture/wt/kartpad-diag", isWorktree: true, mainRepository: "/fixture/kartpad", registered: true, branch: "codex/diag", defaultBranch: "main", lastCommit: now.addingTimeInterval(-20 * 86400), merged: true, uncommitted: 0)
        let finishedAdvice = advice(for: folder("/fixture/wt/kartpad-diag/work", .workspace, lastChanged: 20, project: "kartpad"), policy: LocationPolicy(), devices: [:], project: finishedWorktree, now: now)
        check(finishedAdvice.reason.contains("looks finished") && finishedAdvice.command == "git -C '/fixture/kartpad' worktree remove '/fixture/wt/kartpad-diag'" && finishedAdvice.evidence.first?.contains("merged into main") == true,
              "a finished worktree says so and offers git's own removal, which refuses uncommitted work")
        check(finishedWorktree.summary(now: now) == "Last commit 2 weeks ago on codex/diag · merged into main · nothing uncommitted", "git evidence reads as one plain sentence")
        var keepPolicy = LocationPolicy(); keepPolicy.isKept = true
        let pvm = Classifier.profile(path: "/Users/x/Parallels/Windows 11.pvm", home: "/Users/x", readMetadata: false)
        let dockerDisk = Classifier.profile(path: "/Users/x/Library/Containers/com.docker.docker/Data/vms", home: "/Users/x", readMetadata: false)
        check(pvm.category == .virtualMachine && pvm.name == "Windows 11 virtual machine" && dockerDisk.category == .virtualMachine && dockerDisk.associatedApp == "Docker Desktop", "virtual machines and Docker's disk are recognized")
        var dockerItem = item(dockerDisk.path, .virtualMachine, 40 * gib); dockerItem.profile = dockerDisk
        let dockerAdvice = advice(for: dockerItem, policy: LocationPolicy(), devices: [:], now: now)
        check(dockerAdvice.verdict == .check && dockerAdvice.command == "docker system df", "a virtual machine is never called safe, and Docker's advice starts with seeing what's reclaimable")
        check(advice(for: folder("/fixture/.npm/_cacache", .packageCache, lastChanged: 50), policy: keepPolicy, devices: [:], now: now).verdict == .keep, "your Keep wins over every rule")
        check(staleBuild.verdict == .safe && staleBuild.reason.contains("kartpad") && staleBuild.reason.contains("2 weeks ago"), "build output idle for weeks is safe and says which project and when")
        check(advice(for: folder("/fixture/kartpad/build", .workspace, lastChanged: 0.2, project: "kartpad"), policy: LocationPolicy(), devices: [:], now: now).verdict == .rebuild, "build output changed today is rebuildable")
        check(advice(for: folder("/fixture/kartpad/build", .workspace, lastChanged: nil, project: "kartpad"), policy: LocationPolicy(), devices: [:], now: now).verdict == .rebuild, "unknown last use is never called safe")
        check(advice(for: folder("/fixture/kartpad/work", .workspace, lastChanged: 90), policy: LocationPolicy(), devices: [:], now: now).verdict == .check, "work folders may hold hand-made inputs")
        let npm = advice(for: folder("/fixture/.npm/_cacache", .packageCache, lastChanged: 10), policy: LocationPolicy(), devices: [:], now: now)
        check(npm.verdict == .safe && npm.command == "npm cache clean --force" && npm.short == "Unused for 10 days", "an idle package cache is safe and offers the tool's own clean command")
        let freshCache = advice(for: folder("/fixture/.gradle/caches", .packageCache, lastChanged: 0.2), policy: LocationPolicy(), devices: [:], now: now)
        check(freshCache.verdict == .rebuild && freshCache.short == "Used 4 hours ago" && freshCache.reason.contains("next run is slower"), "a cache a tool used today is rebuildable, never safe")
        var derived = folder("/fixture/Library/Developer/Xcode/DerivedData", .buildOutput, lastChanged: 0.1)
        derived.contents = FolderContents(children: [
            ChildSummary(name: "OldGame-abc", directory: true, identity: "1", bytes: 3 * gib, files: 10, modifiedAt: now.addingTimeInterval(-60 * 86400)),
            ChildSummary(name: "Current-def", directory: true, identity: "2", bytes: 5 * gib, files: 10, modifiedAt: now),
            ChildSummary(name: "Tiny-ghi", directory: true, identity: "3", bytes: 1_000, files: 1, modifiedAt: now.addingTimeInterval(-90 * 86400))],
            fileTypes: [], listedChildren: 3, retainedLimit: 512, omittedEntries: 0)
        let derivedAdvice = advice(for: derived, policy: LocationPolicy(), devices: [:], now: now)
        check(derivedAdvice.verdict == .rebuild && derivedAdvice.staleItems.map(\.name) == ["OldGame-abc"] && derivedAdvice.staleBytes == 3 * gib && derivedAdvice.staleDays == 30 && derivedAdvice.short == "3 GiB old inside",
              "a busy cache points at the old items inside it, ignoring tiny ones")
        let command = trashCommand(["/a/it's \"here\"", "/b\\c"])
        check(command.hasPrefix("( ") && command.hasSuffix(" )") && !command.contains("\n") && command.contains(#"for p in '/a/it'\''s "here"' '/b\c'; do"#),
              "the Trash command is one line in a subshell, with each path quoted once for the shell")
        check(command.contains("/usr/bin/trash \"$p\"") && command.contains("with timeout of 300 seconds") && command.contains("(item 1 of a)") && command.contains("Already gone: ") && command.contains("NOT moved: ") && command.contains(" of 2 items to the Trash."),
              "it uses macOS's trash tool, falls back to Finder with five minutes per item, prints a line per item, and counts them at the end")
        let many = trashCommand((0..<400).map { "/fixture/item \($0)" })
        check(many.contains("/fixture/item 399") && many.contains(" of 400 items"), "any number of items fits in one command")
        check(trashTargets(["/a/.android/avd/K.avd", "/b/x"], exists: { $0 == "/a/.android/avd/K.ini" }) == ["/a/.android/avd/K.avd", "/a/.android/avd/K.ini", "/b/x"],
              "an Android emulator goes with its .ini file, so Android Studio isn't left pointing at nothing")
        check(looksIrreplaceable("device-backups") && looksIrreplaceable("iphone-ballpad-backup-20260929") && looksIrreplaceable("phone-test-private.SU67mk") && looksIrreplaceable("SaveData")
              && !looksIrreplaceable("intermediates") && !looksIrreplaceable("kp071"), "backups, saves and private copies are recognized by name")
        let backupDays = ["ipad-backups-20261114", "ipad-backups-20261119", "ipad-backups-20261115", "ipad-updates-20261120", "2026-11-25", "notes.txt"]
        check(newerDatedSibling("ipad-backups-20261114", siblings: backupDays)?.name == "ipad-backups-20261119", "an older dated backup names the newest one of the same name beside it")
        check(newerDatedSibling("ipad-backups-20261119", siblings: backupDays) == nil && newerDatedSibling("2026-10-18", siblings: backupDays) == nil
              && newerDatedSibling("ipad-backups-20261399", siblings: ["ipad-backups-20261401"]) == nil,
              "the newest backup, a folder named only for a date, and a name that isn't a real date have no newer one")
        let dex = Classifier.profile(path: "/Users/x/GitHub/kr/android/app/build/intermediates/project_dex_archive", home: "/Users/x", readMetadata: false)
        let parent = Classifier.profile(path: "/Users/x/GitHub/kr/android/app/build/intermediates", home: "/Users/x", readMetadata: false)
        check(dex.displayName == "kr · project_dex_archive in Android build intermediates" && parent.displayName == "kr · Android build intermediates" && dex.project == "kr",
              "a subfolder is named for itself, and the project is its own folder")
        check(abbreviatedPath(NSHomeDirectory() + "/GitHub/x") == "~/GitHub/x" && abbreviatedPath("/Applications") == "/Applications", "paths show the home folder as ~")
        check(usedPercentText(0.995) == "99.5%" && usedPercentText(0.5) == "50%" && usedPercentText(0.9999) == "99.9%" && usedPercentText(1) == "100%", "a nearly full disk never reads as 100% used")
        check(friendlyApp("prl_vm_app") == "Parallels Desktop" && friendlyApp("node") == "node", "processes get the names people know")
        check(advice(for: folder("/fixture/Library/Application Support/OpenEmu", .appData, lastChanged: 200), policy: LocationPolicy(), devices: [:], now: now).verdict == .keep, "app libraries are kept however old")
        check(advice(for: folder("/fixture/.codex/backups/x", .backup, lastChanged: 300), policy: LocationPolicy(), devices: [:], now: now).verdict == .check, "recovery copies are never called safe")
        var busy = folder("/fixture/.npm/_cacache", .packageCache, lastChanged: 50); busy.processes = [ProcessEvidence(pid: 1, command: "node", access: "r", path: "/fixture/.npm/_cacache/x")]
        let busyAdvice = advice(for: busy, policy: LocationPolicy(), devices: [:], now: now)
        check(busyAdvice.verdict == .check && busyAdvice.reason.contains("node"), "open files downgrade a safe folder and name the app")
        check(advice(for: folder("/fixture/.npm/_cacache", .packageCache, lastChanged: 50), policy: LocationPolicy(expected: true), devices: [:], now: now).verdict == .keep, "your expected mark wins")
        let json = """
        {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[
          {"udid":"0A1B2C3D-0000-4000-8000-000000000001","name":"iPhone Old","isAvailable":true,"lastUsedAt":"2026-05-01T00:00:00Z","dataPathSize":5000000000},
          {"udid":"NEW","name":"iPhone New","isAvailable":true,"lastUsedAt":"\(ISO8601DateFormatter().string(from: now.addingTimeInterval(-86400)))","dataPathSize":2000000000},
          {"udid":"NEVER","name":"iPad Fresh","isAvailable":true,"dataPathSize":4096}],
          "com.apple.CoreSimulator.SimRuntime.iOS-17-0":[{"udid":"GONE","name":"iPhone 15","isAvailable":false,"lastUsedAt":"2026-09-20T00:00:00Z","dataPathSize":1000}]}}
        """
        let sims = parseSimDevices(Data(json.utf8))
        check(sims.count == 4 && sims["0A1B2C3D-0000-4000-8000-000000000001"]?.runtime == "iOS 26.5" && sims["GONE"]?.available == false, "Xcode's device list is parsed with readable runtimes")
        func device(_ udid: String) -> Advice { advice(for: folder("/Users/x/Library/Developer/CoreSimulator/Devices/\(udid)", .simulator, lastChanged: nil), policy: LocationPolicy(), devices: sims, now: now) }
        check(device("0A1B2C3D-0000-4000-8000-000000000001").verdict == .safe && device("0A1B2C3D-0000-4000-8000-000000000001").reason.contains("iPhone Old") && device("0A1B2C3D-0000-4000-8000-000000000001").command == "xcrun simctl delete 0A1B2C3D-0000-4000-8000-000000000001", "an unused simulator is safe, named, and removed through Xcode")
        check(device("NEW").verdict == .check, "a simulator used yesterday is check first")
        check(device("GONE").verdict == .safe && device("GONE").reason.contains("iOS 17.0"), "a simulator whose iOS is gone is safe")
        check(device("NEVER").verdict == .safe && device("NEVER").reason.contains("never been started"), "a never-started simulator is safe")
        let simRoot = advice(for: folder("/Users/x/Library/Developer/CoreSimulator/Devices", .simulator, lastChanged: nil), policy: LocationPolicy(), devices: sims, now: now)
        check(simRoot.verdict == .check && simRoot.reason.contains("4 test devices") && simRoot.command == "xcrun simctl delete unavailable", "the Devices folder is never removed whole; it summarizes devices from Xcode")
        check(simSummary(sims, now: now).idle == 3, "idle devices: unused, never started, or unable to run")
        var pendingDevice = folder("/Users/x/Library/Developer/CoreSimulator/Devices/0A1B2C3D-0000-4000-8000-000000000001", .simulator, lastChanged: nil); pendingDevice.state = .pending; pendingDevice.allocatedBytes = nil
        let liveDevice = withSimulatorFacts(pendingDevice, devices: sims, now: now)
        check(liveDevice.state == .measured && liveDevice.allocatedBytes == 5_000_000_000 && liveDevice.profile.displayName == "iPhone Old · iOS 26.5" && sizeSourceText(liveDevice) == "size from Xcode now" && staleSizeText(liveDevice) == nil, "a device row uses Xcode's name and current size; no scan needed")
        let staleRoot = withSimulatorFacts(folder("/Users/x/Library/Developer/CoreSimulator/Devices", .simulator, lastChanged: nil), devices: sims, now: now)
        let staleAdvice = advice(for: staleRoot, policy: LocationPolicy(), devices: sims, now: now)
        check(staleRoot.allocatedBytes == simSummary(sims, now: now).bytes && staleAdvice.reason.contains("measured 10 GiB"), "the Devices folder shows Xcode's current total and names the older scanned size")
        let plain = folder("/fixture/.npm/_cacache", .packageCache, lastChanged: 3)
        let unchanged = withSimulatorFacts(plain, devices: sims, now: now)
        check(unchanged.allocatedBytes == plain.allocatedBytes && unchanged.scopeID == plain.scopeID && unchanged.observedAt == plain.observedAt, "other folders keep their scanned size")
        check(withSimulatorFacts(pendingDevice, devices: [:], now: now).state == .pending, "without Xcode's list, a device row stays unscanned")
        check(ageText(now.addingTimeInterval(-3600 * 20.5), now: now) == "20 hours ago" && ageText(now.addingTimeInterval(-600), now: now) == "in the last hour" && ageText(now.addingTimeInterval(-86400 * 1.5), now: now) == "yesterday" && ageText(now.addingTimeInterval(-86400 * 20), now: now) == "2 weeks ago" && ageText(nil, now: now) == "unknown", "ages read like a person would say them")
        check(missingPaths(["/fixture-definitely-missing/x", "/"]) == ["/fixture-definitely-missing/x"], "missing folders are found by metadata only")
        check(fileOnlyPaths(["/etc/hosts", "/", "/fixture-definitely-missing/x"]) == ["/etc/hosts"], "files such as device_set.plist are told apart from folders by metadata only")
        let tricky = ["/", "/a", "/a/", "/a//b", "/a/./b", "/a/../b", "/a/.", "/a/..", "/a/...", "/a/.hidden", "/a/b..c", "/Users/x/Library/Application Support/Café"]
        check(tricky.allSatisfy { normalized($0) == URL(fileURLWithPath: $0).standardizedFileURL.path }, "the fast path check gives the same result as URL standardization")
        check(hasAncestor(in: ["/a/b"], "/a/b/c") && hasAncestor(in: ["/a/b"], "/a/b") && !hasAncestor(in: ["/a/b"], "/a/bc") && !hasAncestor(in: ["/a/b"], "/a") && hasAncestor(in: ["/"], "/x/y"), "ancestor lookup matches whole folder names only")
        check(containsPath("/a/b", "/a/b/c") && !containsPath("/a/b", "/a/bc") && containsPath("/", "/a") && containsPath("/a/b/", "/a/b/c") && !containsPath("/a/b/c", "/a/b"), "folder containment compares whole components")
        check(protectedPlace("Discovering: /Users/x/Library/Containers/com.apple.CoreDevice/Data") && protectedPlace("Discovering: /Users/x/Documents/Codex") && !protectedPlace("Discovering: /Users/x/.npm/_cacache"), "the permission hint appears only for places macOS asks about")
        let legacyBuild = FolderProfile(path: "/fixture/kartpad/build", name: "build", category: .workspace, project: "kartpad", associatedApp: "Compiler", explanation: "", consequence: "", evidence: [])
        let discoveredBuild = FolderProfile(path: "/fixture/kartpad/build/intermediates", name: "intermediates", category: .buildOutput, project: "kartpad", associatedApp: "Gradle", explanation: "", consequence: "", evidence: [])
        let refreshed = savedProfilesToRefresh([legacyBuild, discoveredBuild, legacyBuild], discovered: [discoveredBuild])
        check(refreshed.map(\.path) == ["/fixture/kartpad/build"], "a full scan re-measures saved folders discovery didn't find, each once")
        check(advice(for: folder("/fixture/kartpad/android/app/build/intermediates", .buildOutput, lastChanged: 0.5, project: "kartpad"), policy: LocationPolicy(), devices: [:], now: now).verdict == .rebuild, "project build output used today is rebuildable, even when classed as build files")
        check(advice(for: folder("/fixture/kartpad/android/app/build/intermediates", .buildOutput, lastChanged: nil, project: "kartpad"), policy: LocationPolicy(), devices: [:], now: now).verdict == .rebuild, "project build output with unknown last use is rebuildable")
        check(advice(for: folder("/fixture/Library/Developer/Xcode/DerivedData", .buildOutput, lastChanged: nil), policy: LocationPolicy(), devices: [:], now: now).verdict == .safe, "Xcode's DerivedData is safe; Xcode manages it")
        // Where the space went: growth since a date, new folders in full, older folders first scanned later skipped.
        let from = now.addingTimeInterval(-3 * 86400)
        func point(_ path: String, _ daysAgo: Double, _ bytes: Int64) -> HistoryPoint { HistoryPoint(recordID: "r\(daysAgo)", path: path, date: now.addingTimeInterval(-daysAgo * 86400), bytes: bytes, state: .measured, scopeID: "") }
        let grown = item("/Users/x/.codex/worktrees/a/build", .workspace, 50 * gib), fresh = item("/Users/x/.codex/worktrees/b/build", .workspace, 20 * gib)
        let unknown = item("/Users/x/Parallels/Win.pvm", .virtualMachine, 150 * gib), inner = item("/Users/x/.codex/worktrees/a/build/x", .workspace, 10 * gib)
        let history = [grown.profile.path: [point(grown.profile.path, 5, 30 * gib), point(grown.profile.path, 0, 50 * gib)], fresh.profile.path: [point(fresh.profile.path, 1, 20 * gib)],
                       unknown.profile.path: [point(unknown.profile.path, 0, 150 * gib)], inner.profile.path: [point(inner.profile.path, 5, 0), point(inner.profile.path, 0, 10 * gib)]]
        let went = spaceChanges(history: history, latest: [grown, fresh, unknown, inner], created: [fresh.profile.path: now.addingTimeInterval(-86400), unknown.profile.path: now.addingTimeInterval(-300 * 86400)], from: from, home: "/Users/x")
        check(went.count == 1 && went.first?.title == "Codex · Worktrees" && went.first?.bytes == 40 * gib && went.first?.newFolders == 1,
              "growth since a date groups by place, counts new folders in full, counts nested folders once, and skips folders first scanned later")
        var laterGrown = grown; laterGrown.observedAt = now
        let past = spaceChanges(history: [grown.profile.path: [point(grown.profile.path, 5, 30 * gib), point(grown.profile.path, 2, 35 * gib), point(grown.profile.path, 0, 50 * gib)]],
                                latest: [laterGrown], created: [:], from: now.addingTimeInterval(-4 * 86400), to: now.addingTimeInterval(-86400), home: "/Users/x")
        check(past.first?.bytes == 5 * gib, "a span that ended in the past uses the last scan before it ended")
        var wholeNew = item("/Users/x/.codex/worktrees/a", .workspace, 80 * gib); wholeNew.observedAt = now
        let pastInner = spaceChanges(history: [grown.profile.path: [point(grown.profile.path, 5, 30 * gib), point(grown.profile.path, 2, 35 * gib), point(grown.profile.path, 0, 50 * gib)], wholeNew.profile.path: [point(wholeNew.profile.path, 0, 80 * gib)]],
                                     latest: [wholeNew, laterGrown], created: [:], from: now.addingTimeInterval(-4 * 86400), to: now.addingTimeInterval(-86400), home: "/Users/x")
        check(pastInner.first?.bytes == 5 * gib, "a folder first measured after the span doesn't hide the folders inside it that were measured")
        let removedRun = item("/Users/x/.codex/scratch/old-run", .workspace, 12 * gib), longGone = item("/Users/x/.codex/scratch/ancient", .workspace, 3 * gib)
        let freed = spaceChanges(history: [removedRun.profile.path: [point(removedRun.profile.path, 5, 12 * gib), point(removedRun.profile.path, 1, 12 * gib)], longGone.profile.path: [point(longGone.profile.path, 40, 3 * gib)]],
                                 latest: [removedRun, longGone], created: [:], from: from, removed: [removedRun.profile.path, longGone.profile.path], home: "/Users/x")
        check(freed.count == 1 && freed[0].title == "Codex · Scratch" && freed[0].bytes == -12 * gib && freed[0].removedFolders == 1,
              "a folder removed inside the span counts as freed in its own place; one removed before the span doesn't")
        check(locationHint("/Users/x/.codex/worktrees/kartpad-stab/android/app/build") == "Codex worktree kartpad-stab" && locationHint("/Users/x/GitHub/kartpad/build") == "GitHub/kartpad" && locationHint("/tmp/x") == nil, "same-named projects are told apart by where they live")
        let single = record("single", [cache])
        check(single.folderSummary == cache.profile.displayName, "single-folder scan history identifies the folder")
        var stopped = single; stopped.complete = false; stopped.requestedCount = 4
        check(stopped.resultSummary == "Stopped · 1 of 4 folders scanned", "stopped history distinguishes scanned folders from requested coverage")
        let workspace = FolderProfile(path: "/fixture/project/build", name: "build", category: .workspace, project: "Project A", associatedApp: "Compiler", explanation: "", consequence: "", evidence: [])
        check(workspace.displayName == "Project A · build", "generic build folders identify their project")
        check(FolderCategory.workspace.rawValue == "Mixed workspace" && FolderCategory.workspace.displayName == "Project files", "plain labels preserve stored category identifiers")
        // 0.16: one framing for the charts, space used.
        check(usedChangeText(5 * gib).hasPrefix("+") && usedChangeText(5 * gib).hasSuffix(" used") && usedChangeText(-5 * gib).hasSuffix(" freed") && !usedChangeText(-5 * gib).contains("−") && usedChangeText(0) == "No change",
              "chart changes read as space used: up is +used, down is freed")
        // 0.16: git backup status for projects outside the scanned folders.
        let parsed = parseRepoStatus(" M a.swift\n?? notes.txt\n!! build/\n!! private/\n!! .env\n!! app.log\n!! android/app/.cxx/\n")
        check(parsed.changes == 2 && parsed.unkeptIgnored == ["private/", ".env"], "status counts uncommitted files and lists only ignored items worth keeping")
        let clean = RepoBackup(hasRemote: true, unpushed: 0, changes: 0, stashes: 0, unkeptIgnored: [], lastCommit: nil)
        check(clean.fullyBackedUp && clean.summary == "Backed up: pushed and clean", "a pushed, clean checkout is backed up")
        var privateInputs = clean; privateInputs.unkeptIgnored = ["private/"]
        check(privateInputs.backedUp && !privateInputs.fullyBackedUp && privateInputs.summary == "Backed up: pushed and clean. Not in git: private/", "ignored private files keep a pushed checkout from counting as fully backed up")
        check(rebuildableName("build-ios-device/") && rebuildableName("cmake-build-debug/") && rebuildableName("macos-build/") && rebuildableName(".pytest_cache/CACHEDIR.TAG") && !rebuildableName("ref/") && !rebuildableName("ref/game.iso") && !rebuildableName("artifacts/"), "dated and per-platform build folders are build output; reference files are not")
        var worktree = clean; worktree.isWorktree = true; worktree.branch = "codex/fix"; worktree.unpushed = 3
        check(worktree.fullyBackedUp && worktree.summary == "Clean worktree: its 3 unpushed commits stay in the main repository on codex/fix", "a clean worktree on a branch loses nothing when its folder goes")
        var dirtyWorktree = worktree; dirtyWorktree.changes = 2
        check(!dirtyWorktree.backedUp && dirtyWorktree.summary.hasPrefix("Not backed up"), "a worktree with uncommitted changes is not backed up")
        var detached = worktree; detached.branch = nil
        check(!detached.backedUp, "a detached worktree with unpushed commits is not backed up")
        var ahead = clean; ahead.unpushed = 2; ahead.stashes = 1
        check(!ahead.backedUp && ahead.summary == "Not backed up: 2 commits not pushed, 1 stash", "unpushed commits and stashes are named")
        var local = clean; local.hasRemote = false
        check(!local.backedUp && local.summary.hasPrefix("Not backed up: no remote"), "a checkout with no remote is only on this Mac")
        var unknownStatus = clean; unknownStatus.changes = nil
        check(!unknownStatus.backedUp && unknownStatus.summary.hasPrefix("Backup unknown"), "a git timeout is never read as backed up")
        func place(_ name: String, _ backup: RepoBackup?, daysAgo: Double) -> ElsewhereItem {
            var e = ElsewhereItem(path: "/fixture/GitHub/" + name, name: name, bytes: 10 * gib, note: nil); e.backup = backup; e.modified = now.addingTimeInterval(-daysAgo * 86400); e.scannedInside = 2 * gib; return e
        }
        func used(_ backup: RepoBackup, daysAgo: Double) -> RepoBackup { var b = backup; b.lastActivity = now.addingTimeInterval(-daysAgo * 86400); return b }
        var shared = used(clean, daysAgo: 90); shared.worktrees = 2
        var touched = place("touched", used(clean, daysAgo: 90), daysAgo: 0); touched.modified = now
        let idle = idleBackedUp([place("old", used(clean, daysAgo: 60), daysAgo: 60), place("recent", used(clean, daysAgo: 3), daysAgo: 3), place("private", used(privateInputs, daysAgo: 90), daysAgo: 90),
                                 place("plain", nil, daysAgo: 90), place("shared", shared, daysAgo: 90), touched], now: now)
        check(idle.map(\.name) == ["old", "touched"] && idle.first?.totalBytes == 12 * gib,
              "only backed-up projects idle for a month are offered, with their build folders; file dates in .git don't count as use")
        check(!shared.removable && shared.line.hasSuffix("2 worktrees use it"), "a repository other worktrees use is never offered for the Trash")
        check(elsewhereAbout("/Users/x/.ollama", home: "/Users/x") != nil && elsewhereAbout("/Users/x/Library/Android", home: "/Users/x") != nil && elsewhereAbout("/Users/x/.gemini", home: "/Users/x") != nil,
              "known AI and Android folders are explained")
        check(elsewhereAbout("/Users/x/GoldenPadBackups", home: "/Users/x")?.contains("Backups") == true && elsewhereAbout("/Users/x/zzz", home: "/Users/x") == nil, "backup folders are recognized by name; unknown ones get no made-up text")
        // 0.16: Codex scratch, Ollama and Android emulators are scanned.
        check(Coverage.entries.contains { $0.relativePath == ".codex/scratch" && $0.kind == .children } && Coverage.entries.contains { $0.relativePath == ".ollama/models" } && Coverage.entries.contains { $0.relativePath == ".android/avd" },
              "coverage includes Codex scratch, Ollama models and Android emulators")
        let scratch = Classifier.profile(path: "/Users/x/.codex/scratch/padforge-mac-home", home: "/Users/x", readMetadata: false)
        let scratchBackup = Classifier.profile(path: "/Users/x/.codex/scratch/iphone-kartpad-backup-20260929", home: "/Users/x", readMetadata: false)
        check(scratch.category == .workspace && scratch.associatedApp == "Codex scratch" && scratchBackup.category == .backup, "scratch folders are named for the task; backups in scratch are backups")
        check(Classifier.profile(path: "/Users/x/.ollama/models", home: "/Users/x", readMetadata: false).name == "Ollama models"
              && Classifier.profile(path: "/Users/x/.android/avd/KartPad_API_36_ARM64.avd", home: "/Users/x", readMetadata: false).name == "KartPad API 36 ARM64 emulator", "Ollama models and emulators get plain names")
        var scratchItem = item("/Users/x/.codex/scratch/kp061", .workspace, 63 * gib); scratchItem.profile = scratch; scratchItem.latestModifiedAt = now.addingTimeInterval(-20 * 86400)
        let scratchAdvice = advice(for: scratchItem, policy: LocationPolicy(), devices: [:], now: now)
        check(scratchAdvice.verdict == .check && scratchAdvice.short == "Left by a Codex task" && scratchAdvice.reason.contains("Codex task"), "scratch is your call, said plainly")
        check(locationHint("/Users/x/.codex/scratch/kp061") == "Codex scratch", "scratch folders say where they live")
        var bee = item("/Users/x/.diffusionbee", .model, 70 * gib); bee.profile = Classifier.profile(path: "/Users/x/.diffusionbee", home: "/Users/x", readMetadata: false); bee.latestModifiedAt = now.addingTimeInterval(-40 * 86400)
        bee.contents = FolderContents(children: [ChildSummary(name: "images", directory: true, identity: "1", bytes: 60 * gib, files: 10, modifiedAt: now.addingTimeInterval(-40 * 86400))],
                                      fileTypes: [], listedChildren: 1, retainedLimit: 512, omittedEntries: 0)
        var hub = bee; hub.profile = Classifier.profile(path: "/Users/x/.cache/huggingface", home: "/Users/x", readMetadata: false)
        check(advice(for: bee, policy: LocationPolicy(), devices: [:], now: now).staleItems.isEmpty && !advice(for: hub, policy: LocationPolicy(), devices: [:], now: now).staleItems.isEmpty,
              "pictures made in DiffusionBee are never listed as old items; old downloaded models still are")
        // 0.17: one ranked list of what to move to the Trash.
        check(quietText(20 * 3600) == "20 hours" && quietText(3 * 86400) == "3 days" && quietText(20 * 86400) == "2 weeks" && quietText(600) == "under an hour"
              && quietText(3650 * 86400) == "10 years" && quietText(400 * 86400) == "13 months", "quiet times read in hours first, then days, and years past two")
        var goneRecord = record("gone", []); goneRecord.measurements = [item("/fixture/x", .workspace, nil, .missing)]
        check(scanOutcome(goneRecord, grew: 0) == "That folder is gone now", "rescanning a removed folder says it's gone, not \"Scanned 0 folders\"")
        func aged(_ path: String, _ category: FolderCategory, hours: Double, gib size: Int64 = 10) -> FolderMeasurement {
            var m = item(path, category, size * gib); m.latestModifiedAt = now.addingTimeInterval(-hours * 3600)
            m.profile = Classifier.profile(path: path, home: "/Users/x", readMetadata: false); m.profile.category = category; return m
        }
        let quietScratch = aged("/Users/x/.codex/scratch/padforge-mac-home", .workspace, hours: 30, gib: 64)
        let busyScratch = aged("/Users/x/.codex/scratch/kp061", .workspace, hours: 5, gib: 62)
        var openScratch = aged("/Users/x/.codex/scratch/live", .workspace, hours: 40); openScratch.processes = [ProcessEvidence(pid: 1, command: "zsh", access: "cwd", path: "/Users/x/.codex/scratch/live")]
        let nested = aged("/Users/x/.codex/scratch/padforge-mac-home/games", .workspace, hours: 30, gib: 60)
        let oldBuild = aged("/Users/x/GitHub/kr/build", .workspace, hours: 50, gib: 20)
        let idleCache = aged("/Users/x/.npm/_cacache", .packageCache, hours: 24 * 10, gib: 1)
        let keptOne = aged("/Users/x/.codex/scratch/keepme", .workspace, hours: 90)
        let removed = aged("/Users/x/.codex/scratch/removed", .workspace, hours: 90)
        var busyWork = aged("/Users/x/.codex/worktrees/kp/work", .workspace, hours: 2, gib: 70)
        busyWork.contents = FolderContents(children: [ChildSummary(name: "old-run", directory: true, identity: "1", bytes: 30 * gib, files: 9, modifiedAt: now.addingTimeInterval(-40 * 3600)),
                                                      ChildSummary(name: "today-run", directory: true, identity: "2", bytes: 30 * gib, files: 9, modifiedAt: now.addingTimeInterval(-3600))],
                                           fileTypes: [], listedChildren: 2, retainedLimit: 512, omittedEntries: 0)
        let pool = [quietScratch, busyScratch, openScratch, nested, oldBuild, idleCache, keptOne, removed, busyWork]
        func adviseFor(_ m: FolderMeasurement) -> Advice { advice(for: m, policy: m.profile.path.hasSuffix("keepme") ? LocationPolicy(kept: true) : LocationPolicy(), devices: [:], now: now) }
        let dayList = suggestions(pool, advice: adviseFor, gone: [removed.profile.path], quiet: 24 * 3600, now: now)
        check(dayList.map(\.name) == ["padforge-mac-home", "old-run", "kr · build", "npm download cache"],
              "a day's quiet lists quiet scratch, old runs inside a busy folder, idle builds and safe caches, biggest first; busy, open, kept, removed and nested folders stay out")
        check(dayList[0].cost == .check && dayList[0].why == "Left by a Codex task · untouched 30 hours" && dayList[1].owner == busyWork.profile.path && dayList[2].cost == .rebuild && dayList[3].cost == .safe,
              "each suggestion says what removing it costs and why, and old items open the folder they sit in")
        check(suggestions(pool, advice: adviseFor, gone: [], quiet: 3 * 86400, now: now).map(\.name).contains("padforge-mac-home") == false, "a longer quiet time leaves out folders touched more recently")
        // Backups are never called rebuildable, even inside build output, and are marked so Select All skips them.
        var generated = aged("/Users/x/GitHub/pr/generated", .workspace, hours: 1, gib: 20)
        generated.contents = FolderContents(children: [ChildSummary(name: "device-backups", directory: true, identity: "1", bytes: 6 * gib, files: 9, modifiedAt: now.addingTimeInterval(-50 * 3600)),
                                                       ChildSummary(name: "toolchains", directory: true, identity: "2", bytes: 1 * gib, files: 9, modifiedAt: now.addingTimeInterval(-50 * 3600))],
                                            fileTypes: [], listedChildren: 2, retainedLimit: 512, omittedEntries: 0)
        let phoneBackup = aged("/Users/x/.codex/scratch/iphone-ballpad-backup-20260929", .workspace, hours: 72, gib: 2)
        let recovery = aged("/Users/x/.codex/backups/paperpad-20260920", .backup, hours: 30, gib: 2)
        let backupList = suggestions([generated, phoneBackup, recovery], advice: adviseFor, gone: [], quiet: 24 * 3600, now: now)
        let deviceBackups = backupList.first { $0.name == "device-backups" }, toolchains = backupList.first { $0.name == "toolchains" }
        check(deviceBackups?.cost == .check && deviceBackups?.backup == true && deviceBackups?.why.hasPrefix("Looks like a backup") == true && toolchains?.cost == .rebuild && toolchains?.backup == false,
              "a backup inside build output is Review first and marked; the build next to it stays rebuildable")
        check(backupList.first { $0.name.contains("iphone-ballpad-backup") }?.backup == true && !backupList.contains { $0.path == recovery.profile.path },
              "a backup in scratch is marked, and a recovery copy waits three days before it's listed")
        check(suggestions([recovery], advice: adviseFor, gone: [], quiet: 24 * 3600, now: now.addingTimeInterval(3 * 86400)).first?.backup == true, "an old recovery copy is listed, marked as a backup")
        check(staleChildren(generated, now: now, days: 1).map(\.name) == ["toolchains"], "a folder's old items never include its backups")
        check(dayList.allSatisfy { $0.seen != nil }, "each suggestion keeps the newest change the scan saw, for the recheck before copying")
        // 0.23: Review first folders with a clear reason they may go are listed once untouched.
        var reachProject = ProjectActivity(root: "/Users/x/GitHub/reach", isWorktree: false, mainRepository: nil, registered: nil, branch: "main", defaultBranch: "main", lastCommit: now.addingTimeInterval(-86400), merged: true, uncommitted: 0)
        reachProject.ignored = ["/Users/x/GitHub/reach/dumps": true, "/Users/x/GitHub/reach/inputs": true, "/Users/x/GitHub/reach/ref": true]
        let refFolder = aged("/Users/x/GitHub/reach/dumps", .workspace, hours: 24 * 5, gib: 40)
        let originalsFolder = aged("/Users/x/GitHub/reach/ref", .workspace, hours: 24 * 90, gib: 40)
        var inputs = aged("/Users/x/GitHub/reach/inputs", .workspace, hours: 2, gib: 30)
        inputs.contents = FolderContents(children: [ChildSummary(name: "old-dump", directory: true, identity: "1", bytes: 12 * gib, files: 9, modifiedAt: now.addingTimeInterval(-10 * 86400)),
                                                    ChildSummary(name: "today", directory: true, identity: "2", bytes: 18 * gib, files: 9, modifiedAt: now.addingTimeInterval(-3600))],
                                         fileTypes: [], listedChildren: 2, retainedLimit: 512, omittedEntries: 0)
        func reachAdvice(_ m: FolderMeasurement) -> Advice { advice(for: m, policy: LocationPolicy(), devices: [:], project: reachProject, now: now) }
        let reachList = suggestions([refFolder, inputs, originalsFolder], advice: reachAdvice, gone: [], quiet: 3 * 86400, now: now)
        check(reachAdvice(refFolder).verdict == .check && reachAdvice(refFolder).short == "Not in git" && reachList.map(\.name) == ["dumps", "old-dump"] && reachList.allSatisfy { $0.cost == .check }
              && reachAdvice(originalsFolder).verdict == .keep
              && reachList[0].why == "Not in git, only on this Mac · untouched 5 days" && reachList[1].why.hasPrefix("Old item inside") && reachList[1].owner == inputs.profile.path,
              "a folder only on this Mac is Review first and listed once untouched; while it's in use, the untouched items inside it are listed instead")
        check(suggestions([refFolder], advice: reachAdvice, gone: [], quiet: 7 * 86400, now: now).isEmpty && suggestions([refFolder], advice: adviseFor, gone: [], quiet: 3 * 86400, now: now).isEmpty,
              "it waits for the untouched time, and without git's word that it's ignored it isn't listed")
        let nestedDump = aged("/Users/x/GitHub/reach/inputs/old-dump", .workspace, hours: 24 * 10, gib: 12)
        var withGit = inputs
        withGit.contents?.children.append(ChildSummary(name: ".git", directory: true, identity: "3", bytes: 5 * gib, files: 9, modifiedAt: now.addingTimeInterval(-30 * 86400)))
        reachProject.ignored[nestedDump.profile.path] = true
        let once = suggestions([withGit, nestedDump], advice: reachAdvice, gone: [], quiet: 3 * 86400, now: now)
        check(once.filter { $0.name == "old-dump" }.map(\.why) == ["Not in git, only on this Mac · untouched 10 days"] && !once.contains { $0.name == ".git" } && staleChildren(withGit, now: now, days: 1).allSatisfy { $0.name != ".git" },
              "a folder scanned on its own is never listed again as an item inside another, and a .git folder never is")
        let gitFixture = URL(fileURLWithPath: "/private/tmp/cc-gitdate-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: gitFixture.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try? Data("x".utf8).write(to: gitFixture.appendingPathComponent("main.c"))
        // File dates are real: this test's now is in the future.
        let longAgo = Date().addingTimeInterval(-20 * 86400)
        for path in [gitFixture.appendingPathComponent("main.c").path, gitFixture.path] { try? FileManager.default.setAttributes([.modificationDate: longAgo], ofItemAtPath: path) }
        let gitMeasure = TreeMeasure.measure(Classifier.profile(path: gitFixture.path, home: "/Users/x", readMetadata: false), preferences: Preferences(), cancellation: Cancellation(), activity: [], activityAvailable: false)
        check(gitMeasure.state == .measured && gitMeasure.latestModifiedAt.map { abs($0.timeIntervalSince(longAgo)) < 5 } == true,
              "a tool running git in a project, which changes its .git folder, doesn't count as using the project")
        // The same for a git copy inside it.
        try? FileManager.default.createDirectory(at: gitFixture.appendingPathComponent("vendor/lib/.git"), withIntermediateDirectories: true)
        for path in ["vendor/lib", "vendor", ""] { try? FileManager.default.setAttributes([.modificationDate: longAgo], ofItemAtPath: gitFixture.appendingPathComponent(path).path) }
        let nestedMeasure = TreeMeasure.measure(Classifier.profile(path: gitFixture.path, home: "/Users/x", readMetadata: false), preferences: Preferences(), cancellation: Cancellation(), activity: [], activityAvailable: false)
        check(nestedMeasure.latestModifiedAt.map { abs($0.timeIntervalSince(longAgo)) < 5 } == true, "nor does running git in a copy inside it")
        check(recheck([(gitFixture.path, longAgo)], open: []).ready == [gitFixture.path],
              "the recheck before copying uses the same rule, so a git repository isn't left out as changed because git ran in it")
        var freshSize = aged("/Users/x/GitHub/fresh/build", .workspace, hours: 30), oldSize = freshSize
        freshSize.observedAt = Date().addingTimeInterval(-3600); oldSize.observedAt = Date().addingTimeInterval(-3 * 86400)
        check(staleSizeText(freshSize) == nil && staleSizeText(oldSize) == "measured 3 days ago" && sizeSourceText(freshSize) == "measured an hour ago",
              "a row says when its size was measured only when that's over a day ago, in plain words")
        check(Classifier.profile(path: "/Users/x/Downloads", home: "/Users/x", readMetadata: false).displayName == "Downloads"
              && Classifier.profile(path: "/Users/x/Downloads/Installers", home: "/Users/x", readMetadata: false).displayName == "Downloads · Installers",
              "the Downloads folder is called Downloads, not Downloads · Downloads")
        var runningVM = aged("/Users/x/Parallels/Windows 11.pvm", .virtualMachine, hours: 0.5, gib: 250)
        runningVM.processes = [ProcessEvidence(pid: 1, command: "prl_vm_app", access: "open", path: "/Users/x/Parallels/Windows 11.pvm/harddisk.hdd")]
        check(advice(for: runningVM, policy: LocationPolicy(), devices: [:], now: now).short == "Running at last scan",
              "a virtual machine its app has open says it was running, not just open")
        // 0.24: finding more over time.
        check(codexScratchArea("/Users/x/.codex/work-bluewake-triage/run1") == "work-bluewake-triage" && codexScratchArea("/Users/x/.codex/work/a") == "work"
              && codexScratchArea("/Users/x/.codex/work") == nil && codexScratchArea("/Users/x/.codex/worktrees/kp") == nil && codexScratchArea("/Users/x/.codex/sessions/a") == nil,
              "Codex work folders, work and work-…, are scratch like ~/.codex/scratch; worktrees and conversations aren't")
        let sdkHome = "/private/tmp/cc-sdk-" + UUID().uuidString
        let images = sdkHome + "/Library/Android/sdk/system-images", avds = sdkHome + "/.android/avd"
        for dir in [images + "/android-28", images + "/android-36", sdkHome + "/Library/Android/sdk/ndk/29.0.1", avds + "/Phone.avd", avds + "/Empty.avd"] { try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
        try? Data("avd.ini.encoding=UTF-8\nimage.sysdir.1=system-images/android-36/google_apis/arm64-v8a/\n".utf8).write(to: URL(fileURLWithPath: avds + "/Phone.avd/config.ini"))
        func sdkItem(_ path: String) -> FolderMeasurement {
            var m = FolderMeasurement(profile: Classifier.profile(path: path, home: sdkHome, readMetadata: false), observedAt: now, state: .measured, allocatedBytes: 3 * gib, fileCount: 1, processes: [], activityCheckAvailable: false, elapsedSeconds: 0)
            m.latestModifiedAt = now.addingTimeInterval(-60 * 86400); return m
        }
        let unusedImage = sdkItem(images + "/android-28"), usedImage = sdkItem(images + "/android-36"), ndk = sdkItem(sdkHome + "/Library/Android/sdk/ndk/29.0.1")
        check(unusedImage.profile.displayName == "Android 28 system image" && ndk.profile.displayName == "NDK 29.0.1" && emulatorsUsing(images + "/android-36", avdRoot: avds) == ["Phone"]
              && emulatorsUsing(images + "/android-28", avdRoot: avds).isEmpty,
              "system images and NDKs are named for their version; an emulator folder with no settings doesn't count as using an image")
        let usedAdvice = advice(for: usedImage, policy: LocationPolicy(), devices: [:], now: now)
        check(advice(for: unusedImage, policy: LocationPolicy(), devices: [:], now: now).verdict == .safe && usedAdvice.verdict == .keep && usedAdvice.short == "Used by Phone"
              && advice(for: ndk, policy: LocationPolicy(), devices: [:], now: now).verdict == .safe
              && suggestions([unusedImage, usedImage, ndk], advice: { advice(for: $0, policy: LocationPolicy(), devices: [:], now: now) }, gone: [], quiet: 3 * 86400, now: now).map(\.name).sorted() == ["Android 28 system image", "NDK 29.0.1"],
              "a system image no emulator uses is Safe to remove; one an emulator uses is never suggested and names it; an old NDK is Safe")
        try? FileManager.default.createDirectory(atPath: sdkHome + "/.codex/work-release/run", withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(atPath: sdkHome + "/.codex/work/run", withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(atPath: sdkHome + "/.codex/worktrees/kp", withIntermediateDirectories: true)
        let workEntry = Coverage.entries.first { $0.relativePath == ".codex/work" }!
        check(Coverage.roots(workEntry, home: sdkHome) == [sdkHome + "/.codex/work", sdkHome + "/.codex/work-release"],
              "the work entry covers work and every work-… folder beside it, new ones included, and not worktrees")
        var backupsRoot = aged("/Users/x/Backups", .unknown, hours: 2, gib: 180), movies = aged("/Users/x/Movies", .unknown, hours: 24 * 90, gib: 75)
        backupsRoot.contents = FolderContents(children: [ChildSummary(name: "kartpad", directory: true, identity: "1", bytes: 160 * gib, files: 9, modifiedAt: now.addingTimeInterval(-40 * 86400)),
                                                     ChildSummary(name: "today", directory: true, identity: "2", bytes: 20 * gib, files: 9, modifiedAt: now.addingTimeInterval(-3600))],
                                          fileTypes: [], listedChildren: 2, retainedLimit: 512, omittedEntries: 0)
        movies.contents = FolderContents(children: [ChildSummary(name: "Old cut", directory: true, identity: "3", bytes: 70 * gib, files: 9, modifiedAt: now.addingTimeInterval(-90 * 86400)),
                                                    ChildSummary(name: "iMovie Library.imovielibrary", directory: true, identity: "4", bytes: 5 * gib, files: 9, modifiedAt: now.addingTimeInterval(-90 * 86400))],
                                         fileTypes: [], listedChildren: 2, retainedLimit: 512, omittedEntries: 0)
        let trackedList = suggestions([backupsRoot, movies], advice: adviseFor, gone: [], quiet: 7 * 86400, now: now, itemized: [backupsRoot.profile.path, movies.profile.path])
        check(trackedList.map(\.name) == ["kartpad", "Old cut"] && trackedList.allSatisfy { $0.cost == .check && $0.owner != nil } && trackedList[0].backup && !trackedList[1].backup
              && suggestions([backupsRoot, movies], advice: adviseFor, gone: [], quiet: 7 * 86400, now: now).isEmpty,
              "a folder you track is listed item by item, never whole: untouched items only, Review first, every item in a backups folder marked a backup, and an app's library never")
        check(mayItemize("/Users/x/Backups", home: "/Users/x") && mayItemize("/Users/x/Library/Caches", home: "/Users/x") && !mayItemize("/Users/x/GitHub", home: "/Users/x")
              && !mayItemize("/Users/x/GitHub/app", home: "/Users/x") && !mayItemize("/Users/x/Library", home: "/Users/x") && !mayItemize("/Applications", home: "/Users/x")
              && !mayItemize("/Users/x/.ssh", home: "/Users/x") && !mayItemize("/Users/x/Library/Mobile Documents", home: "/Users/x")
              && !mayItemize("/Users/x/Library/Application Support", home: "/Users/x") && !mayItemize("/Users/x/Library/Containers/com.x", home: "/Users/x"),
              "Track is offered only where every item inside could go in a Trash command, and not for projects folders, which are already looked at")
        // 0.24.1: Parallels drives kept outside the machine.
        let pHome = "/private/tmp/cc-prl-" + UUID().uuidString, winPvm = pHome + "/Parallels/Win & Co.pvm", outside = pHome + "/.codex/worktrees/route/vm/build.hdd"
        for dir in [winPvm + "/harddisk.hdd", outside] { try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
        try? Data("<Hdd id=\"0\"><SystemName>harddisk.hdd</SystemName></Hdd><CdRom><SystemName>/Users/x/Downloads/win.iso</SystemName></CdRom><Hdd id=\"1\"><SystemName>\(outside.replacingOccurrences(of: "&", with: "&amp;"))</SystemName></Hdd>".utf8).write(to: URL(fileURLWithPath: winPvm + "/config.pvs"))
        try? Data().write(to: URL(fileURLWithPath: winPvm + "/vm.lock"))
        let machines = parallelsMachines(home: pHome, registry: pHome + "/no-registry.xml")
        check(parallelsDisks(winPvm) == [winPvm + "/harddisk.hdd", outside] && machines.disks[outside] == "Win & Co" && machines.running == [winPvm],
              "a machine's drives come from its settings, in the machine or elsewhere, CDs left out; a vm.lock means it's running")
        let elsewhere = pHome + "/.codex/worktrees/vmtask/Chris's \"Lab\".pvm", registry = pHome + "/vmdirectorylist.desktop.xml"
        try? FileManager.default.createDirectory(atPath: elsewhere + "/harddisk.hdd", withIntermediateDirectories: true)
        try? Data("<Hdd><SystemName>harddisk.hdd</SystemName></Hdd>".utf8).write(to: URL(fileURLWithPath: elsewhere + "/config.pvs"))
        try? Data("<VmHome>\(elsewhere.replacingOccurrences(of: "'", with: "&apos;").replacingOccurrences(of: "\"", with: "&quot;"))/config.pvs</VmHome><VmHome>/Users/gone/Old.pvm/config.pvs</VmHome><VmHome>\(winPvm.replacingOccurrences(of: "&", with: "&amp;"))/config.pvs</VmHome>".utf8)
            .write(to: URL(fileURLWithPath: registry))
        let registered = parallelsMachines(home: pHome, registry: registry)
        check(registered.disks[elsewhere + "/harddisk.hdd"] == "Chris's \"Lab\"" && registered.disks[outside] == "Win & Co" && registered.running == [winPvm]
              && vmDisk(in: pHome + "/.codex/worktrees/vmtask", disks: registered.disks)?.vm == "Chris's \"Lab\"",
              "a machine Parallels registered outside ~/Parallels is known too, so the worktree holding it never goes in a Trash command; machines gone from disk are skipped")
        check(vmDisk(in: pHome + "/.codex/worktrees/route", disks: machines.disks)?.vm == "Win & Co" && vmDisk(in: outside, disks: machines.disks) != nil
              && vmDisk(in: outside + "/part.hds", disks: machines.disks) != nil && vmDisk(in: pHome + "/.codex/worktrees/other", disks: machines.disks) == nil,
              "a folder holding a machine's drive, the drive and anything in it are known; folders beside it aren't")
        check(compactEstimate("Sector size:  512\n Block size:  2048\n Total blocks: 262144\n Allocated blocks: 245703\n Used blocks: 240583\n") == 5120 * 1_048_576
              && compactEstimate("Operation progress 100 %") == nil,
              "Parallels' estimate is read as blocks allocated but no longer used")
        let prlParts = parallelsParts(winPvm)
        check(prlParts.contains { $0.name == "Disk build.hdd" && $0.detail.contains("Moving that folder to the Trash breaks the machine") } && prlParts.allSatisfy { !$0.detail.contains("frees about") },
              "a machine's card lists a drive kept elsewhere, and while it runs doesn't ask Parallels for an estimate")
        // 0.25.0: BitLocker drives and Look Inside Windows.
        func fakeDisk(_ hdd: String, boot: [UInt8], mbr: Bool = false) {
            try? FileManager.default.createDirectory(atPath: hdd, withIntermediateDirectories: true)
            var file = [UInt8](repeating: 0, count: 12288)
            func put(_ value: UInt64, _ at: Int, _ size: Int) { for i in 0..<size { file[at + i] = UInt8((value >> (8 * UInt64(i))) & 0xff) } }
            file.replaceSubrange(0..<16, with: Array("WithoutFreeSpace".utf8))
            put(2, 0x10, 4); put(8, 0x1c, 4); put(16, 0x20, 4); put(128, 0x24, 8)
            put(8, 64, 4); put(16, 64 + 8, 4)                       // 4 KiB blocks: block 0 at sector 8, block 2 at sector 16, block 1 never written
            if mbr {
                file[4096 + 510] = 0x55; file[4096 + 511] = 0xAA; file[4096 + 446 + 4] = 0x07; put(16, 4096 + 446 + 8, 4)  // BIOS layout, partition at sector 16
            } else {
                file.replaceSubrange(4096 + 512..<4096 + 520, with: Array("EFI PART".utf8))
                put(2, 4096 + 512 + 0x48, 8); put(4, 4096 + 512 + 0x50, 4); put(128, 4096 + 512 + 0x54, 4)
                file[4096 + 1024] = 0xA2; put(16, 4096 + 1024 + 32, 8)  // one partition, starting at sector 16 (block 2)
            }
            file.replaceSubrange(8192..<8192 + boot.count, with: boot)
            try? Data(file).write(to: URL(fileURLWithPath: hdd + "/" + (hdd as NSString).lastPathComponent + ".0.{5fbaabe3}.hds"))
        }
        fakeDisk(pHome + "/locked.hdd", boot: [0xEB, 0x58, 0x90] + Array("-FVE-FS-".utf8))
        fakeDisk(pHome + "/open.hdd", boot: [0xEB, 0x52, 0x90] + Array("NTFS    ".utf8))
        // A snapshot layer that sorts first and never wrote the partition's first sector.
        var layer = [UInt8](repeating: 0, count: 4096)
        layer.replaceSubrange(0..<16, with: Array("WithoutFreeSpace".utf8)); layer[0x1c] = 8; layer[0x20] = 16
        try? Data(layer).write(to: URL(fileURLWithPath: pHome + "/locked.hdd/locked.hdd.0.{00000000}.hds"))
        fakeDisk(pHome + "/bios.hdd", boot: [0xEB, 0x58, 0x90] + Array("-FVE-FS-".utf8), mbr: true)
        fakeDisk(pHome + "/bios-open.hdd", boot: [0xEB, 0x52, 0x90] + Array("NTFS    ".utf8), mbr: true)
        check(bitLockerDisk(pHome + "/bios.hdd") && !bitLockerDisk(pHome + "/bios-open.hdd"), "BitLocker is found on an older machine that starts the BIOS way too")
        check(bitLockerDisk(pHome + "/locked.hdd") && !bitLockerDisk(pHome + "/open.hdd") && !bitLockerDisk(winPvm + "/harddisk.hdd") && !bitLockerDisk(pHome + "/none.hdd"),
              "a BitLocker volume is found through Parallels' block table; plain NTFS, an empty disk folder and a missing one aren't BitLocker")
        try? Data("<VmUuid>{ab97fc7b-c690-4b31-b99f-041872ae27c6}</VmUuid><OsType>8</OsType>".utf8).write(to: URL(fileURLWithPath: winPvm + "/config.pvs"))
        let macPvm = pHome + "/Parallels/mac.pvm"
        try? FileManager.default.createDirectory(atPath: macPvm, withIntermediateDirectories: true)
        try? Data("<VmUuid>{11111111-2222-3333-4444-555555555555}</VmUuid><OsType>7</OsType>".utf8).write(to: URL(fileURLWithPath: macPvm + "/config.pvs"))
        let badPvm = pHome + "/Parallels/bad.pvm"
        try? FileManager.default.createDirectory(atPath: badPvm, withIntermediateDirectories: true)
        try? Data("<VmUuid>{1}; rm -rf ~</VmUuid><OsType>8</OsType>".utf8).write(to: URL(fileURLWithPath: badPvm + "/config.pvs"))
        check(parallelsWindowsID(winPvm) == "{ab97fc7b-c690-4b31-b99f-041872ae27c6}" && parallelsWindowsID(macPvm) == nil && parallelsWindowsID(badPvm) == nil,
              "only a Windows machine is offered Look Inside Windows, and only with an id made of hex digits")
        let oneGiB: Int64 = 1_073_741_824
        let answer = "\(41 * oneGiB)|2026-09-29T12:28:39|C:\\Windows\n\(33 * oneGiB)|2026-09-30T22:26:46|C:\\kpiosm\n\(27 * oneGiB)|2022-07-22T10:42:27|C:\\Users\n\(3 * oneGiB)|2026-10-30T08:03:09|C:\\pagefile.sys\n"
            + "\(2 * oneGiB)|2026-10-26T08:58:53|V:\\PadMint validation\n\(10 * oneGiB)|2021-06-05T10:00:00|C:\\Windows\\SoftwareDistribution\\Download\n\(1 * oneGiB)|2022-07-22T10:42:27|C:\\Users\\chris\\AppData\n12345|2026-10-01T00:00:00|C:\\tiny\n\(33 * oneGiB)|2026-09-30T22:26:46|C:\\KPIOSM\nnoise without fields\n#< CLIXML"
        let found = windowsFolderParts(answer, now: now)
        check(found.map(\.name) == ["C:\\Windows", "C:\\kpiosm", "C:\\Windows\\SoftwareDistribution\\Download", "V:\\PadMint validation", "C:\\Users\\chris\\AppData"]
              && found[0].detail == "Windows and the apps installed in it" && found[1].detail.hasPrefix("Created ") && found[1].bytes == 33 * oneGiB
              && found[2].detail.hasPrefix("Windows Update's downloads") && found[4].detail.hasPrefix("Apps' settings") && outsideWindows(found) == 35 * oneGiB,
              "Look Inside Windows lists the biggest first, labels Windows itself, and leaves out C:\\Users, swap files, small items, repeats and noise")
        check(windowsLookFinished(answer + "\ncc-end\r\n") && !windowsLookFinished(answer) && !windowsLookFinished("") && windowsFolderParts("cc-end").isEmpty,
              "Look Inside Windows trusts an answer only when its script ran to the end; one that ran with nothing big lists nothing")
        check(windowsLookScript.utf16.count <= 1200,
              "Look Inside Windows' script stays well under Parallels' command limit (about 1,460 characters), past which it fails as if Parallels Tools were missing")
        check(ageText(now.addingTimeInterval(-52 * 30 * 86400), now: now) == "4 years ago" && ageText(now.addingTimeInterval(-400 * 86400), now: now) == "13 months ago",
              "ages past two years read in years, not \"52 months ago\"")
        check(isProjectBuildOutput("/Users/x/GitHub/site/.next") && isProjectBuildOutput("/Users/x/GitHub/game/obj") && !isProjectBuildOutput("/Users/x/Documents/obj"),
              "Next.js's .next and .NET's obj inside a project are build output; elsewhere they're just names")
        let codexPrivate = aged("/Users/x/.codex/private/kartpad-release-084", .workspace, hours: 24 * 4, gib: 48)
        check(codexPrivate.profile.associatedApp == "Codex private work" && suggestions([codexPrivate], advice: adviseFor, gone: [], quiet: 3 * 86400, now: now).first?.why == "Left by a Codex task · untouched 4 days",
              "work a Codex task kept out of git in ~/.codex/private is treated like its scratch")
        check(locationHint("/Users/x/.codex/private/run") == "Codex private work" && locationHint("/Users/x/.padmint/games/kartpad-v0.7.8/build") == "PadMint kartpad-v0.7.8" && locationHint("/Users/x/.padmint/games/kartpad-v0.7.8") == nil,
              "rows say where they are: Codex private work, or the PadMint game version a build folder belongs to")
        let games = URL(fileURLWithPath: "/private/tmp/cc-padmint-" + UUID().uuidString + "/.padmint/games")
        for name in ["kartpad-v0.7.8", "kartpad-v0.7.9", "kartpad-v0.7.10", "meleepad-v0.2.1", "notes"] { try? FileManager.default.createDirectory(at: games.appendingPathComponent(name), withIntermediateDirectories: true) }
        check(newerVersionBeside(games.path + "/kartpad-v0.7.8") == "kartpad-v0.7.10" && newerVersionBeside(games.path + "/kartpad-v0.7.10") == nil
              && newerVersionBeside(games.path + "/meleepad-v0.2.1") == nil && nameAndVersion("notes") == nil && nameAndVersion("a-v1.x") == nil && nameAndVersion("a-v1..2") == nil,
              "an older game version knows the newest one beside it, comparing numbers (0.7.10 comes after 0.7.9)")
        let oldGame = aged(games.path + "/kartpad-v0.7.8", .workspace, hours: 24 * 4, gib: 12), newGame = aged(games.path + "/kartpad-v0.7.10", .workspace, hours: 24 * 4, gib: 12)
        let gameList = suggestions([oldGame, newGame], advice: adviseFor, gone: [], quiet: 3 * 86400, now: now)
        check(oldGame.profile.associatedApp == "PadMint" && gameList.map(\.name) == ["kartpad-v0.7.8"] && gameList[0].cost == .check && gameList[0].why == "Older PadMint version · kartpad-v0.7.10 beside it · untouched 4 days"
              && adviseFor(oldGame).short == "Older PadMint version · kartpad-v0.7.10 beside it",
              "an older PadMint game version is Review first, says which version replaced it, and is listed once untouched; the newest isn't")
        let olderTwo = suggestions([oldGame, aged(games.path + "/kartpad-v0.7.9", .workspace, hours: 24 * 4, gib: 8)], advice: adviseFor, gone: [], quiet: 3 * 86400, now: now)
        check(olderTwo.count == 2 && Set(olderTwo.map(\.kind)) == ["Older PadMint version"], "By kind puts every older PadMint version in one group, so one tick box covers them")
        // 0.19: whole Codex worktrees, judged by git.
        func kept(changes: Int? = 0, ignored: [String] = [], branch: String? = "codex/fix", main: String? = "/") -> RepoBackup {
            RepoBackup(hasRemote: true, unpushed: 2, changes: changes, stashes: 0, unkeptIgnored: ignored, lastCommit: nil, isWorktree: true, branch: branch, worktrees: 0, lastActivity: nil, mainRepository: main)
        }
        let cleanTree = aged("/Users/x/.codex/worktrees/kp-fix", .workspace, hours: 30, gib: 40)
        let oldTree = aged("/Users/x/.codex/worktrees/kp-old", .workspace, hours: 24 * 9, gib: 20)
        let dirtyTree = aged("/Users/x/.codex/worktrees/kp-dirty", .workspace, hours: 30, gib: 50)
        let dirtyBuild = aged("/Users/x/.codex/worktrees/kp-dirty/kartpad/build", .workspace, hours: 30, gib: 45)
        check(isWorktreeFolder(cleanTree.profile.path) && !isWorktreeFolder(dirtyBuild.profile.path) && !isWorktreeFolder("/Users/x/.codex/worktrees"), "only a folder directly in ~/.codex/worktrees is a whole worktree")
        check(worktreeAdvice(cleanTree, .read(kept()), now: now).verdict == .rebuild && worktreeAdvice(oldTree, .read(kept()), now: now).verdict == .safe && worktreeAdvice(oldTree, .read(kept()), now: now).short == "Clean worktree",
              "a clean worktree whose commits stay in its repository is rebuildable, and safe after a week untouched")
        check(worktreeAdvice(dirtyTree, .read(kept(changes: 3)), now: now).short == "3 not committed" && worktreeAdvice(cleanTree, .read(kept(ignored: ["ref"])), now: now).verdict == .check
              && worktreeAdvice(cleanTree, .read(kept(branch: nil)), now: now).verdict == .check && worktreeAdvice(cleanTree, .read(kept(changes: nil)), now: now).verdict == .check
              && worktreeAdvice(cleanTree, .read(kept(main: "/nonexistent/repository")), now: now).short == "Repository gone"
              && worktreeAdvice(cleanTree, .read(kept(main: nil)), now: now).short == "Repository unknown"
              && worktreeAdvice(cleanTree, .unread, now: now).short == "Checking git…" && worktreeAdvice(cleanTree, .noRepository, now: now).verdict == .check,
              "uncommitted work, files git doesn't keep, unpushed detached commits, a missing repository or no answer from git keep a worktree Review first")
        let states = [cleanTree.profile.path: kept(), oldTree.profile.path: kept(), dirtyTree.profile.path: kept(changes: 3)]
        let variants = [kept(), kept(changes: 2), kept(changes: nil), kept(ignored: ["ref/"]), kept(branch: nil), kept(main: "/nonexistent/repository"), kept(main: nil)]
        check(variants.allSatisfy { [.safe, .rebuild].contains(worktreeAdvice(cleanTree, .read($0), now: now).verdict) == $0.keepsEverything },
              "the check repeated before copying agrees with the Clean worktree answer in every case")
        func treeAdvice(_ m: FolderMeasurement) -> Advice {
            advice(for: m, policy: LocationPolicy(), devices: [:], worktree: isWorktreeFolder(m.profile.path) ? states[m.profile.path].map { .read($0) } ?? .noRepository : nil, now: now)
        }
        let treeList = suggestions([cleanTree, oldTree, dirtyTree, dirtyBuild], advice: treeAdvice, gone: [], quiet: 24 * 3600, now: now)
        check(treeList.map(\.path) == [dirtyBuild, cleanTree, oldTree].map(\.profile.path) && treeList[1].cost == .rebuild && treeList[2].cost == .safe && treeList[1].why == "Clean worktree · untouched 30 hours",
              "clean worktrees are listed whole; one with uncommitted work isn't, but its build folder is")
        check(suggestions([cleanTree], advice: treeAdvice, gone: [], quiet: 72 * 3600, now: now).isEmpty, "a clean worktree used more recently than the quiet time stays out")
        let own = exclusiveBytes([dirtyTree, dirtyBuild, cleanTree])
        check(own[dirtyTree.profile.path] == 5 * gib && own[dirtyBuild.profile.path] == 45 * gib && own[cleanTree.profile.path] == 40 * gib, "each byte counts once, for the innermost scanned folder that holds it")
        let pruned = trashCommand([oldTree.profile.path], prune: ["/Users/x/GitHub/kartpad"])
        check(pruned.contains("for r in '/Users/x/GitHub/kartpad'; do [ -d \"$r/.git\" ] && [ ! -L \"$r\" ] && git -c core.fsmonitor=false -c core.hooksPath=/dev/null -C \"$r\" worktree prune") && pruned.range(of: "worktree prune")!.lowerBound > pruned.range(of: "done; ")!.lowerBound
              && !trashCommand(["/a"]).contains("worktree"), "moving worktrees tells their repository afterwards; other commands don't mention git")
        // 0.19: your temporary folder. Items nothing has used for 3 days are safe, as macOS itself treats them.
        let tmpRoot = Coverage.temporaryFolder ?? "/private/var/folders/xx/T"
        var temp = item(tmpRoot, .temporary, 30 * gib); temp.latestModifiedAt = now
        temp.contents = FolderContents(children: [ChildSummary(name: "trace.ktrace", directory: true, identity: "1", bytes: 12 * gib, files: 1, modifiedAt: now.addingTimeInterval(-6 * 86400)),
                                                  ChildSummary(name: "build-tmp", directory: true, identity: "2", bytes: 2 * gib, files: 9, modifiedAt: now.addingTimeInterval(-30 * 3600)),
                                                  ChildSummary(name: "live", directory: true, identity: "3", bytes: 9 * gib, files: 9, modifiedAt: now.addingTimeInterval(-600))],
                                       fileTypes: [], listedChildren: 3, retainedLimit: 512, omittedEntries: 0)
        let tempList = suggestions([temp], advice: { advice(for: $0, policy: LocationPolicy(), devices: [:], now: now) }, gone: [], quiet: 24 * 3600, now: now)
        check(tempList.map(\.name) == ["trace.ktrace", "build-tmp"] && tempList[0].cost == .safe && tempList[1].cost == .check && tempList[0].why == "Temporary item · untouched 6 days" && tempList[0].owner == tmpRoot,
              "old temporary items are listed: safe after 3 days, Review first before; anything used recently stays out")
        check(advice(for: temp, policy: LocationPolicy(), devices: [:], now: now).staleItems.map(\.name) == ["trace.ktrace"], "the temporary folder counts items untouched for 3 days as old")
        // 0.25.1: a finished PadMint player check follows Untouched for like everything else, and is Rebuildable once listed.
        var checks = temp
        checks.contents = FolderContents(children: [ChildSummary(name: "padmint-player-check.Ab12Cd", directory: true, identity: "4", bytes: 20 * gib, files: 9, modifiedAt: now.addingTimeInterval(-2 * 3600)),
                                                    ChildSummary(name: "padmint-player-check.Live01", directory: true, identity: "5", bytes: 24 * gib, files: 9, modifiedAt: now.addingTimeInterval(-300)),
                                                    ChildSummary(name: "padmint-player-check.Held02", directory: true, identity: "6", bytes: 19 * gib, files: 9, modifiedAt: now.addingTimeInterval(-5 * 3600)),
                                                    ChildSummary(name: "build-tmp", directory: true, identity: "2", bytes: 2 * gib, files: 9, modifiedAt: now.addingTimeInterval(-2 * 3600))],
                                         fileTypes: [], listedChildren: 4, retainedLimit: 512, omittedEntries: 0)
        checks.processes = [ProcessEvidence(pid: 1, command: "Python", access: "r", path: tmpRoot + "/padmint-player-check.Held02/padmint/tools/x")]
        let checkAdvice = { (m: FolderMeasurement) in advice(for: m, policy: LocationPolicy(), devices: [:], now: now) }
        check(suggestions([checks], advice: checkAdvice, gone: [], quiet: 3 * 86400, now: now).isEmpty,
              "under 3 days, a player check untouched for 2 hours isn't listed: Untouched for has no exceptions")
        let checkList = suggestions([checks], advice: checkAdvice, gone: [], quiet: 3600, now: now)
        check(checkList.map(\.name) == ["padmint-player-check.Ab12Cd", "build-tmp"] && checkList[0].cost == .rebuild && checkList[0].why == "Finished PadMint test build · untouched 2 hours",
              "under an hour, a finished player check is listed as Rebuildable; one still running and one held open aren't")
        // 0.27.1: with 53 checks the temporary folder passed a million entries and showed nothing, so each check is
        // scanned on its own and judged the same way.
        var ownCheck = item(tmpRoot + "/padmint-player-check.Own03", .temporary, 21 * gib); ownCheck.latestModifiedAt = now.addingTimeInterval(-2 * 3600)
        var liveCheck = item(tmpRoot + "/padmint-player-check.Live04", .temporary, 22 * gib); liveCheck.latestModifiedAt = now.addingTimeInterval(-5 * 3600)
        liveCheck.processes = [ProcessEvidence(pid: 2, command: "Python", access: "r", path: tmpRoot + "/padmint-player-check.Live04/source")]
        liveCheck.contents = FolderContents(children: [ChildSummary(name: "tools", directory: true, identity: "7", bytes: 5 * gib, files: 9, modifiedAt: now.addingTimeInterval(-9 * 3600))],
                                            fileTypes: [], listedChildren: 1, retainedLimit: 512, omittedEntries: 0)
        let ownList = suggestions([ownCheck, liveCheck], advice: checkAdvice, gone: [], quiet: 3600, now: now)
        check(ownList.map(\.name) == ["padmint-player-check.Own03"] && ownList[0].cost == .rebuild && ownList[0].why == "Finished PadMint test build · untouched 2 hours",
              "a player check scanned on its own is listed whole as Rebuildable; one an app holds open isn't, and nothing inside it is offered")
        check(suggestions([ownCheck], advice: checkAdvice, gone: [], quiet: 3 * 86400, now: now).isEmpty, "a player check scanned on its own follows Untouched for")
        let checkRoot = NSTemporaryDirectory() + "cc-overview-fixture-" + UUID().uuidString
        for name in ["padmint-player-check.Ab12Cd", "padmint-player-check.Zz99Yy", "other-folder"] { try? FileManager.default.createDirectory(atPath: checkRoot + "/" + name, withIntermediateDirectories: true) }
        FileManager.default.createFile(atPath: checkRoot + "/padmint-player-check.log", contents: Data())
        check(playerCheckFolders(in: checkRoot) == [checkRoot + "/padmint-player-check.Ab12Cd", checkRoot + "/padmint-player-check.Zz99Yy"], "discovery finds each player-check folder in a temporary folder, and no file or other folder")
        // 0.31: one kept in a release's folder is judged the same way, and the folder around it isn't offered whole.
        var releaseFolder = item("/Users/x/GitHub/a/private/release-1.0", .workspace, 60 * gib); releaseFolder.latestModifiedAt = now.addingTimeInterval(-9 * 86400)
        releaseFolder.contents = FolderContents(children: [ChildSummary(name: "verification", directory: true, identity: "8", bytes: 40 * gib, files: 9, modifiedAt: now.addingTimeInterval(-9 * 86400)),
                                                     ChildSummary(name: "phone.avd", directory: true, identity: "9", bytes: 20 * gib, files: 9, modifiedAt: now.addingTimeInterval(-9 * 86400))],
                                          fileTypes: [], listedChildren: 2, retainedLimit: 512, omittedEntries: 0)
        var keptCheck = item(releaseFolder.profile.path + "/verification/padmint-player-check.Kept05", .temporary, 25 * gib); keptCheck.latestModifiedAt = now.addingTimeInterval(-9 * 86400)
        let releaseList = suggestions([releaseFolder, keptCheck], advice: checkAdvice, gone: [], quiet: 3 * 86400, now: now)
        check(releaseList.map(\.name) == ["padmint-player-check.Kept05", "phone.avd"] && releaseList.map(\.cost) == [.rebuild, .check],
              "a test build in a release folder is Rebuildable; what's beside it is listed item by item, Review first")
        check(playerCheckHolding(keptCheck.profile.path + "/source/x") == keptCheck.profile.path && playerCheckHolding(releaseFolder.profile.path) == nil, "an item inside a test build is known to be in it")
        // 0.25.1: Safe to remove folders follow Untouched for too, by their last use.
        let safeCache = aged("/Users/x/Library/Containers/com.apple.CoreDevice.CoreDeviceService/Data/Library/Caches/AppInstallationBinaryDeltas/com.x.app", .installCache, hours: 24 * 9, gib: 6)
        let safeNow = suggestions([safeCache], advice: checkAdvice, gone: [], quiet: 7 * 86400, now: now)
        check(safeNow.first?.cost == .safe && suggestions([safeCache], advice: checkAdvice, gone: [], quiet: 30 * 86400, now: now).isEmpty,
              "a Safe to remove folder unused for 9 days is listed under a week and left out under a month")
        let mixed = [Suggestion(path: "/a", name: "a", place: nil, bytes: 9 * gib, cost: .rebuild, why: "", seen: now.addingTimeInterval(-86400)),
                     Suggestion(path: "/b", name: "b", place: nil, bytes: 2 * gib, cost: .check, why: "", seen: now.addingTimeInterval(-90 * 86400)),
                     Suggestion(path: "/c", name: "c", place: nil, bytes: 5 * gib, cost: .safe, why: "", seen: now.addingTimeInterval(-86400), used: now.addingTimeInterval(-40 * 86400)),
                     Suggestion(path: "/d", name: "d", place: nil, bytes: 1 * gib, cost: .safe, why: "")]
        check(ordered(mixed, .age).map(\.path) == ["/b", "/c", "/a", "/d"] && ordered(mixed, .size).map(\.path) == mixed.map(\.path),
              "Oldest first puts the longest untouched on top, by last use when it's known, and items with no date last")
        // 0.20: folders that take no space here, and Xcode build folders named after a feature.
        var cloud = item("/Users/x/Documents/Codex/2026-07-06", .workspace, 0); cloud.fileCount = 120
        var empty = item("/Users/x/.codex/scratch/vaultpad-out", .workspace, 0); empty.fileCount = 0
        var tiny = item("/Users/x/.codex/scratch/notes", .workspace, 4096); tiny.fileCount = 2
        let cloudAdvice = advice(for: cloud, policy: LocationPolicy(), devices: [:], now: now), emptyAdvice = advice(for: empty, policy: LocationPolicy(), devices: [:], now: now)
        check(cloudAdvice.verdict == .keep && cloudAdvice.short == "In iCloud only" && emptyAdvice.verdict == .safe && emptyAdvice.short == "Empty"
              && advice(for: tiny, policy: LocationPolicy(), devices: [:], now: now).verdict == .check,
              "files kept only in iCloud are Not for the Trash, an empty folder is Safe to remove, and a small folder with files still gets looked at")
        // 0.21.6: a folder whose contents are only in iCloud lists no files, but it isn't empty.
        var cloudFolder = item("/Users/x/Documents/Codex/2026-10-08/backup", .workspace, 0); cloudFolder.fileCount = 0; cloudFolder.cloudOnlyFolders = 1
        var cloudElsewhere = item("/Users/x/.codex/scratch/synced-out", .workspace, 0); cloudElsewhere.fileCount = 0; cloudElsewhere.cloudOnlyFolders = 2
        check(advice(for: cloudFolder, policy: LocationPolicy(), devices: [:], now: now).short == "In iCloud only" && advice(for: cloudFolder, policy: LocationPolicy(), devices: [:], now: now).verdict == .keep
              && advice(for: cloudElsewhere, policy: LocationPolicy(), devices: [:], now: now).short != "Empty" && advice(for: cloudElsewhere, policy: LocationPolicy(), devices: [:], now: now).verdict != .safe,
              "a folder holding only iCloud-only folders is In iCloud only, never Empty or Safe to remove")
        // 0.22: where Everything else is, from saved looks inside it.
        let firstLook = Date(timeIntervalSince1970: 1_000_000)
        let looks = [ElsewhereSnapshot(date: firstLook, sizes: ["/u/GitHub": 50 * gib, "/u/GitHub/sonic": 40 * gib, "/u/Movies": 100 * gib]),
                     ElsewhereSnapshot(date: firstLook.addingTimeInterval(86400), sizes: ["/u/GitHub": 200 * gib, "/u/GitHub/sonic": 190 * gib, "/u/GitHub/other": 10 * gib, "/u/Movies": 100 * gib])]
        let highlights = ElsewhereHighlights(looks)
        check(highlights.biggest == "/u/GitHub/sonic" && highlights.grew == "/u/GitHub/sonic" && highlights.grewBytes == 150 * gib && highlights.since == firstLook
              && ElsewhereHighlights([looks[0]]).grew == nil && ElsewhereHighlights([]).biggest == nil,
              "Everything else names its biggest and fastest-growing places, its parts rather than ~/GitHub, and growth only against an earlier look")
        let rescanned = ElsewhereHighlights(looks, scanned: ["/u/GitHub/sonic"])
        check(rescanned.biggest == "/u/Movies" && rescanned.grew == nil, "a folder scanned since the look isn't named as the biggest in Everything else")
        check(isProjectBuildOutput("/Users/x/GitHub/p/build-macos") && isProjectBuildOutput("/Users/x/GitHub/p/web/node_modules") && isProjectBuildOutput("/Users/x/.codex/scratch/t/build")
              && !isProjectBuildOutput("/Users/x/.codex/scratch/out") && !isProjectBuildOutput("/Users/x/GitHub/dist") && !isProjectBuildOutput("/Users/x/GitHub/p/docs/artifacts")
              && !isProjectBuildOutput("/Users/x/GitHub/p/build-ios-preview1-backup"),
              "other tools' build folders count as build output only inside a project")
        // 0.22.1: ~/Developer is a projects folder like ~/GitHub; ~/Library/Developer (Xcode's) isn't.
        check(isProjectBuildOutput("/Users/x/Developer/app/target") && !isProjectBuildOutput("/Users/x/Library/Developer/Xcode/out")
              && locationHint("/Users/x/Developer/app/build") == "Developer/app" && locationHint("/Users/x/Library/Developer/Xcode/DerivedData/x") == nil
              && Classifier.profile(path: "/Users/x/Developer/app/build", home: "/Users/x", readMetadata: false).project == "app",
              "projects in ~/Developer get the same build rules and names as ~/GitHub; Xcode's ~/Library/Developer doesn't")
        // Claude Code's scratchpads in /private/tmp: temporary, named for their project, and allowed in a Trash command.
        let claudeProject = Coverage.claudeScratch + "/-Users-x-GitHub-sonicpad"
        let claudeProfile = Classifier.profile(path: claudeProject, home: "/Users/x", readMetadata: false)
        check(claudeProfile.category == .temporary && claudeProfile.displayName == "Claude Code scratch · GitHub-sonicpad"
              && pathFitsCommand(claudeProject + "/session/scratchpad/head_wt_target", home: "/Users/x", temporary: [Coverage.claudeScratch])
              && !pathFitsCommand(Coverage.claudeScratch, home: "/Users/x", temporary: [Coverage.claudeScratch])
              && !pathFitsCommand("/private/tmp/other", home: "/Users/x", temporary: [Coverage.claudeScratch]),
              "Claude Code scratchpads are temporary, named for their project, and only folders inside them go in a command")
        var oldScratch = item(claudeProject, .temporary, 7 * gib); oldScratch.profile = claudeProfile; oldScratch.latestModifiedAt = now.addingTimeInterval(-4 * 86400)
        var liveScratch = oldScratch; liveScratch.latestModifiedAt = now.addingTimeInterval(-3600)
        check(advice(for: oldScratch, policy: LocationPolicy(), devices: [:], now: now).verdict == .safe && advice(for: liveScratch, policy: LocationPolicy(), devices: [:], now: now).verdict == .check,
              "a Claude Code scratchpad untouched for 3 days is Safe to remove; one in use is Review first")
        check(!looksIrreplaceable("DerivedData-iPhoneOS-duplicate-save-20260927") && !looksIrreplaceable("derived-audio-recovery-20260927") && looksIrreplaceable("iphone-backup") && looksIrreplaceable("private-ocr-live"),
              "Xcode build folders named after a save or recovery feature aren't mistaken for backups")
        var taskWork = aged("/Users/x/.codex/tasks/app/work", .workspace, hours: 1, gib: 20)
        taskWork.contents = FolderContents(children: [ChildSummary(name: "DerivedData-iPhoneOS-save-flow", directory: true, identity: "1", bytes: 2 * gib, files: 9, modifiedAt: now.addingTimeInterval(-9 * 86400)),
                                                      ChildSummary(name: "design-loop-3", directory: true, identity: "2", bytes: 3 * gib, files: 9, modifiedAt: now.addingTimeInterval(-9 * 86400))],
                                           fileTypes: [], listedChildren: 2, retainedLimit: 512, omittedEntries: 0)
        let workList = suggestions([taskWork], advice: adviseFor, gone: [], quiet: 24 * 3600, now: now)
        check(workList.first { $0.name.hasPrefix("DerivedData") }?.cost == .rebuild && workList.first { $0.name == "design-loop-3" }?.cost == .check,
              "inside a task's work folder, Xcode build output is Rebuildable and other old runs are Review first")
        var chats = aged("/Users/x/.codex/sessions", .history, hours: 1, gib: 30); chats.processes = [ProcessEvidence(pid: 1, command: "codex", access: "r", path: "/Users/x/.codex/sessions/a.jsonl")]
        check(advice(for: chats, policy: LocationPolicy(), devices: [:], now: now).verdict == .keep, "chat history is Not for the Trash even while its app has it open")
        var busyTemp = temp; busyTemp.processes = [ProcessEvidence(pid: 1, command: "xcodebuild", access: "r", path: tmpRoot + "/build-tmp/log.txt")]
        check(suggestions([busyTemp], advice: { advice(for: $0, policy: LocationPolicy(), devices: [:], now: now) }, gone: [], quiet: 24 * 3600, now: now).map(\.name) == ["trace.ktrace"],
              "apps holding files in the temporary folder leave out only the items they hold")
        // 0.21: Safe and Rebuildable form one Nothing lost group; kinds group the list; big or Review first copies ask first.
        let lossless = Suggestion(path: "/a", name: "a", place: nil, bytes: gib, cost: .rebuild, why: "Build output · untouched 2 days")
        let finished = Suggestion(path: "/b", name: "b", place: nil, bytes: gib, cost: .safe, why: "Project finished")
        let oldTemp = Suggestion(path: "/t/x", name: "x", place: "Inside Temporary files", bytes: gib, cost: .safe, why: "Temporary item · untouched 4 days", owner: "/t")
        let look = Suggestion(path: "/c", name: "c", place: nil, bytes: gib, cost: .check, why: "Left by a Codex task · untouched 2 days")
        check(lossless.losesNothing && finished.losesNothing && oldTemp.losesNothing && !look.losesNothing,
              "Safe to remove and Rebuildable both lose nothing; Review first doesn't")
        check(lossless.kind == "Build output" && finished.kind == "Not needed again" && oldTemp.kind == "Temporary item" && look.kind == "Left by a Codex task",
              "each item's kind is the first words of why it's listed, and whole folders that are safe group as Not needed again")
        // Security: commands you paste. Every name is quoted so the shell reads it as text, whatever it holds.
        func shellEcho(_ shell: String, _ script: String) -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: shell); process.arguments = ["-f", "-c", script]
            process.standardOutput = pipe; process.standardError = pipe
            try? process.run(); let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        let nasty = ["it's", "$(echo ran)", "\u{60}echo ran\u{60}", "a\"b", "back\\slash", "wow!", "two\nlines", "*", "-n"]
        check(nasty.allSatisfy { shellEcho("/bin/zsh", "printf %s " + shellQuoted($0)) == $0 && shellEcho("/bin/bash", "printf %s " + shellQuoted($0)) == $0 },
              "quoted names reach zsh and bash exactly as written: quotes, $(…), backticks, backslashes, !, newlines and globs run nothing")
        let tree = ProjectActivity(root: "/Users/x/.codex/worktrees/$(echo ran)", isWorktree: true, mainRepository: "/Users/x/GitHub/it's", registered: true, branch: nil, defaultBranch: nil, lastCommit: nil, merged: nil, uncommitted: 0)
        check(tree.removeWorktreeCommand == "git -C '/Users/x/GitHub/it'\\''s' worktree remove '/Users/x/.codex/worktrees/$(echo ran)'", "the worktree command quotes both paths, so $(…) in a name stays text")
        check(simDeleteCommand("0A1B2C3D-4E5F-6071-8293-A4B5C6D7E8F9") == "xcrun simctl delete 0A1B2C3D-4E5F-6071-8293-A4B5C6D7E8F9" && simDeleteCommand("x; touch y") == nil && simDeleteCommand("") == nil,
              "a simulator command is offered only for a real device ID")
        check(forShell("( echo hi )", shell: "/bin/zsh") == "( echo hi )" && forShell("( echo 'hi' )", shell: "/opt/homebrew/bin/fish") == "/bin/zsh -c '( echo '\\''hi'\\'' )'"
              && shellEcho("/bin/zsh", forShell("( echo 'hi' )", shell: "/opt/homebrew/bin/fish")) == "hi\n", "bash and zsh get the command as written; other shells get it run by zsh, unchanged")
        // Which paths may be in a Trash command at all.
        let home = "/Users/x", tmp = "/private/var/folders/ab/cd/T"
        check(pathFitsCommand("/Users/x/.codex/scratch/pm028", home: home, temporary: [tmp]) && pathFitsCommand("/Users/x/Library/Developer/Xcode/DerivedData", home: home, temporary: [tmp])
              && pathFitsCommand(tmp + "/build-tmp", home: home, temporary: [tmp]), "ordinary scratch, build and temporary items may be in a command")
        let refusedPaths = ["/Users/x", "/Users/x/GitHub", "/Users/x/Documents", "/Users/x/Library/Caches", "/Users/x/Library/Keychains/login.keychain-db", "/Users/x/Library/Mobile Documents/com~apple~CloudDocs/a",
                            "/Users/x/.ssh/id", "/Users/x/.Trash/old", "/Users/y/build", "/", "/Applications/App.app", "/Users/x/a/../b", "/Users/x//a/b", "relative/path", tmp,
                            "/Users/x/a/new\nline", "/Users/x/a/evil\u{1B}[2J", "/Users/x/a/\u{202E}gnp.exe"]
        check(refusedPaths.allSatisfy { !pathFitsCommand($0, home: home, temporary: [tmp]) },
              "never in a command: home and its top-level folders, ~/Library's own folders, keychains, iCloud Drive, keys, the Trash, other users, outside home, .. or //, and names with control or invisible characters")
        // The command itself, run for real on things it must leave alone: a link, a missing path, and an expired command.
        let fixture = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cc-security-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        let target = fixture.appendingPathComponent("keep me.txt"), link = fixture.appendingPathComponent("link $(echo ran)")
        try? Data("keep".utf8).write(to: target)
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let soon = Date().addingTimeInterval(600)
        let linkRun = shellEcho("/bin/zsh", trashCommand([link.path, fixture.path + "/missing"], expires: soon))
        check(linkRun.contains("NOT moved: \(link.path) (a link; left alone)") && linkRun.contains("Already gone: \(fixture.path)/missing")
              && FileManager.default.fileExists(atPath: target.path) && (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil && !linkRun.contains("ran\n"),
              "a link is never moved, so what it points to is never touched; a missing path is reported, not acted on")
        let expiredRun = shellEcho("/bin/bash", trashCommand([target.path], expires: Date().addingTimeInterval(-1)))
        check(expiredRun.hasPrefix("This command is over an hour old, so nothing was moved.") && FileManager.default.fileExists(atPath: target.path),
              "an expired command moves nothing, so one pasted later from clipboard history is harmless")
        check(trashCommand(["/a"]).hasPrefix("( m=0") && trashCommand(["/a"], expires: soon).contains("-le \(Int(soon.timeIntervalSince1970)) ]"), "the clock check is in every copied command")
        // git never runs a program a repository's config names.
        let safety = gitSafetyArguments(filterKeys: ["filter.lfs.clean", "filter.lfs.process", "filter.a.b.smudge"]) ?? []
        check(safety.contains("core.fsmonitor=false") && safety.contains("log.showSignature=false") && safety.contains("filter.lfs.clean=") && safety.contains("filter.lfs.process=")
              && safety.contains("filter.a.b.smudge=") && safety.contains("filter.a.b.process=") && gitSafetyArguments(filterKeys: ["filter.x=y.clean"]) == nil,
              "fsmonitor, signature checks and every filter the config names are switched off; a filter name that can't be emptied safely stops git running")
        check(visibleName("two\nlines") == "two?lines" && visibleName("日本語 プロジェクト") == "日本語 プロジェクト" && visibleName("a\u{202E}b") == "a?b"
              && FolderProfile(path: "/x/two\nlines", name: "two\nlines", category: .workspace, project: nil, associatedApp: "", explanation: "", consequence: "", evidence: []).displayName == "two?lines",
              "names show in full on one line: control and invisible characters become ?, every other script is kept")
        check(fullScanScope == "Known and selected locations", "a full scan is known by what it covered, however few folders a Mac has")
        // A project's ref folder holds files you supplied to build it, such as original game data.
        check(isOriginals("/Users/x/GitHub/deviltouch/ref") && isOriginals("/Users/x/GitHub/deviltouch/ref/Diablo") && isOriginals("/Users/x/GitHub/nightpad/references")
              && isOriginals("/Users/x/.codex/worktrees/ab12/kartpad/ref") && isOriginals("/Users/x/GitHub/a/Ref"),
              "a project's ref, references or original folder, and anything inside it, is recognized")
        check(!isOriginals("/Users/x/GitHub/ref") && !isOriginals("/Users/x/GitHub/a/.git/refs") && !isOriginals("/Users/x/GitHub/a/build") && !isOriginals("/Users/x/.cache/huggingface/hub/m/refs")
              && !isOriginals("/Users/x/GitHub/a/reference-build"),
              "a project named ref, git's own refs, other folders and caches outside projects are not")
        var ref = item("/Users/x/GitHub/deviltouch/ref", .workspace, 1_300_000_000)
        ref.profile.project = "deviltouch"; ref.latestModifiedAt = Date().addingTimeInterval(-90 * 86400); ref.fileCount = 40
        let refAdvice = advice(for: ref, policy: LocationPolicy(), devices: [:])
        check(refAdvice.verdict == .keep && refAdvice.short == "Needed to build deviltouch", "a ref folder untouched for months is Not for the Trash, so Select All and Free Up Space leave it")
        var project = item("/Users/x/GitHub/deviltouch", .workspace, 2_000_000_000)
        let old = Date().addingTimeInterval(-90 * 86400)
        project.contents = FolderContents(children: [ChildSummary(name: "ref", directory: true, identity: "1", bytes: 1_300_000_000, modifiedAt: old),
                                                     ChildSummary(name: "out", directory: true, identity: "2", bytes: 600_000_000, modifiedAt: old)],
                                          fileTypes: [], listedChildren: 2, retainedLimit: 100, omittedEntries: 0)
        check(staleChildren(project, now: Date()).map(\.name) == ["out"], "items offered from inside a project never include its ref folder")
        // Simulators go in the same command, removed with Xcode's own tool.
        let udid = "0A1B2C3D-0000-1111-2222-333344445555"
        let withDevices = trashCommand(["/a"], simulators: [udid, "not-an-id"])
        check(withDevices.contains("for u in " + udid + "; do") && !withDevices.contains("not-an-id") && withDevices.contains("of 2 items"), "ticked simulators are removed by device ID in the same command")
        let devicesOnly = trashCommand([], simulators: [udid])
        check(!devicesOnly.contains("for p in") && !devicesOnly.contains("Empty the Trash") && shellEcho("/bin/bash", "bash -n -c " + shellQuoted(devicesOnly) + " && echo ok").hasPrefix("ok")
              && shellEcho("/bin/zsh", "zsh -n -c " + shellQuoted(withDevices) + " && echo ok").hasPrefix("ok"), "a command with only simulators, or both, is valid shell")
        // 0.27: folders no rule describes say what they are, from their name and what's inside.
        func kid(_ name: String, _ bytes: Int64, folder: Bool = true, days: Double = 3) -> ChildSummary {
            ChildSummary(name: name, directory: folder, identity: name, bytes: bytes, modifiedAt: Date().addingTimeInterval(-days * 86400))
        }
        check(describeFolder(name: "BlueWake-0.12-check", children: [kid("checks", 60 * gib)]) == "A release check of BlueWake 0.12: test copies, logs and results."
              && describeFolder(name: "x", children: [kid("player-check-published.log", 400, folder: false)])?.hasPrefix("A release check:") == true,
              "a release check is named, with the game and version when the folder's name gives them")
        check(describeFolder(name: "prefix", children: [kid("drive_c", 2 * gib), kid("system.reg", 4096, folder: false)])?.hasPrefix("A Wine bottle") == true, "a Wine bottle is recognized by its drive_c and registry")
        let backups = (1...7).map { kid("2026-09-0\($0)-iPhone", gib, days: Double(80 - $0)) }
        check(describeFolder(name: "KartPad Device Backups", children: backups)?.hasPrefix("7 backups, the newest from ") == true, "a folder of backups says how many and how new")
        check(describeFolder(name: "work", children: [kid("checks", 60 * gib), kid("menu", 3 * gib)]) == "Mostly checks (60 GiB)."
              && describeFolder(name: "work", children: [kid("a", 50 * gib), kid("b", 40 * gib), kid("c", gib)]) == "Mostly a (50 GiB) and b (40 GiB)."
              && describeFolder(name: "tiny", children: [kid("a", 1 << 20)]) == nil,
              "any other folder names what fills it; a small one gets no made-up text")
        check(nameAndVersionText("kartpad-v0.7.9") == "kartpad v0.7.9" && nameAndVersionText("BlueWake-0.10.0") == "BlueWake 0.10.0" && nameAndVersionText("dighouse-search") == "dighouse search",
              "names with a version read as name and version")
        // Couldn't Scan explains folders macOS privacy protection blocked once per place.
        func lockedOut(_ path: String, _ note: String = "Operation not permitted") -> FolderMeasurement {
            var m = item(path, .installCache, nil, .inaccessible); m.diagnostic = note; return m
        }
        let groupsBlocked = blockedGroups([lockedOut("/a/deltas/one"), lockedOut("/a/deltas/two"), lockedOut("/a/deltas/three"), lockedOut("/b/x"), lockedOut("/c/y", "Permission denied"), item("/a/deltas/fine", .installCache, 10)])
        check(groupsBlocked.count == 2 && groupsBlocked[0].parent == "/a/deltas" && groupsBlocked[0].paths.count == 3 && groupsBlocked[1].paths == ["/b/x"],
              "folders blocked by macOS privacy protection are grouped by where they sit, biggest group first; other read errors aren't")
        // Simulator commands only ever carry a real device ID and a plain bundle identifier.
        check(simUninstallCommand(udid, bundle: "com.x.game") == "xcrun simctl uninstall " + udid + " com.x.game" && simEraseCommand(udid) == "xcrun simctl erase " + udid
              && simUninstallCommand(udid, bundle: "a;rm -rf ~") == nil && simUninstallCommand(udid, bundle: "-x") == nil && simUninstallCommand("nope", bundle: "com.x") == nil && simEraseCommand("$(x)") == nil,
              "uninstall and erase commands refuse anything but a device ID and a bundle identifier")
        let totals = simAppTotals(["d1": [SimApp(bundle: "com.x.game", name: "Game", appBytes: 10 * gib, dataBytes: gib)], "d2": [SimApp(bundle: "com.x.game", name: "com.x.game", dataBytes: 2 * gib), SimApp(bundle: "com.y", name: "Y", appBytes: gib)]],
                                  deviceNames: ["d1": "iPhone 18 Pro", "d2": "iPad Air"])
        check(totals.count == 2 && totals[0].name == "Game" && totals[0].bytes == 13 * gib && totals[0].devices == ["iPad Air", "iPhone 18 Pro"], "an app's size is added up across every test device that has it, named by its app")
        let twins = simAppTotals(["d1": withDistinctNames([SimApp(bundle: "local.nightpad.shell", name: "NightPadShell", dataBytes: 4 * gib), SimApp(bundle: "com.x.nightpad", name: "NightPadShell", dataBytes: 4 * gib)])], deviceNames: [:])
        check(Set(twins.map(\.name)) == ["NightPadShell · local.nightpad.shell", "NightPadShell · com.x.nightpad"], "two apps with one name, such as an old and a new identifier, are told apart by their identifiers")
        // 0.28: game files are protected wherever they are, not only in ref folders.
        check(gameFilesPhrase([(".iso", 4)], bytes: nil) == "4 disc images (.iso)" && gameFilesPhrase([(".z64", 1)], bytes: gib) == "1 game ROM (.z64), 1 GiB"
              && gameFilesPhrase([(".mpq", 7), (".iso", 1)], bytes: nil) == "8 game files (.mpq, .iso)", "game files are named by what they are: disc images, ROMs or game files")
        func withTypes(_ m: FolderMeasurement, _ kinds: [(String, Int64)], children: [ChildSummary] = []) -> FolderMeasurement {
            var m = m
            m.contents = FolderContents(children: children, fileTypes: kinds.map { FileTypeSummary(kind: $0.0, files: 2, bytes: $0.1) }, listedChildren: children.count, retainedLimit: 512, omittedEntries: 0)
            return m
        }
        let sixtyDaysAgo = Date().addingTimeInterval(-60 * 86400)
        var artifacts = item("/Users/x/.codex/worktrees/meleepad-x/meleepad/artifacts", .workspace, 5 * gib); artifacts.latestModifiedAt = sixtyDaysAgo
        artifacts = withTypes(artifacts, [(".iso", 4 * gib), (".log", 1 << 20)], children: [ChildSummary(name: "melee.iso", directory: false, identity: "1", bytes: 4 * gib, modifiedAt: sixtyDaysAgo),
                                                                                         ChildSummary(name: "run-1", directory: true, identity: "2", bytes: gib, modifiedAt: sixtyDaysAgo)])
        let artifactsAdvice = advice(for: artifacts, policy: LocationPolicy(), devices: [:])
        check(holdsGameFiles(artifacts) && artifactsAdvice.verdict == .check && artifactsAdvice.short == "Holds game files" && artifactsAdvice.reason.hasPrefix("Holds 2 disc images (.iso)"),
              "a folder holding disc images says so, and is never safe or rebuildable")
        let cacheWithIso = withTypes(item("/Users/x/.npm/_cacache", .packageCache, gib), [(".iso", gib)])
        check(!holdsGameFiles(cacheWithIso) && !holdsGameFiles(withTypes(item("/Users/x/GitHub/a/build", .buildOutput, gib), [(".bin", gib), (".zip", gib)])),
              "caches tools own, and ambiguous kinds such as .bin and .zip, don't count as game files")
        let offeredGames = suggestions([artifacts], advice: { advice(for: $0, policy: LocationPolicy(), devices: [:]) }, gone: [], quiet: 7 * 86400, minimum: 100 << 20)
        check(offeredGames.count == 1 && offeredGames[0].name == "run-1" && offeredGames[0].backup && offeredGames[0].why.hasPrefix("May hold game files")
              && offeredGames[0].detail?.contains("holds game files") == true,
              "Free Up Space never offers a folder holding game files or a game file itself; other items inside are flagged and never ticked for you")
        // Just before copying, every item is walked for game files and ref-style folders at any depth.
        let walk = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("game-walk-" + UUID().uuidString).path
        func make(_ relative: String, file: Bool = false) {
            let path = walk + "/" + relative
            if file {
                try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: path, contents: Data(repeating: 1, count: relative.hasSuffix(".gbc") ? 15_000 : 200 << 10))
            } else { try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
        }
        make("rom/deep/inside/Zelda.V64", file: true); make("ref-nested/a/b/ref/x.txt", file: true); make("pkg/node_modules/lib/references/r.js", file: true)
        make("plain/a.bin", file: true); make("plain/.git/refs/heads/main", file: true); make("single/game.iso", file: true)
        make("unity/Library/cache/a.gbc", file: true); make("unity/Library/cache/b.gbc", file: true)
        check(gameDataInside(walk + "/rom") == .found("1 game ROM (.v64)") && gameDataInside(walk + "/ref-nested") == .found("a ref folder")
              && gameDataInside(walk + "/single/game.iso") == .found("1 disc image (.iso)") && gameDataInside(walk + "/single") == .found("1 disc image (.iso)"),
              "the check before copying finds ROMs, disc images and ref folders at any depth, in any letter case")
        check(gameDataInside(walk + "/pkg") == .none && gameDataInside(walk + "/plain") == .none && gameDataInside(walk + "/missing") == .none && gameDataInside(walk + "/unity") == .none,
              "package folders, .git's refs, ambiguous files and tiny files with ROM endings don't block a command")
        check(!holdsGameFiles(withTypes(item("/Users/x/GitHub/daggerpad/Library", .workspace, gib), [(".gbc", 30_000)]))
              && holdsGameFiles(withTypes(item("/Users/x/GitHub/a/work", .workspace, gib), [(".cue", 2_000), (".bin", 600 << 20)]))
              && !holdsGameFiles(withTypes(item("/Users/x/GitHub/a/build", .workspace, gib), [(".cue", 2_000), (".bin", 70_000)]))
              && !holdsGameFiles(withTypes(item("/Users/x/GitHub/a/build", .workspace, gib), [(".cue", 2_000)])),
              "a folder of tiny .gbc files isn't game data; a .cue sheet is with disc-size tracks, and isn't on its own or beside a build's small .bin files")
        check(gameDataInside(walk + "/plain", limit: 1) == .unchecked, "a folder too big to look through in time is reported as unchecked, so it's left out")
        make("locked/inner/a.txt", file: true)
        chmod(walk + "/locked/inner", 0)
        let lockedCheck = gameDataInside(walk + "/locked"), lockedRoot = gameDataInside(walk + "/locked/inner")
        chmod(walk + "/locked/inner", 0o755)
        check(lockedCheck == .unreadable && lockedRoot == .unreadable && LeftOut.unreadable.rawValue == "Holds a folder that can't be read", "an item with a folder that can't be read is left out, and says why")
        // A second look: only folders are flagged as possibly holding game files, and 32 KiB ROMs count.
        make("mixed/run/a.txt", file: true); make("mixed/notes.txt", file: true)
        var besideGames = item(walk + "/mixed", .workspace, 3 * gib); besideGames.latestModifiedAt = sixtyDaysAgo
        besideGames = withTypes(besideGames, [(".iso", 2 * gib)], children: [ChildSummary(name: "run", directory: true, identity: "a", bytes: 600 << 20, modifiedAt: sixtyDaysAgo),
                                                                ChildSummary(name: "notes.txt", directory: false, identity: "b", bytes: 300 << 20, modifiedAt: sixtyDaysAgo)])
        let mixedOffered = suggestions([besideGames], advice: { advice(for: $0, policy: LocationPolicy(), devices: [:]) }, gone: [], quiet: 7 * 86400, minimum: 100 << 20)
        let runWhy = mixedOffered.first { (x: Suggestion) in x.name == "run" }?.why ?? ""
        let notesWhy = mixedOffered.first { (x: Suggestion) in x.name == "notes.txt" }?.why ?? "missing"
        check(runWhy.hasPrefix("May hold game files") && !notesWhy.hasPrefix("May hold game files") && notesWhy != "missing",
              "beside game files, a folder is flagged as possibly holding them and a plain file isn't")
        check(countsAsGameFile(".gb", averageBytes: 32 << 10) && !countsAsGameFile(".gb", averageBytes: 20_000), "a 32 KiB Game Boy ROM counts; smaller files with ROM endings don't")
        // A fourth look. Folders tools fill use ref-style names for their own things; game files in them still count.
        make("proj/node_modules/pkg/references/r.js", file: true); make("cxx/arm64/_deps/freetype-src/docs/reference/index.html", file: true)
        make("dotnet/obj/Release/net8.0/ref/App.dll", file: true); make("bundled/libs/freetype/docs/reference/index.html", file: true)
        make("cmake/CMakeFiles/game.dir/Users/x/proj/ref/a.o", file: true); make("skill/.claude/skills/pdf/references/forms.md", file: true)
        check(gameDataInside(walk + "/proj/node_modules") == .none && gameDataInside(walk + "/proj/node_modules/pkg") == .none && gameDataInside(walk + "/cxx") == .none
              && gameDataInside(walk + "/dotnet") == .none && gameDataInside(walk + "/dotnet/obj") == .none && gameDataInside(walk + "/bundled") == .none
              && gameDataInside(walk + "/cmake") == .none && gameDataInside(walk + "/skill") == .none,
              "a ticked node_modules, fetched dependencies, .NET's obj/ref, CMakeFiles, a library's docs/reference and a skill's references aren't a project's ref folder")
        make("emu/tests/roms/Zelda.z64", file: true); make("emu2/vendor/ref/keep.dat", file: true); make("emu3/docs/artifacts/ref/keep.dat", file: true)
        make("dotnet8/packs/Microsoft.NETCore.App.Ref/8.0.31/ref/net8.0/System.dll", file: true); make("dotnet8/sdk/8.0.425/ref/a.dll", file: true)
        check(gameDataInside(walk + "/dotnet8") == .none && gameDataInside(walk + "/dotnet8/sdk/8.0.425/ref") == .none,
              ".NET's ref folders, each in a folder named for a version number, aren't a project's ref folder")
        check(gameDataInside(walk + "/emu") == .found("1 game ROM (.z64)") && gameDataInside(walk + "/emu2") == .none && gameDataInside(walk + "/emu3") == .found("a ref folder"),
              "a ROM inside a tests folder still counts, and so does a ref folder under docs that isn't the reference manual")
        // A .cue sheet is the disc only with its tracks beside it; then the tracks are game files too.
        make("flac/test/cuesheets/a.cue", file: true); make("flac/test/cuesheets/b.cue", file: true); make("flac/build/CMakeDetermineCompilerABI_C.bin", file: true)
        make("ps1/disc/Game.cue", file: true); make("ps1/disc/Game (Track 1).bin", file: true); make("fw/firmware.bin", file: true)
        check(gameDataInside(walk + "/flac") == .none && gameDataInside(walk + "/ps1") == .found("1 disc image (.cue)")
              && gameDataInside(walk + "/ps1/disc/Game (Track 1).bin") == .found("1 disc image (.cue)") && gameDataInside(walk + "/ps1/disc/Game.cue") == .found("1 disc image (.cue)")
              && gameDataInside(walk + "/fw/firmware.bin") == .none && gameDataInside(walk + "/flac/test/cuesheets/a.cue") == .none,
              "a .cue sheet counts with a track beside it, the track counts too, and test sheets with no disc don't block a build folder")
        var discFolder = item(walk + "/ps1/disc", .workspace, 2 * gib); discFolder.latestModifiedAt = sixtyDaysAgo
        discFolder = withTypes(discFolder, [(".cue", 2_000), (".bin", 2 * gib)], children: [ChildSummary(name: "Game (Track 1).bin", directory: false, identity: "t", bytes: gib, modifiedAt: sixtyDaysAgo),
                                                                                         ChildSummary(name: "notes.txt", directory: false, identity: "n", bytes: 300 << 20, modifiedAt: sixtyDaysAgo)])
        let discOffered = suggestions([discFolder], advice: { advice(for: $0, policy: LocationPolicy(), devices: [:]) }, gone: [], quiet: 7 * 86400, minimum: 100 << 20)
        check(discOffered.map(\.name) == ["notes.txt"], "beside a .cue sheet, a disc's track is never offered on its own")
        // 0.30: game files that can be had again hold nothing back: copies of ones kept in a project's ref folder in ~/GitHub,
        // and build output of a project whose ref folder stays. A project's own ref folder, and any other game file, still do.
        // In the temporary folder: a fixture under ~/Documents/Codex would itself sit in a place projects live.
        let keptHome = (realpath(NSTemporaryDirectory(), nil).map { path -> String in defer { free(path) }; return String(cString: path) } ?? "/private/tmp") + "/cc-kept-" + UUID().uuidString
        func put(_ relative: String, _ byte: UInt8, size: Int = 64 << 10) {
            let path = keptHome + "/" + relative
            try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: path, contents: Data(repeating: byte, count: size))
        }
        put("GitHub/proj/ref/Game.z64", 7); put("GitHub/proj/build/macos/Game.z64", 9)
        put(".codex/private/keptBackups/app1/GameData/Game.z64", 7); put(".codex/private/keptBackups/app1/notes.txt", 1)
        put(".codex/private/keptBackups/app2/Other.z64", 8)
        put(".codex/worktrees/proj-x/build/Game.z64", 9); put(".codex/worktrees/proj-x/ref/Game.z64", 8)
        put("GitHub/loose/build/Game.z64", 9)
        FileManager.default.createFile(atPath: keptHome + "/.codex/worktrees/proj-x/.git", contents: Data("gitdir: \(keptHome)/GitHub/proj/.git/worktrees/proj-x\n".utf8))
        let kept = KeptGameFiles(home: keptHome); kept.refresh()
        let keptBackups = keptHome + "/.codex/private/keptBackups", backupLook = lookForGames(keptBackups, kept: kept)
        check(backupLook.check == .found("1 game ROM (.z64)") && backupLook.release.copies == 1 && backupLook.release.uncovered == [keptBackups + "/app2/Other.z64"]
              && !backupLook.release.holds(keptBackups + "/app1") && backupLook.release.holds(keptBackups + "/app2"),
              "in a backup, a game file identical to one in a project's ref folder holds nothing back; a different file of the same size still does")
        check(gameDataInside(keptBackups + "/app1", kept: kept) == .none && gameDataInside(keptBackups + "/app1") == .found("a GameData folder"),
              "an app's GameData folder in a backup is judged by its game files once ref folders are known")
        let projBuild = lookForGames(keptHome + "/GitHub/proj/build", kept: kept)
        check(projBuild.check == .none && projBuild.release.built == 1 && gameDataInside(keptHome + "/.codex/worktrees/proj-x/build", kept: kept) == .none,
              "build output of a project whose ref folder stays can go, in the project and in its Codex worktrees")
        check(gameDataInside(keptHome + "/.codex/worktrees/proj-x", kept: kept) == .found("a ref folder") && gameDataInside(keptHome + "/GitHub/proj", kept: kept) == .found("a ref folder")
              && gameDataInside(keptHome + "/GitHub/proj/ref/Game.z64", kept: kept) != .none,
              "a project's own ref folder, and a whole project or worktree holding one with anything of its own, are never moved")
        check(gameDataInside(keptHome + "/GitHub/loose/build", kept: kept) == .found("1 game ROM (.z64)"), "build output of a project with no ref folder still holds its game files back")
        var backupFolder = item(keptBackups, .backup, 2 * gib); backupFolder.latestModifiedAt = sixtyDaysAgo
        backupFolder = withTypes(backupFolder, [(".z64", 1 << 20)], children: [ChildSummary(name: "app1", directory: true, identity: "1", bytes: gib, modifiedAt: sixtyDaysAgo),
                                                                              ChildSummary(name: "app2", directory: true, identity: "2", bytes: gib, modifiedAt: sixtyDaysAgo)])
        let beforeLook = suggestions([backupFolder], advice: { advice(for: $0, policy: LocationPolicy(), devices: [:]) }, gone: [], quiet: 7 * 86400, minimum: 100 << 20)
        let afterLook = suggestions([backupFolder], advice: { advice(for: $0, policy: LocationPolicy(), devices: [:]) }, gone: [], quiet: 7 * 86400, minimum: 100 << 20, gameCopies: [keptBackups: backupLook.release])
        let namesBefore = beforeLook.map { (s: Suggestion) in s.name }.sorted(), namesAfter = afterLook.map { (s: Suggestion) in s.name }
        let flaggedBefore = beforeLook.allSatisfy { (s: Suggestion) in s.why.hasPrefix("May hold game files") }
        check(namesBefore == ["app1", "app2"] && flaggedBefore && namesAfter == ["app1"] && afterLook[0].backup && afterLook[0].why.hasPrefix("Looks like a backup"),
              "once a backup is looked through, an item holding only copies is offered as a backup you tick yourself, and one holding the only copy isn't listed")
        let buildFolder = withTypes(item(keptHome + "/GitHub/proj/build", .workspace, gib), [(".z64", 1 << 20)])
        check(advice(for: buildFolder, policy: LocationPolicy(), devices: [:]).short == "Holds game files" && advice(for: buildFolder, policy: LocationPolicy(), devices: [:], games: projBuild.release).short != "Holds game files"
              && gameCopyNote(projBuild.release).contains("1 is build output made from its project's ref folder"),
              "a build folder whose game files were made from a ref folder that stays is answered as build output, and its card says why")
        check(projectName(of: keptHome + "/.codex/worktrees/proj-x/build/macos", home: keptHome) == "proj" && projectName(of: keptHome + "/GitHub/loose/build", home: keptHome) == "loose"
              && projectName(of: keptBackups + "/app1", home: keptHome) == nil,
              "By project puts a Codex worktree with the repository it came from")
        put(".codex/visualizations/2026/11/29/task1/work/a.bin", 1); put(".codex/visualizations/2026/11/29/task2/index.html", 1)
        put(".codex/release-work/run1/a.txt", 1); put(".codex/memories/m1/a.txt", 1)
        check(codexTaskFolders(home: keptHome) == [keptHome + "/.codex/release-work/run1", keptHome + "/.codex/visualizations/2026/11/29/task1"]
              && codexScratchArea(keptHome + "/.codex/visualizations/2026/11/29/task1") == "visualizations" && codexScratchArea(keptHome + "/.codex/visualizations/2026/11") == nil
              && codexScratchArea(keptHome + "/.codex/release-work/run1") == "release-work" && codexScratchArea(keptHome + "/.codex/memories/m1") == nil,
              "what Codex tasks left in ~/.codex is found, and Codex's own folders and plain visualization folders aren't")
        let appCache = Classifier.profile(path: "/fixture/Library/Caches/Counterpart", home: "/fixture", readMetadata: false)
        check(appCache.category == .packageCache && appCache.name == "Counterpart cache"
              && Classifier.profile(path: "/fixture/Library/Caches/com.apple.Safari", home: "/fixture", readMetadata: false).category != .packageCache
              && Classifier.profile(path: "/fixture/Library/Caches/pip", home: "/fixture", readMetadata: false).name == "pip download cache"
              && Classifier.profile(path: "/fixture/.rustup/toolchains/stable-aarch64-apple-darwin", home: "/fixture", readMetadata: false).category == .packageCache
              && Classifier.profile(path: "/fixture/Library/Application Support/Context Cleaner Development/Builds/ABC", home: "/fixture", readMetadata: false).category == .buildOutput
              && !Coverage.entries.contains { ["Movies", "Music", "Pictures"].contains($0.relativePath) },
              "app caches, Rust toolchains and Context Cleaner's own builds are rebuildable; Apple's caches and your media aren't covered")
        // A scan lumps kinds past the first 63 together, but never a game file's.
        try? FileManager.default.createDirectory(atPath: walk + "/many/src", withIntermediateDirectories: true)
        for index in 0..<400 { FileManager.default.createFile(atPath: walk + "/many/src/file\(index).ext\(index)", contents: Data([1])) }
        make("many/src/zz-last/Mario.Z64", file: true)
        let manyKinds = TreeMeasure.measure(Classifier.profile(path: walk + "/many", home: "/fixture", readMetadata: false), preferences: Preferences(), cancellation: Cancellation(), activity: [], activityAvailable: false)
        let manyTypes: [FileTypeSummary] = manyKinds.contents?.fileTypes ?? []
        let lumped = manyTypes.contains { (t: FileTypeSummary) in t.kind == "Other extensions" }, romSeen = manyTypes.contains { (t: FileTypeSummary) in t.kind == ".z64" && t.files == 1 }
        check(lumped && romSeen && gameFiles(manyKinds)?.hasPrefix("1 game ROM (.z64)") == true, "a ROM in a folder with more than 63 kinds of file is still seen by the scan")
        check(!holdsGameFiles(withTypes(item("/Users/x/Library/Developer/Xcode/DerivedData/Game-abc", .buildOutput, gib), [(".iso", gib)])),
              "Xcode's DerivedData isn't flagged at the scan, since the check before copying doesn't look through it either")
        // A finished PadMint player check is a copy PadMint made, ref folder and all: it's Rebuildable, so the check before copying doesn't hold it back.
        let temporaryFolder = item("/private/var/folders/x/T", .temporary, 30 * gib)
        var ownPlayerCheck = withTypes(item("/private/var/folders/x/T/padmint-player-check.Own05", .temporary, 21 * gib), [(".iso", 2 * gib)])
        ownPlayerCheck.latestModifiedAt = now.addingTimeInterval(-2 * 3600)
        check(!looksThroughForGameFiles("/private/var/folders/x/T/padmint-player-check.Ab12Cd", folder: temporaryFolder)
              && !looksThroughForGameFiles(ownPlayerCheck.profile.path, folder: ownPlayerCheck)
              && !holdsGameFiles(ownPlayerCheck)
              && suggestions([ownPlayerCheck], advice: checkAdvice, gone: [], quiet: 3600, now: now).map(\.name) == ["padmint-player-check.Own05"]
              && looksThroughForGameFiles("/private/var/folders/x/T/roms-backup", folder: temporaryFolder)
              && looksThroughForGameFiles("/Users/x/GitHub/a/padmint-player-check.Ab12Cd", folder: item("/Users/x/GitHub/a", .workspace, gib))
              && !looksThroughForGameFiles("/Users/x/.npm/_cacache", folder: cacheWithIso) && looksThroughForGameFiles("/Users/x/anything", folder: nil),
              "the check before copying looks through everything except what a tool owns and makes again: caches, and a finished PadMint player check in the temporary folder")
        // 0.31: in a project, a test build's ref folder is PadMint's download; the project's own still isn't, even around one.
        check(!isOriginals("/Users/x/GitHub/a/private/padmint-player-check.Ab12Cd/source/ref/upstream") && isOriginals("/Users/x/GitHub/a/ref/padmint-player-check.Ab12Cd"),
              "a ref folder inside a PadMint test build isn't yours; a project's own is")
        // Folders macOS keeps private need Full Disk Access; the scan result says that instead of "couldn't be read".
        var privateItem = item("/fixture/private-cache", .installCache, nil, .inaccessible); privateItem.diagnostic = "Operation not permitted"
        var privateTwo = privateItem; privateTwo.profile.path = "/fixture/private-cache-2"
        check(scanOutcome(record("private", [cache, privateItem]), grew: 0) == "Scanned 1 folder · 1 needs Full Disk Access"
              && record("private", [cache, privateItem]).resultSummary == "1 folder scanned · 1 needs Full Disk Access"
              && scanOutcome(record("private", [cache, privateItem, privateTwo]), grew: 0) == "Scanned 1 folder · 2 need Full Disk Access"
              && scanOutcome(record("private", [privateItem]), grew: 0) == "1 needs Full Disk Access",
              "folders macOS keeps private are reported as needing Full Disk Access, not as unreadable")
        // Updates: versions, GitHub's answer, checksums and the swap script.
        check(parseVersion("v0.28.0") == [0, 28, 0] && parseVersion("0.28") == [0, 28, 0] && parseVersion("windows-v0.1.3") == nil && parseVersion("v1.x") == nil,
              "release tags read as versions; a Windows tag doesn't")
        check(isNewer([0, 28, 0], than: [0, 27, 9]) && !isNewer([0, 27, 0], than: [0, 27, 0]) && !isNewer([0, 26, 9], than: [0, 27, 0]) && isNewer([1, 0, 0], than: [0, 99, 99]),
              "newer is compared number by number")
        func releaseObject(_ tag: String, draft: Bool = false, assets: [String]) -> [String: Any] {
            ["tag_name": tag, "draft": draft, "prerelease": false, "html_url": "https://github.com/c/r/releases/tag/" + tag,
             "assets": assets.map { ["name": $0, "browser_download_url": "https://github.com/c/r/releases/download/" + tag + "/" + $0] }]
        }
        func releaseJSON(_ tag: String, draft: Bool = false, assets: [String]) -> Data {
            try! JSONSerialization.data(withJSONObject: releaseObject(tag, draft: draft, assets: assets))
        }
        let release = parseRelease(releaseJSON("v0.28.0", assets: ["Context-Cleaner-0.28.0.dmg", "SHA256SUMS.txt", "Context-Cleaner-demo.mp4"]))
        check(release?.versionText == "0.28.0" && release?.dmg.lastPathComponent == "Context-Cleaner-0.28.0.dmg" && release?.sums.lastPathComponent == "SHA256SUMS.txt",
              "the latest release gives its version, its DMG and its checksum list")
        check(parseRelease(releaseJSON("v0.28.0", draft: true, assets: ["Context-Cleaner-0.28.0.dmg"])) == nil && parseRelease(releaseJSON("v0.28.0", assets: ["Other.dmg"])) == nil
              && parseRelease(releaseJSON("windows-v0.1.3", assets: ["Context-Cleaner-0.1.3-windows.zip"])) == nil && parseRelease(Data("{}".utf8)) == nil,
              "drafts, releases without the Mac DMG, Windows releases and nonsense are never offered")
        // GitHub's "latest" can be a Windows release, so the list is read and the newest Mac release picked from it.
        let listed = try! JSONSerialization.data(withJSONObject: [releaseObject("windows-v0.1.5", assets: ["Context-Cleaner-0.1.5-windows.zip", "SHA256SUMS.txt"]),
                                                                  releaseObject("v0.29.0", assets: ["Context-Cleaner-0.29.0.dmg"]),
                                                                  releaseObject("v0.27.0", assets: ["Context-Cleaner-0.27.0.dmg", "SHA256SUMS.txt"]),
                                                                  releaseObject("v0.28.0", assets: ["Context-Cleaner-0.28.0.dmg", "SHA256SUMS.txt"])])
        check(parseRelease(listed)?.versionText == "0.28.0" && parseRelease(releaseJSON("v0.28.0", assets: ["Context-Cleaner-0.28.0.dmg"])) == nil,
              "from a list of releases the newest Mac release with a checksum list is picked; one without a checksum list is never offered")
        let sha = String(repeating: "a", count: 64)
        check(checksum(in: "\(sha)  Context-Cleaner-0.28.0.dmg\n", for: "Context-Cleaner-0.28.0.dmg") == sha && checksum(in: "\(sha) *Context-Cleaner-0.28.0.dmg", for: "Context-Cleaner-0.28.0.dmg") == sha
              && checksum(in: "abc  Context-Cleaner-0.28.0.dmg", for: "Context-Cleaner-0.28.0.dmg") == nil && checksum(in: "\(sha)  other.dmg", for: "Context-Cleaner-0.28.0.dmg") == nil
              && checksum(in: String(repeating: "/", count: 64) + "  Context-Cleaner-0.28.0.dmg", for: "Context-Cleaner-0.28.0.dmg") == nil,
              "a checksum is read only for the file named, and only a full SHA-256")
        let script = updateScript(pid: 99999, staged: "/tmp/it's new/Context Cleaner.app", target: "/Applications/Context Cleaner.app", build: "70", relaunch: true)
        check(shellEcho("/bin/sh", "sh -n -c " + shellQuoted(script) + " && echo ok").hasPrefix("ok") && script.contains("new='/tmp/it'\\''s new/Context Cleaner.app'"),
              "the swap script is valid shell, with paths quoted so an apostrophe can't break it")
        // The swap replaces only the app that was running. Here another build sits at its place, so nothing changes.
        func fakeApp(_ path: String, build: String) {
            try? FileManager.default.createDirectory(atPath: path + "/Contents", withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: path + "/Contents/Info.plist", contents: Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>CFBundleVersion</key><string>\(build)</string></dict></plist>".utf8))
        }
        let swapRoot = walk + "/swap it's here"
        fakeApp(swapRoot + "/Context Cleaner.app", build: "72"); fakeApp(swapRoot + "/staged/Context Cleaner.app", build: "71")
        _ = shellEcho("/bin/sh", updateScript(pid: 99999, staged: swapRoot + "/staged/Context Cleaner.app", target: swapRoot + "/Context Cleaner.app", build: "70", relaunch: false))
        let afterSwap = (try? FileManager.default.contentsOfDirectory(atPath: swapRoot))?.sorted() ?? []
        check(afterSwap == ["Context Cleaner.app", "staged"] && (try? String(contentsOfFile: swapRoot + "/Context Cleaner.app/Contents/Info.plist", encoding: .utf8))?.contains("<string>72</string>") == true,
              "the swap leaves a different build at the app's place alone, and leaves nothing beside it")
        print("SUCCESS: \(count) overview checks; only a temporary fixture is written.")
    }
}
