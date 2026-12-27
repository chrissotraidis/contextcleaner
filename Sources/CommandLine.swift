import Foundation
import Darwin

// For agents and scripts: read what Context Cleaner would offer, and suggest items for you to review in the app.
// There is no command that moves or deletes anything.

let commandLineHelp = """
Context Cleaner, for agents and scripts. Nothing here moves or deletes anything.

  scan                          Runs the app's full scan, sizes and dates only, and saves it. Takes a few minutes. A window
                                already open shows it the next time the app starts.
  list [--hours N] [--json]     What could go to the Trash, by the app's own rules and its last scan. N is how long
                                each must have sat untouched, 12 or more (default 24).
                                Folders with game files say Review first here; the app looks through them.
  propose --from NAME [--note WHY] PATH…
                                Suggest items from the list. The person sees them in the app, checked again, and decides.
                                Or give JSON on standard input: {"from":"…","items":[{"path":"…","note":"…"}]}
  status [--json]               Free space, when the last scan was, and suggestions still waiting.
"""
struct ListedItem: Encodable { let path: String, name: String, bytes: Int64, answer: String, losesNothing: Bool, why: String, detail: String?, untouchedSince: Date? }
struct ListedStatus: Encodable { let freeBytes: Int64?, totalBytes: Int64?, lastScan: Date?, waitingSuggestions: Int }
let commandLineNames: Set<String> = ["scan", "list", "propose", "status", "help", "--help"]

/// Reads the arguments of propose, or JSON when no paths are given.
func parseProposal(_ arguments: [String], input: () -> Data) -> Proposal? {
    var from: String?, note: String?, paths: [String] = [], index = 0
    while index < arguments.count {
        let word = arguments[index]
        if word == "--from" || word == "--note" {
            guard index + 1 < arguments.count else { return nil }
            if word == "--from" { from = arguments[index + 1] } else { note = arguments[index + 1] }
            index += 2
        } else { paths.append(word); index += 1 }
    }
    struct Given: Decodable { var from: String?; var items: [Proposal.Item] }
    var items = paths.map { Proposal.Item(path: normalized($0), note: note) }
    if paths.isEmpty {
        guard let given = try? JSONDecoder().decode(Given.self, from: input()) else { return nil }
        from = from ?? given.from
        items = given.items.map { Proposal.Item(path: normalized($0.path), note: $0.note ?? note) }
    }
    guard let from, !from.trimmingCharacters(in: .whitespaces).isEmpty, !items.isEmpty else { return nil }
    return Proposal(from: String(from.prefix(60)), items: items.map { .init(path: $0.path, note: $0.note.map { String($0.prefix(600)) }) })
}
@MainActor func runCommandLine(_ arguments: [String]) -> Int32 {
    func fail(_ text: String) -> Int32 { FileHandle.standardError.write(Data((text + "\n").utf8)); return 2 }
    func json<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(value) { print(String(decoding: data, as: UTF8.self)) }
    }
    let command = arguments.first ?? "help", rest = Array(arguments.dropFirst()), asJSON = rest.contains("--json")
    if ["help", "--help"].contains(command) { print(commandLineHelp); return 0 }
    let model = CleanerModel(watching: false)
    guard let store = model.store else { return fail(model.error ?? "Context Cleaner's saved scans couldn't be read.") }
    if command == "status" {
        let scan = model.records.last { $0.scope == fullScanScope }?.finishedAt, waiting = store.proposals().count
        if asJSON { json(ListedStatus(freeBytes: model.volume?.free, totalBytes: model.volume?.total, lastScan: scan, waitingSuggestions: waiting)); return 0 }
        print("\(model.volume.map { byteLabel($0.free) + " free of " + byteLabel($0.total) } ?? "Free space unknown"). Last full scan \(scan.map { ageText($0) } ?? "never"). \(waiting) \(waiting == 1 ? "suggestion" : "suggestions") waiting.")
        return 0
    }
    guard command == "scan" || !model.records.isEmpty else { return fail("Nothing has been scanned yet. Run scan, or ask the person to open Context Cleaner and choose Scan Folders.") }
    // The same answers as the window: git and simulators are read first.
    let limit = Date().addingTimeInterval(300)
    while !model.answersReady, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    guard model.answersReady else { return fail("Git and your folders took too long to read. Try again.") }
    if command == "scan" {
        model.error = nil
        var finished = false
        model.scan { finished = true }
        while model.running { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        guard finished, model.error == nil else { return fail(model.error ?? "The scan didn't finish.") }
        print(model.lastResult ?? "Scan saved.")
        return 0
    }
    if command == "propose" {
        guard let proposal = parseProposal(rest, input: { FileHandle.standardInput.readDataToEndOfFile() }) else { return fail(commandLineHelp) }
        model.quietHours(12)
        let refused = proposal.items.filter { !model.offered($0.path) }
        guard refused.isEmpty else { return fail("Not suggested. Context Cleaner doesn't offer these; choose from list --hours 12:\n" + refused.map { "  " + $0.path }.joined(separator: "\n")) }
        do { try store.append(proposal) } catch { return fail(error.localizedDescription) }
        print("Suggested \(proposal.items.count) \(proposal.items.count == 1 ? "item" : "items"), \(byteLabel(proposal.items.reduce(Int64(0)) { $0 + model.knownBytes($1.path) })). The person decides in Context Cleaner; nothing has moved.")
        return 0
    }
    var hours = 24
    if let at = rest.firstIndex(of: "--hours") {
        guard at + 1 < rest.count, let n = Int(rest[at + 1]), n >= 12, n <= 24 * 3650 else { return fail("--hours needs a number, 12 or more.") }
        hours = n
    }
    let items = model.quietHours(hours)
    if asJSON { json(items.map { ListedItem(path: $0.path, name: $0.name, bytes: $0.bytes, answer: $0.cost.title, losesNothing: $0.losesNothing, why: $0.why, detail: $0.detail, untouchedSince: $0.untouchedSince) }); return 0 }
    for s in items { print("\(byteLabel(s.bytes))\t\(s.cost.title)\t\(s.why)\t\(visibleName(s.path))") }
    let lossless = items.filter(\.losesNothing)
    print("\(items.count) items, \(byteLabel(items.reduce(Int64(0)) { $0 + $1.bytes })). Nothing lost: \(lossless.count), \(byteLabel(lossless.reduce(Int64(0)) { $0 + $1.bytes })).")
    return 0
}
