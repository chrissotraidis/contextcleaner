import Foundation
import CryptoKit

/// One disk-capacity reading: a timestamp and two numbers. Reads no folders.
struct CapacityReading: Codable, Equatable { var date: Date; var total: Int64; var free: Int64 }
struct VolumeSnapshot {
    let date: Date
    let total: Int64
    let free: Int64
    var used: Int64 { max(0, total - free) }
    static func read() -> VolumeSnapshot? {
#if DEMO
        if let disk = ProcessInfo.processInfo.environment["CC_DEMO_DISK"]?.split(separator: ",").compactMap({ Int64($0) }), disk.count == 2 {
            return VolumeSnapshot(date: Date(), total: disk[0], free: disk[1])
        }
#endif
        guard let a = try? FileManager.default.attributesOfFileSystem(forPath: homeDirectory),
              let total = (a[.systemSize] as? NSNumber)?.int64Value,
              let free = (a[.systemFreeSize] as? NSNumber)?.int64Value, total > 0 else { return nil }
        return VolumeSnapshot(date: Date(), total: total, free: min(max(0, free), total))
    }
}
struct StorageGroup: Identifiable {
    let category: FolderCategory
    let bytes: Int64
    let count: Int
    var id: String { category.rawValue }
}
// Keep parents and descendants out of the same sum. These are saved observations,
// not a live whole-volume accounting and not a promise of reclaimable space.
func overviewGroups(_ measurements: [FolderMeasurement], preferences: Preferences) -> [StorageGroup] {
    var accepted: Set<String> = [], totals: [FolderCategory: (Int64, Int)] = [:]
    for item in measurements.sorted(by: { $0.profile.path.utf8.count == $1.profile.path.utf8.count ? $0.profile.path < $1.profile.path : $0.profile.path.utf8.count < $1.profile.path.utf8.count }) {
        let path = normalized(item.profile.path)
        guard item.state == .measured, let bytes = item.allocatedBytes, !preferences.excluded(item.profile.path),
              !hasAncestor(in: accepted, path) else { continue }
        accepted.insert(path)
        let old = totals[item.profile.category] ?? (0, 0)
        totals[item.profile.category] = (old.0 + bytes, old.1 + 1)
    }
    return totals.map { StorageGroup(category: $0.key, bytes: $0.value.0, count: $0.value.1) }.sorted { $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes }
}

/// A point on the "Space used" chart. Scan records and hourly capacity readings both contribute.
struct UsageReading: Identifiable, Equatable {
    let id: String
    let date: Date
    let used: Int64
    let total: Int64
    let isCurrent: Bool
    var free: Int64 { max(0, total - used) }
}
/// Combines scan-time free space, hourly capacity readings and the live reading.
/// Nothing is interpolated; one reading per timestamp, preferring the live one.
func usageReadings(records: [ScanRecord], capacity: [CapacityReading], current: VolumeSnapshot?) -> [UsageReading] {
    let fallbackTotal = current?.total ?? capacity.last?.total
    var points: [UsageReading] = []
    for (index, reading) in capacity.enumerated() where reading.total > 0 {
        points.append(UsageReading(id: "capacity-\(index)", date: reading.date, used: reading.total - min(max(0, reading.free), reading.total), total: reading.total, isCurrent: false))
    }
    if let fallbackTotal {
        for record in records {
            guard let free = record.freeBytes, free >= 0 else { continue }
            let total = capacity.last(where: { $0.date <= record.finishedAt })?.total ?? fallbackTotal
            points.append(UsageReading(id: "scan-" + record.id, date: record.finishedAt, used: total - min(free, total), total: total, isCurrent: false))
        }
    }
    if let current { points.append(UsageReading(id: "current", date: current.date, used: current.used, total: current.total, isCurrent: true)) }
    var unique: [UsageReading] = []
    for point in points.sorted(by: { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }) {
        if let last = unique.last, abs(point.date.timeIntervalSince(last.date)) < 1 {
            if point.isCurrent { unique[unique.count - 1] = point }
            continue
        }
        unique.append(point)
    }
    return unique
}
/// Chart ranges. Windows are calendar-aligned so redraws never move the axis.
enum UsageRange: String, CaseIterable, Identifiable {
    case day = "24 hours", week = "7 days", month = "30 days"
    var id: String { rawValue }
    var bucket: Calendar.Component { self == .day ? .hour : .day }
    var bucketName: String { self == .day ? "hour" : "day" }
    /// Longest interval between readings that still draws a connected line. Longer gaps stay gaps.
    var gapLimit: TimeInterval {
        switch self {
        case .day: return 3 * 3600
        case .week: return 30 * 3600
        case .month: return 3 * 86400
        }
    }
    var phrase: String {
        switch self {
        case .day: return "in the last 24 hours"
        case .week: return "in the last 7 days"
        case .month: return "in the last 30 days"
        }
    }
    func window(endingAt latest: Date, calendar: Calendar = .current) -> ClosedRange<Date> {
        if self == .day {
            let end = calendar.dateInterval(of: .hour, for: latest)?.end ?? latest
            return end.addingTimeInterval(-86400)...end
        }
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: latest))!
        return calendar.date(byAdding: .day, value: self == .week ? -7 : -30, to: end)!...end
    }
}
struct UsagePoint: Identifiable {
    let reading: UsageReading
    let segment: Int
    var id: String { reading.id }
}
/// Readings inside the window. A new segment starts after any gap longer than the limit.
func usageSeries(_ readings: [UsageReading], in window: ClosedRange<Date>, gapLimit: TimeInterval) -> [UsagePoint] {
    var points: [UsagePoint] = [], segment = 0, previous: Date?
    for reading in readings where window.contains(reading.date) {
        if let previous, reading.date.timeIntervalSince(previous) > gapLimit { segment += 1 }
        points.append(UsagePoint(reading: reading, segment: segment)); previous = reading.date
    }
    return points
}
struct UsageChange {
    let from: UsageReading
    let to: UsageReading
    var delta: Int64 { to.used - from.used }
}
/// A change in space used, said the way the charts draw it: "+12.4 GiB used", "5 GiB freed".
func usedChangeText(_ delta: Int64) -> String {
    delta > 0 ? "+" + byteLabel(delta) + " used" : delta < 0 ? byteLabel(-delta) + " freed" : "No change"
}
/// Change in used space between the first and last readings inside a span.
func usageChange(_ readings: [UsageReading], from: Date, to: Date) -> UsageChange? {
    let inside = readings.filter { $0.date >= from && $0.date <= to }
    guard let first = inside.first, let last = inside.last, first.date < last.date else { return nil }
    return UsageChange(from: first, to: last)
}
struct UsageBucket: Identifiable {
    let start: Date
    let end: Date
    let delta: Int64?
    var id: Date { start }
}
/// Change per hour or day. Each bucket compares its last reading with the last reading before it began
/// (if that is no older than one bucket), otherwise with its own first reading. Empty buckets have no value.
func usageBuckets(_ readings: [UsageReading], window: ClosedRange<Date>, component: Calendar.Component, calendar: Calendar = .current) -> [UsageBucket] {
    var buckets: [UsageBucket] = [], start = window.lowerBound
    while start < window.upperBound, buckets.count < 800 {
        guard let end = calendar.date(byAdding: component, value: 1, to: start), end > start else { break }
        let inside = readings.filter { $0.date >= start && $0.date < end }
        var delta: Int64?
        if let last = inside.last {
            if let before = readings.last(where: { $0.date < start }), start.timeIntervalSince(before.date) <= end.timeIntervalSince(start) {
                delta = last.used - before.used
            } else if let first = inside.first, first.date < last.date {
                delta = last.used - first.used
            }
        }
        buckets.append(UsageBucket(start: start, end: end, delta: delta)); start = end
    }
    return buckets
}
/// Vertical axis in GiB. Always reaches capacity; starts low enough that recent change is visible.
func usageAxis(_ readings: [UsageReading]) -> ClosedRange<Double> {
    let gib = 1_073_741_824.0
    guard let total = readings.map(\.total).max(), total > 0, let minUsed = readings.map(\.used).min() else { return 0...1 }
    let capacity = Double(total) / gib, low = Double(minUsed) / gib
    // Room below the lowest reading equal to the room above it, so a week's change fills the chart.
    let lower = max(0, low - max(capacity - low, capacity * 0.03))
    let step = niceStep((capacity - lower) / 4)
    return max(0, floor(lower / step) * step)...capacity
}
func niceStep(_ raw: Double) -> Double {
    guard raw > 0, raw.isFinite else { return 1 }
    let power = pow(10, floor(log10(raw))), m = raw / power
    return (m <= 1 ? 1 : m <= 2 ? 2 : m <= 5 ? 5 : 10) * power
}
struct FolderGrowth: Identifiable {
    let path: String
    let name: String
    let category: FolderCategory
    let delta: Int64
    var id: String { path }
}
/// Scanned folders that grew inside a span. The baseline is the first comparable measurement in the span,
/// or one taken up to a day before it. Nested folders are counted once, under their outermost parent.
func folderGrowth(history: [String: [HistoryPoint]], profile: (String) -> FolderProfile?, from: Date, to: Date, limit: Int = 5) -> [FolderGrowth] {
    var found: [FolderGrowth] = []
    for (path, points) in history {
        let measured = points.filter { $0.state == .measured && $0.bytes != nil }
        guard let end = measured.last(where: { $0.date > from && $0.date <= to }) else { continue }
        let base = measured.last(where: { $0.date <= from && from.timeIntervalSince($0.date) <= 86400 })
            ?? measured.first(where: { $0.date >= from && $0.date < end.date })
        guard let base, base.scopeID == end.scopeID, let a = base.bytes, let b = end.bytes, b > a, let p = profile(path) else { continue }
        found.append(FolderGrowth(path: path, name: p.displayName, category: p.category, delta: b - a))
    }
    var accepted: [FolderGrowth] = []
    for item in found.sorted(by: { $0.path.utf8.count == $1.path.utf8.count ? $0.path < $1.path : $0.path.utf8.count < $1.path.utf8.count }) where !accepted.contains(where: { containsPath($0.path, item.path) }) {
        accepted.append(item)
    }
    return Array(accepted.sorted { $0.delta == $1.delta ? $0.path < $1.path : $0.delta > $1.delta }.prefix(limit))
}
/// The latest comparable run of measured sizes, for a sparkline. A scope change or failure starts a new run.
func sparklineValues(_ points: [HistoryPoint], limit: Int = 12) -> [Double] {
    var run: [HistoryPoint] = []
    for point in points where point.state != .cancelled {
        guard point.state == .measured, point.bytes != nil else { run = []; continue }
        if let last = run.last, last.scopeID != point.scopeID { run = [] }
        run.append(point)
    }
    return run.suffix(limit).map { Double($0.bytes!) }
}
/// "1 needs Full Disk Access", "47 need Full Disk Access": folders macOS keeps private, counted apart from read errors.
func needAccessText(_ count: Int) -> String { "\(count) \(count == 1 ? "needs" : "need") Full Disk Access" }
/// One-line result shown after a scan finishes.
func scanOutcome(_ record: ScanRecord, grew: Int) -> String {
    let measured = record.measurements.filter { $0.state == .measured }.count
    // Folders macOS keeps private aren't broken: they need Full Disk Access, and say so.
    let blocked = record.measurements.filter(\.privacyBlocked).count
    let issues = record.measurements.filter { [.inaccessible, .limited, .failed].contains($0.state) }.count - blocked
    let gone = record.measurements.filter { $0.state == .missing }.count
    let target = record.requestedCount ?? record.measurements.count
    if !record.complete && record.wasStopped { return "Stopped after \(measured) of \(target) \(target == 1 ? "folder" : "folders")" }
    if measured == 0 && issues > 0 { return issues == 1 ? "1 folder couldn't be read" : "\(issues) folders couldn't be read" }
    if measured == 0 && blocked > 0 { return needAccessText(blocked) }
    if measured == 0 && gone > 0 { return gone == 1 ? "That folder is gone now" : "\(gone) folders are gone now" }
    var parts = [measured == 1 ? "Scanned 1 folder" : "Scanned \(measured) folders"]
    if grew > 0 { parts.append("\(grew) grew") }
    if issues > 0 { parts.append("\(issues) couldn't be read") }
    if blocked > 0 { parts.append(needAccessText(blocked)) }
    if gone > 0 { parts.append("\(gone) no longer on disk") }
    return parts.joined(separator: " · ")
}
extension ScanRecord {
    var folderSummary: String {
        if measurements.count == 1 { return measurements[0].profile.displayName }
        if scope.hasPrefix("Priority") { return "Scheduled folder check" }
        if scope == "Watched locations" { return "Watchlist scan" }
        if scope == "Immediate children" { return "Subfolder scan" }
        if scope == "Simulator apps and data" { return "Test device scan" }
        if legacySource != nil || scope.hasPrefix("Imported") { return "Imported folder scan" }
        return "Folder scan"
    }
    var resultSummary: String {
        let measured = measurements.filter { $0.state == .measured }.count
        // Folders you deleted aren't problems; they're reported plainly and never in red.
        let blocked = measurements.filter(\.privacyBlocked).count
        let issues = measurements.filter { [.inaccessible, .limited, .failed].contains($0.state) }.count - blocked
        let gone = measurements.filter { $0.state == .missing }.count
        let target = requestedCount ?? measurements.count
        if !complete && wasStopped { return "Stopped · \(measured) of \(target) \(target == 1 ? "folder" : "folders") scanned" }
        if measured == 0 && issues > 0 { return issues == 1 ? "1 folder couldn't be read" : "\(issues) folders couldn't be read" }
        if measured == 0 && blocked > 0 { return needAccessText(blocked) }
        var parts = [measured == 1 ? "1 folder scanned" : "\(measured) folders scanned"]
        if issues > 0 { parts.append("\(issues) couldn't be read") }
        if blocked > 0 { parts.append(needAccessText(blocked)) }
        if gone > 0 { parts.append("\(gone) no longer on disk") }
        return parts.joined(separator: " · ")
    }
    /// True when the user stopped the scan, as opposed to folders that couldn't be read.
    var wasStopped: Bool {
        measurements.contains { $0.state == .cancelled } || measurements.count < (requestedCount ?? measurements.count)
    }
}


// MARK: - Can I remove it?

