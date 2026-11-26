import Foundation
import AppKit
import Security

// MARK: - Updates

/// A release on GitHub, as the latest-release API reports it.
struct ReleaseInfo: Equatable {
    let version: [Int]
    let versionText: String
    let page: URL
    let dmg: URL
    let sums: URL?
}
/// "v0.28.0" or "0.28" → [0, 28, 0]; nil for anything that isn't dot-separated numbers (a Windows tag such as "windows-v0.1.3").
func parseVersion(_ text: String) -> [Int]? {
    let trimmed = text.hasPrefix("v") ? String(text.dropFirst()) : text
    let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
    guard !parts.isEmpty, parts.count <= 4, parts.allSatisfy({ $0 != nil }) else { return nil }
    var numbers = parts.compactMap { $0 }
    while numbers.count < 3 { numbers.append(0) }
    return numbers
}
/// Newer means a higher version, compared number by number: 0.28.0 is newer than 0.27.9, and 0.27 equals 0.27.0.
func isNewer(_ candidate: [Int], than current: [Int]) -> Bool {
    for index in 0..<max(candidate.count, current.count) {
        let a = index < candidate.count ? candidate[index] : 0, b = index < current.count ? current[index] : 0
        if a != b { return a > b }
    }
    return false
}
/// Reads GitHub's latest-release answer. Only a Mac release with its DMG counts; drafts and pre-releases never do.
func parseRelease(_ data: Data) -> ReleaseInfo? {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let tag = root["tag_name"] as? String, let version = parseVersion(tag),
          (root["draft"] as? Bool) != true, (root["prerelease"] as? Bool) != true,
          let page = (root["html_url"] as? String).flatMap(URL.init(string:)) else { return nil }
    let text = version.map(String.init).joined(separator: ".")
    let assets = (root["assets"] as? [[String: Any]]) ?? []
    func asset(_ name: String) -> URL? {
        assets.first { ($0["name"] as? String) == name }.flatMap { ($0["browser_download_url"] as? String).flatMap(URL.init(string:)) }
    }
    // The DMG is named for the version: Context-Cleaner-0.28.0.dmg. Its tag may leave off a trailing .0.
    let tagText = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    guard let dmg = asset("Context-Cleaner-\(text).dmg") ?? asset("Context-Cleaner-\(tagText).dmg"), dmg.scheme == "https" || dmg.isFileURL else { return nil }
    return ReleaseInfo(version: version, versionText: text, page: page, dmg: dmg, sums: asset("SHA256SUMS.txt"))
}
/// The SHA-256 a SHA256SUMS.txt gives for one file, lowercased, or nil.
func checksum(in sums: String, for name: String) -> String? {
    for line in sums.split(whereSeparator: \.isNewline) {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { continue }
        let file = parts.last!.hasPrefix("*") ? String(parts.last!.dropFirst()) : String(parts.last!)
        if file == name, parts[0].count == 64 { return parts[0].lowercased() }
    }
    return nil
}
/// The team that signed an app with a Developer ID or Apple Development certificate, or nil (ad-hoc, unsigned or invalid).
func signingTeam(_ app: URL) -> String? {
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
          SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate), nil) == errSecSuccess else { return nil }
    var info: CFDictionary?
    guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
          let dict = info as? [String: Any] else { return nil }
    return dict[kSecCodeInfoTeamIdentifier as String] as? String
}