/// A plain answer for every folder. The app never acts on it; it tells you what you can do yourself.
enum Verdict: Int, Comparable, CaseIterable, Identifiable {
    /// Ranked by what removing costs: nothing, a rebuild, possibly your only copy, or the app itself.
    case safe = 0, rebuild = 1, check = 2, keep = 3
    var id: Int { rawValue }
    static func < (a: Verdict, b: Verdict) -> Bool { a.rawValue < b.rawValue }
    var title: String {
        switch self {
        case .safe: return "Safe to remove"
        case .rebuild: return "Rebuildable"
        case .check: return "Review first"
        case .keep: return "Not for the Trash"
        }
    }
}
/// The command that removes one simulator, only for a real device ID.
func simDeleteCommand(_ udid: String) -> String? {
    udid.range(of: "^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$", options: .regularExpression) != nil ? "xcrun simctl delete " + udid : nil
}
/// The command that empties one simulator and keeps it: every app and its data go, as on a new device. Xcode erases
/// only a device that's shut down.
func simEraseCommand(_ udid: String) -> String? { simDeleteCommand(udid) == nil ? nil : "xcrun simctl erase " + udid }
/// The command that uninstalls one app from one simulator, with its data. Xcode does it only while the device runs.
func simUninstallCommand(_ udid: String, bundle: String) -> String? {
    guard simDeleteCommand(udid) != nil, bundle.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]*$", options: .regularExpression) != nil else { return nil }
    return "xcrun simctl uninstall " + udid + " " + bundle
}
/// One app across every test device: its whole size and the devices holding it, biggest first.
struct SimAppTotal: Identifiable, Equatable { var id: String { bundle }; let bundle: String; let name: String; let bytes: Int64; let devices: [String] }
func simAppTotals(_ apps: [String: [SimApp]], deviceNames: [String: String]) -> [SimAppTotal] {
    var totals: [String: (name: String, bytes: Int64, devices: [String])] = [:]
    for (udid, list) in apps {
        for app in list {
            var t = totals[app.bundle] ?? (app.name, 0, [])
            // The app's own name, without the identifier a device's list may have added to tell two apart.
            let plain = app.name.hasSuffix(" · " + app.bundle) ? String(app.name.dropLast(app.bundle.count + 3)) : app.name
            if plain != app.bundle { t.name = plain }
            t.bytes += app.bytes; t.devices.append(deviceNames[udid] ?? udid)
            totals[app.bundle] = t
        }
    }
    let named = withDistinctNames(totals.map { SimApp(bundle: $0.key, name: $0.value.name) })
    let names = Dictionary(uniqueKeysWithValues: named.map { ($0.bundle, $0.name) })
    return totals.map { SimAppTotal(bundle: $0.key, name: names[$0.key] ?? $0.value.name, bytes: $0.value.bytes, devices: $0.value.devices.sorted()) }
        .sorted { $0.bytes == $1.bytes ? $0.name < $1.name : $0.bytes > $1.bytes }
}
/// A simulator as Xcode reports it (`xcrun simctl list devices -j`). Read-only.
struct SimDevice: Equatable {
    let udid: String
    let name: String
    let runtime: String
    let lastUsed: Date?
    let available: Bool
    let dataBytes: Int64?
}
func parseSimDevices(_ data: Data) -> [String: SimDevice] {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let groups = root["devices"] as? [String: [[String: Any]]] else { return [:] }
    let iso = ISO8601DateFormatter()
    var out: [String: SimDevice] = [:]
    for (runtime, devices) in groups {
        let pretty = runtime.replacingOccurrences(of: "com.apple.CoreSimulator.SimRuntime.", with: "").replacingOccurrences(of: "-", with: " ")
        for device in devices {
            guard let udid = device["udid"] as? String else { continue }
            out[udid] = SimDevice(udid: udid, name: device["name"] as? String ?? udid, runtime: prettyRuntime(pretty),
                                  lastUsed: (device["lastUsedAt"] as? String).flatMap { iso.date(from: $0) },
                                  available: device["isAvailable"] as? Bool ?? true, dataBytes: (device["dataPathSize"] as? NSNumber)?.int64Value)
        }
    }
    return out
}
/// "iOS 26 5" → "iOS 26.5"
private func prettyRuntime(_ value: String) -> String {
    let parts = value.split(separator: " ").map(String.init)
    guard let first = parts.first else { return value }
    return parts.count > 1 ? first + " " + parts.dropFirst().joined(separator: ".") : first
}
/// Short, human age: "today", "yesterday", "3 days ago", "5 weeks ago", "4 months ago", "4 years ago".
func ageText(_ date: Date?, now: Date = Date()) -> String {
    guard let date else { return "unknown" }
    let seconds = max(0, now.timeIntervalSince(date))
    let days = Int(seconds / 86400)
    // Hours matter when folders fill in a day: "20 hours ago" is quiet, "today" hides it.
    if days == 0 { let hours = Int(seconds / 3600); return hours == 0 ? "in the last hour" : hours == 1 ? "an hour ago" : "\(hours) hours ago" }
    if days == 1 { return "yesterday" }
    if days < 14 { return "\(days) days ago" }
    if days < 60 { return "\(days / 7) weeks ago" }
    if days < 730 { return "\(days / 30) months ago" }
    return "\(days / 365) years ago"
}
struct Advice: Equatable {
    let verdict: Verdict
    /// Why, in one sentence.
    var reason: String
    /// How to remove it yourself, safely.
    let howTo: String
    /// Optional Terminal command the user may run themselves.
    let command: String?
    /// Best evidence of last use: Xcode's last-used date for simulators, otherwise the newest file change seen by a scan.
    let lastUsed: Date?
    /// Plain sentences behind the answer, for example what git says about the project.
    var evidence: [String] = []
    /// A few words for the list: "Used today", "Open in Parallels Desktop", "12 GiB unused inside".
    var short: String = ""
    /// Items inside a folder you're still using that haven't changed in 30+ days. You may remove these yourself.
    var staleItems: [StaleItem] = []
    var staleBytes: Int64 { staleItems.reduce(0) { $0 + $1.bytes } }
    /// How long the stale items have gone unchanged: 7 days for project output, 30 for caches.
    var staleDays = 30
    /// For a Review first folder with a clear reason it may go, such as "Not in git, only on this Mac": Free up space lists
    /// it under this label once it has sat untouched, or lists the untouched items inside it while it's still in use.
    var quietLabel: String?
}
struct StaleItem: Equatable, Identifiable {
    var id: String { path }
    let path: String
    let name: String
    let bytes: Int64
    let modifiedAt: Date?
}
/// A Terminal command that moves items to the Trash, for the user to run themselves. One line, any number of items.
/// Each item is moved on its own and reported on its own line: moved, already gone, or not moved with the reason; the last lines count them.
/// It uses macOS's own trash tool (macOS 15 and later), which is instant, never shows a dialog and keeps Put Back.
/// If that tool refuses an item, such as a read-only folder, Finder moves it instead, with five minutes to answer;
/// macOS may ask for your password first, so the command says so before it asks. An item counts as moved only once its
/// path is gone: Finder can answer without error when you cancel its password prompt.
/// Finder handles one item at a time, so it's the fallback: one stalled request makes it refuse every item after it.
/// Paths are only quoted for the shell; Finder gets each as an argument. It runs in a subshell, so it leaves nothing set
/// in your Terminal. Context Cleaner never runs it.
///
/// With a list file, the paths are read from that file (NUL-separated) instead, so a command for hundreds of items
/// is still one short line to paste. The file is read on its own descriptor, so nothing in the loop can consume it.
///
/// Repositories in prune had worktrees in the list: once they're moved, git is told they're gone (git worktree prune
/// only forgets worktrees whose folders no longer exist), so their branches can be checked out again.
///
/// With expires, the command first checks the clock and moves nothing once that time has passed, so a command pasted
/// later from clipboard history can't act on folders that weren't rechecked. A link is never moved: Finder would move
/// what it points to.
///
/// Simulators are removed the way Xcode removes them, with xcrun simctl delete and the device's ID, after the folders.
/// They count as moved, but go straight away: simctl doesn't use the Trash.
func trashCommand(_ paths: [String], list: String? = nil, prune: [String] = [], expires: Date? = nil, simulators: [String] = []) -> String {
    let quoted = shellQuoted
    let simulators = simulators.filter { simDeleteCommand($0) != nil }
    let count = paths.count + simulators.count
    let total = count == 1 ? "1 item" : "\(count) items"
    let finder = "osascript -e 'on run a' -e 'with timeout of 300 seconds' -e 'tell application \"Finder\" to delete (POSIX file (item 1 of a) as alias)' -e 'end timeout' -e 'end run' \"$p\" 2>&1 >/dev/null"
    let gone = "[ ! -e \"$p\" ] && [ ! -L \"$p\" ]"
    let listed = paths.count == 1 ? "1 item" : "\(paths.count) items"
    let loop = list.map { "echo \"Moving \(listed) listed in \" " + quoted($0) + "; while IFS= read -r -d '' p <&3; do " }
        ?? "for p in " + paths.map(quoted).joined(separator: " ") + "; do "
    let end = list.map { "done 3< " + quoted($0) + "; " } ?? "done; "
    let forget = prune.isEmpty ? "" : "for r in " + prune.map(quoted).joined(separator: " ") + "; do [ -d \"$r/.git\" ] && [ ! -L \"$r\" ] && git -c core.fsmonitor=false -c core.hooksPath=/dev/null -C \"$r\" worktree prune 2>/dev/null; done; "
    let devices = simulators.isEmpty ? "" : "for u in " + simulators.joined(separator: " ") + "; do "
        + "if xcrun simctl delete \"$u\" 2>/dev/null; then m=$((m+1)); echo \"Removed test device: $u\"; "
        + "else f=$((f+1)); echo \"NOT removed: test device $u (Xcode refused; remove it in Window › Devices and Simulators)\"; fi; done; "
    let clock = expires.map { "[ \"$(date +%s)\" -le \(Int($0.timeIntervalSince1970)) ] || { echo \"This command is over an hour old, so nothing was moved. Copy a fresh one in Context Cleaner.\"; exit 1; }; " } ?? ""
    let folders = paths.isEmpty ? "" : loop
        + "if " + gone + "; then g=$((g+1)); echo \"Already gone: $p\"; "
        + "elif [ -L \"$p\" ]; then f=$((f+1)); echo \"NOT moved: $p (a link; left alone)\"; "
        + "elif [ -x /usr/bin/trash ] && /usr/bin/trash \"$p\" 2>/dev/null && " + gone + "; then m=$((m+1)); echo \"Moved: $p\"; "
        + "else echo \"Asking Finder to move $p (macOS may ask for your password)\"; "
        + "e=$(" + finder + "); "
        + "if " + gone + "; then m=$((m+1)); echo \"Moved: $p\"; "
        + "else f=$((f+1)); echo \"NOT moved: $p (${e:-still in place})\"; fi; fi; " + end + forget
    return "( " + clock + "m=0; g=0; f=0; " + folders + devices
        + "echo \"" + (simulators.isEmpty ? "Moved $m of \(total) to the Trash." : "Moved or removed $m of \(total).") + "\"; "
        + "[ $g -gt 0 ] && echo \"$g already gone.\"; [ $f -gt 0 ] && echo \"$f not moved; the lines above say why.\"; "
        + (paths.isEmpty ? "true )" : "echo \"Empty the Trash to get the space back.\" )")
}
/// Quotes text for a POSIX shell. Inside single quotes nothing is special; a single quote is written as '\\''.
func shellQuoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
/// Shells that read the Trash command as written. Others, such as fish, get it wrapped for zsh.
let posixShells: Set<String> = ["bash", "zsh", "sh", "ksh", "dash"]
func readsPOSIX(_ shell: String?) -> Bool { shell.map { posixShells.contains(URL(fileURLWithPath: $0).lastPathComponent) } ?? true }
/// The command as your shell needs it: as written for bash and zsh, run by zsh for any other shell.
func forShell(_ command: String, shell: String?) -> String { readsPOSIX(shell) ? command : "/bin/zsh -c " + shellQuoted(command) }
/// Your login shell, from the user database.
func loginShell() -> String? { getpwuid(getuid()).flatMap { $0.pointee.pw_shell }.map { String(cString: $0) } }
/// Whether a path may appear in a Trash command at all, whatever its answer. It must be a plain absolute path with no
/// control or invisible characters, which could garble the terminal or hide what the command shows, and lie inside your
/// home folder or your temporary folder. Never your home folder's own top-level folders, a folder directly in ~/Library,
/// your keychains, iCloud Drive, SSH or GPG keys, or the Trash.
func pathFitsCommand(_ path: String, home: String, temporary: [String] = Coverage.temporaryRoots()) -> Bool {
    guard isCleanAbsolutePath(path), !path.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) || [.format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) }) else { return false }
    if temporary.contains(where: { path.hasPrefix($0 + "/") }) { return true }
    guard path.hasPrefix(home + "/") else { return false }
    let parts = path.dropFirst(home.count + 1).split(separator: "/").map(String.init)
    guard parts.count >= 2, !(parts.count == 2 && parts[0] == "Library") else { return false }
    let never = [["Library", "Keychains"], ["Library", "Mobile Documents"], ["Library", "CloudStorage"], [".ssh"], [".gnupg"], [".Trash"]]
    return !never.contains { parts.starts(with: $0) }
}
/// Commands longer than this read their paths from a list file, so pasting stays instant.
let trashInlineLimit = 4000
/// The paths as a list file's contents: each followed by a NUL, which no path can contain.
func trashListData(_ paths: [String]) -> Data { Data(paths.map { $0 + "\u{0}" }.joined().utf8) }
/// What a Trash command should move for these folders: each folder, plus an Android emulator's .ini file
/// next to its .avd folder, so Android Studio isn't left with a device that points nowhere.
func trashTargets(_ paths: [String], exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [String] {
    var out: [String] = []
    for path in paths {
        out.append(path)
        if path.hasSuffix(".avd") {
            let ini = String(path.dropLast(4)) + ".ini"
            if exists(ini), !paths.contains(ini) { out.append(ini) }
        }
    }
    return out
}
/// Names that suggest something you can't get back: backups, saves, recovery copies, private or signing material.
/// Such folders are never called rebuildable, never counted as old builds, and Select All leaves them unticked.
func looksIrreplaceable(_ name: String) -> Bool {
    let n = name.lowercased()
    // Xcode build folders keep the feature's name ("DerivedData-save-flow", "derived-recovery-ui"); they're build output.
    if n.hasPrefix("deriveddata") || n.hasPrefix("derived-") || n.hasPrefix("derived_") || n.hasSuffix("-derived") { return false }
    return ["backup", "back-up", "recovery", "save", "private", "signing", "keychain", "secret", "credential", "provisioning"].contains { n.contains($0) }
}
/// A folder named for its date (ipad-backups-20261114) and the newest folder beside it with the same name and a later
/// date (ipad-backups-20261119). Names that are only a date, such as Codex's day folders, never count.
func newerDatedSibling(_ name: String, siblings: [String]) -> (name: String, date: Date)? {
    func dated(_ name: String) -> (stem: String, date: Date)? {
        guard let range = name.range(of: #"20\d\d-?\d\d-?\d\d"#, options: .regularExpression) else { return nil }
        let digits = name[range].filter(\.isNumber)
        var parts = DateComponents()
        parts.year = Int(digits.prefix(4)); parts.month = Int(digits.dropFirst(4).prefix(2)); parts.day = Int(digits.suffix(2))
        let stem = name.replacingCharacters(in: range, with: "#")
        guard stem.contains(where: \.isLetter), parts.isValidDate(in: Calendar(identifier: .gregorian)),
              let date = Calendar(identifier: .gregorian).date(from: parts) else { return nil }
        return (stem, date)
    }
    guard let own = dated(name) else { return nil }
    return siblings.compactMap { sibling in dated(sibling).flatMap { $0.stem == own.stem && $0.date > own.date ? (sibling, $0.date) : nil } }
        .max { $0.date < $1.date }
}
/// Folder names projects use for files you supply to build them: original game data, disc files, assets you own.
/// Git doesn't keep them and no tool downloads them again, so they're never offered for the Trash.
let originalsNames: Set<String> = ["ref", "refs", "reference", "references", "original", "originals", "roms", "isos", "gamedata", "game-data"]
/// Where projects live: ~/GitHub, ~/Developer, Codex worktrees and Codex task folders.
private let originalsRoots = Coverage.projectRoots.map { "/" + $0 + "/" } + ["/.codex/worktrees/", "/Documents/Codex/"]
/// A project's ref folder (or references, original…), or anything inside one. The project folder itself isn't one,
/// even if it's named ref; git's own refs inside .git aren't either.
func isOriginals(_ path: String) -> Bool {
    guard !path.contains("/.git/"), !path.hasSuffix("/.git") else { return false }
    return originalsRoots.contains { root in
        guard let range = path.range(of: root) else { return false }
        // Inside a PadMint test build, ref is what PadMint downloaded into its copy of the source, not what you supplied.
        return path[range.upperBound...].split(separator: "/").dropFirst().prefix { !isPlayerCheck(String($0)) }.contains { originalsNames.contains($0.lowercased()) }
    }
}
/// A folder in a project that has a ref folder (or references, original…) directly inside it. Read from disk.
func containsOriginals(_ path: String, home: String = NSHomeDirectory()) -> Bool {
    guard originalsRoots.contains(where: { path.contains($0) }) else { return false }
    return originalsNames.contains { name in
        // A link to a ref folder holds nothing itself, and a worktree's copy of its checkout's ref folder isn't the only one.
        var st = stat()
        return lstat(path + "/" + name, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR && !keptInCheckout(path + "/" + name, home: home, thorough: false)
    }
}
/// A name that says it's build output: Xcode's DerivedData under a task's own name, or a build folder. Rebuilt by building.
func looksLikeBuildOutput(_ name: String) -> Bool {
    let n = name.lowercased()
    return rebuildableName(name) || n.hasPrefix("deriveddata") || n.hasPrefix("derived-") || n.hasPrefix("derived_") || n.hasSuffix("-derived") || n.hasSuffix("-deriveddata")
}
/// The folder PadMint's scripts/player-check.sh makes for each run: padmint-player-check.XXXXXX.
func isPlayerCheck(_ name: String) -> Bool { name.hasPrefix("padmint-player-check.") }
/// The player-check folders in a folder, each scanned on its own. Together they can hold millions of files, more than one
/// scan of the temporary folder reads; it then shows no size and nothing inside. A release's private folder keeps them a
/// few levels down (release-1.0/verification/padmint-player-check.…), so depth says how far to look. Links, .git and
/// packages aren't followed, nor is a check itself, and the look stops after limit folders.
func playerCheckFolders(in root: String, depth: Int = 1, limit: Int = 20_000) -> [String] {
    var found: [String] = [], level = [root], read = 0
    for _ in 0..<depth {
        var next: [String] = []
        for folder in level {
            read += 1
            guard read <= limit, let cursor = try? BulkCursor(folder, top: nil) else { continue }
            while let entry = try? cursor.next() {
                guard entry.isDirectory, !entry.isLink, !entry.isMountPoint else { continue }
                if isPlayerCheck(entry.name) { found.append(folder + "/" + entry.name) }
                else if entry.name != ".git", !packageFolderNames.contains(entry.name.lowercased()) { next.append(folder + "/" + entry.name) }
            }
        }
        level = next
    }
    return found.sorted()
}
/// The PadMint player check a path is, or sits in.
func playerCheckHolding(_ path: String) -> String? {
    let parts = path.components(separatedBy: "/")
    return parts.firstIndex(where: isPlayerCheck).map { parts[...$0].joined(separator: "/") }
}
/// What only this player check holds, in a few words: edits or commits in its copy of the game's source or in a git copy
/// inside that, or items PadMint doesn't make. Nil when there's nothing: running the check again makes all of it again.
/// Read-only git.
func onlyInPlayerCheck(_ path: String) -> String? {
    let made: Set<String> = ["padmint", "source", "out", "catalog-check", ".DS_Store"]
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return "It couldn't be read" }
    if let extra = names.filter({ !made.contains($0) }).sorted().first { return "Holds \(extra), which PadMint doesn't make" }
    guard names.contains("source") else { return nil }
    let source = path + "/source", copies = gitCopies(in: source)
    // Without its own .git, git would answer for the project around it.
    guard copies.first == source else { return "Its source isn't a git copy" }
    var edits = 0
    for copy in copies {
        guard let status = gitOutput(copy, ["status", "--porcelain", "-z", "--no-renames", "--untracked-files=normal"], timeout: 20),
              let log = gitOutput(copy, ["log", "-g", "--format=%gs"]), let stash = gitOutput(copy, ["stash", "list"]) else { return "Git didn't answer about its source" }
        // Cloning and checking out leave a line each in git's own log; anything else was made here.
        if !stash.isEmpty || log.split(separator: "\n").contains(where: { !$0.hasPrefix("clone:") && !$0.hasPrefix("checkout:") }) { return "Commits or stashes were made in its source" }
        edits += changedItems(status).filter { item in
            // A deleted file or a link holds nothing here.
            var st = stat(); return lstat(copy + "/" + item, &st) == 0 && (st.st_mode & S_IFMT) != S_IFLNK
        }.count
    }
    return edits == 0 ? nil : "\(edits) \(edits == 1 ? "file was" : "files were") changed or added in its source"
}
/// The paths in git status --porcelain -z. gitOutput trims its output, so the first entry may miss its leading space.
func changedItems(_ status: String) -> [String] {
    status.split(separator: "\u{0}").enumerated().map { index, entry in
        let c = Array(entry.prefix(3))
        return String(entry.dropFirst(index == 0 && c.count == 3 && c[1] == " " && c[2] != " " ? 2 : 3))
    }
}
/// A git copy and the ones inside it, a few folders down: what a build downloaded beside its source.
func gitCopies(in root: String, depth: Int = 4, limit: Int = 5_000) -> [String] {
    var found: [String] = [], level = [root], read = 0
    for _ in 0...depth {
        var next: [String] = []
        for folder in level {
            read += 1
            guard read <= limit, let cursor = try? BulkCursor(folder, top: nil) else { continue }
            while let entry = try? cursor.next() {
                // A linked .git belongs to a copy that's somewhere else.
                if entry.name == ".git" { if !entry.isLink { found.append(folder) } }
                else if entry.isDirectory, !entry.isLink, !entry.isMountPoint, entry.name != "node_modules" { next.append(folder + "/" + entry.name) }
            }
        }
        level = next
    }
    return found
}
/// A player check in the temporary folder, which asks to be deleted. One kept in a project's private folder is still
/// looked through for game files, since someone may have put their own there.
func isTemporaryPlayerCheck(_ path: String, _ category: FolderCategory) -> Bool {
    category == .temporary && isPlayerCheck((path as NSString).lastPathComponent) && path.hasPrefix("/private/") && !originalsRoots.contains { path.contains($0) }
}
/// Whether the check before copying looks through an item for game files and ref-style folders. It leaves alone what
/// a tool owns and makes again: download and install caches, debug files, Xcode's DerivedData, and a finished PadMint
/// player check in the temporary folder, which is a copy of a game and its source that PadMint made, ref folder and
/// all. folder is the scanned folder the item is, or the one it sits in.
func looksThroughForGameFiles(_ path: String, folder: FolderMeasurement?) -> Bool {
    guard let folder else { return true }
    if [.packageCache, .installCache, .debugSymbols].contains(folder.profile.category) || folder.profile.path.contains("/DerivedData") { return false }
    return !isTemporaryPlayerCheck(path, folder.profile.category)
}
/// Disc images and cartridge ROMs, and the data files of games that ship them (Diablo's .mpq, Doom's .wad, Duke's .grp):
/// what you supply to build a port, and can't download again. Ambiguous kinds such as .bin, .zip or .pak aren't here.
let gameFileKinds: Set<String> = [".iso", ".rvz", ".wbfs", ".gcm", ".gcz", ".ciso", ".cso", ".chd", ".cue", ".xci", ".nsp", ".wux", ".wud",
                                  ".z64", ".n64", ".v64", ".sfc", ".smc", ".gba", ".nds", ".3ds", ".cia", ".nes", ".gb", ".gbc", ".gen", ".sms",
                                  ".pce", ".32x", ".ws", ".wsc", ".ngp", ".pbp", ".mpq", ".wad", ".grp"]
let discImageKinds: Set<String> = [".iso", ".rvz", ".wbfs", ".gcm", ".gcz", ".ciso", ".cso", ".chd", ".cue", ".wux", ".wud"]
/// A disc's data sits in track files beside its .cue sheet. On their own these endings are ambiguous (firmware, disk
/// images of every sort); beside a .cue they're the disc.
let discTrackKinds: Set<String> = [".bin", ".img"]
/// The smallest real cartridge ROM is 32 KiB; smaller files with these endings are something else (a Unity project's
/// 15 KB .gbc files). Not higher: a scan counts identical copies once, which can halve a folder's average. A .cue sheet
/// is small text by nature: it counts whatever its size, together with the tracks beside it, and not on its own (audio
/// libraries ship test sheets with no disc).
let gameFileMinimum: Int64 = 32 << 10
func countsAsGameFile(_ kind: String, averageBytes: Int64) -> Bool { gameFileKinds.contains(kind) && kind != ".cue" && averageBytes >= gameFileMinimum }
/// A file's ending, lowercased, with its dot: ".iso". Nil for a name with none, or one that only starts with a dot.
func fileKind(_ name: String) -> String? {
    guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
    return name[dot...].lowercased()
}
/// Game files a scan saw in a folder, as a phrase: "4 disc images (.iso), 4.07 GiB". Nil when there are none.
func gameFiles(_ m: FolderMeasurement) -> String? {
    let types = (m.contents?.fileTypes ?? []).filter { $0.files > 0 }
    // A scan keeps totals for each kind, not which files sit together, so a .cue counts when the folder also has
    // tracks of a disc's size: 1 MiB or more on average, which a build's small .bin files never reach.
    let tracks = types.contains { discTrackKinds.contains($0.kind) && $0.bytes / Int64($0.files) >= 1 << 20 }
    let found = types.filter { $0.kind == ".cue" ? tracks : countsAsGameFile($0.kind, averageBytes: $0.bytes / Int64($0.files)) }
    guard !found.isEmpty else { return nil }
    return gameFilesPhrase(found.map { ($0.kind, $0.files) }, bytes: found.reduce(Int64(0)) { $0 + $1.bytes })
}
/// "4 disc images (.iso)", "26 game ROMs (.z64)", "7 game files (.mpq, .iso)", with the size when it's known.
func gameFilesPhrase(_ kinds: [(kind: String, files: Int)], bytes: Int64?) -> String {
    let files = kinds.reduce(0) { $0 + $1.files }
    let names = kinds.sorted { $0.files == $1.files ? $0.kind < $1.kind : $0.files > $1.files }.map(\.kind)
    let what = names.allSatisfy(discImageKinds.contains) ? (files == 1 ? "disc image" : "disc images")
        : names.allSatisfy({ !discImageKinds.contains($0) && ![".mpq", ".wad", ".grp"].contains($0) }) ? (files == 1 ? "game ROM" : "game ROMs")
        : (files == 1 ? "game file" : "game files")
    return "\(files) \(what) (\(names.prefix(3).joined(separator: ", ")))" + (bytes.map { ", " + byteLabel($0) } ?? "")
}
/// Categories that hold their own app's data and are handled elsewhere; game files there aren't yours to protect here.
private let gameCheckSkips: Set<FolderCategory> = [.simulator, .appData, .history, .virtualMachine, .packageCache, .installCache, .debugSymbols]
/// A folder holding game files: never offered whole, and what's inside is offered only item by item. Xcode's
/// DerivedData and a finished PadMint player check in the temporary folder are output a tool owns and makes again,
/// like the caches: the check before copying doesn't look through them either.
func holdsGameFiles(_ m: FolderMeasurement) -> Bool {
    m.state == .measured && !gameCheckSkips.contains(m.profile.category) && !m.profile.path.contains("/DerivedData")
        && !isTemporaryPlayerCheck(m.profile.path, m.profile.category) && gameFiles(m) != nil
}
/// For a folder whose game files can all be had again: which they are, for its card.
func gameCopyNote(_ release: GameRelease) -> String {
    var parts: [String] = []
    if release.copies > 0 { parts.append("\(release.copies) \(release.copies == 1 ? "is a copy" : "are copies") of game files kept in a ref folder") }
    if release.built > 0 { parts.append("\(release.built) \(release.built == 1 ? "is" : "are") build output made from its project's ref folder, which stays") }
    return "Of the game files inside, " + parts.joined(separator: " and ") + ", so removing it loses no original."
}
/// Folders tools fill with other people's code: packages, fetched and vendored dependencies, build machinery, tests and
/// agent skills. They use ref-style names for their own things (.NET's obj/…/ref, CMakeFiles mirroring a ref path, a
/// test suite's reference output, a skill's references), so inside them a folder's name says nothing. Game files
/// inside them still count.
let packageFolderNames: Set<String> = ["node_modules", "site-packages", "_deps", "deps", "cmakefiles", "third_party", "third-party", "thirdparty", "3rdparty",
                                       "vendor", "external", "externals", "extern", "contrib", "test", "tests", "obj", "pods", "skills"]
/// A ref-style folder name that says nothing where it is: anything in a package folder; docs/reference, which is
/// the reference manual that ships with a library; and one in a folder named for a version number, such as .NET's
/// packs/Microsoft.NETCore.App.Ref/8.0.31/ref. A project keeps its own ref folder beside its source, never in one.
func refNameIsNoise(_ lower: String, inPackages: Bool, parent: String) -> Bool {
    inPackages || ((lower == "reference" || lower == "references") && ["docs", "doc"].contains(parent.lowercased()))
        || (parent.contains(".") && parent.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) })
}
/// What a check just before copying found inside a folder: nothing, game files or a ref-style folder, or that it was too
/// big to walk in time, or that a folder in it couldn't be read.
enum GameCheck: Equatable { case none, found(String), unchecked, unreadable }
/// What a look through a folder found that can't be made again, and how many game files it found that can.
struct GameRelease: Equatable {
    /// Game files and ref-style folders with no kept copy. Whatever holds one stays out of a Trash command.
    var uncovered: [String] = []
    /// Game files with a byte-for-byte copy in a project's ref folder, and game files in build output made from one.
    var copies = 0, built = 0
    /// False when the look stopped before the end, too big or unreadable: then nothing inside can be promised.
    var complete = true
    var released: Bool { complete && uncovered.isEmpty }
    /// Whether path, or something inside it, holds what can't be made again. Everything does when the look didn't finish.
    func holds(_ path: String) -> Bool { !complete || uncovered.contains { containsPath(path, $0) } }
}
/// Folder names that say a build made what's inside. What a build copied in from a ref folder, building copies again.
/// Narrower than rebuildableName: a folder called bin may be where someone keeps their own files.
func isBuildFolderName(_ name: String) -> Bool {
    let n = name.lowercased()
    return ["build", "generated", "intermediates", ".cxx", "out", "dist", "obj", ".build", "target", ".externalnativebuild"].contains(n)
        || ["build-", "build_", "cmake-build", "deriveddata"].contains { n.hasPrefix($0) } || n.hasSuffix("-build") || n.hasSuffix("_build")
}
/// Whether path sits in build output of the project folder it belongs to: some folder between them, or path itself, is named like one.
func inBuildOutput(_ path: String, of project: String) -> Bool {
    guard path.hasPrefix(project + "/") else { return false }
    return path.dropFirst(project.count + 1).split(separator: "/").contains { isBuildFolderName(String($0)) }
}
/// Walks a folder, as a scan does, looking for game files or a ref-style folder anywhere inside. Links, other disks and
/// .git aren't followed; in or inside a package folder (node_modules, _deps, docs…), ref-style names don't count.
/// A .cue sheet counts with a track (.bin, .img) beside it. A folder that can't be read says so: what's in it can't be promised.
/// With kept, game files that can be had again don't count: see lookForGames.
func gameDataInside(_ path: String, limit: Int = 3_000_000, seconds: TimeInterval = 25, kept: KeptGameFiles? = nil) -> GameCheck {
    lookForGames(path, limit: limit, seconds: seconds, kept: kept, thorough: true).check
}
/// The look gameDataInside makes, with what it found. Without kept, every game file and ref-style folder counts, and the
/// first ref-style folder ends the look. With kept, a game file doesn't count when it sits in build output of a project
/// whose ref folder stays (building makes it again), or when a ref folder in ~/GitHub or ~/Developer holds a byte-for-byte
/// copy of it, outside what is being moved. A project's own ref folder always counts, except inside build output, where
/// it's a build's copy. A ref-style folder anywhere else, such as an app's GameData in a backup, is judged by its game files.
/// A worktree's ref folder whose every file is in the checkout it came from is a copy too; thorough compares its bytes.
func lookForGames(_ path: String, limit: Int = 3_000_000, seconds: TimeInterval = 25, kept: KeptGameFiles? = nil, thorough: Bool = false) -> (check: GameCheck, release: GameRelease) {
    var st = stat()
    guard lstat(path, &st) == 0 else { return (.none, GameRelease()) }
    let name = (path as NSString).lastPathComponent
    // The project this belongs to and its ref folders that stay: one inside what's being moved doesn't count.
    let project = kept?.project(of: path)
    let refs = (project?.refs ?? []).filter { !containsPath(path, $0) }
    let builds = !refs.isEmpty
    struct Found { let path: String; let size: Int64; let kind: String; let inBuild: Bool }
    var files: [Found] = [], refFolders: [String] = []
    /// What was found, judged: what can be had again is counted, the rest is what holds the item back.
    func judge(stopped: GameCheck?) -> (check: GameCheck, release: GameRelease) {
        var release = GameRelease(complete: stopped == nil)
        var kinds: [String: Int] = [:]
        for file in files {
            if let kept {
                if file.inBuild && builds { release.built += 1; continue }
                if kept.isKeptCopy(file.path, size: file.size, outside: path) { release.copies += 1; continue }
            }
            release.uncovered.append(file.path)
            // A disc's tracks count with its .cue sheet, not on their own.
            if !discTrackKinds.contains(file.kind) { kinds[file.kind, default: 0] += 1 }
        }
        release.uncovered += refFolders
        guard !release.uncovered.isEmpty else { return (stopped ?? .none, release) }
        let phrase = refFolders.first.map { "a \(($0 as NSString).lastPathComponent) folder" }
            ?? gameFilesPhrase(kinds.isEmpty ? [(".cue", 1)] : kinds.map { ($0.key, $0.value) }, bytes: nil)
        return (.found(phrase), release)
    }
    let rootInBuild = project.map { path == $0.folder ? false : inBuildOutput(path, of: $0.folder) } ?? false
    guard (st.st_mode & S_IFMT) == S_IFDIR else {
        guard let kind = fileKind(name) else { return (.none, GameRelease()) }
        // A file ticked on its own: a .cue sheet or a track counts when the other is beside it.
        if kind == ".cue" || discTrackKinds.contains(kind) {
            let beside = ((try? FileManager.default.contentsOfDirectory(atPath: (path as NSString).deletingLastPathComponent)) ?? []).compactMap(fileKind)
            let paired = kind == ".cue" ? beside.contains(where: discTrackKinds.contains) : beside.contains(".cue")
            guard paired else { return (.none, GameRelease()) }
            files.append(Found(path: path, size: Int64(st.st_size), kind: ".cue", inBuild: rootInBuild))
            return judge(stopped: nil)
        }
        guard gameFileKinds.contains(kind) else { return (.none, GameRelease()) }
        files.append(Found(path: path, size: Int64(st.st_size), kind: kind, inBuild: rootInBuild))
        return judge(stopped: nil)
    }
    // The item itself may be a package folder, or sit in one: a ticked node_modules is all packages. Your home folder's
    // own name isn't part of that, whatever your account is called.
    let home = NSHomeDirectory()
    let rootInPackages = (path.hasPrefix(home + "/") ? path.dropFirst(home.count) : Substring(path)).split(separator: "/").contains { packageFolderNames.contains($0.lowercased()) }
    func leaf(_ path: String) -> String { (path as NSString).lastPathComponent }
    /// Whether a ref-style folder counts as one that can't be made again, rather than a build's copy or a folder judged by its files.
    func holdsBack(_ folder: String, inBuild: Bool) -> Bool { kept == nil || (!(inBuild && builds) && isOriginals(folder)) }
    if originalsNames.contains(name.lowercased()), !refNameIsNoise(name.lowercased(), inPackages: rootInPackages, parent: leaf((path as NSString).deletingLastPathComponent)),
       holdsBack(path, inBuild: rootInBuild) {
        refFolders.append(path)
        return (.found("a \(name) folder"), GameRelease(uncovered: refFolders))
    }
    guard let root = try? BulkCursor(path, top: nil) else { return (.unreadable, GameRelease(complete: false)) }
    struct Level { let cursor: BulkCursor; let path: String; let inPackages: Bool; let inBuild: Bool; var cues: [Found] = []; var tracks: [Found] = [] }
    var stack = [Level(cursor: root, path: path, inPackages: rootInPackages, inBuild: rootInBuild)], count = 0
    let started = ProcessInfo.processInfo.systemUptime
    // A folder is done: its .cue sheets count if a track sat beside them, and the tracks with them.
    func close(_ level: Level) { if !level.cues.isEmpty && !level.tracks.isEmpty { files += level.cues + level.tracks } }
    // Stopped before the end: what was found so far still counts; with nothing found, nothing can be promised.
    func stopped(_ why: GameCheck) -> (check: GameCheck, release: GameRelease) { stack.forEach(close); return judge(stopped: why) }
    while let level = stack.last {
        count += 1
        if count > limit || ProcessInfo.processInfo.systemUptime - started > seconds { return stopped(.unchecked) }
        let entry: BulkCursor.Entry?
        do { entry = try level.cursor.next() }
        catch let error as POSIXError where error.code == .ENOENT || error.code == .EDEADLK { close(stack.removeLast()); continue }   // removed meanwhile, or only in iCloud
        catch { return stopped(.unreadable) }
        guard let entry else { close(stack.removeLast()); continue }
        if entry.isLink || entry.isMountPoint || entry.device != st.st_dev { continue }
        let child = level.path + "/" + entry.name
        if entry.isDirectory {
            let lower = entry.name.lowercased()
            if lower == ".git" { continue }
            let inBuild = level.inBuild || (project != nil && isBuildFolderName(entry.name))
            if originalsNames.contains(lower), !refNameIsNoise(lower, inPackages: level.inPackages, parent: leaf(level.path)), holdsBack(child, inBuild: inBuild) {
                // Without kept, the first one settles it. With kept, the look goes on so every other item inside is judged too.
                guard let kept else { return (.found("a \(entry.name) folder"), GameRelease(uncovered: [child])) }
                if keptInCheckout(child, home: kept.home, thorough: thorough) { continue }
                refFolders.append(child); continue
            }
            do { stack.append(Level(cursor: try BulkCursor(child, top: nil), path: child, inPackages: level.inPackages || packageFolderNames.contains(lower), inBuild: inBuild)) }
            catch let error as POSIXError where error.code == .ENOENT || error.code == .EDEADLK { }
            catch { return stopped(.unreadable) }
        } else if let kind = fileKind(entry.name) {
            let size = max(entry.logical, entry.allocated)
            let found = Found(path: child, size: entry.logical, kind: kind, inBuild: level.inBuild)
            if kind == ".cue" { stack[stack.count - 1].cues.append(found) }
            else if discTrackKinds.contains(kind) { if size >= gameFileMinimum { stack[stack.count - 1].tracks.append(found) } }
            else if countsAsGameFile(kind, averageBytes: size) { files.append(found) }
        }
    }
    return judge(stopped: nil)
}
/// Game files in your projects' ref folders (~/GitHub/<project>/ref, ~/Developer/<project>/originals…): the originals
/// Context Cleaner never moves. A game file elsewhere with the same bytes is a copy, and removing a copy loses nothing.
/// Names and sizes are read up front; a file is read in full only when its size matches, and its SHA-256 is kept.
final class KeptGameFiles: @unchecked Sendable {
    static let shared = KeptGameFiles(home: NSHomeDirectory())
    let home: String
    private let lock = NSLock(), building = NSLock()
    private var bySize: [Int64: [String]] = [:]
    /// Each project's ref folders, by project folder.
    private var refs: [String: [String]] = [:]
    private var builtAt: Date?
    private var digests: [String: (size: Int64, modified: Int, digest: Data)] = [:]
    init(home: String) { self.home = home }
    /// Reads the ref folders again when the last read is older than maxAge. Names and sizes only.
    func refresh(maxAge: TimeInterval = 600) {
        building.lock(); defer { building.unlock() }
        lock.lock(); let fresh = builtAt.map { Date().timeIntervalSince($0) < maxAge } ?? false; lock.unlock()
        guard !fresh else { return }
        var sizes: [Int64: [String]] = [:], found: [String: [String]] = [:]
        func folders(_ parent: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: parent)) ?? []).filter { !$0.hasPrefix(".") }.map { parent + "/" + $0 }.filter { path in
                var st = stat(); return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
            }
        }
        for root in Coverage.projectRoots.map({ home + "/" + $0 }) {
            for project in folders(root) {
                let kept = folders(project).filter { originalsNames.contains(($0 as NSString).lastPathComponent.lowercased()) }
                guard !kept.isEmpty else { continue }
                found[project] = kept
                for folder in kept { for (path, size) in Self.gameFiles(in: folder) { sizes[size, default: []].append(path) } }
            }
        }
        lock.lock(); bySize = sizes; refs = found; builtAt = Date(); lock.unlock()
    }
    /// Every file in a folder that could be a game file, with its size: game kinds, .cue sheets and disc tracks. Links aren't followed.
    static func gameFiles(in folder: String) -> [(String, Int64)] {
        guard let walk = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: []) else { return [] }
        var found: [(String, Int64)] = []
        for case let url as URL in walk {
            guard let kind = fileKind(url.lastPathComponent), gameFileKinds.contains(kind) || discTrackKinds.contains(kind),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true, let size = values.fileSize else { continue }
            found.append((url.path, Int64(size)))
        }
        return found
    }
    /// The project a path belongs to and that project's ref folders: ~/GitHub/<project>, or a Codex worktree of one, whose
    /// .git file names the repository it came from. Nil outside a project.
    func project(of path: String) -> (folder: String, refs: [String])? {
        var folder: String?, checkout: String?
        for root in Coverage.projectRoots.map({ home + "/" + $0 + "/" }) where path.hasPrefix(root) {
            let name = path.dropFirst(root.count).prefix { $0 != "/" }
            if !name.isEmpty { folder = root + name; checkout = folder }
        }
        if folder == nil, let range = path.range(of: "/.codex/worktrees/") {
            let name = path[range.upperBound...].prefix { $0 != "/" }
            guard !name.isEmpty else { return nil }
            folder = String(path[..<range.upperBound]) + name
            checkout = worktreeRepository(folder!).flatMap(mainCheckout)
        }
        guard let folder else { return nil }
        lock.lock(); defer { lock.unlock() }
        return (folder, checkout.flatMap { refs[$0] } ?? [])
    }
    /// Whether a ref folder outside item holds a file with exactly the same bytes as this one.
    func isKeptCopy(_ path: String, size: Int64, outside item: String) -> Bool {
        lock.lock(); let candidates = (bySize[size] ?? []).filter { $0 != path && !containsPath(item, $0) }; lock.unlock()
        guard !candidates.isEmpty, let own = digest(path) else { return false }
        return candidates.contains { digest($0) == own }
    }
    /// A file's SHA-256, kept while its size and date stay the same. Nil for anything but a readable regular file.
    private func digest(_ path: String) -> Data? {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        let size = Int64(st.st_size), modified = Int(st.st_mtimespec.tv_sec)
        lock.lock(); let cached = digests[path]; lock.unlock()
        if let cached, cached.size == size, cached.modified == modified { return cached.digest }
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256(), read: Int64 = 0
        do {
            while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk); read += Int64(chunk.count) }
        } catch { return nil }
        guard read == size else { return nil }
        let value = Data(hasher.finalize())
        lock.lock(); digests[path] = (size, modified, value); lock.unlock()
        return value
    }
}
/// The checkout a worktree came from, read from its .git file ("gitdir: <checkout>/.git/worktrees/<name>"). A repository's own folder otherwise.
func mainCheckout(_ repository: String) -> String? {
    var st = stat()
    guard lstat(repository + "/.git", &st) == 0 else { return nil }
    guard (st.st_mode & S_IFMT) == S_IFREG else { return repository }
    guard let text = try? String(contentsOfFile: repository + "/.git", encoding: .utf8), text.hasPrefix("gitdir:"), let boundary = text.range(of: "/.git/worktrees/") else { return nil }
    return String(text[..<boundary.lowerBound]).replacingOccurrences(of: "gitdir:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
}
/// Folders macOS privacy protection kept a scan out of, grouped by the folder they sit in, biggest group first.
/// Every folder in a group has the same cause and the same fix, so Couldn't Scan explains a group once.
struct BlockedGroup: Equatable { let parent: String; let paths: [String] }
extension FolderMeasurement {
    /// Only "Operation not permitted" is macOS privacy protection, which Full Disk Access fixes. Anything else, such as a
    /// folder a task changed mid-scan, is a read error that scanning again usually clears.
    var privacyBlocked: Bool { state == .inaccessible && (diagnostic ?? "").contains("Operation not permitted") }
}
func blockedGroups(_ items: [FolderMeasurement]) -> [BlockedGroup] {
    let blocked = items.filter(\.privacyBlocked).map(\.profile.path)
    return Dictionary(grouping: blocked) { ($0 as NSString).deletingLastPathComponent }
        .map { BlockedGroup(parent: $0.key, paths: $0.value.sorted()) }
        .sorted { $0.paths.count != $1.paths.count ? $0.paths.count > $1.paths.count : $0.parent < $1.parent }
}
/// Folders that take no space on this Mac. Files kept only in iCloud (Desktop & Documents) take none here, and removing
/// them removes them from iCloud too, so they're Not for the Trash. A folder with no files at all is Safe to remove.
func freesNothing(_ m: FolderMeasurement) -> Advice? {
    guard m.state == .measured, let bytes = m.allocatedBytes, bytes < 1_048_576, m.processes.isEmpty,
          ![.simulator, .virtualMachine, .appData, .history].contains(m.profile.category), !isWorktreeFolder(m.profile.path) else { return nil }
    let synced = ["/Documents/", "/Desktop/"].contains { m.profile.path.contains($0) }
    // A folder whose contents are only in iCloud lists no files, but it isn't empty.
    let cloudOnly = (m.cloudOnlyFolders ?? 0) > 0
    if (m.fileCount > 0 || cloudOnly) && synced {
        let what = m.fileCount > 0 ? "Its \(m.fileCount) \(m.fileCount == 1 ? "file is" : "files are")" : "What's inside is"
        var a = Advice(verdict: .keep, reason: what + " kept in iCloud, not on this Mac, so it takes no space here. Moving it to the Trash would remove it from iCloud too.", howTo: "Nothing to do: it frees no space on this Mac.", command: nil, lastUsed: m.latestModifiedAt)
        a.short = "In iCloud only"
        return a
    }
    guard m.fileCount == 0, !cloudOnly, (m.contents?.omittedEntries ?? 0) == 0 else { return nil }
    var a = Advice(verdict: .safe, reason: "An empty folder. Removing it frees no space, but tidies the list.", howTo: "Move it to the Trash.", command: nil, lastUsed: m.latestModifiedAt)
    a.short = "Empty"
    return a
}
/// Why a folder was left out of a Trash command when it was rechecked.
/// Each reads after a count: "2 changed since the scan". Not allowed: a link, a protected place or a name with control
/// characters. Not checked: macOS didn't let Context Cleaner see which files apps have open, so nothing was copied.
enum LeftOut: String, Codable, Equatable { case changed = "Changed since the scan", open = "Open in an app", gone = "Already gone", unsafe = "Not one Context Cleaner moves", unchecked = "Not checked for open files", originals = "Holds files a project needs to build",
    gameFiles = "Holds game files or a ref folder", tooBigToCheck = "Too big to check for game files", unreadable = "Holds a folder that can't be read",
    linked = "Another project links to it", device = "Xcode deletes test devices for good" }
/// Re-reads folders just before a Trash command is copied. A folder is left out if it's gone, if an app has a file
/// open in it, or if it or anything inside it changed after the scan saw it. Metadata only.
func recheck(_ items: [(path: String, seen: Date?)], open: [ProcessEvidence]?, slack: TimeInterval = 60) -> (ready: [String], leftOut: [String: LeftOut]) {
    // Spotlight and Finder open files briefly while indexing or showing a folder; that isn't use.
    let passive: Set<String> = ["mds", "mds_stores", "mdworker", "mdworker_shared", "Finder", "QuickLookUIService", "fseventsd", "revisiond", "bird", "cloudd"]
    let holders = (open ?? []).filter { !passive.contains($0.command) }
    // Walk up from each open file once, rather than testing every file against every folder: tens of thousands of open files are normal.
    let targets = Set(items.map(\.path))
    var held: Set<String> = []
    for holder in holders {
        var path = holder.path
        while !path.isEmpty {
            if targets.contains(path) { held.insert(path) }
            guard let slash = path.lastIndex(of: "/"), slash > path.startIndex else { break }
            path = String(path[..<slash])
        }
    }
    // Folders are read in parallel; reading metadata from disk is what takes the time.
    let verdicts = parallelMap(items) { item -> LeftOut? in
        var st = stat()
        if lstat(item.path, &st) != 0 { return .gone }
        if (st.st_mode & S_IFMT) == S_IFLNK { return .unsafe }
        if held.contains(item.path) { return .open }
        // With no date from the scan there's nothing to compare, so it counts as changed.
        if item.seen.map({ newestChange(item.path, own: st) > $0.addingTimeInterval(slack) }) ?? true { return .changed }
        return nil
    }
    var ready: [String] = [], leftOut: [String: LeftOut] = [:]
    for (index, item) in items.enumerated() {
        if let reason = verdicts[index] { leftOut[item.path] = reason } else { ready.append(item.path) }
    }
    return (ready, leftOut)
}
/// The newest change anywhere inside a folder, read in batches like a scan: links, other disks, Finder's .DS_Store
/// files and any .git (as in a scan, a tool running git isn't use) don't count, and a folder's own date is
/// ignored when a .DS_Store written then explains it. Stops after limit
/// entries or the time allowance; the folders still open then count by their own dates, which move whenever an entry
/// is added or removed.
func newestChange(_ path: String, own: stat, limit: Int = 200_000, seconds: TimeInterval = 4) -> Date {
    let ownSeconds = Int(own.st_mtimespec.tv_sec)
    guard (own.st_mode & S_IFMT) == S_IFDIR else { return Date(timeIntervalSince1970: Double(ownSeconds)) }
    // Nil for a folder kept only in iCloud or just removed: nothing on this Mac can have changed inside it. Any other
    // folder that can't be opened throws, and counts as changed.
    func folder(_ p: String) throws -> BulkCursor? {
        do { return try BulkCursor(p, top: nil) }
        catch let error as POSIXError where error.code == .EDEADLK || error.code == .ENOENT { return nil }
    }
    let root: BulkCursor
    do { guard let opened = try folder(path) else { return Date(timeIntervalSince1970: Double(ownSeconds)) }; root = opened }
    catch { return .distantFuture }
    struct Level { let cursor: BulkCursor; let mtime: Int; var store: Int? = nil }
    var stack = [Level(cursor: root, mtime: ownSeconds)], newest = Int.min, count = 0
    let started = ProcessInfo.processInfo.systemUptime
    func close(_ level: Level) { if !(level.store.map { $0 >= level.mtime - 2 } ?? false) { newest = max(newest, level.mtime) } }
    while !stack.isEmpty {
        let entry: BulkCursor.Entry?
        do { entry = try stack[stack.count - 1].cursor.next() }
        // A folder kept only in iCloud can't have changed on this Mac; anything else unreadable counts as changed.
        catch let error as POSIXError where error.code == .EDEADLK { entry = nil }
        catch { return .distantFuture }
        guard let entry else { close(stack.removeLast()); continue }
        count += 1
        if count > limit || ProcessInfo.processInfo.systemUptime - started > seconds {
            for level in stack { newest = max(newest, level.mtime) }
            break
        }
        if entry.name == ".DS_Store" { stack[stack.count - 1].store = entry.modifiedSeconds; continue }
        if entry.name == ".git" { continue }
        if entry.isDirectory, !entry.isLink, !entry.isMountPoint, entry.device == own.st_dev, stack.count < 64 {
            let inner: BulkCursor?
            do { inner = try folder(stack[stack.count - 1].cursor.path + "/" + entry.name) } catch { return .distantFuture }
            if let inner { stack.append(Level(cursor: inner, mtime: entry.modifiedSeconds)); continue }
        }
        newest = max(newest, entry.modifiedSeconds)
    }
    return newest == Int.min ? .distantPast : Date(timeIntervalSince1970: Double(newest))
}
/// Readable names for processes that hold files open.
func friendlyApp(_ command: String) -> String {
    let c = command.lowercased()
    if c.hasPrefix("prl_") || c.contains("parallels") { return "Parallels Desktop" }
    if c.contains("docker") || c.hasPrefix("com.docke") || c == "vpnkit" || c.contains("virtualization") { return "Docker Desktop" }
    if c == "java" { return "Gradle or Android Studio" }
    if c.hasPrefix("xcode") || c == "xcbbuildservice" || c == "sourcekit-lsp" { return "Xcode" }
    if c.contains("simulator") || c == "launchd_sim" { return "Simulator" }
    if c.hasPrefix("lm studio") || c.hasPrefix("lmstudio") { return "LM Studio" }
    if c.hasPrefix("steam") { return "Steam" }
    return command
}
/// Items at the top level of a folder that haven't changed in 30+ days, biggest first. From the last scan's contents.
/// Backups and other irreplaceable-looking items are left out unless asked for: they aren't old builds.
func staleChildren(_ m: FolderMeasurement, now: Date, days: Double = 30, minimum: Int64 = 50 * 1_048_576, backups: Bool = false) -> [StaleItem] {
    guard let children = m.contents?.children else { return [] }
    return children.filter { child in
        guard child.bytes >= minimum, child.name != ".git", let modified = child.modifiedAt, backups || !looksIrreplaceable(child.name),
              !isOriginals(m.profile.path + "/" + child.name) else { return false }
        return now.timeIntervalSince(modified) >= days * 86400
    }.sorted { $0.bytes > $1.bytes }.map { StaleItem(path: m.profile.path + "/" + $0.name, name: $0.name, bytes: $0.bytes, modifiedAt: $0.modifiedAt) }
}
/// Summary of the simulators Xcode knows about, for the Devices folder.
struct SimSummary: Equatable { var total = 0; var idle = 0; var idleBytes: Int64 = 0; var bytes: Int64 = 0; var unavailable = 0 }
func simSummary(_ devices: [String: SimDevice], now: Date = Date(), idleDays: Double = 30) -> SimSummary {
    var s = SimSummary()
    for d in devices.values {
        s.total += 1; s.bytes += d.dataBytes ?? 0
        if !d.available { s.unavailable += 1 }
        if !d.available || d.lastUsed == nil || now.timeIntervalSince(d.lastUsed!) >= idleDays * 86400 { s.idle += 1; s.idleBytes += d.dataBytes ?? 0 }
    }
    return s
}
/// Marks a size that came from Xcode's live device list rather than a scan.
let xcodeLiveScope = "xcode-live"
/// Shows Xcode's current simulator facts in place of an older or missing scan: the device's own name,
/// its size now, and for the Devices folder the current total. Display only; saved scans are never changed.
func withSimulatorFacts(_ m: FolderMeasurement, devices: [String: SimDevice], now: Date = Date()) -> FolderMeasurement {
    guard !devices.isEmpty, m.state == .measured || m.state == .pending else { return m }
    var live = m
    let path = m.profile.path
    if path.hasSuffix("/CoreSimulator/Devices") {
        let s = simSummary(devices, now: now)
        guard s.bytes > 0 else { return m }
        live.allocatedBytes = s.bytes
        if m.state == .measured, let old = m.allocatedBytes, abs(old - s.bytes) > max(Int64(1) << 30, s.bytes / 5) {
            live.diagnostic = "A scan \(ageText(m.observedAt, now: now)) measured \(byteLabel(old)) here; the size shown is Xcode's current count."
        } else { live.diagnostic = nil }
    } else if let root = SimulatorLocations.deviceRoot(path), root == path, let device = devices[URL(fileURLWithPath: root).lastPathComponent] {
        live.profile.name = device.name + " · " + device.runtime
        guard let bytes = device.dataBytes else { return live }
        live.allocatedBytes = bytes
        live.diagnostic = nil
    } else { return m }
    live.state = .measured
    live.observedAt = now
    live.logicalBytes = nil
    live.scopeID = xcodeLiveScope
    return live
}
/// "measured 2 days ago", or "size from Xcode now" for live simulator facts.
func sizeSourceText(_ m: FolderMeasurement) -> String? {
    guard m.state == .measured else { return nil }
    return m.scopeID == xcodeLiveScope ? "size from Xcode now" : "measured " + ageText(m.observedAt)
}
/// A list row says when its size was measured only when that's over a day ago; otherwise it's the latest scan's.
func staleSizeText(_ m: FolderMeasurement, now: Date = Date()) -> String? {
    guard m.scopeID != xcodeLiveScope, now.timeIntervalSince(m.observedAt) > 86400 else { return nil }
    return sizeSourceText(m)
}
/// The verdict: your own choice first, then the folder rules, then what git says about its project.
/// games is what a look through the folder found (see lookForGames): when every game file in it can be had again, it
/// doesn't hold the folder back.
func advice(for m: FolderMeasurement, policy: LocationPolicy, devices: [String: SimDevice], project: ProjectActivity? = nil, worktree: WorktreeGit? = nil, games: GameRelease? = nil, now: Date = Date()) -> Advice {
    if policy.isKept {
        var kept = Advice(verdict: .keep, reason: "You chose to ignore this. It's still scanned but never suggested.", howTo: "Choose Stop Ignoring to get suggestions for it again.", command: nil, lastUsed: [m.latestModifiedAt, project?.lastCommit].compactMap { $0 }.max())
        kept.short = "Ignored by you"
        return kept
    }
    if let free = freesNothing(m) { return free }
    if isOriginals(m.profile.path), m.state == .measured {
        let project = m.profile.project ?? "the project"
        var kept = Advice(verdict: .keep, reason: "Files you supplied to build \(project), such as original game data. Git doesn't keep them and no tool downloads them again, so without them \(project) may not build.",
                          howTo: "Keep it. If you're done with \(project) for good, open it in Finder, check what's inside, and delete it yourself.", command: nil, lastUsed: m.latestModifiedAt)
        kept.short = "Needed to build \(project)"
        return kept
    }
    // Disc images and ROMs don't download again. The folder is never offered whole; what's inside is, item by item,
    // and each item is walked again for game files just before a command is copied.
    if holdsGameFiles(m), games?.released != true, let found = gameFiles(m) {
        let again = games.map { $0.complete ? $0.copies + $0.built : 0 } ?? 0
        var games = Advice(verdict: .check, reason: "Holds \(found). Game files don't download again, so this whole folder never goes to the Trash; items inside without game files can go."
                           + (again > 0 ? " \(again) of the game files are copies of ones kept in a ref folder, or build output made from one, and hold nothing back." : ""),
                           howTo: "Open it in Finder. If you have another copy of the game files, delete what you don't need yourself.", command: nil, lastUsed: m.latestModifiedAt)
        games.short = "Holds game files"
        return games
    }
    if let worktree, isWorktreeFolder(m.profile.path), m.state == .measured, m.processes.isEmpty { return worktreeAdvice(m, worktree, now: now) }
    var result = projectAdvice(for: m, policy: policy, devices: devices, project: project, now: now)
    // A folder you're still using may hold old items that tools recreate. Point at those instead of the whole folder.
    let rebuildable: Bool = {
        switch m.profile.category {
        case .packageCache, .installCache, .buildOutput, .debugSymbols: return true
        // DiffusionBee keeps the pictures you made next to its models; those don't come back.
        case .model: return m.profile.associatedApp != "DiffusionBee"
        case .workspace: return isProjectBuildOutput(m.profile.path)
        default: return false
        }
    }()
    // Project build and scratch folders hold one subfolder per build or experiment; a week untouched means it's done.
    let projectOutput = isProjectOutput(m.profile.path) || (m.profile.category == .buildOutput && !m.profile.path.contains("/DerivedData"))
    let temporary = m.profile.category == .temporary
    if [.rebuild, .check].contains(result.verdict), rebuildable || projectOutput || temporary, m.state == .measured {
        // macOS clears temporary files nothing has used for 3 days; Context Cleaner uses the same rule.
        let days: Double = temporary ? 3 : projectOutput ? 7 : 30
        let stale = staleChildren(m, now: now, days: days)
        let total = stale.reduce(Int64(0)) { $0 + $1.bytes }
        if total >= 1 << 30 {
            result.reason += " \(byteLabel(total)) inside hasn't changed in \(Int(days))+ days (\(stale.count) \(stale.count == 1 ? "item" : "items"))."
            result.staleItems = stale
            result.staleDays = Int(days)
        }
    }
    if result.short.isEmpty { result.short = shortReason(result, m: m, project: project, now: now) }
    return result
}
/// A few words for the Folders list, matching the reason.
private func shortReason(_ a: Advice, m: FolderMeasurement, project: ProjectActivity?, now: Date) -> String {
    if !a.staleItems.isEmpty { return "\(byteLabel(a.staleBytes)) old inside" }
    if !m.processes.isEmpty, let app = m.processes.first.map({ friendlyApp($0.command) }) { return m.profile.category == .virtualMachine ? "Running at last scan" : "Open in \(app) at last scan" }
    let idle = a.lastUsed.map { now.timeIntervalSince($0) / 86400 }
    // Not in any commit and not build output: the one thing to know about it.
    if a.verdict == .check, project?.ignored[m.profile.path] == true, !isProjectBuildOutput(m.profile.path) { return "Not in git" }
    if a.verdict == .rebuild { return a.lastUsed.map { "Used " + ageText($0, now: now) } ?? "Rebuilt when needed" }
    if let project, [.workspace, .buildOutput].contains(m.profile.category) {
        if let u = project.uncommitted, u > 0, a.verdict == .check { return "Uncommitted work" }
        if project.finished(now: now) { return "Project finished" }
        if project.active(now: now), a.verdict == .check { return "Active project" }
    }
    switch a.verdict {
    case .rebuild: return "Rebuilt when needed"
    case .safe:
        guard let idle, idle >= 2 else { return "Its tool recreates it" }
        return "Unused for " + ageText(a.lastUsed, now: now).replacingOccurrences(of: " ago", with: "")
    case .keep:
        switch m.profile.category {
        case .history: return "Your chat history"
        case .appData: return "App's own library"
        default: return "Growth expected"
        }
    case .check:
        if let label = a.quietLabel { return label }
        if let idle, idle < 7 { return "Used " + ageText(a.lastUsed, now: now) }
        switch m.profile.category {
        case .backup: return "May be the only copy"
        case .workspace: return isCodexScratch(m.profile.path) ? "Left by a Codex task" : m.profile.path.hasSuffix("/work") ? "Scratch, not in git" : "Project files"
        case .model: return "Re-download to restore"
        case .download: return "Your downloads"
        case .virtualMachine: return "Whole computer"
        case .simulator: return "Apps and saves"
        case .temporary: return "Apps write here"
        default: return m.state == .pending ? "Not scanned yet" : "Look inside"
        }
    }
}
/// The folder rules plus what git says about the project.
private func projectAdvice(for m: FolderMeasurement, policy: LocationPolicy, devices: [String: SimDevice], project: ProjectActivity?, now: Date) -> Advice {
    var result = ruleAdvice(for: m, policy: policy, devices: devices, now: now)
    let quietLabel = result.quietLabel
    guard let project, [.workspace, .buildOutput].contains(m.profile.category), !m.profile.path.contains("/DerivedData"), m.state == .measured else { return result }
    let lastActivity = [m.latestModifiedAt, project.lastCommit].compactMap { $0 }.max()
    let label = project.isWorktree ? "Worktree \(project.name)" : "Project \(project.name)"
    var evidence = [label + ": " + project.summary(now: now) + "."]
    let ignored = project.ignored[m.profile.path]
    var notInGit = false
    if ignored == true && !isProjectBuildOutput(m.profile.path) && result.verdict == .check {
        // Not build output, and not in any commit: an agent's artifacts, a downloaded reference, your own files.
        result = Advice(verdict: .check, reason: "Git ignores it, so it's only on this Mac. It isn't build output, so nothing recreates it.", howTo: "Look inside and keep what you need, then move the rest to the Trash.", command: nil, lastUsed: lastActivity)
        evidence.append("Git ignores this folder, so no commit holds a copy.")
        notInGit = true
    } else if ignored == true { evidence.append("Git ignores this folder, so the repository doesn't need it.") }
    if ignored == false && isProjectBuildOutput(m.profile.path) {
        // A folder named build that git tracks may be source; don't treat it as output.
        result = Advice(verdict: .check, reason: "Git tracks files in this folder, so it may hold source, not just build output.", howTo: "Look inside first.", command: nil, lastUsed: lastActivity)
        evidence.append("Git tracks this folder.")
    } else if project.active(now: now) {
        if [.safe, .rebuild].contains(result.verdict) {
            // Uncommitted changes live in tracked files, not in ignored build output.
            result = Advice(verdict: .rebuild, reason: "Build output for \(project.name), which you're still working on. The next build recreates it.", howTo: "Move it to the Trash between builds. The next build of \(project.name) takes longer.", command: nil, lastUsed: lastActivity)
        } else {
            result = Advice(verdict: .check, reason: result.reason + " \(label) is still active.", howTo: result.howTo, command: result.command, lastUsed: lastActivity)
        }
    } else if project.finished(now: now) {
        let whole = project.removeWorktreeCommand
        let reason = result.reason + " \(label) looks finished: merged, clean and quiet for two weeks."
        let howTo = whole == nil ? result.howTo : "Remove the whole worktree with git (it refuses if anything is uncommitted), or just this folder: " + result.howTo.prefix(1).lowercased() + result.howTo.dropFirst()
        result = Advice(verdict: result.verdict, reason: reason, howTo: howTo, command: result.command ?? whole, lastUsed: lastActivity)
    } else {
        result = Advice(verdict: result.verdict, reason: result.reason, howTo: result.howTo, command: result.command, lastUsed: lastActivity)
    }
    result.evidence = evidence
    if result.verdict == .check { result.quietLabel = notInGit ? "Not in git, only on this Mac" : quietLabel }
    return result
}
/// Build output inside a project: recreated by building again.
/// Build output by name. build, generated, intermediates and .cxx anywhere; other tools' output folders (build-macos,
/// cmake-build-debug, out, dist, target, node_modules, .build, DerivedData, Next.js's .next, .NET's obj) only inside a project in ~/GitHub,
/// ~/Developer or a Codex worktree, where Context Cleaner finds them because git ignores them.
func isProjectBuildOutput(_ path: String) -> Bool {
    let name = (path as NSString).lastPathComponent
    if ["build", "generated", "intermediates", ".cxx"].contains(name) { return true }
    // ~/Library/Developer is Xcode's, not a projects folder.
    let inProject = !path.contains("/Library/") && (Coverage.projectRoots.map { "/" + $0 + "/" } + ["/.codex/worktrees/"]).contains { root in
        path.range(of: root).map { path[$0.upperBound...].contains("/") } ?? false
    }
    // A name that says backup or save (build-ios-preview1-backup) may be a deliberate copy, not output.
    guard inProject, !looksIrreplaceable(name) else { return false }
    return ["out", "dist", "target", "node_modules", ".build", "DerivedData", ".next", "obj"].contains(name) || ["build-", "build_", "cmake-build"].contains { name.hasPrefix($0) }
}
/// Build output or a scratch work folder: each holds one subfolder per build or experiment.
func isProjectOutput(_ path: String) -> Bool { isProjectBuildOutput(path) || path.hasSuffix("/work") }
/// The folder rules. Evidence first (open files, your own marks, last use), then what the folder is.
private func ruleAdvice(for m: FolderMeasurement, policy: LocationPolicy, devices: [String: SimDevice], now: Date) -> Advice {
    let path = m.profile.path
    let name = m.profile.displayName
    let trash = "Quit the app that uses it, then move it to the Trash."
    let days: (Date?) -> Double? = { $0.map { now.timeIntervalSince($0) / 86400 } }
    // Simulators: Xcode knows best.
    if path.hasSuffix("/CoreSimulator/Devices") {
        let s = simSummary(devices, now: now)
        var reason = "Virtual iPhones and iPads for testing apps. Xcode didn't report any devices."
        if s.total > 0 {
            reason = "Holds \(s.total) test \(s.total == 1 ? "device" : "devices") using \(byteLabel(s.bytes)) now. "
            if s.idle == 0 { reason += "All of them were used in the last 30 days." }
            else {
                reason += "\(s.idle) \(s.idle == 1 ? "hasn't" : "haven't") been used in 30 days and \(s.idle == 1 ? "uses" : "use") \(byteLabel(s.idleBytes)); those are safe to remove."
                if s.idleBytes < s.bytes / 10 { reason += " Most of the space is in devices used this month, so check those first." }
            }
        }
        if m.scopeID == xcodeLiveScope, let note = m.diagnostic { reason += " " + note }
        return Advice(verdict: .check, reason: reason, howTo: "Don't remove this whole folder. Remove single devices in Xcode › Window › Devices and Simulators: select one, then press Delete.", command: s.unavailable > 0 ? "xcrun simctl delete unavailable" : nil, lastUsed: devices.values.compactMap(\.lastUsed).max() ?? m.latestModifiedAt)
    }
    if let root = SimulatorLocations.deviceRoot(path) {
        let udid = URL(fileURLWithPath: root).lastPathComponent
        let device = devices[udid]
        let deviceName = device.map { "“\($0.name)”" } ?? "this device"
        let how = "In Xcode, choose Window › Devices and Simulators, select \(deviceName), then press Delete. That removes the device and its apps and saves."
        if root != path {
            return Advice(verdict: .check, reason: "App data inside a test device. Deleting it alone can confuse the simulator.", howTo: "Delete the app inside the Simulator, or remove the whole device. " + how, command: nil, lastUsed: device?.lastUsed ?? m.latestModifiedAt)
        }
        guard let device else {
            return Advice(verdict: .check, reason: "Xcode doesn't list this device anymore, so it may be left over.", howTo: "Check Xcode › Window › Devices and Simulators. If it isn't there, it's safe to move this folder to the Trash.", command: nil, lastUsed: m.latestModifiedAt)
        }
        let cmd = simDeleteCommand(udid)
        if !device.available { return Advice(verdict: .safe, reason: "\(device.name) needs \(device.runtime), which isn't installed, so it can't run anymore.", howTo: how, command: cmd, lastUsed: device.lastUsed) }
        guard let used = days(device.lastUsed) else { return Advice(verdict: .safe, reason: "\(device.name) (\(device.runtime)) has never been started.", howTo: how, command: cmd, lastUsed: nil) }
        if used >= 30 { return Advice(verdict: .safe, reason: "\(device.name) (\(device.runtime)) hasn't been used in \(Int(used)) days. Its apps and saves go with it.", howTo: how, command: cmd, lastUsed: device.lastUsed) }
        return Advice(verdict: .check, reason: "\(device.name) (\(device.runtime)) was used \(ageText(device.lastUsed, now: now)). Removing it loses its apps and saves.", howTo: how, command: cmd, lastUsed: device.lastUsed)
    }
    switch m.state {
    case .pending: return Advice(verdict: .check, reason: "Not scanned yet, so its size and last use are unknown.", howTo: "Scan it first.", command: nil, lastUsed: nil)
    case .missing: return Advice(verdict: .check, reason: "It's no longer on disk. Scan again to update the list.", howTo: "Nothing to do.", command: nil, lastUsed: nil)
    case .inaccessible, .limited, .failed: return Advice(verdict: .check, reason: "It couldn't be read completely, so what's inside is unknown.", howTo: "Open it in Finder and look before removing anything.", command: nil, lastUsed: m.latestModifiedAt)
    default: break
    }
    let openApps = Array(Set(m.processes.map { friendlyApp($0.command) })).sorted().prefix(2).joined(separator: " and ")
    // Chat history and app libraries are Not for the Trash whether or not their app has them open.
    if !m.processes.isEmpty && ![.virtualMachine, .history, .appData].contains(m.profile.category) {
        return Advice(verdict: .check, reason: "\(openApps) had files open here at the last scan.", howTo: "Quit \(openApps), then move it to the Trash.", command: nil, lastUsed: m.latestModifiedAt)
    }
    if policy.expected { return Advice(verdict: .keep, reason: "You said its growth is normal.", howTo: "Right-click it and choose Warn Me When It Grows to get suggestions again.", command: nil, lastUsed: m.latestModifiedAt) }
    let idle = days(m.latestModifiedAt)
    // The card shows when it was last used, so reasons don't repeat it.
    let project = m.profile.project ?? "its project"
    /// Project build output: recreated by building again, but only call it safe once it's clearly idle.
    func projectBuild() -> Advice {
        guard let idle else { return Advice(verdict: .rebuild, reason: "Build output for \(project). The next build recreates it.", howTo: trash, command: nil, lastUsed: nil) }
        if idle < 7 { return Advice(verdict: .rebuild, reason: "Build output for \(project), changed \(ageText(m.latestModifiedAt, now: now)). The next build recreates it.", howTo: "Move it to the Trash between builds. The next build of \(project) takes longer.", command: nil, lastUsed: m.latestModifiedAt) }
        return Advice(verdict: .safe, reason: "Build output for \(project), last changed \(ageText(m.latestModifiedAt, now: now)). Building again recreates it.", howTo: "Move it to the Trash. The next build of \(project) takes longer.", command: nil, lastUsed: m.latestModifiedAt)
    }
    /// Caches a tool used this week: removing them now just means downloading or rebuilding what you're using.
    func recentlyUsed(_ what: String) -> Advice? {
        guard let idle, idle < 7 else { return nil }
        return Advice(verdict: .rebuild, reason: "\(what), still in use. Remove it and the next run is slower while it's rebuilt.", howTo: trash, command: nil, lastUsed: m.latestModifiedAt)
    }
    switch m.profile.category {
    case .packageCache:
        if let sdk = androidSDKItem(path), sdk.kind == "system-images" {
            let home = String(sdk.sdk.dropLast("/Library/Android/sdk".count))
            let users = emulatorsUsing(path, avdRoot: home + "/.android/avd")
            if users.isEmpty { return Advice(verdict: .safe, reason: "No emulator uses this system image. Android Studio downloads it again if you make one that needs it.", howTo: trash, command: nil, lastUsed: m.latestModifiedAt) }
            let named = users.prefix(3).joined(separator: ", ") + (users.count > 3 ? " and \(users.count - 3) more" : "")
            // Never suggested: removing it breaks those emulators. Once they're gone, it's Safe to remove.
            var used = Advice(verdict: .keep, reason: "Used by \(users.count == 1 ? "the emulator" : "\(users.count) emulators") \(named). Without it, \(users.count == 1 ? "it won't" : "they won't") start.", howTo: "Delete emulators you don't need in Android Studio's Device Manager. Once none uses this image, it's Safe to remove.", command: nil, lastUsed: m.latestModifiedAt)
            used.short = "Used by " + (users.count == 1 ? users[0] : "\(users.count) emulators")
            return used
        }
        if let recent = recentlyUsed("This download cache") { return recent }
        let commands = [".npm/_cacache": "npm cache clean --force", "Caches/pip": "pip cache purge", ".cache/uv": "uv cache clean", "Caches/Homebrew": "brew cleanup --prune=all",
                        "Caches/Yarn": "yarn cache clean", "pnpm/store": "pnpm store prune", ".bun/install/cache": "bun pm cache rm", ".nuget/packages": "dotnet nuget locals all --clear",
                        "go/pkg/mod": "go clean -modcache", "Caches/go-build": "go clean -cache", "Caches/ccache": "ccache --clear"]
        let cmd = commands.first { path.hasSuffix("/" + $0.key) }?.value
        // A compiler cache holds builds, not downloads: the next builds fill it again, more slowly.
        let reason = path.hasSuffix("/Caches/ccache") || path.hasSuffix("/Caches/go-build") ? "A compiler cache. Later builds fill it again; the first ones are slower." : "A download cache. The tool fetches what it needs again."
        return Advice(verdict: .safe, reason: reason, howTo: cmd == nil ? trash : "Run the tool's own clean command, or: " + trash.lowercased(), command: cmd, lastUsed: m.latestModifiedAt)
    case .buildOutput:
        guard path.contains("/DerivedData") else { return projectBuild() }
        if let recent = recentlyUsed("Xcode's build data") { return recent }
        return Advice(verdict: .safe, reason: "Xcode's build data. Xcode rebuilds it; the next build takes longer.", howTo: "Quit Xcode, then move the folder's contents to the Trash.", command: nil, lastUsed: m.latestModifiedAt)
    case .installCache:
        if let recent = recentlyUsed("This install cache") { return recent }
        return Advice(verdict: .safe, reason: "Left over from installing \(name.replacingOccurrences(of: " install cache", with: "")) on an iPhone or iPad. The next install recreates it.", howTo: trash, command: nil, lastUsed: m.latestModifiedAt)
    case .debugSymbols:
        if let idle, idle < 30 { return Advice(verdict: .rebuild, reason: "Debug files for a device you connected \(ageText(m.latestModifiedAt, now: now)). Xcode copies them again the next time you connect it.", howTo: trash, command: nil, lastUsed: m.latestModifiedAt) }
        return Advice(verdict: .safe, reason: "Debug files for one device and iOS version. Xcode copies them again when you connect it.", howTo: "Quit Xcode, then move this folder to the Trash.", command: nil, lastUsed: m.latestModifiedAt)
    case .workspace:
        if isProjectBuildOutput(path) { return projectBuild() }
        if m.profile.associatedApp == codexHomeApp { return codexHomeAdvice(m, backups: false) }
        if isCodexScratch(path) { return Advice(verdict: .check, reason: "Left behind by a Codex task: builds, downloads, logs or test copies. Codex doesn't clean these up.", howTo: "If the task is done, look for anything you made by hand, then move the folder to the Trash.", command: nil, lastUsed: m.latestModifiedAt) }
        if isPadMintGame(path), let newer = newerVersionBeside(path) {
            var older = Advice(verdict: .check, reason: "Source PadMint downloaded to build this version. It builds the latest release, \(newer), which sits beside it, and downloads this one again only if you build this version again.", howTo: "Game files you gave PadMint may be inside. If you have your own copy of them, move this folder to the Trash.", command: nil, lastUsed: m.latestModifiedAt)
            // The part before " · " is the kind Free up space groups by, so every older version is one group.
            older.quietLabel = "Older PadMint version · \(newer) beside it"
            return older
        }
        if path.hasSuffix("/work") { return Advice(verdict: .check, reason: "Scratch space for \(project): logs, test installs and experiments. It can also hold files you made by hand.", howTo: "Remove the experiment folders you're done with. Keep anything you made by hand.", command: nil, lastUsed: m.latestModifiedAt) }
        return Advice(verdict: .check, reason: "Files in the \(project) project. Some may be your only copy.", howTo: "Look inside before removing anything.", command: nil, lastUsed: m.latestModifiedAt)
    case .backup:
        if m.profile.associatedApp == codexHomeApp { return codexHomeAdvice(m, backups: true) }
        if isCodexScratch(path) { return Advice(verdict: .check, reason: "A backup a Codex task saved, such as app data copied off a device. It may be your only copy.", howTo: "Check you have these files somewhere else, then move it to the Trash.", command: nil, lastUsed: m.latestModifiedAt) }
        return Advice(verdict: .check, reason: "Codex copied this before a risky change. Once that work is safely in the project, you don't need it.", howTo: "Open the project and check the change is there. Then move this copy to the Trash.", command: nil, lastUsed: m.latestModifiedAt)
    case .history:
        return Advice(verdict: .keep, reason: "Your past conversations. Removing them loses them for good.", howTo: "Archive old conversations in the app instead.", command: nil, lastUsed: m.latestModifiedAt)
    case .model:
        if m.profile.associatedApp == "Ollama" { return Advice(verdict: .check, reason: "Language models you downloaded with Ollama. You can get them again, but they're large.", howTo: "Inside it, below, lists each model with its size; its copy button copies the ollama rm command that removes just that one.", command: "ollama list", lastUsed: m.latestModifiedAt) }
        if m.profile.associatedApp == "DiffusionBee" { return Advice(verdict: .check, reason: "DiffusionBee's image models and the pictures it made. Models can be downloaded again; your pictures may be the only copy.", howTo: "Remove models you don't use in DiffusionBee's settings. Save pictures you want to keep first.", command: nil, lastUsed: m.latestModifiedAt) }
        return Advice(verdict: .check, reason: "AI models you downloaded. You can get them again, but they're large.", howTo: "Remove models you don't use from inside \(m.profile.associatedApp).", command: nil, lastUsed: m.latestModifiedAt)
    case .appData:
        let app = m.profile.associatedApp
        return Advice(verdict: .keep, reason: "\(app)'s own library: games, saves and settings. Removing the folder can break \(app).", howTo: "Remove what you don't need from inside \(app).", command: nil, lastUsed: m.latestModifiedAt)
    case .download:
        return Advice(verdict: .check, reason: "Files you downloaded. Old installers (.dmg, .pkg, .zip) are usually safe to remove; documents may be your only copy.", howTo: "In Finder, sort by date and remove what you recognize.", command: nil, lastUsed: m.latestModifiedAt)
    case .virtualMachine:
        let app = m.profile.associatedApp
        let docker = app == "Docker Desktop"
        let howTo = docker ? "In Docker Desktop, remove images and containers you no longer need, or lower the disk limit in Settings › Resources. This command shows how much is reclaimable:"
            : app == "Android Emulator" ? "In Android Studio, open Device Manager, then delete the device. That removes its disk and snapshots."
            : app == "Parallels Desktop" ? "Delete files inside the machine. In Windows, Defragment and Optimize Drives › Optimize then gives that space back to this Mac right away; Reclaim Disk Space in Parallels' Control Center (right-click the machine) does it too. Shut it down instead of suspending it to drop its saved memory. To remove the whole machine, right-click it › Remove."
            : "Remove or shrink it inside \(app)."
        // Open files come from the last scan; say when, since the machine may have been shut down or suspended since.
        let running = m.processes.isEmpty ? "" : " It was running at the last scan, \(ageText(m.observedAt, now: now))."
        return Advice(verdict: .check, reason: "A whole virtual computer in \(app). Removing it deletes everything inside.\(running)", howTo: howTo, command: docker ? "docker system df" : nil, lastUsed: m.latestModifiedAt)
    case .simulator:
        return Advice(verdict: .check, reason: "Simulator data outside a device folder.", howTo: "Manage simulators in Xcode › Window › Devices and Simulators.", command: nil, lastUsed: m.latestModifiedAt)
    case .unknown:
        return Advice(verdict: .check, reason: "Context Cleaner doesn't recognize this folder.", howTo: "Look inside before removing anything.", command: nil, lastUsed: m.latestModifiedAt)
    case .temporary:
        if path == Coverage.temporaryFolder || path == Coverage.claudeScratch { return Advice(verdict: .check, reason: "Your temporary folder, where apps and command-line tools leave work files. Don't remove the folder itself; apps write here all the time.", howTo: "Remove the items inside that nothing has used for 3 days. Free up space lists them.", command: nil, lastUsed: m.latestModifiedAt) }
        if isPlayerCheck(URL(fileURLWithPath: path).lastPathComponent) { return Advice(verdict: .rebuild, reason: "A test build PadMint made to check a release the way players get it: its own copy of the game's source, the tools and the build. PadMint asks you to delete it when you're done; running the check again makes a new one.", howTo: trash, command: nil, lastUsed: m.latestModifiedAt) }
        if containsPath(Coverage.claudeScratch, path) {
            if let idle, idle >= 3 { return Advice(verdict: .safe, reason: "Scratchpads from Claude Code sessions nothing has used for \(Int(idle)) days. Those sessions are done, and nothing else keeps these files.", howTo: trash, command: nil, lastUsed: m.latestModifiedAt) }
            return Advice(verdict: .check, reason: "Scratchpads from Claude Code sessions, changed \(ageText(m.latestModifiedAt, now: now)). A session still running may need them.", howTo: "Wait until nothing has used it for 3 days, or until you've closed those sessions, then move it to the Trash.", command: nil, lastUsed: m.latestModifiedAt)
        }
        if let idle, idle >= 3 { return Advice(verdict: .safe, reason: "A temporary item nothing has used for \(Int(idle)) days. macOS itself clears these after 3 days.", howTo: trash, command: nil, lastUsed: m.latestModifiedAt) }
        return Advice(verdict: .check, reason: "A temporary item changed \(ageText(m.latestModifiedAt, now: now)). A running task may still need it.", howTo: "Wait until nothing has used it for 3 days, then move it to the Trash.", command: nil, lastUsed: m.latestModifiedAt)
    }
}
/// Where a project folder lives, so identical project names can be told apart:
/// "Codex worktree kartpad-stabilization-20260918" or "GitHub/kartpad".
func locationHint(_ path: String) -> String? {
    if isWorktreeFolder(path) { return nil }
    let parts = path.split(separator: "/").map(String.init)
    if let i = parts.firstIndex(of: "worktrees"), i > 0, parts[i - 1] == ".codex", i + 1 < parts.count { return "Codex worktree " + parts[i + 1] }
    if let i = parts.firstIndex(where: { Coverage.projectRoots.contains($0) }), i + 1 < parts.count, i == 0 || parts[i - 1] != "Library" { return parts[i] + "/" + parts[i + 1] }
    if let i = parts.firstIndex(of: "backups"), i > 0, parts[i - 1] == ".codex", i + 1 < parts.count { return "Codex backup" }
    if let i = parts.firstIndex(of: "scratch"), i > 0, parts[i - 1] == ".codex", i + 1 < parts.count { return "Codex scratch" }
    if let i = parts.firstIndex(of: "private"), i > 0, parts[i - 1] == ".codex", i + 1 < parts.count { return "Codex private work" }
    if let i = parts.firstIndex(where: { $0 == "work" || $0.hasPrefix("work-") }), i > 0, parts[i - 1] == ".codex", i + 1 < parts.count { return "Codex " + parts[i] }
    if let i = parts.firstIndex(of: "visualizations"), i > 0, parts[i - 1] == ".codex", i + 1 < parts.count { return "Codex visualizations" }
    if let i = parts.firstIndex(of: ".codex"), i + 2 < parts.count, isCodexTaskArea(parts[i + 1]) { return "Codex " + parts[i + 1] }
    if let i = parts.firstIndex(of: "games"), i > 0, parts[i - 1] == ".padmint", i + 2 < parts.count { return "PadMint " + parts[i + 1] }
    return nil
}
/// Paths that no longer exist on disk. Only reads metadata.
func missingPaths(_ paths: [String]) -> Set<String> {
    Set(paths.filter { path in var st = stat(); return lstat(path, &st) != 0 && (errno == ENOENT || errno == ENOTDIR) })
}
/// Known paths that are files rather than folders, such as Xcode's device_set.plist. Metadata only.
/// Places macOS guards with a one-time permission dialog: other apps' data and the Documents, Desktop and Downloads folders.
func protectedPlace(_ text: String) -> Bool {
    ["/Library/Containers/", "/Library/Group Containers/", "/Documents/", "/Desktop/", "/Downloads"].contains { text.contains($0) }
}
/// Saved folders a full scan should re-measure alongside what discovery found: each once, none already discovered.
func savedProfilesToRefresh(_ saved: [FolderProfile], discovered: [FolderProfile]) -> [FolderProfile] {
    var seen = Set(discovered.map { normalized($0.path) })
    return saved.filter { seen.insert(normalized($0.path)).inserted }
}
func fileOnlyPaths(_ paths: [String]) -> Set<String> {
    Set(paths.filter { path in var st = stat(); return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) != S_IFDIR })
}

// MARK: - Project evidence (read-only git metadata)

/// What git says about the project a folder belongs to. Read with read-only commands; nothing is written,
/// not even git's index (GIT_OPTIONAL_LOCKS=0).
struct ProjectActivity: Equatable {
    let root: String
    let isWorktree: Bool
    /// For a worktree: its main repository, and whether that repository still lists it.
    let mainRepository: String?
    let registered: Bool?
    let branch: String?
    let defaultBranch: String?
    let lastCommit: Date?
    /// True when the branch is already part of the default branch.
    let merged: Bool?
    /// Changed tracked files (capped at 999).
    let uncommitted: Int?
    /// For scanned folders inside this project: whether git ignores them. Missing means not checked.
    var ignored: [String: Bool] = [:]
    var name: String { URL(fileURLWithPath: root).lastPathComponent }
    /// Committed to or edited in the last 7 days, or holding uncommitted changes.
    func active(now: Date = Date()) -> Bool {
        if let uncommitted, uncommitted > 0 { return true }
        if let lastCommit, now.timeIntervalSince(lastCommit) < 7 * 86400 { return true }
        return false
    }
    /// Branch merged (or worktree no longer listed), nothing uncommitted, and no commits for 14 days.
    func finished(now: Date = Date()) -> Bool {
        guard uncommitted == 0, let lastCommit, now.timeIntervalSince(lastCommit) >= 14 * 86400 else { return false }
        return merged == true || registered == false
    }
    /// One plain sentence, for example "Last commit 12 days ago on codex/fix · merged into main · nothing uncommitted".
    func summary(now: Date = Date()) -> String {
        var parts: [String] = []
        if let lastCommit { parts.append("Last commit " + ageText(lastCommit, now: now) + (branch.map { " on \($0)" } ?? "")) }
        if let merged, let branch, branch != defaultBranch, let defaultBranch { parts.append(merged ? "merged into \(defaultBranch)" : "not merged into \(defaultBranch)") }
        if let uncommitted { parts.append(uncommitted == 0 ? "nothing uncommitted" : "\(uncommitted >= 999 ? "999+" : String(uncommitted)) uncommitted \(uncommitted == 1 ? "change" : "changes")") }
        if registered == false { parts.append("its main repository no longer lists this worktree") }
        return parts.isEmpty ? "Git history couldn't be read." : parts.joined(separator: " · ")
    }
    /// The git command that removes a finished worktree the safe way. Git refuses if anything is uncommitted.
    var removeWorktreeCommand: String? {
        guard isWorktree, registered == true, let mainRepository else { return nil }
        return "git -C " + shellQuoted(mainRepository) + " worktree remove " + shellQuoted(root)
    }
}
/// The nearest folder at or above path that holds a .git entry. Metadata only; stops at the home folder.
func repositoryRoot(for path: String, home: String) -> String? {
    var current = normalized(path)
    while current.count > home.count, current.hasPrefix(home + "/") {
        var st = stat()
        if lstat(current + "/.git", &st) == 0 { return current }
        guard let slash = current.lastIndex(of: "/") else { return nil }
        current = String(current[..<slash])
    }
    return nil
}
/// Whether Apple's developer tools are installed. /usr/bin/git and /usr/bin/xcrun are stubs without them, and running
/// a stub opens macOS's "install the command line developer tools" dialog. xcode-select -p only prints a path.
let developerToolsInstalled: Bool = {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
    process.arguments = ["-p"]
    process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return false }
    process.waitUntilExit()
    return process.terminationStatus == 0
}()
/// The git Context Cleaner runs, found once. /usr/bin/git exits 69 when Xcode is installed but its license isn't
/// accepted; the Command Line Tools' own git still works then. licenseBlocked says git was refused for that reason.
struct GitTool: Equatable { var path: String?; var licenseBlocked: Bool }
func findGit(_ candidates: [String]) -> GitTool {
    var blocked = false
    for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["--version"]
        process.standardInput = FileHandle.nullDevice; process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        guard (try? process.run()) != nil else { continue }
        if done.wait(timeout: .now() + 10) == .timedOut { process.terminate(); continue }
        if process.terminationReason == .exit && process.terminationStatus == 0 { return GitTool(path: path, licenseBlocked: blocked) }
        if process.terminationStatus == 69 { blocked = true }
    }
    return GitTool(path: nil, licenseBlocked: blocked)
}
let gitTool: GitTool = developerToolsInstalled ? findGit(["/usr/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git"]) : GitTool(path: nil, licenseBlocked: false)
/// Settings that make git run a program, switched off for every read. A repository's own config (.git/config) can name
/// programs for git to run: an fsmonitor hook, content filters, a signature checker. A folder you downloaded or copied can
/// carry such a config, so Context Cleaner never lets git run them. Settings given with -c win over every config file.
let gitSafetySettings = ["core.fsmonitor=false", "core.hooksPath=/dev/null", "log.showSignature=false", "gpg.program=/usr/bin/false",
                         "gpg.ssh.program=/usr/bin/false", "gpg.x509.program=/usr/bin/false", "diff.external=", "core.pager=cat"]