/// Checks GitHub for a newer Context Cleaner once a day, downloads it, and installs it when you quit or choose Restart.
/// The download must match the release's SHA256SUMS.txt and be signed by the same team as the app running now; otherwise
/// nothing is installed. The only network traffic in the app: one request a day to GitHub's API, then the DMG.
@MainActor final class Updater: ObservableObject {
    static let shared = Updater()
    static let enabledKey = "autoUpdate"
    enum State: Equatable {
        case idle, checking, upToDate, downloading(String), ready(String), failed(String)
    }
    @Published private(set) var state: State = .idle
    @Published private(set) var lastCheck: Date? = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date
    @Published private(set) var release: ReleaseInfo?
    /// The verified new app, unpacked and waiting to replace this one.
    private var staged: URL?
    private var timer: Timer?
    let current: [Int] = parseVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") ?? [0]
    var currentText: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    var enabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
    /// GitHub's latest-release API. CC_UPDATE_FEED points it elsewhere for testing; whatever it points to, the app must
    /// still be signed by this app's own team.
    private var feed: URL {
        ProcessInfo.processInfo.environment["CC_UPDATE_FEED"].flatMap(URL.init(string:))
            ?? URL(string: "https://api.github.com/repos/chrissotraidis/contextcleaner/releases/latest")!
    }
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpAdditionalHeaders = ["Accept": "application/vnd.github+json", "User-Agent": "ContextCleaner"]
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    /// Checks soon after launch, then every few hours, at most once a day.
    func start() {
        guard timer == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 3 * 3600, repeats: true) { [weak self] _ in Task { @MainActor in self?.checkIfDue() } }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.installOnQuit() }
        }
    }
    func checkIfDue() {
        guard enabled else { return }
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 20 * 3600 { return }
        check()
    }
    /// Asks GitHub now. A newer release is downloaded and checked right away.
    func check() {
        switch state { case .checking, .downloading: return; default: break }
        // A version already downloaded and checked stays ready; asking again never downloads it twice.
        let wasReady: String? = { if case .ready(let v) = state { return v }; return nil }()
        state = .checking
        let feed = feed
        Task {
            do {
                let (data, response) = try await session.data(from: feed)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw UpdateError("GitHub answered \(http.statusCode)") }
                guard let info = parseRelease(data) else { throw UpdateError("The latest release has no Mac download") }
                lastCheck = Date(); UserDefaults.standard.set(lastCheck, forKey: "lastUpdateCheck")
                release = info
                guard isNewer(info.version, than: current) else { state = .upToDate; return }
                if let wasReady, wasReady == info.versionText, stagedStillThere { state = .ready(wasReady); return }
                await download(info)
            } catch {
                // A failed check doesn't lose an update that's already waiting.
                if let wasReady, stagedStillThere { state = .ready(wasReady) }
                else { state = .failed((error as? UpdateError)?.message ?? error.localizedDescription) }
            }
        }
    }
    private func download(_ info: ReleaseInfo) async {
        state = .downloading(info.versionText)
        do {
            let (file, _) = try await session.download(from: info.dmg)
            // Kept in Context Cleaner's own folder: macOS empties temporary folders after a few days, and an update may
            // wait longer than that for you to quit. Each update gets a new folder; earlier ones are left as they are.
            let work = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Context Cleaner/updates/" + info.versionText + "-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let dmg = work.appendingPathComponent(info.dmg.lastPathComponent)
            try FileManager.default.moveItem(at: file, to: dmg)
            if let sums = info.sums {
                let (data, _) = try await session.data(from: sums)
                guard let expected = checksum(in: String(decoding: data, as: UTF8.self), for: info.dmg.lastPathComponent) else { throw UpdateError("The release's checksum list doesn't name its DMG") }
                guard try await sha256(dmg) == expected else { throw UpdateError("The download doesn't match the release's checksum") }
            }
            let app = try await unpack(dmg, into: work)
            guard let team = signingTeam(Bundle.main.bundleURL) else { throw UpdateError("This copy of Context Cleaner isn't signed by a developer, so updates can't be checked; download them from GitHub") }
            guard signingTeam(app) == team else { throw UpdateError("The download isn't signed by the same developer as this app") }
            guard let version = (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String).flatMap(parseVersion),
                  isNewer(version, than: current) else { throw UpdateError("The download isn't a newer version") }
            staged = app
            state = .ready(info.versionText)
        } catch {
            state = .failed((error as? UpdateError)?.message ?? error.localizedDescription)
        }
    }
    /// Copies the app out of the DMG, then ejects it.
    private func unpack(_ dmg: URL, into work: URL) async throws -> URL {
        let mount = work.appendingPathComponent("mount")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try await run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path])
        defer { Task.detached { try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) } }
        let source = mount.appendingPathComponent("Context Cleaner.app")
        guard FileManager.default.fileExists(atPath: source.path) else { throw UpdateError("The DMG has no Context Cleaner app") }
        let app = work.appendingPathComponent("Context Cleaner.app")
        try await run("/usr/bin/ditto", [source.path, app.path])
        return app
    }
    /// The downloaded app is still where it was put.
    private var stagedStillThere: Bool { staged.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("Contents/Info.plist").path) } ?? false }
    /// Replaces this app with the verified one after it quits, then opens it.
    func restartNow() { guard install(relaunch: true) else { return }; NSApp.terminate(nil) }
    /// On quit only while updates are on: turning them off means nothing changes on its own.
    private func installOnQuit() { if enabled { _ = install(relaunch: false) } }
    private var installing = false
    /// Hands the swap to a small script that waits for this app to quit: the new app goes in its place and the old one to
    /// the Trash, where Put Back works. Only when this app sits somewhere you can write to, such as /Applications.
    private func install(relaunch: Bool) -> Bool {
        guard !installing, let staged, case .ready = state else { return false }
        guard stagedStillThere else { state = .failed("The downloaded update is gone; it will be downloaded again at the next check"); self.staged = nil; return false }
        let target = Bundle.main.bundleURL
        guard target.pathExtension == "app", !target.path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            state = .failed("Context Cleaner can't replace itself where it is. Move it to Applications, or install the update from GitHub")
            return false
        }
        installing = true
        let script = updateScript(pid: ProcessInfo.processInfo.processIdentifier, staged: staged.path, target: target.path, relaunch: relaunch)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { installing = false; state = .failed(error.localizedDescription); return false }
        return true
    }
    struct UpdateError: Error { let message: String; init(_ m: String) { message = m } }
}
/// The shell script that swaps the app once it has quit. Paths are passed as quoted arguments, never spliced into code.
/// If anything fails before the new app is in place, the old app stays where it was.
func updateScript(pid: Int32, staged: String, target: String, relaunch: Bool) -> String {
    let quote = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    return """
    p=\(pid); new=\(quote(staged)); app=\(quote(target)); old="$app.previous-$$"
    i=0; while kill -0 "$p" 2>/dev/null && [ $i -lt 600 ]; do sleep 0.2; i=$((i+1)); done
    kill -0 "$p" 2>/dev/null && exit 1
    /usr/bin/ditto "$new" "$app.new-$$" || exit 1
    mv "$app" "$old" || exit 1
    if mv "$app.new-$$" "$app"; then
      if [ -x /usr/bin/trash ]; then /usr/bin/trash "$old" 2>/dev/null; fi
      [ -e "$old" ] && osascript -e 'on run a' -e 'tell application "Finder" to delete (POSIX file (item 1 of a) as alias)' -e 'end run' "$old" >/dev/null 2>&1
    else
      mv "$old" "$app"
    fi
    \(relaunch ? "/usr/bin/open \"$app\"" : ":")
    """
}
/// Runs a tool and waits, throwing if it fails.
private func run(_ tool: String, _ arguments: [String]) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        process.terminationHandler = { p in
            if p.terminationStatus == 0 { continuation.resume() }
            else { continuation.resume(throwing: Updater.UpdateError("\((tool as NSString).lastPathComponent) failed")) }
        }
        do { try process.run() } catch { continuation.resume(throwing: error) }
    }
}
private func sha256(_ file: URL) async throws -> String {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
        process.arguments = ["-a", "256", file.path]
        process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in
            let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            continuation.resume(returning: String(out.prefix(64)).lowercased())
        }
        do { try process.run() } catch { continuation.resume(throwing: error) }
    }
}