/// The -c arguments for a read: the fixed settings, plus every filter driver the config names, emptied so none runs.
/// Nil when a driver's name can't be emptied safely; git isn't run then.
func gitSafetyArguments(filterKeys: [String]) -> [String]? {
    var arguments = gitSafetySettings.flatMap { ["-c", $0] }
    var names: Set<String> = []
    for key in filterKeys {
        // filter.<name>.<setting>; a name may hold dots, so take everything between the first and the last.
        guard key.hasPrefix("filter."), let last = key.lastIndex(of: "."), last > key.index(key.startIndex, offsetBy: 6) else { continue }
        let name = String(key[key.index(key.startIndex, offsetBy: 7)..<last])
        guard !name.isEmpty, !name.contains("="), !name.contains(where: { $0.isNewline || $0 == "\u{0}" }) else { return nil }
        names.insert(name)
    }
    for name in names.sorted() { for part in ["clean", "smudge", "process"] { arguments += ["-c", "filter.\(name).\(part)="] } }
    return arguments
}
/// Runs git and returns its output, or nil on failure or after the time limit. No settings are added; use gitOutput.
private func runGit(_ root: String, _ arguments: [String], timeout: TimeInterval, okStatuses: Set<Int32>) -> String? {
    guard let git = gitTool.path else { return nil }
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: git)
    process.arguments = arguments
    var environment = ProcessInfo.processInfo.environment
    environment["GIT_OPTIONAL_LOCKS"] = "0"; environment["GIT_TERMINAL_PROMPT"] = "0"; environment["GIT_ASKPASS"] = "/usr/bin/false"; environment["SSH_ASKPASS"] = "/usr/bin/false"
    // Nothing set in the app's environment may point git at another repository or config.
    for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_CONFIG", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT", "GIT_EXTERNAL_DIFF", "GIT_PAGER", "GIT_EXEC_PATH"] { environment[key] = nil }
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    let pid = process.processIdentifier
    // Asked to stop at the limit, then made to, so a stuck git can never hold a scan.
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak process] in if process?.isRunning == true { process?.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout + 2) { [weak process] in if process?.isRunning == true { kill(pid, SIGKILL) } }
    let data = readAll(pipe)
    process.waitUntilExit()
    guard process.terminationReason == .exit, okStatuses.contains(process.terminationStatus) else { return nil }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
/// Reads a helper's output to the end, then closes the pipe. Foundation keeps a pipe's read end open otherwise, and an
/// app may only have 256 files open: a few hundred git reads used to leave every scan unable to open a folder.
func readAll(_ pipe: Pipe) -> Data {
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    try? pipe.fileHandleForReading.close()
    return data
}
/// Runs git read-only with a time limit, with every setting that could run a program switched off. Returns trimmed output, or nil on failure.
func gitOutput(_ root: String, _ arguments: [String], timeout: TimeInterval = 10, okStatuses: Set<Int32> = [0]) -> String? {
    // Listing config only reads it. Exit 1 means no filter is set.
    let base = ["-C", root, "--no-optional-locks"]
    guard let keys = runGit(root, base + gitSafetySettings.flatMap { ["-c", $0] } + ["config", "--name-only", "--get-regexp", "^filter\\."], timeout: 5, okStatuses: [0, 1]),
          let safety = gitSafetyArguments(filterKeys: keys.split(whereSeparator: \.isNewline).map(String.init)) else { return nil }
    return runGit(root, base + safety + arguments, timeout: timeout, okStatuses: okStatuses)
}
/// A worktree's .git file ("gitdir: …"). Read only when it's a small regular file, never through a link or from a pipe.
func gitPointer(_ root: String) -> String? {
    MetadataReader.data(root + "/.git", preferences: Preferences()).flatMap { $0.count <= 4096 ? String(data: $0, encoding: .utf8) : nil }
}
/// Which of these folders git ignores, read-only. Paths outside the project, or a git failure, give no answer.
func ignoredByGit(_ root: String, paths: [String]) -> [String: Bool] {
    let relative = paths.filter { $0.hasPrefix(root + "/") }.map { String($0.dropFirst(root.count + 1)) }
    guard !relative.isEmpty, let output = gitOutput(root, ["check-ignore", "-v", "-n", "--"] + relative, okStatuses: [0, 1]) else { return [:] }
    var result: [String: Bool] = [:]
    for line in output.split(separator: "\n") {
        guard let tab = line.firstIndex(of: "\t") else { continue }
        result[root + "/" + line[line.index(after: tab)...]] = !line.hasPrefix("::")
    }
    return result
}
/// Reads a project's git activity. Read-only.
func readProjectActivity(_ root: String) -> ProjectActivity {
    var isWorktree = false, mainRepository: String?, registered: Bool?
    if let pointer = gitPointer(root), pointer.hasPrefix("gitdir:") {
        isWorktree = true
        let gitdir = pointer.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
        var st = stat()
        // Unregistered only when its entry in the repository is really gone; any other failure leaves it unknown.
        registered = lstat(gitdir, &st) == 0 ? true : errno == ENOENT ? false : nil
        if let range = gitdir.range(of: "/.git/worktrees/") { mainRepository = String(gitdir[..<range.lowerBound]) }
    }
    let branch = gitOutput(root, ["rev-parse", "--abbrev-ref", "HEAD"])
    let lastCommit = gitOutput(root, ["log", "-1", "--format=%ct"]).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
    var defaultBranch = gitOutput(root, ["rev-parse", "--abbrev-ref", "origin/HEAD"])
    if defaultBranch == nil || defaultBranch == "origin/HEAD" {
        defaultBranch = ["main", "master"].first { gitOutput(root, ["rev-parse", "--verify", "--quiet", $0]) != nil }
    }
    var merged: Bool?
    if let defaultBranch { merged = gitOutput(root, ["merge-base", "--is-ancestor", "HEAD", defaultBranch]) != nil }
    let uncommitted = gitOutput(root, ["status", "--porcelain", "--untracked-files=no"]).map { $0.isEmpty ? 0 : min(999, $0.split(separator: "\n").count) }
    return ProjectActivity(root: root, isWorktree: isWorktree, mainRepository: mainRepository, registered: registered, branch: branch,
                           defaultBranch: defaultBranch.map { $0.hasPrefix("origin/") ? String($0.dropFirst(7)) : $0 }, lastCommit: lastCommit, merged: merged, uncommitted: uncommitted)
}

// MARK: - Free up space

/// One thing you could move to the Trash now: its size, what removing it costs, and why it's listed.
struct Suggestion: Identifiable, Equatable {
    var id: String { path }
    let path: String
    let name: String
    let place: String?
    let bytes: Int64
    /// What removing it costs, in the app's own answers: safe, rebuildable, or your call.
    let cost: Verdict
    /// Why it's listed, in a few words: "Codex scratch · untouched 20 hours".
    let why: String
    /// The folder to show when you open it: itself, or the folder an old item sits in.
    var owner: String? = nil
    /// Why it's listed and what removing it costs, in a sentence or two, for the row's details.
    var detail: String? = nil
    /// The newest change the scan saw in it. It stays if it has changed since.
    var seen: Date? = nil
    /// When it was last used, if that's known better than its newest change (Xcode's date for a simulator). For Oldest first.
    var used: Date? = nil
    var untouchedSince: Date? { used ?? seen }
    /// A backup, save or recovery copy: possibly the only copy. Select All never ticks it.
    var backup = false
    /// Safe to remove or Rebuildable: removing it loses nothing.
    var losesNothing: Bool { cost == .safe || cost == .rebuild }
    /// What sort of thing it is, for grouping the list: "Build output", "Clean worktree", "Left by a Codex task".
    var kind: String {
        if cost == .safe && owner == nil { return "Not needed again" }
        return why.components(separatedBy: " · ").first ?? why
    }
}
/// Free Up Space's order: biggest first, untouched longest first, or grouped by kind or by project.
enum FreeUpOrder: String { case size, age, kind, project }
/// The project an item belongs to, for By project: its folder in ~/GitHub or ~/Developer, or for a Codex worktree the
/// checkout it came from, read from its .git file, so a project's worktrees go together. Nil outside a project.
func projectName(of path: String, home: String = NSHomeDirectory()) -> String? {
    for root in Coverage.projectRoots.map({ home + "/" + $0 + "/" }) where path.hasPrefix(root) {
        let name = path.dropFirst(root.count).prefix { $0 != "/" }
        return name.isEmpty ? nil : String(name)
    }
    guard let range = path.range(of: "/.codex/worktrees/") else { return nil }
    let name = String(path[range.upperBound...].prefix { $0 != "/" })
    guard !name.isEmpty else { return nil }
    return WorktreeProjects.shared.project(of: String(path[..<range.upperBound]) + name) ?? name
}
/// Which checkout each worktree folder came from, read once: a list redraws often and each answer needs a file read.
final class WorktreeProjects: @unchecked Sendable {
    static let shared = WorktreeProjects()
    private let lock = NSLock()
    private var names: [String: String?] = [:]
    func project(of folder: String) -> String? {
        lock.lock(); let cached = names[folder]; lock.unlock()
        if let cached { return cached }
        let name = worktreeRepository(folder).flatMap(mainCheckout).map { ($0 as NSString).lastPathComponent }
        lock.lock(); names[folder] = .some(name); lock.unlock()
        return name
    }
}
/// Free Up Space's list in the order chosen. Oldest first puts what has sat untouched longest on top; ties go biggest first.
func ordered(_ items: [Suggestion], _ order: FreeUpOrder) -> [Suggestion] {
    guard order == .age else { return items }
    return items.sorted { a, b in
        let x = a.untouchedSince ?? .distantFuture, y = b.untouchedSince ?? .distantFuture
        return x == y ? a.bytes > b.bytes : x < y
    }
}
/// "20 hours", "3 days", "2 weeks": how long something has sat untouched.
func quietText(_ seconds: TimeInterval) -> String {
    let hours = Int(seconds / 3600), days = Int(seconds / 86400)
    if hours < 1 { return "under an hour" }
    if hours < 48 { return hours == 1 ? "1 hour" : "\(hours) hours" }
    if days < 14 { return "\(days) days" }
    if days < 60 { return "\(days / 7) weeks" }
    if days < 730 { return "\(days / 30) months" }
    return "\(days / 365) years"
}
/// The folders worth moving to the Trash now, biggest first. A folder is listed when its answer is safe,
/// or when nothing has changed in it for the quiet time and no app has it open: rebuildable output, Codex scratch,
/// scratch work folders, recovery copies and emulators. Inside folders still in use, their untouched items are listed
/// instead. Nested folders count once. Kept, ignored and removed folders never appear.
/// gameCopies says, for folders holding game files, which items inside hold ones that can't be had again (see lookForGames).
func suggestions(_ items: [FolderMeasurement], advice: (FolderMeasurement) -> Advice, gone: Set<String>, quiet: TimeInterval, now: Date = Date(), minimum: Int64 = 256 * 1_048_576, itemized: Set<String> = [], gameCopies: [String: GameRelease] = [:]) -> [Suggestion] {
    var found: [Suggestion] = []
    let sorted = items.filter { $0.state == .measured && !gone.contains($0.profile.path) }.sorted { $0.profile.path.count < $1.profile.path.count }
    var taken: Set<String> = []
    // Folders measured on their own, and the folders holding them: judged on their own, never again as an item inside another.
    var measuredWithin: Set<String> = []
    for m in items { var p = m.profile.path; while p.count > 1 && measuredWithin.insert(p).inserted { p = (p as NSString).deletingLastPathComponent } }
    // A folder holding PadMint test builds is offered item by item: the builds lose nothing, and the rest may.
    var holdsChecks: Set<String> = []
    for m in items where isPlayerCheck((m.profile.path as NSString).lastPathComponent) {
        var p = (m.profile.path as NSString).deletingLastPathComponent
        while p.count > 1 && holdsChecks.insert(p).inserted { p = (p as NSString).deletingLastPathComponent }
    }
    for m in sorted {
        let path = m.profile.path
        // Apps always have files open somewhere in the temporary folder; there, only the items they hold are left out.
        let temporary = m.profile.category == .temporary
        guard !hasAncestor(in: taken, path), m.processes.isEmpty || temporary, let bytes = m.allocatedBytes, bytes >= minimum else { continue }
        let a = advice(m)
        guard a.verdict != .keep else { continue }
        let idle = m.latestModifiedAt.map { now.timeIntervalSince($0) }
        // Last use: Xcode's date for a simulator, otherwise the newest change the scan saw.
        let lastUse = a.lastUsed ?? m.latestModifiedAt
        let untouched = idle.map { "untouched " + quietText($0) }
        let isQuiet = (idle ?? 0) >= quiet
        let scratch = isCodexScratch(path)
        let worktree = isWorktreeFolder(path)
        let rebuildable = m.profile.category.reproducible || m.profile.category == .debugSymbols || isProjectBuildOutput(path)
        func add(_ cost: Verdict, _ label: String, age: Bool = true, backup: Bool = false) {
            found.append(Suggestion(path: path, name: m.profile.displayName, place: locationHint(path), bytes: bytes, cost: cost, why: ([label] + [age ? untouched : nil].compactMap { $0 }).joined(separator: " · "),
                                    detail: a.reason, seen: m.latestModifiedAt, used: lastUse, backup: backup))
            taken.insert(path)
        }
        let irreplaceable = looksIrreplaceable(URL(fileURLWithPath: path).lastPathComponent) || m.profile.category == .backup
        // A folder you added is never offered whole: what's inside it is, item by item, below.
        // A folder holding game files is offered item by item too, never whole, unless every game file in it can be had again.
        // Once the look through it has finished, what's known to hold the rest isn't listed: a command would leave it out.
        let known = gameCopies[path].flatMap { $0.complete ? $0 : nil }
        let games = holdsGameFiles(m) && known?.released != true
        let itemize = itemized.contains(path) || games || (!worktree && !temporary && holdsChecks.contains(path))
        // Safe answers already say how long it's been unused. They follow Untouched for too: a week means nothing used this week.
        if a.verdict == .safe && !irreplaceable && !itemize {
            if lastUse.map({ now.timeIntervalSince($0) >= quiet }) ?? true { add(.safe, a.short.isEmpty ? "Nothing lost" : a.short, age: worktree) }
            continue
        }
        // A whole worktree is listed only when git has everything in it. Otherwise its build folders are judged on their own.
        if worktree {
            if a.verdict == .rebuild && isQuiet { add(.rebuild, a.short) }
            continue
        }
        // A player check scanned on its own: listed whole once Untouched for has passed and no app has it open. Nothing
        // inside one is offered piece by piece; a check still running may need all of it.
        if temporary && isPlayerCheck(URL(fileURLWithPath: path).lastPathComponent) {
            if isQuiet && !itemize && m.processes.isEmpty { add(a.verdict, a.verdict == .rebuild ? "Finished PadMint test build" : a.short) }
            continue
        }
        if isQuiet && !itemize {
            if irreplaceable {
                // Backups, saves and recovery copies may be the only copy; recovery copies wait at least three days.
                if m.profile.category != .backup || scratch || (idle ?? 0) >= max(quiet, 3 * 86400) {
                    add(.check, scratch ? "Backup in Codex scratch" : m.profile.category == .backup ? "Recovery copy" : "Looks like a backup", backup: true)
                }
                continue
            }
            if rebuildable {
                let kind: String
                switch m.profile.category {
                case .packageCache: kind = "Download cache"
                case .installCache: kind = "Install cache"
                case .debugSymbols: kind = "Debug files"
                default: kind = "Build output"
                }
                add(.rebuild, kind); continue
            }
            if scratch { add(.check, m.profile.category == .backup ? "Backup in Codex scratch" : "Left by a Codex task"); continue }
            if path.hasSuffix("/work") { add(.check, "Scratch work folder"); continue }
            if m.profile.category == .virtualMachine && m.profile.associatedApp == "Android Emulator" { add(.check, "Android emulator"); continue }
            if a.verdict == .check, let label = a.quietLabel { add(.check, label); continue }
        }
        // Still in use: offer what inside it has sat untouched, if the folder holds builds, experiments, scratch, or files
        // only on this Mac with a clear reason they may go (Not in git).
        guard itemize || (!irreplaceable && (rebuildable || isProjectOutput(path) || scratch || temporary || (a.verdict == .check && a.quietLabel != nil))) else { continue }
        let held = m.processes.map(\.path)
        // A PadMint player check leaves a 20 GiB folder for each run; running the check makes it again, so it's Rebuildable.
        // Like everything else, it's listed only once it has sat untouched for the time you chose.
        let isCheck = { (name: String) in temporary && isPlayerCheck(name) }
        // Beside a .cue sheet, the disc's tracks are game files too.
        let cueInside = games && (m.contents?.fileTypes ?? []).contains { $0.kind == ".cue" && $0.files > 0 }
        for child in staleChildren(m, now: now, days: quiet / 86400, minimum: minimum, backups: true)
        where !held.contains(where: { containsPath(child.path, $0) }) && !measuredWithin.contains(child.path) && !isAppLibrary(child.name) && child.modifiedAt.map({ now.timeIntervalSince($0) >= quiet }) == true {
            let age = child.modifiedAt.map { "untouched " + quietText(now.timeIntervalSince($0)) }
            if isCheck(child.name) {
                found.append(Suggestion(path: child.path, name: child.name, place: "Inside " + m.profile.displayName, bytes: child.bytes, cost: .rebuild,
                                        why: (["Finished PadMint test build"] + [age].compactMap { $0 }).joined(separator: " · "), owner: path,
                                        detail: "A copy of a game PadMint made to check a release the way players get it. Running the check again makes a new one.", seen: child.modifiedAt))
                continue
            }
            // In a folder of backups you added, every item may be the only copy.
            // In a folder holding game files, any item may be the one holding them: never ticked for you.
            // A game file itself is never offered, nor a disc's track beside its .cue sheet, unless it's a copy that can be had again.
            if games, let kind = fileKind(child.name), gameFileKinds.contains(kind) || (cueInside && discTrackKinds.contains(kind)), known?.holds(child.path) ?? true { continue }
            // Only a folder can hold game files inside it; a plain file beside them can't.
            var childStat = stat()
            let folder = lstat(child.path, &childStat) != 0 || (childStat.st_mode & S_IFMT) == S_IFDIR
            if games && folder, known?.holds(child.path) == true { continue }
            let mayHoldGames = games && folder && known == nil
            let namedBackup = looksIrreplaceable(child.name)
            let backup = namedBackup || (itemize && irreplaceable) || mayHoldGames
            // macOS itself clears temporary items nothing has used for 3 days.
            let oldTemporary = temporary && !backup && child.modifiedAt.map { now.timeIntervalSince($0) >= 3 * 86400 } == true
            // Inside a scratch or work folder, an item named like build output (DerivedData-…) is rebuilt by building.
            let buildLike = !rebuildable && !temporary && !backup && looksLikeBuildOutput(child.name)
            // In a folder Codex made in your home folder, everything inside is a task's leftovers.
            let codexMade = m.profile.associatedApp == codexHomeApp
            let label = mayHoldGames ? "May hold game files" : backup ? "Looks like a backup" : temporary ? "Temporary item" : buildLike ? "Old build inside" : codexMade ? "Left by a Codex task" : !rebuildable ? "Old item inside" : [.packageCache, .installCache].contains(m.profile.category) ? "Old download inside" : "Old build inside"
            let cost: Verdict = oldTemporary ? .safe : (rebuildable || buildLike) && !backup ? .rebuild : .check
            let means = mayHoldGames ? "The folder it's in holds game files. Before anything moves, this item is looked through, and it stays if it holds any."
                : namedBackup ? "Its name says it's a backup or save, so it may be the only copy."
                : backup ? "It's in a folder of backups, so it may be the only copy."
                : oldTemporary ? "A work file in your temporary folder that nothing has used for days. Nothing keeps these."
                : temporary ? "A work file in your temporary folder. Nothing keeps these, but something may still be using it."
                : cost == .rebuild ? "Made by a build or download, which makes it again when it's needed."
                : "An item nothing has touched for a while, in a folder that may hold things that exist only here. Look inside before removing it."
            let detail = means + " Its folder, \(m.profile.displayName): " + a.reason
            found.append(Suggestion(path: child.path, name: child.name, place: "Inside " + m.profile.displayName, bytes: child.bytes, cost: cost,
                                    why: ([label] + [age].compactMap { $0 }).joined(separator: " · "), owner: path, detail: detail, seen: child.modifiedAt, backup: backup))
        }
    }
    return found.sorted { $0.bytes > $1.bytes }
}

// MARK: - Everything else

/// Each look inside Everything else, saved as paths and sizes so the next look can say what grew. Never part of any answer.
struct ElsewhereSnapshot: Codable, Equatable {
    var date: Date
    var sizes: [String: Int64]
}
/// What to name on the overview: the biggest place in the latest look, and the one that grew most since a look at
/// least an hour earlier (1 GiB or more). A folder whose parts are listed too, such as ~/GitHub, is left out for its parts.
/// So is a folder scanned since that look, such as one a scan has just found: it's no longer in Everything else.
struct ElsewhereHighlights: Equatable {
    var biggest: String?, biggestBytes: Int64 = 0
    var grew: String?, grewBytes: Int64 = 0, since: Date?
    init(_ history: [ElsewhereSnapshot], scanned: Set<String> = []) {
        guard let latest = history.max(by: { $0.date < $1.date }) else { return }
        let paths = latest.sizes.keys.filter { path in !scanned.contains(path) && !latest.sizes.keys.contains { $0.hasPrefix(path + "/") } }.sorted()
        if let top = paths.max(by: { latest.sizes[$0]! < latest.sizes[$1]! }) { biggest = top; biggestBytes = latest.sizes[top]! }
        guard let earlier = history.filter({ latest.date.timeIntervalSince($0.date) >= 3600 }).max(by: { $0.date < $1.date }) else { return }
        let changes = paths.compactMap { path in earlier.sizes[path].map { (path, latest.sizes[path]! - $0) } }
        if let most = changes.max(by: { $0.1 < $1.1 }), most.1 >= 1 << 30 { grew = most.0; grewBytes = most.1; since = earlier.date }
    }
}
/// One place outside the scanned folders, measured on request. Its size is kept only to show what grew.
struct ElsewhereItem: Identifiable, Sendable {
    var id: String { path }
    let path: String
    let name: String
    let bytes: Int64?
    let note: String?
    /// What this place is, when Context Cleaner knows: "Ollama's models".
    var about: String? = nil
    /// Newest change inside it, scanned folders included.
    var modified: Date? = nil
    /// Scanned folders inside it, counted with those: a project's build folders, for example.
    var scannedInside: Int64 = 0
    /// For a git checkout: whether everything in it is on a remote.
    var backup: RepoBackup? = nil
    var isFolder = false
    /// macOS recorded Codex as its maker: a folder a Codex task made right in your home folder.
    var madeByCodex = false
    /// For a folder too big to size this time: its size at the latest look that sized it, and when.
    var earlierBytes: Int64? = nil
    var earlierDate: Date? = nil
    /// The size to sort by: this look's, or the last one known, so a folder too big to size doesn't sink to the bottom.
    var sortBytes: Int64 { bytes ?? earlierBytes ?? -1 }
    /// Newest change in the scanned folders inside it, such as a project's builds.
    var scannedModified: Date? = nil
    /// Last sign of use. For a git checkout: its last commit, checkout or build. Otherwise the newest change inside.
    var lastUsed: Date? { backup.map { [$0.lastActivity, scannedModified].compactMap { $0 }.max() } ?? modified }
    /// Its whole size, including the scanned folders inside it.
    var totalBytes: Int64 { (bytes ?? 0) + scannedInside }
}
/// Whether a git checkout is backed up, read without network: every local commit is on a remote
/// (as of the last fetch), and nothing is uncommitted or stashed. Ignored files are listed apart,
/// because git never keeps them anywhere.
struct RepoBackup: Equatable, Sendable {
    var hasRemote: Bool
    var unpushed: Int?
    var changes: Int?
    var stashes: Int
    /// Ignored items that aren't build output or caches, such as private inputs, saves or .env files.
    var unkeptIgnored: [String]
    var lastCommit: Date?
    /// A worktree shares its repository's branches: removing its folder keeps every commit on its branch.
    var isWorktree = false
    var branch: String? = nil
    /// Other worktrees that share this repository. Removing the repository would break them.
    var worktrees = 0
    /// Last sign of work: the newest commit on any local branch, or the last checkout or pull.
    /// File dates don't count; git and worktrees touch .git every day.
    var lastActivity: Date? = nil
    /// For a worktree: the repository it belongs to, which keeps its branch and commits.
    var mainRepository: String? = nil
    /// Ignored items that match the same item in the main repository, file for file: copies Codex made, such as ref/.
    var copiedIgnored: [String] = []
    /// Clean worktree on a branch: nothing in the folder exists only there, though its commits may not be pushed.
    var keptByRepository: Bool { isWorktree && changes == 0 && branch != nil }
    var backedUp: Bool { (hasRemote && unpushed == 0 && changes == 0 && stashes == 0) || keptByRepository }
    var fullyBackedUp: Bool { backedUp && unkeptIgnored.isEmpty }
    /// Backed up, and no other worktree depends on it.
    var removable: Bool { fullyBackedUp && worktrees == 0 }
    var summary: String {
        if keptByRepository, unpushed != 0 || !hasRemote, let branch {
            let commits = unpushed.map { "its \($0) unpushed \($0 == 1 ? "commit stays" : "commits stay")" } ?? "its commits stay"
            return withIgnored("Clean worktree: " + commits + " in the main repository on " + branch)
        }
        if !hasRemote { return "Not backed up: no remote, so it's only on this Mac" }
        guard let unpushed, let changes else { return "Backup unknown: git didn't answer in time" }
        var missing: [String] = []
        if unpushed > 0 { missing.append("\(unpushed) \(unpushed == 1 ? "commit" : "commits") not pushed") }
        if changes > 0 { missing.append("\(changes) \(changes == 1 ? "file" : "files") not committed") }
        if stashes > 0 { missing.append("\(stashes) \(stashes == 1 ? "stash" : "stashes")") }
        if !missing.isEmpty { return "Not backed up: " + missing.joined(separator: ", ") }
        return withIgnored("Backed up: pushed and clean")
    }
    private func withIgnored(_ text: String) -> String {
        guard !unkeptIgnored.isEmpty else { return text }
        let shown = unkeptIgnored.prefix(3).joined(separator: ", ")
        let more = unkeptIgnored.count > 3 ? " and \(unkeptIgnored.count - 3) more" : ""
        return text + ". Not in git: " + shown + more
    }
    /// The summary plus anything that depends on it.
    var line: String { worktrees > 0 ? summary + " · \(worktrees) \(worktrees == 1 ? "worktree uses" : "worktrees use") it" : summary }
}
/// Counts uncommitted files and lists ignored items worth keeping, from git status --porcelain --ignored.
func parseRepoStatus(_ porcelain: String) -> (changes: Int, unkeptIgnored: [String]) {
    var changes = 0, ignored: [String] = []
    for line in porcelain.split(separator: "\n") where line.count > 3 {
        let path = String(line.dropFirst(3))
        if line.hasPrefix("!! ") { if !rebuildableName(path) { ignored.append(path) } } else { changes += 1 }
    }
    return (changes, ignored)
}
/// Ignored items that builds, package managers or the system recreate: nothing lost if they go.
func rebuildableName(_ path: String) -> Bool {
    let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
    let parts = trimmed.split(separator: "/").map(String.init)
    // Anything inside a build or cache folder is rebuildable too: .pytest_cache/CACHEDIR.TAG.
    if parts.count > 1, parts.dropLast().contains(where: { rebuildableName($0) }) { return true }
    let name = parts.last ?? trimmed
    let names: Set<String> = ["build", "generated", "node_modules", ".cxx", ".gradle", "DerivedData", "dist", "out", "target", ".build",
        "__pycache__", ".venv", "venv", ".next", ".nuxt", ".DS_Store", ".cache", ".pytest_cache", ".mypy_cache", ".ruff_cache", "Pods",
        "intermediates", ".idea", ".swiftpm", "xcuserdata", ".turbo", "coverage", ".expo", ".parcel-cache", ".tox", ".dart_tool",
        ".externalNativeBuild", "local.properties", "Thumbs.db", ".vscode", "bin", "obj", ".eslintcache", ".sass-cache", ".svelte-kit", ".kotlin"]
    // Dated or per-platform build folders: build-ios-device, build_host, cmake-build-debug, macos-build.
    let buildLike = ["build-", "build_", "cmake-build"].contains { name.hasPrefix($0) } || name.hasSuffix("-build")
    return buildLike || names.contains(name) || [".log", ".pyc", ".o", ".egg-info", ".xcuserstate", ".swp"].contains { name.hasSuffix($0) }
}
/// Reads whether a checkout is backed up. Read-only git, no fetch.
/// A repository counts commits on all its branches; a worktree only its own, since the branches outlive its folder.
func readRepoBackup(_ root: String) -> RepoBackup {
    var st = stat()
    let isWorktree = lstat(root + "/.git", &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
    let remotes = gitOutput(root, ["remote"]) ?? ""
    let scope = isWorktree ? ["HEAD"] : ["--branches"]
    let unpushed = gitOutput(root, ["rev-list", "--count"] + scope + ["--not", "--remotes"]).flatMap { Int($0) }
    // "matching" lists ignored folders without walking into them: fast even on huge build trees.
    let status = gitOutput(root, ["status", "--porcelain", "--ignored=matching", "--untracked-files=normal"], timeout: 20).map(parseRepoStatus)
    // A worktree has no stashes or worktrees of its own. For a repository, git not answering means unknown, never none.
    let stashList = isWorktree ? "" : gitOutput(root, ["stash", "list"])
    let worktreeList = isWorktree ? "" : gitOutput(root, ["worktree", "list", "--porcelain"])
    let stashes = stashList.map { $0.isEmpty ? 0 : $0.split(separator: "\n").count } ?? 0
    let lastCommit = gitOutput(root, ["log", "-1", "--format=%ct"]).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
    let branch = isWorktree ? gitOutput(root, ["symbolic-ref", "--short", "-q", "HEAD"]).flatMap { $0.isEmpty ? nil : $0 } : nil
    let worktrees = max(0, (worktreeList ?? "").components(separatedBy: "\nworktree ").count - 1)
    // A worktree's own HEAD and checkouts only; the repository's newest commit is anywhere in its family.
    let newestBranch = isWorktree ? nil : gitOutput(root, ["for-each-ref", "--sort=-committerdate", "--count=1", "--format=%(committerdate:unix)", "refs/heads"]).flatMap(Double.init)
    let lastCheckout = gitOutput(root, ["log", "-g", "-1", "--format=%ct"]).flatMap(Double.init)
    let activity = [newestBranch, lastCheckout, lastCommit?.timeIntervalSince1970].compactMap { $0 }.max().map { Date(timeIntervalSince1970: $0) }
    var main: String?
    if isWorktree, let pointer = gitPointer(root), let range = pointer.range(of: "/.git/worktrees/") {
        main = String(pointer[..<range.lowerBound]).replacingOccurrences(of: "gitdir:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    // Codex copies inputs git ignores (ref/, private/, downloaded libraries) into each worktree. A copy that matches
    // the main repository's file for file isn't the only one.
    // A link holds nothing itself: what it leads to stays where it is.
    var unkept = (status?.unkeptIgnored ?? []).filter { item in
        var link = stat()
        return lstat(root + "/" + (item.hasSuffix("/") ? String(item.dropLast()) : item), &link) != 0 || (link.st_mode & S_IFMT) != S_IFLNK
    }
    var copied: [String] = []
    if let main {
        copied = unkept.filter { item in
            let relative = item.hasSuffix("/") ? String(item.dropLast()) : item
            return containedFiles(root + "/" + relative, in: main + "/" + relative)
        }
        unkept.removeAll { copied.contains($0) }
    }
    // Unknown changes make the whole answer "Backup unknown", so a missing stash or worktree count can't read as none.
    let changes = stashList == nil || worktreeList == nil ? nil : status?.changes
    return RepoBackup(hasRemote: !remotes.isEmpty, unpushed: unpushed, changes: changes, stashes: stashes, unkeptIgnored: unkept, lastCommit: lastCommit,
                      isWorktree: isWorktree, branch: branch, worktrees: worktrees, lastActivity: activity, mainRepository: main, copiedIgnored: copied)
}
/// Whether two files or folders hold the same files with the same sizes. Metadata only; Finder's .DS_Store files don't count.
/// Gives up, answering no, past the file limit or if any part of either can't be read (an iCloud-only folder included).
func sameFiles(_ a: String, _ b: String, limit: Int = 20_000) -> Bool {
    guard let left = fileSizes(a, limit: limit), let right = fileSizes(b, limit: limit) else { return false }
    return left == right
}
/// Whether everything in a is also in b, in the same place with the same size. b may hold more. Metadata only; gives up as sameFiles does.
func containedFiles(_ a: String, in b: String, limit: Int = 20_000) -> Bool {
    guard let files = fileSizes(a, limit: limit) else { return false }
    return files.allSatisfy { relative, size in
        var st = stat()
        guard lstat(relative.isEmpty ? b : b + "/" + relative, &st) == 0 else { return size == -2 }
        switch st.st_mode & S_IFMT { case S_IFREG: return size == Int64(st.st_size); case S_IFDIR: return size == -2; default: return false }
    }
}
/// Every entry in a file or folder by its place in it: a file's size, or -2 for a folder and -1 for anything else, such as a link.
/// Nil past the limit or when any part can't be read.
func fileSizes(_ root: String, limit: Int = 20_000) -> [String: Int64]? {
    var st = stat()
    guard lstat(root, &st) == 0 else { return nil }
    switch st.st_mode & S_IFMT {
    case S_IFREG: return ["": Int64(st.st_size)]
    case S_IFDIR: break
    default: return nil
    }
    // Folders count too, so an empty folder doesn't match a missing one.
    var files: [String: Int64] = [:], pending = [""]
    while let folder = pending.popLast() {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.isEmpty ? root : root + "/" + folder) else { return nil }
        for name in names where !name.hasSuffix(".DS_Store") {
            guard files.count < limit else { return nil }
            let relative = folder.isEmpty ? name : folder + "/" + name
            var entry = stat()
            guard lstat(root + "/" + relative, &entry) == 0 else { return nil }
            switch entry.st_mode & S_IFMT {
            case S_IFREG: files[relative] = Int64(entry.st_size)
            case S_IFDIR: files[relative] = -2; pending.append(relative)
            default: files[relative] = -1
            }
        }
    }
    return files
}

// MARK: - Inside big opaque folders

/// One part of a folder whose contents only make sense to its app: a virtual machine's disk image, or one Ollama model.
struct InsidePart: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let detail: String
    let bytes: Int64
    /// A Terminal command that removes just this part, when there's a safe one. Context Cleaner never runs it.
    var command: String? = nil
}
/// Allocated size of a file, or of everything inside a folder. Metadata only.
func allocatedSize(_ path: String) -> Int64 {
    var st = stat()
    guard lstat(path, &st) == 0 else { return 0 }
    guard (st.st_mode & S_IFMT) == S_IFDIR, let walker = FileManager.default.enumerator(atPath: path) else { return Int64(st.st_blocks) * 512 }
    var total = Int64(st.st_blocks) * 512
    while let relative = walker.nextObject() as? String {
        var entry = stat()
        if lstat(path + "/" + relative, &entry) == 0 { total += Int64(entry.st_blocks) * 512 }
    }
    return total
}
/// Text from Parallels' XML settings with its five escapes undone ("Chris&apos;s VMs" → "Chris's VMs").
private func xmlText(_ value: Substring) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
        .replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
}
/// The disks a Parallels machine uses, from its config.pvs: absolute paths to each .hdd. Read-only.
func parallelsDisks(_ pvm: String) -> [String] {
    guard let data = MetadataReader.data(pvm + "/config.pvs", preferences: Preferences()) else { return [] }
    var rest = Substring(String(decoding: data, as: UTF8.self)), disks: [String] = []
    while let open = rest.range(of: "<SystemName>"), let close = rest.range(of: "</SystemName>", range: open.upperBound..<rest.endIndex) {
        let value = xmlText(rest[open.upperBound..<close.lowerBound])
        if value.lowercased().hasSuffix(".hdd") { disks.append(normalized(value.hasPrefix("/") ? value : pvm + "/" + value)) }
        rest = rest[close.upperBound...]
    }
    return disks
}
/// Every disk the Parallels machines use, with the machine's name, and the machines running now (Parallels keeps a vm.lock
/// in a machine while it runs). Machines are those in ~/Parallels and any Parallels has registered elsewhere, from its list.
func parallelsMachines(home: String, registry: String = "/Library/Preferences/Parallels/vmdirectorylist.desktop.xml") -> (disks: [String: String], running: Set<String>) {
    let root = home + "/Parallels"
    var machines = Set(((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter { $0.hasSuffix(".pvm") }.map { root + "/" + $0 })
    if let data = MetadataReader.data(registry, preferences: Preferences()) {
        var rest = Substring(String(decoding: data, as: UTF8.self))
        while let open = rest.range(of: "<VmHome>"), let close = rest.range(of: "</VmHome>", range: open.upperBound..<rest.endIndex) {
            let config = xmlText(rest[open.upperBound..<close.lowerBound])
            let pvm = config.hasSuffix("/config.pvs") ? String(config.dropLast("/config.pvs".count)) : config
            if pvm.hasPrefix("/"), pvm.hasSuffix(".pvm"), FileManager.default.fileExists(atPath: pvm) { machines.insert(normalized(pvm)) }
            rest = rest[close.upperBound...]
        }
    }
    var disks: [String: String] = [:], running: Set<String> = []
    for pvm in machines {
        for disk in parallelsDisks(pvm) { disks[disk] = ((pvm as NSString).lastPathComponent as NSString).deletingPathExtension }
        if FileManager.default.fileExists(atPath: pvm + "/vm.lock") { running.insert(pvm) }
    }
    return (disks, running)
}
/// A disk a virtual machine uses that's in this folder, or that this folder is part of. Moving it breaks the machine.
func vmDisk(in path: String, disks: [String: String]) -> (disk: String, vm: String)? {
    disks.first { containsPath(path, $0.key) || containsPath($0.key, path) }.map { ($0.key, $0.value) }
}
/// How much Parallels' Reclaim Disk Space would free on a disk now: prl_disk_tool's estimate, which changes nothing.
/// Nil when Parallels' tool isn't there or doesn't answer in time.
func parallelsReclaimable(_ hdd: String) -> Int64? {
    let tool = "/Applications/Parallels Desktop.app/Contents/MacOS/prl_disk_tool"
    guard FileManager.default.isExecutableFile(atPath: tool) else { return nil }
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = ["compact", "-i", "--hdd", hdd]
    process.standardInput = FileHandle.nullDevice; process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    let pid = process.processIdentifier
    DispatchQueue.global().asyncAfter(deadline: .now() + 20) { [weak process] in if process?.isRunning == true { process?.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 22) { [weak process] in if process?.isRunning == true { kill(pid, SIGKILL) } }
    let data = readAll(pipe)
    process.waitUntilExit()
    guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
    return compactEstimate(String(decoding: data, as: UTF8.self))
}
/// Bytes compacting frees, from prl_disk_tool compact --info: allocated blocks no longer used.
func compactEstimate(_ text: String) -> Int64? {
    func value(_ label: String) -> Int64? {
        text.split(whereSeparator: \.isNewline).first { $0.contains(label + ":") }
            .flatMap { $0.split(separator: ":").last.flatMap { Int64($0.trimmingCharacters(in: .whitespaces)) } }
    }
    guard let sector = value("Sector size"), let block = value("Block size"), let allocated = value("Allocated blocks"), let used = value("Used blocks"),
          sector > 0, block > 0, allocated >= used else { return nil }
    return (allocated - used) * block * sector
}
/// True when a Parallels disk holds a BitLocker volume. Then nothing on this Mac, Parallels' estimate included, can tell which
/// space Windows uses. Reads the image's header, block table and each partition's first bytes; changes nothing.
func bitLockerDisk(_ hdd: String) -> Bool {
    // A machine with snapshots has one layer per snapshot; any of them may hold the partitions' first sectors.
    ((try? FileManager.default.contentsOfDirectory(atPath: hdd)) ?? []).filter { $0.hasSuffix(".hds") }.contains { bitLockerLayer(hdd + "/" + $0) }
}
private func bitLockerLayer(_ image: String) -> Bool {
    guard let file = FileHandle(forReadingAtPath: image) else { return false }
    defer { try? file.close() }
    func read(_ offset: UInt64, _ count: Int) -> [UInt8] {
        guard (try? file.seek(toOffset: offset)) != nil, let data = try? file.read(upToCount: count), data.count == count else { return [] }
        return [UInt8](data)
    }
    func number(_ bytes: [UInt8], _ at: Int, _ size: Int) -> UInt64 { (0..<size).reduce(UInt64(0)) { $0 | UInt64(bytes[at + $1]) << (8 * $1) } }
    let header = read(0, 64)
    guard header.count == 64 else { return false }
    let magic = String(decoding: header[0..<16], as: UTF8.self)
    // Parallels' expanding format: a block table of sector offsets, 0 for blocks never written.
    guard magic == "WithoutFreeSpace" || magic == "WithouFreSpacExt" else { return false }
    let tracks = number(header, 0x1c, 4), entries = Int(number(header, 0x20, 4))
    guard tracks > 0, entries > 0, entries <= 1 << 24 else { return false }
    let table = read(64, entries * 4)
    guard table.count == entries * 4 else { return false }
    let block = tracks * 512, multiplier = magic == "WithouFreSpacExt" ? tracks : 1
    func disk(_ offset: UInt64, _ count: Int) -> [UInt8] {
        let index = Int(offset / block)
        guard index < entries, offset % block + UInt64(count) <= block else { return [] }
        let entry = number(table, index * 4, 4)
        return entry == 0 ? [UInt8](repeating: 0, count: count) : read(entry * multiplier * 512 + offset % block, count)
    }
    func encrypted(_ sector: UInt64) -> Bool { disk(sector * 512, 11).elementsEqual([0xEB, 0x58, 0x90] + Array("-FVE-FS-".utf8)) }
    let gpt = disk(512, 512)
    if gpt.count == 512, gpt[0..<8].elementsEqual("EFI PART".utf8) {
        let first = number(gpt, 0x48, 8), count = min(Int(number(gpt, 0x50, 4)), 128), size = Int(number(gpt, 0x54, 4))
        guard (128...1024).contains(size) else { return false }
        for index in 0..<count {
            let entry = disk(first * 512 + UInt64(index * size), size)
            guard entry.count == size, entry[0..<16].contains(where: { $0 != 0 }) else { continue }
            if encrypted(number(entry, 32, 8)) { return true }
        }
        return false
    }
    // An older machine that starts Windows the BIOS way keeps four partition entries in its first sector instead.
    let mbr = disk(0, 512)
    guard mbr.count == 512, mbr[510] == 0x55, mbr[511] == 0xAA else { return false }
    return (0..<4).contains { index in
        let type = mbr[446 + index * 16 + 4]
        return type != 0 && type != 0xEE && encrypted(number(mbr, 446 + index * 16 + 8, 4))
    }
}
/// A Parallels machine's id when it runs Windows (OsType 8 in its config.pvs), so Parallels Tools can be asked what's inside.
func parallelsWindowsID(_ pvm: String) -> String? {
    guard let data = MetadataReader.data(pvm + "/config.pvs", preferences: Preferences()) else { return nil }
    let text = String(decoding: data, as: UTF8.self)
    guard text.contains("<OsType>8</OsType>"), let open = text.range(of: "<VmUuid>"),
          let close = text.range(of: "</VmUuid>", range: open.upperBound..<text.endIndex) else { return nil }
    let id = text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    return !id.isEmpty && id.allSatisfy({ $0.isHexDigit || "{}-".contains($0) }) ? id : nil
}
/// Run inside Windows by Look Inside Windows: the size and creation date of everything at the top of each fixed drive and in
/// each user's folder, and Windows Update's downloads. robocopy /L only lists; nothing is copied, changed or deleted. Its
/// summary is read by position (folders, files, bytes), since its labels are translated in other languages.
let windowsLookScript = #"""
[Console]::OutputEncoding=[Text.Encoding]::UTF8;$ProgressPreference='SilentlyContinue';$ErrorActionPreference='SilentlyContinue'
function S($p){$l=@(robocopy $p NUL /L /S /NJH /BYTES /NFL /NDL /NC /XJ /R:0 /W:0 /MT:16|?{$_ -match '^\s*[^:]+:\s+\d+\s+\d+'});if($l.Count -ge 3){(($l[2] -split ':',2)[1].Trim() -split '\s+')[0]}else{0}}
$i=@(Get-Volume|?{$_.DriveType -eq 'Fixed' -and $_.DriveLetter}|%{gci -Force -LiteralPath "$($_.DriveLetter):\"})+@(gci -Force -Directory C:\Users|?{!($_.Attributes -band 1024)}|%{gci -Force -LiteralPath $_.FullName})+@(gi -Force C:\Windows\SoftwareDistribution\Download)
$i|?{!($_.Attributes -band 1024)}|%{$s=if($_.PSIsContainer){S $_.FullName}else{$_.Length};"$s|$($_.CreationTime.ToString('s'))|$($_.FullName)"}
'cc-end'
"""#
/// Windows itself, the apps installed in it and their data: shown by Look Inside Windows, but not counted as yours.
func windowsOwn(_ path: String) -> Bool {
    let key = path.lowercased()
    return ["c:\\windows", "c:\\program files", "c:\\program files (x86)", "c:\\program files (arm)", "c:\\programdata"].contains(key)
        || key.hasPrefix("c:\\windows\\") || (key.hasPrefix("c:\\users\\") && key.hasSuffix("\\appdata"))
}
/// Space in Look Inside Windows' answer outside Windows, its apps and their data: what you or your tools put there.
func outsideWindows(_ parts: [InsidePart]) -> Int64 {
    parts.filter { !windowsOwn($0.name) }.reduce(0) { $0 + $1.bytes }
}
/// The biggest folders and files in Look Inside Windows' answer, from lines of "bytes|2026-10-03T13:27:00|C:\path".
/// Windows' own swap files are left out, and C:\Users, whose folders are listed one by one.
func windowsFolderParts(_ output: String, now: Date = Date()) -> [InsidePart] {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    let skipped: Set<String> = ["c:\\users", "c:\\pagefile.sys", "c:\\hiberfil.sys", "c:\\swapfile.sys"]
    var seen = Set<String>()
    return output.split(whereSeparator: \.isNewline).compactMap { line -> InsidePart? in
        let fields = line.split(separator: "|", maxSplits: 2).map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count == 3, let bytes = Int64(fields[0]), bytes >= 256 * 1_048_576, fields[2].count > 3 else { return nil }
        let key = fields[2].lowercased()
        guard !skipped.contains(key), seen.insert(key).inserted else { return nil }
        let detail = key == "c:\\windows\\softwaredistribution\\download" ? "Windows Update's downloads. Disk Cleanup › Clean up system files › Windows Update Cleanup removes them."
            : key.hasPrefix("c:\\users\\") && key.hasSuffix("\\appdata") ? "Apps' settings and caches for this user. Clean them up in each app, or with Disk Cleanup."
            : windowsOwn(key) ? "Windows and the apps installed in it" : "Created " + ageText(format.date(from: fields[1]), now: now)
        return InsidePart(name: fields[2], detail: detail, bytes: bytes)
    }.sorted { $0.bytes > $1.bytes }.prefix(25).map { $0 }
}
/// Whether Look Inside Windows' script ran to its last line. Without that, whatever came back is incomplete.
func windowsLookFinished(_ output: String) -> Bool {
    output.split(whereSeparator: \.isNewline).last?.trimmingCharacters(in: .whitespaces) == "cc-end"
}
/// Windows' biggest folders in a running Parallels machine, asked through Parallels Tools (prlctl exec), or why it couldn't ask.
/// Reads sizes only and saves nothing.
func windowsFolders(machine id: String, now: Date = Date()) -> (parts: [InsidePart], problem: String?) {
    let tool = "/Applications/Parallels Desktop.app/Contents/MacOS/prlctl"
    guard FileManager.default.isExecutableFile(atPath: tool) else { return ([], "Parallels Desktop isn't in Applications, so the machine can't be asked.") }
    var utf16 = Data()
    for unit in windowsLookScript.utf16 { utf16.append(UInt8(unit & 0xff)); utf16.append(UInt8(unit >> 8)) }
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = ["exec", id, "powershell", "-NoProfile", "-NonInteractive", "-EncodedCommand", utf16.base64EncodedString()]
    process.standardInput = FileHandle.nullDevice; process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return ([], "Parallels couldn't be started to ask the machine.") }
    let pid = process.processIdentifier
    DispatchQueue.global().asyncAfter(deadline: .now() + 300) { [weak process] in if process?.isRunning == true { process?.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 305) { [weak process] in if process?.isRunning == true { kill(pid, SIGKILL) } }
    let data = readAll(pipe)
    process.waitUntilExit()
    let output = String(decoding: data, as: UTF8.self)
    if process.terminationReason == .exit, process.terminationStatus == 0, windowsLookFinished(output) { return (windowsFolderParts(output, now: now), nil) }
    if process.terminationReason == .uncaughtSignal { return ([], "Windows took longer than 5 minutes to answer. Try again once it's idle.") }
    return ([], "Parallels couldn't run it inside Windows. Make sure Windows has finished starting and Parallels Tools are installed, then try again.")
}
/// What's inside a Parallels virtual machine (.pvm): its disks and snapshots, suspended memory and logs, and how much
/// Reclaim Disk Space would free. Metadata and Parallels' own estimate only.
func parallelsParts(_ pvm: String) -> [InsidePart] {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: pvm) else { return [] }
    var parts: [InsidePart] = []
    var memory: Int64 = 0, logs: Int64 = 0
    // Parallels holds a running machine's disks; it's only asked about them while the machine is stopped or suspended.
    let running = FileManager.default.fileExists(atPath: pvm + "/vm.lock")
    var bitLockerSaid = false
    func reclaimNote(_ hdd: String) -> String {
        if bitLockerDisk(hdd) {
            defer { bitLockerSaid = true }
            return bitLockerSaid ? " Encrypted with BitLocker too; the same steps free it." : " Windows encrypts it with BitLocker, so nothing on this Mac, Parallels included, can tell how much of it is free. Delete files inside Windows, then run Optimize Drives there, and Parallels gives that space back right away."
        }
        if running { return " Shut the machine down or suspend it to see how much Reclaim Disk Space would free." }
        guard let free = parallelsReclaimable(hdd) else { return " Files you delete inside the machine come back to this Mac only after Parallels › Reclaim Disk Space." }
        if free >= 512 * 1_048_576 { return " Reclaim Disk Space in Parallels frees about \(byteLabel(free)) now." }
        return " Everything on it is in use inside the machine, so Reclaim Disk Space frees nothing yet. Delete files inside the machine first, then Reclaim Disk Space."
    }
    let disks = parallelsDisks(pvm)
    for name in names {
        let path = pvm + "/" + name, lower = name.lowercased()
        if lower.hasSuffix(".hdd") {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
            let snapshots = max(0, files.filter { $0.hasSuffix(".hds") }.count - 1)
            parts.append(InsidePart(name: "Disk image" + (snapshots > 0 ? " and \(snapshots) \(snapshots == 1 ? "snapshot" : "snapshots")" : ""),
                                    detail: (snapshots > 0 ? "The virtual drive. Each snapshot keeps an extra layer; delete old ones in Parallels › Manage Snapshots." : "The virtual drive.") + reclaimNote(path),
                                    bytes: allocatedSize(path)))
        } else if lower.hasSuffix(".mem") || lower.hasSuffix(".sav") {
            memory += allocatedSize(path)
        } else if lower.hasSuffix(".log") {
            logs += allocatedSize(path)
        }
    }
    // A disk kept in another folder is counted there, not in the machine, so it's easy to miss.
    for disk in disks where !containsPath(pvm, disk) && FileManager.default.fileExists(atPath: disk) {
        let folder = abbreviatedPath((disk as NSString).deletingLastPathComponent)
        parts.append(InsidePart(name: "Disk " + (disk as NSString).lastPathComponent,
                                detail: "A drive this machine uses, kept in \(folder) and counted there. Moving that folder to the Trash breaks the machine; remove the drive in Parallels › Configure › Hardware first." + reclaimNote(disk),
                                bytes: allocatedSize(disk)))
    }
    if memory > 0 { parts.append(InsidePart(name: "Suspended memory", detail: "Saved when the machine was suspended. Shut it down from inside instead of suspending it, and this goes.", bytes: memory)) }
    if logs > 0 { parts.append(InsidePart(name: "Logs", detail: "Parallels' own logs.", bytes: logs)) }
    return parts.sorted { $0.bytes > $1.bytes }
}
/// The models in an Ollama models folder, from their manifests: name, size and the command that removes each.
/// A layer two models share is only freed when both go, so those are marked. Reads small JSON files only.
func ollamaModels(_ models: String, now: Date = Date()) -> [InsidePart] {
    let root = models + "/manifests"
    guard let walker = FileManager.default.enumerator(atPath: root) else { return [] }
    struct Manifest: Decodable { struct Layer: Decodable { let digest: String; let size: Int64 }; let layers: [Layer]; let config: Layer? }
    var found: [(name: String, layers: [Manifest.Layer], date: Date?)] = []
    while let relative = walker.nextObject() as? String {
        let parts = relative.split(separator: "/").map(String.init)
        guard parts.count >= 4, !parts.last!.hasPrefix("."), let data = MetadataReader.data(root + "/" + relative, preferences: Preferences()),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { continue }
        // registry/namespace/model/tag; the default registry and "library" are left out of the name, as ollama list shows it.
        let tag = parts[parts.count - 1], model = parts[parts.count - 2], namespace = parts[parts.count - 3], registry = parts[0]
        var name = (namespace == "library" ? "" : namespace + "/") + model + ":" + tag
        if registry != "registry.ollama.ai" { name = registry + "/" + namespace + "/" + model + ":" + tag }
        let date = try? FileManager.default.attributesOfItem(atPath: root + "/" + relative)[.modificationDate] as? Date
        found.append((name, manifest.layers + [manifest.config].compactMap { $0 }, date))
    }
    var uses: [String: Int] = [:]
    for model in found { for layer in Set(model.layers.map(\.digest)) { uses[layer, default: 0] += 1 } }
    return found.map { model in
        let total = model.layers.reduce(Int64(0)) { $0 + $1.size }
        let shared = model.layers.filter { (uses[$0.digest] ?? 0) > 1 }.reduce(Int64(0)) { $0 + $1.size }
        var detail = model.date.map { "Downloaded " + ageText($0, now: now) } ?? "Downloaded model"
        // Only worth saying when it changes what removing it frees.
        if shared >= 100 * 1_048_576 { detail += " · shares \(byteLabel(shared)) with another model, freed only when both go" }
        let quoted = model.name.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ":./-_".unicodeScalars.contains($0)) }) ? model.name : shellQuoted(model.name)
        return InsidePart(name: model.name, detail: detail, bytes: total, command: "ollama rm " + quoted)
    }.sorted { $0.bytes > $1.bytes }
}
/// The parts worth naming inside a folder, when Context Cleaner knows its layout.
func insideParts(_ path: String) -> [InsidePart] {
    if path.hasSuffix(".pvm") { return parallelsParts(path) }
    if path.hasSuffix("/.ollama/models") { return ollamaModels(path) }
    return []
}

// MARK: - Codex worktrees

/// Where a Codex task left something: "scratch", "private" (kept out of git), "work" or "work-…". Nil for the folder itself.
func codexScratchArea(_ path: String) -> String? {
    guard let range = path.range(of: "/.codex/", options: .backwards) else { return nil }
    let parts = path[range.upperBound...].split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count >= 2, !parts[1].isEmpty else { return nil }
    let area = String(parts[0])
    // A visualization folder counts at a task's own folder: visualizations/<year>/<month>/<day>/<task>.
    if area == "visualizations" { return parts.count >= 5 && !parts[4].isEmpty ? area : nil }
    return ["scratch", "private", "work"].contains(area) || area.hasPrefix("work-") || isCodexTaskArea(area) ? area : nil
}
/// A folder a Codex task made right in ~/.codex for one job, beside Codex's own folders: release-work,
/// issue-investigations, tribespad-release-evidence.
func isCodexTaskArea(_ name: String) -> Bool {
    let lower = name.lowercased()
    return ["release", "investigation", "evidence", "triage", "validation"].contains { lower.contains($0) }
}
/// Space Codex tasks leave behind: scratch, private work and work folders.
func isCodexScratch(_ path: String) -> Bool { codexScratchArea(path) != nil }
/// The answer for a folder a Codex task made in your home folder. Never Safe whole: it may hold the only copy of
/// something, and a command never moves a folder directly in your home folder. What inside has sat untouched is
/// offered in Free Up Space, item by item.
func codexHomeAdvice(_ m: FolderMeasurement, backups: Bool) -> Advice {
    let what = describeFolder(name: URL(fileURLWithPath: m.profile.path).lastPathComponent, children: m.contents?.children ?? [])
    var a = Advice(verdict: .check,
                   reason: (backups ? "Backups a Codex task saved in your home folder. They may be the only copies." : "A folder a Codex task made in your home folder. Codex doesn't remove it when the task ends.") + (what.map { " " + $0 } ?? ""),
                   howTo: "Free Up Space lists what inside has sat untouched, item by item" + (backups ? ", and never ticks a backup for you" : "") + ". To remove the whole folder, look inside, then move it to the Trash in Finder.",
                   command: nil, lastUsed: m.latestModifiedAt)
    a.short = backups ? "Backups by Codex" : "Made by Codex"
    return a
}
/// What a folder is, read from its name and what's inside, for folders no rule describes:
/// "A release check of BlueWake 0.12: test copies, logs and results." Nil when nothing useful can be said.
func describeFolder(name: String, children: [ChildSummary]) -> String? {
    let lower = name.lowercased()
    let names = Set(children.map { $0.name.lowercased() })
    // Wine and CrossOver keep a Windows drive in a folder with drive_c and the registry files beside it.
    if names.contains("drive_c") && (names.contains("system.reg") || names.contains("user.reg")) {
        return "A Wine bottle: a Windows drive (drive_c) for running Windows programs on this Mac."
    }
    // "BlueWake-0.12-check": a release check, such as PadMint's player check.
    if lower.hasSuffix("-check") || lower.hasSuffix("-checks") || names.contains(where: { $0.hasPrefix("player-check") }) {
        let base = lower.hasSuffix("-checks") ? String(name.dropLast(7)) : lower.hasSuffix("-check") ? String(name.dropLast(6)) : ""
        return "A release check" + (base.isEmpty ? "" : " of " + nameAndVersionText(base)) + ": test copies, logs and results."
    }
    let folders = children.filter(\.directory)
    if lower.contains("backup"), !folders.isEmpty {
        let newest = folders.compactMap(\.modifiedAt).max()
        return "\(folders.count) \(folders.count == 1 ? "backup" : "backups")" + (newest.map { ", the newest from " + $0.formatted(.dateTime.month(.abbreviated).day().year()) } ?? "")
            + ". Before removing one, make sure the files are somewhere else too."
    }
    // Otherwise, what most of the space is.
    let sorted = children.filter { $0.name != ".DS_Store" }.sorted { $0.bytes > $1.bytes }
    let total = sorted.reduce(Int64(0)) { $0 + $1.bytes }
    guard total >= 100 << 20, let top = sorted.first else { return nil }
    if top.bytes * 10 >= total * 6 { return "Mostly \(top.name) (\(byteLabel(top.bytes)))." }
    return "Mostly " + sorted.prefix(2).map { "\($0.name) (\(byteLabel($0.bytes)))" }.joined(separator: " and ") + "."
}
/// "BlueWake-0.12" → "BlueWake 0.12", "kartpad-v0.7.9" → "kartpad v0.7.9"; other names have dashes read as spaces.
func nameAndVersionText(_ name: String) -> String {
    if let dash = name.lastIndex(of: "-") {
        let version = name[name.index(after: dash)...]
        if version.range(of: "^v?[0-9]+(\\.[0-9]+)*$", options: .regularExpression) != nil { return String(name[..<dash]) + " " + version }
    }
    return name.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
}
/// An item in the Android SDK that Android Studio or Gradle downloads again: ("system-images", …) or ("ndk", …).
func androidSDKItem(_ path: String) -> (kind: String, sdk: String)? {
    guard let range = path.range(of: "/Library/Android/sdk/") else { return nil }
    let parts = path[range.upperBound...].split(separator: "/")
    guard parts.count == 2, ["system-images", "ndk"].contains(parts[0]) else { return nil }
    return (String(parts[0]), String(path[..<range.upperBound].dropLast()))
}
/// The emulators whose settings name this system image (~/.android/avd/NAME.avd/config.ini, image.sysdir.1).
/// An emulator whose settings can't be read counts as using it.
func emulatorsUsing(_ image: String, avdRoot: String) -> [String] {
    let api = (image as NSString).lastPathComponent
    let avds = ((try? FileManager.default.contentsOfDirectory(atPath: avdRoot)) ?? []).filter { $0.hasSuffix(".avd") }.sorted()
    return avds.filter { avd in
        let config = avdRoot + "/" + avd + "/config.ini"
        guard FileManager.default.fileExists(atPath: config) else { return false }   // no settings: it can't start at all
        guard let text = try? String(contentsOfFile: config, encoding: .utf8) else { return true }
        return text.split(whereSeparator: \.isNewline).contains { line in
            line.hasPrefix("image.sysdir.") && line.split(separator: "=", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces).hasPrefix("system-images/" + api + "/") } == true
        }
    }.map { String($0.dropLast(4)) }
}
/// One game version PadMint downloaded and built: ~/.padmint/games/kartpad-v0.7.9.
func isPadMintGame(_ path: String) -> Bool { (path as NSString).deletingLastPathComponent.hasSuffix("/.padmint/games") }
/// "kartpad-v0.7.9" → ("kartpad", [0, 7, 9]).
func nameAndVersion(_ name: String) -> (name: String, version: [Int])? {
    guard let range = name.range(of: "-v", options: .backwards) else { return nil }
    let parts = name[range.upperBound...].split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
    guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
    return (String(name[..<range.lowerBound]), parts.compactMap { $0 })
}
/// A folder from Everything else Context Cleaner can scan item by item: in your home folder, not a projects folder
/// (each project there is already looked at), and where every item inside could go in a Trash command.
func mayItemize(_ path: String, home: String) -> Bool {
    guard path.hasPrefix(home + "/"), pathFitsCommand(path + "/item", home: home, temporary: []) else { return false }
    let relative = String(path.dropFirst(home.count + 1)), first = String(relative.split(separator: "/").first ?? "")
    // Apps keep their own libraries and data here; they're managed in the apps.
    let appData = ["Library/Application Support", "Library/Containers", "Library/Group Containers", "Library/Mail", "Library/Messages"]
    return !Coverage.projectRoots.contains(first) && relative != "Library" && !appData.contains { relative == $0 || relative.hasPrefix($0 + "/") }
}
/// A library an app manages as one item (Photos, Music, iMovie, Final Cut): never a Trash suggestion.
func isAppLibrary(_ name: String) -> Bool {
    let n = name.lowercased()
    return [".photoslibrary", ".musiclibrary", ".imovielibrary", ".fcpbundle", ".tvlibrary", ".aplibrary", ".migratedphotolibrary"].contains { n.hasSuffix($0) }
}
/// The newest folder beside this one with the same name and a higher version: "kartpad-v0.7.9" for kartpad-v0.7.8.
func newerVersionBeside(_ path: String) -> String? {
    let url = URL(fileURLWithPath: path)
    guard let mine = nameAndVersion(url.lastPathComponent),
          let siblings = try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path) else { return nil }
    return siblings.compactMap { name in nameAndVersion(name).map { (name, $0) } }
        .filter { $0.1.name == mine.name && mine.version.lexicographicallyPrecedes($0.1.version) }
        .max { $0.1.version.lexicographicallyPrecedes($1.1.version) }?.0
}
/// A whole Codex worktree folder: ~/.codex/worktrees/<name>, one task's copy of a project.
func isWorktreeFolder(_ path: String) -> Bool {
    guard let range = path.range(of: "/.codex/worktrees/") else { return false }
    let name = path[range.upperBound...]
    return !name.isEmpty && !name.contains("/")
}
/// The repository in a worktree folder: the folder itself, or the one repository it wraps (name/repo/.git, beside
/// Codex's .codex-worktree-name marker). Nil when there is none, more than one, or other files sit beside it.
func worktreeRepository(_ folder: String) -> String? {
    var st = stat()
    if lstat(folder + "/.git", &st) == 0 { return folder }
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return nil }
    let others = names.filter { ![".codex-worktree-name", ".DS_Store"].contains($0) }
    guard others.count == 1, lstat(folder + "/" + others[0] + "/.git", &st) == 0 else { return nil }
    return folder + "/" + others[0]
}
/// What git said about a worktree folder.
enum WorktreeGit: Equatable { case unread, noRepository, read(RepoBackup) }
extension RepoBackup {
    /// Nothing in the folder exists only there: every change committed, its commits kept (in its repository or pushed),
    /// no other worktree depending on it, its repository still on disk, and nothing ignored but build output, caches
    /// and exact copies. The test for a Clean worktree, read again just before a command is copied.
    var keepsEverything: Bool {
        guard changes == 0, backedUp, worktrees == 0, unkeptIgnored.isEmpty else { return false }
        // A worktree whose repository can't be named isn't known to keep anything.
        return mainRepository.map { FileManager.default.fileExists(atPath: $0) } ?? !isWorktree
    }
}
/// The answer for a whole worktree folder. It's only Safe or Rebuildable when nothing in it exists only here:
/// every change committed, its commits on a branch of the main repository (or pushed), no other worktree depending
/// on it, and git ignoring nothing but build output and caches.
func worktreeAdvice(_ m: FolderMeasurement, _ git: WorktreeGit, now: Date = Date()) -> Advice {
    var backup: RepoBackup?
    if case .read(let b) = git { backup = b }
    let lastUsed = [m.latestModifiedAt, backup?.lastActivity].compactMap { $0 }.max()
    func answer(_ verdict: Verdict, _ short: String, _ reason: String, _ howTo: String) -> Advice {
        var a = Advice(verdict: verdict, reason: reason, howTo: howTo, command: nil, lastUsed: lastUsed)
        a.short = short
        if let backup { a.evidence = ["Git: " + backup.line + "."] }
        return a
    }
    let look = "Open it in Finder and keep what you need. Its build folders are listed on their own."
    guard let b = backup else {
        if git == .unread { return answer(.check, "Checking git…", "A Codex worktree. Checking what git has of it before answering.", look) }
        return answer(.check, "No single repository", "A Codex worktree folder without one git repository in it, so git can't say what exists only here.", look)
    }
    if let main = b.mainRepository, !FileManager.default.fileExists(atPath: main) {
        return answer(.check, "Repository gone", "The repository this worktree belongs to is gone, so its files may be the only copy.", look)
    }
    if b.isWorktree && b.mainRepository == nil {
        return answer(.check, "Repository unknown", "Git didn't say which repository this worktree belongs to, so whether its commits are kept there is unknown.", look)
    }
    guard let changes = b.changes else { return answer(.check, "Git didn't answer", "Git couldn't read this worktree in time, so what exists only here is unknown.", look) }
    if changes > 0 { return answer(.check, "\(changes) not committed", "\(changes) \(changes == 1 ? "file isn't" : "files aren't") committed. They exist only in this folder.", "Commit or copy what you need, then move it to the Trash. " + look) }
    guard b.backedUp, b.worktrees == 0 else { return answer(.check, "Not backed up", b.line + ".", look) }
    guard b.unkeptIgnored.isEmpty else {
        let shown = b.unkeptIgnored.prefix(3).joined(separator: ", ") + (b.unkeptIgnored.count > 3 ? " and \(b.unkeptIgnored.count - 3) more" : "")
        return answer(.check, "Holds files git doesn't keep", "Everything is committed, but git doesn't keep \(shown). Those exist only here.", "Look at those first. " + look)
    }
    let repo = b.mainRepository.map { URL(fileURLWithPath: $0).lastPathComponent } ?? m.profile.displayName
    let kept = b.isWorktree ? "Every change is committed and stays in \(repo)" + (b.branch.map { " on \($0)" } ?? "") : "Every change is committed and pushed"
    let copies = b.copiedIgnored.isEmpty ? "" : " Its " + b.copiedIgnored.prefix(3).map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }.joined(separator: ", ")
        + (b.copiedIgnored.count > 3 ? " and \(b.copiedIgnored.count - 3) more" : "") + " match \(repo)'s, file for file."
    let how = "Move it to the Trash. The command also tells git the worktree is gone, so the branch is free to use again."
    let idle = lastUsed.map { now.timeIntervalSince($0) / 86400 } ?? .infinity
    if idle >= 7 { return answer(.safe, "Clean worktree", kept + ". Only build output and caches go with it." + copies, how) }
    return answer(.rebuild, "Clean worktree", kept + ". Only build output and caches go with it; you'd need a new worktree and a fresh build to work here again." + copies, how)
}
/// Projects that are fully backed up and haven't been touched in a while: the ones you can remove and clone again.
func idleBackedUp(_ items: [ElsewhereItem], now: Date = Date(), days: Double = 30) -> [ElsewhereItem] {
    items.filter { item in
        guard item.backup?.removable == true, let used = item.lastUsed else { return false }
        return now.timeIntervalSince(used) >= days * 86400
    }
}
/// What a place outside the scanned folders is, in a sentence, when Context Cleaner knows.
func elsewhereAbout(_ path: String, home: String) -> String? {
    let relative = path.hasPrefix(home + "/") ? String(path.dropFirst(home.count + 1)) : path
    let known: [String: String] = [
        "/Applications": "Apps for everyone on this Mac. Uninstall ones you don't use.",
        "Applications": "Apps installed just for you. Uninstall ones you don't use.",
        "GitHub": "Your projects: source, git history and assets. Open it to see which are backed up. Build folders inside are scanned separately.",
        "Developer": "Your projects: source, git history and assets. Open it to see which are backed up. Build folders inside are scanned separately.",
        ".codex": "Codex's own folder. Open it to see its parts. Conversations, scratch, backups, tasks and worktrees are scanned separately; this is the rest, such as its databases and logs.",
        ".codex/worktrees": "Codex's copies of your projects, one per task. They're scanned separately, each judged by git.",
        ".ollama": "Ollama. Its models are scanned separately; this is the rest.",
        ".gemini": "Gemini CLI and Antigravity: settings, history, browser profiles and copies of Antigravity's data.",
        ".gemini/antigravity-backup": "A backup of Antigravity's data. If Antigravity works, you likely don't need it.",
        ".android": "Android Emulator settings and logs. The virtual devices are scanned separately.",
        "Library/Android": "The Android SDK: system images, NDKs, platforms and build tools. Remove old versions in Android Studio › Settings › Android SDK.",
        "Library/Android/sdk": "The Android SDK. Remove old versions in Android Studio › Settings › Android SDK.",
        "Library/Android/sdk/system-images": "Emulator system images. Remove ones no device uses in Android Studio's SDK settings.",
        "Library/Android/sdk/ndk": "Android NDK versions. Projects download the one they need, so old ones can go.",
        "models": "Model files you downloaded yourself.",
        "ComfyUI-Shared": "ComfyUI models and the images it made.",
        ".rustup": "Rust toolchains. rustup toolchain list shows them; rustup toolchain uninstall removes one.",
        ".cargo": "Rust packages and tools installed with cargo.",
        ".nuget": ".NET's package cache. dotnet nuget locals all --clear empties it; builds download again.",
        ".m2": "Maven's Java package cache. Builds download again what they need.",
        ".npm": "npm's own folder. Its download cache and npx installs are scanned separately.",
        ".bun": "Bun and its package cache.",
        "go": "Go's own folder: tools installed with go install. Its module cache is scanned separately.",
        ".nvm": "Node.js versions installed with nvm. nvm ls shows them; nvm uninstall removes one.",
        ".pyenv": "Python versions installed with pyenv.",
        ".conda": "Conda environments. conda env list shows them.",
        "miniconda3": "Miniconda and its environments. conda env list shows them.",
        "anaconda3": "Anaconda and its environments. conda env list shows them.",
        "miniforge3": "Miniforge and its environments. conda env list shows them.",
        ".docker": "Docker settings and build data. Docker's disk is scanned separately.",
        ".cache": "Caches from command-line tools, which recreate them. The uv, Hugging Face and LM Studio caches are scanned separately.",
        ".vscode": "VS Code extensions and settings.",
        ".cursor": "Cursor extensions and settings.",
        ".gradle": "Gradle's home. Its caches are scanned separately; the rest is wrapper downloads and daemons.",
        "Movies": "Your movies and screen recordings, including iMovie and Final Cut libraries.",
        "Pictures": "Your pictures, including the Photos library.",
        "Music": "Your music, and GarageBand or Logic projects.",
        "Documents": "Your documents. Codex task outputs inside are scanned separately.",
        "Desktop": "Files on your desktop.",
        "Library/Containers": "Data for App Store apps and other sandboxed apps.",
        "Library/Group Containers": "Data apps share with each other, such as Office and Messages.",
        "Library/Application Support": "Data for apps. The apps Context Cleaner knows are scanned separately.",
        "Library/Caches": "App caches. Apps recreate them; quit an app before removing its cache.",
        "Library/Developer": "Xcode data not scanned separately, such as archives and device logs.",
        "Library/Developer/Xcode/Archives": "Builds you archived for release. Keep the ones you may need to read crash reports.",
        "Library/Messages": "Your Messages history and attachments.",
        "Library/Mail": "Your Mail messages and attachments.",
        "Library/Logs": "Logs from apps and macOS.",
    ]
    if let text = known[relative] { return text }
    let name = relative.split(separator: "/").last.map(String.init) ?? relative
    if name.lowercased().contains("backup") { return "Backups you made. Before removing one, make sure the files are somewhere else too." }
    if name.hasSuffix(".app") { return "An app. Uninstall it if you don't use it." }
    return nil
}

/// Share of the disk in use, never rounded up to a full disk: 18 GiB free on 3.6 TiB reads "99.5%", not "100%".
func usedPercentText(_ fraction: Double) -> String {
    let clamped = min(max(fraction, 0), 1)
    let digits = clamped >= 0.99 && clamped < 1 ? 1 : 0
    let scale = digits == 1 ? 1000.0 : 100.0
    let value = (clamped * scale).rounded(.down) / scale
    return value.formatted(.percent.precision(.fractionLength(digits)))
}


// MARK: - Where the space went

/// One place's share of a change in used space: a Coverage place such as "Codex · Worktrees", or an app.
struct SpaceChange: Identifiable, Equatable {
    var id: String { title }
    let title: String
    var bytes: Int64 = 0
    /// Folders in this place that were created inside the span; their whole size counts as growth.
    var newFolders = 0
    /// Folders in this place that were removed inside the span; their whole size counts as space freed.
    var removedFolders = 0
    /// Biggest contributors, largest first: display name and change.
    var examples: [(name: String, path: String, bytes: Int64)] = []
    static func == (a: SpaceChange, b: SpaceChange) -> Bool { a.title == b.title && a.bytes == b.bytes && a.newFolders == b.newFolders && a.removedFolders == b.removedFolders }
}
/// Splits growth since from across places. A folder counts if it was scanned before from (the change since),
/// or was created after from (its whole size). Folders first scanned later but older than from are unknown and skipped.
/// A folder in removed, gone from disk now, counts as freed (its size before from) if a scan saw it inside the span.
/// Nested folders count once, through their outermost folder that has sizes for the span.
func spaceChanges(history: [String: [HistoryPoint]], latest: [FolderMeasurement], created: [String: Date], from: Date, to: Date? = nil, removed: Set<String> = [], home: String) -> [SpaceChange] {
    let measured = latest.filter { ($0.state == .measured && $0.allocatedBytes != nil) || removed.contains($0.profile.path) }.sorted { $0.profile.path.utf8.count < $1.profile.path.utf8.count }
    var accepted: Set<String> = []
    var groups: [String: SpaceChange] = [:]
    for item in measured {
        let path = normalized(item.profile.path)
        guard !hasAncestor(in: accepted, path) else { continue }
        let points = history[item.profile.path] ?? []
        let gone = removed.contains(item.profile.path)
        // The size at the end of the span: the latest scan, or the last scan before the span ended.
        var now = gone ? 0 : item.allocatedBytes ?? 0
        if gone {
            // Removed inside the span only if a scan saw it after the span began.
            guard points.contains(where: { $0.date >= from && $0.bytes != nil }) else { continue }
        } else if let to, item.observedAt > to {
            guard let atEnd = points.last(where: { $0.date <= to && $0.bytes != nil })?.bytes else { continue }
            now = atEnd
        }
        var delta: Int64, isNew = false
        if let before = points.last(where: { $0.date <= from && $0.bytes != nil })?.bytes { delta = now - before }
        else if !gone, let born = created[item.profile.path], born >= from, born <= (to ?? .distantFuture) { delta = now; isNew = true }
        else { continue }
        // Only a folder with sizes for the span stands in for the folders inside it.
        accepted.insert(path)
        guard delta != 0 else { continue }
        let title = changePlace(item, home: home)
        var group = groups[title] ?? SpaceChange(title: title)
        group.bytes += delta
        if isNew { group.newFolders += 1 }
        if gone { group.removedFolders += 1 }
        group.examples.append((item.profile.displayName, item.profile.path, delta))
        groups[title] = group
    }
    return groups.values.map { g in var g = g; g.examples = g.examples.sorted { g.bytes >= 0 ? $0.bytes > $1.bytes : $0.bytes < $1.bytes }.prefix(5).map { $0 }; return g }
        .sorted { $0.bytes > $1.bytes }
}
/// The place a folder belongs to, for grouping changes: its Coverage place, or its app.
func changePlace(_ m: FolderMeasurement, home: String) -> String {
    let match = Coverage.entries.filter { containsPath($0.path(home: home), m.profile.path) }.max { $0.path(home: home).count < $1.path(home: home).count }
    guard let match else { return m.profile.associatedApp }
    switch match.writer {
    case "You": return "Downloads"
    case "Your projects": return "Projects"
    default: return match.writer + " · " + match.name
    }
}
