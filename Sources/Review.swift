import SwiftUI
import AppKit

/// What's about to go to the Trash, item by item; then what moved, with a way back for each.
struct TrashReviewView: View {
    @ObservedObject var model: CleanerModel
    /// What the sheet opened with, and shows while it closes.
    let opened: CleanerModel.TrashReview
    private var review: CleanerModel.TrashReview { model.review ?? opened }
    /// Review first items hold the button until you say you've looked at them.
    @State private var looked = false
    private var cleanup: Cleanup? { model.cleanups.first { $0.id == review.id } }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(20)
            Divider()
            switch review.stage {
            case .checking: waiting("Checking \(count(review.paths.count)) against your disk now…", "Big folders take a moment. Nothing has moved.")
            case .ready: ready
            case .moving: moving
            case .done: done
            }
            Divider()
            footer.padding(16)
        }.frame(width: 820, height: 660).interactiveDismissDisabled(review.stage == .moving)
            .onChange(of: review.items.map(\.ticked)) { _, _ in looked = false }
    }
    private func count(_ n: Int) -> String { n == 1 ? "1 item" : "\(n) items" }
    // MARK: Header
    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: review.stage == .done ? "checkmark.circle.fill" : "trash").font(.system(size: 30)).foregroundStyle(review.stage == .done && moved > 0 ? Color.stable : Color.accentColor).frame(width: 38).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.weight(.semibold)).monospacedDigit()
                Text(subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let from = review.from { Label("Suggested by \(visibleName(from.from)). Checked by the same rules as everything else.", systemImage: "sparkles").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
    }
    /// What emptying the Trash gives back, said when it's clearly less than the sizes: copies that share their data.
    private func freedNote(_ items: [(path: String, bytes: Int64)]) -> String {
        let size = items.reduce(Int64(0)) { $0 + $1.bytes }, freed = model.freed(items)
        return Double(freed) < Double(size) * 0.95 ? " Emptying it gives back about \(byteLabel(freed)), since some of these share the same data." : ""
    }
    private var moved: Int { cleanup?.items.filter { $0.status == .moved }.count ?? 0 }
    private var title: String {
        switch review.stage {
        case .checking: return "Checking before anything moves"
        case .ready: return review.items.isEmpty ? "Nothing can go right now" : "\(count(review.chosen.count)), \(byteLabel(review.bytes)), will go to the Trash"
        case .moving: return "Moving to the Trash"
        case .done:
            let back = cleanup?.count(.putBack) ?? 0
            return moved > 0 ? "\(count(moved)), \(byteLabel(cleanup?.bytes(.moved) ?? 0)), \(moved == 1 ? "is" : "are") in the Trash" : back > 0 ? "Everything is back where it was" : "Nothing was moved"
        }
    }
    private var subtitle: String {
        switch review.stage {
        case .checking: return "You'll see exactly what would go before you decide."
        case .ready: return review.items.isEmpty ? "Every item was checked again. The reasons are below." : "Nothing is deleted. Everything here can be put back until you empty the Trash yourself." + freedNote(review.chosen.map { ($0.path, $0.bytes) }) + (review.leftOut.isEmpty ? "" : " \(count(review.leftOut.count)) you picked \(review.leftOut.count == 1 ? "stays" : "stay"): the reasons are at the end.")
        case .moving: return "Each item is checked once more right before it moves."
        case .done:
            guard moved > 0 else { return "Nothing changed on your disk." }
            let other = model.trashBytes.map { $0 - (cleanup?.bytes(.moved) ?? 0) } ?? 0
            return "The space comes back when you empty the Trash. Look through it first: emptying deletes everything in it for good"
                + (other > 1 << 30 ? ", including about \(byteLabel(other)) that was already there." : ".")
                + freedNote((cleanup?.items ?? []).filter { $0.status == .moved }.map { ($0.path, $0.bytes) })
        }
    }
    private func waiting(_ text: String, _ detail: String) -> some View {
        VStack(spacing: 10) { ProgressView(); Text(text).font(.callout).monospacedDigit(); Text(detail).font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    // MARK: Ready
    private var ready: some View {
        let safe = review.items.filter(\.losesNothing), look = review.items.filter { !$0.losesNothing }
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !review.items.isEmpty { checks }
                if !look.isEmpty {
                    section("Look at these first", "They may hold something that's only here.", look, tint: Verdict.check.tint)
                    if look.contains(where: \.ticked) {
                        Toggle("I've looked at \(look.filter(\.ticked).count == 1 ? "it" : "these \(look.filter(\.ticked).count)"), and \(look.filter(\.ticked).count == 1 ? "it" : "they") can go", isOn: $looked).toggleStyle(.checkbox).font(.callout.weight(.semibold))
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Verdict.check.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                if !safe.isEmpty { section("Nothing lost", "Not needed again, or made again by the next build or download.", safe, tint: Verdict.safe.tint) }
                if !review.leftOut.isEmpty { staying }
            }.padding(20)
        }.frame(maxHeight: .infinity)
    }
    /// What was checked, so "it's safe" is never just the app's word.
    private var checks: some View {
        VStack(alignment: .leading, spacing: 5) {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 5) {
                GridRow { check("Unchanged since the scan"); check("No ref folder or only copy of a game file") }
                GridRow { check("Not open in any app"); check("Git still has everything in worktrees and test builds") }
            }
            Text("All of it is checked again when you choose Move to Trash, and each item once more right before it moves.").font(.caption).foregroundStyle(.secondary)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
    private func check(_ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.stable) }.font(.callout)
    }
    private func section(_ title: String, _ detail: String, _ items: [CleanerModel.TrashReview.Item], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(tint).frame(width: 9, height: 9).accessibilityHidden(true)
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(items.count) · \(byteLabel(items.reduce(Int64(0)) { $0 + $1.bytes }))").font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            // A long list is one group per kind, biggest first, each with its own tick box.
            let groups: [ItemGroup] = Dictionary(grouping: items, by: \.kind).map { ItemGroup(kind: $0.key, items: $0.value) }
                .sorted { $0.bytes == $1.bytes ? $0.kind < $1.kind : $0.bytes > $1.bytes }
            LazyVStack(spacing: 0) {
                ForEach(groups) { group in
                    if groups.count > 1 && items.count > 6 { groupHeader(group.kind, group.items, group.bytes) }
                    ForEach(group.items) { item in row(item); Divider() }
                }
            }
        }
    }
    private struct ItemGroup: Identifiable {
        let kind: String, items: [CleanerModel.TrashReview.Item]
        var id: String { kind }
        var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    }
    private func groupHeader(_ kind: String, _ items: [CleanerModel.TrashReview.Item], _ bytes: Int64) -> some View {
        HStack(spacing: 10) {
            Toggle(kind, isOn: Binding(get: { items.allSatisfy(\.ticked) }, set: { on in
                let paths = Set(items.map(\.path))
                for index in model.review?.items.indices ?? 0..<0 where paths.contains(model.review?.items[index].path ?? "") { model.review?.items[index].ticked = on }
            })).toggleStyle(.checkbox).labelsHidden().help("Ticks or unticks all \(items.count)")
            Text(kind).font(.callout.weight(.semibold))
            Spacer(minLength: 8)
            Text("\(items.count) · \(byteLabel(bytes))").font(.callout).foregroundStyle(.secondary).monospacedDigit()
        }.padding(.horizontal, 8).padding(.vertical, 6).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6)).padding(.top, 8)
    }
    private func row(_ item: CleanerModel.TrashReview.Item) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle(item.name, isOn: Binding(get: { item.ticked }, set: { on in
                if let index = model.review?.items.firstIndex(where: { $0.path == item.path }) { model.review?.items[index].ticked = on }
            })).toggleStyle(.checkbox).labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                // The whole path, always: what goes is never only a name.
                Text(abbreviatedPath(visibleName(item.path))).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text(item.cost.title).font(.caption).foregroundColor(item.cost.tint) + Text(" · " + item.why).font(.caption).foregroundColor(.secondary)
                if let detail = item.detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(item.losesNothing ? 2 : 5).fixedSize(horizontal: false, vertical: true).help(detail) }
                if let note = item.note, !note.isEmpty { Label(visibleName(note), systemImage: "sparkles").font(.caption).lineLimit(4) }
            }
            Spacer(minLength: 8)
            Text(byteLabel(item.bytes)).font(.callout).monospacedDigit()
            Button { revealInFinder([item.path]) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.borderless).help("Show in Finder").accessibilityLabel("Show \(item.name) in Finder")
        }.padding(.vertical, 7).opacity(item.ticked ? 1 : 0.5)
    }
    private var staying: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised").foregroundStyle(.secondary).accessibilityHidden(true)
                Text("Staying where \(review.leftOut.count == 1 ? "it is" : "they are")").font(.headline)
                Spacer()
                let changed = review.leftOut.values.filter { $0 == .changed }.count
                if changed > 0 {
                    Button("Scan \(changed == 1 ? "It" : "These \(changed)") Again") { model.scanChangedAndReview() }.controlSize(.small).disabled(model.running || model.inspecting || model.discovering)
                        .help("Scans only the folders that changed, then reviews everything again")
                }
            }
            ForEach(review.leftOut.sorted { $0.key < $1.key }, id: \.key) { path, why in
                HStack(spacing: 8) {
                    Text(abbreviatedPath(visibleName(path))).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle).help(path)
                    Spacer(minLength: 8)
                    Text(why.rawValue).font(.caption).foregroundStyle(.secondary)
                }
            }
            if review.leftOut.values.contains(.device) {
                Text("Test devices can't be put back, so they only go by a command you copy.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    // MARK: Moving and done
    private var moving: some View {
        VStack(spacing: 12) {
            if let path = review.moving {
                ProgressView(value: Double(review.finished), total: Double(max(review.chosen.count, 1))).frame(width: 420)
                Text("\(review.finished + 1) of \(review.chosen.count)").font(.callout).monospacedDigit()
                Text(abbreviatedPath(visibleName(path))).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 640)
            } else { ProgressView(); Text("Checking everything again first…").font(.callout) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var done: some View {
        ScrollView { if let cleanup { CleanupItems(model: model, cleanup: cleanup).padding(20) } }.frame(maxHeight: .infinity)
    }
    // MARK: Footer
    private var footer: some View {
        HStack(spacing: 10) {
            switch review.stage {
            case .checking:
                Spacer(); Button("Cancel") { model.closeReview() }.keyboardShortcut(.cancelAction)
            case .ready:
                let needsLook = review.chosen.contains { !$0.losesNothing } && !looked
                let devices = review.leftOut.values.contains(.device)
                if !review.chosen.isEmpty || devices {
                    Button("Copy as Command Instead") { model.copyReviewedCommand() }.disabled(needsLook)
                        .help("Copies one Terminal command that moves these to the Trash, for you to run within the hour.\(devices ? " It also removes the test devices with Xcode's own tool, for good." : "")")
                }
                Spacer()
                if needsLook { Text("Confirm you've looked at the first group").font(.caption).foregroundStyle(.secondary) }
                Button(review.items.isEmpty ? "Close" : "Cancel") { model.closeReview() }.keyboardShortcut(.cancelAction)
                if !review.items.isEmpty {
                    Button("Move \(count(review.chosen.count)) to the Trash") { model.moveReviewed() }.buttonStyle(.borderedProminent).disabled(review.chosen.isEmpty || needsLook).monospacedDigit()
                }
            case .moving:
                Spacer(); Text("You can put everything back afterwards.").font(.caption).foregroundStyle(.secondary)
            case .done:
                if let cleanup, cleanup.items.contains(where: \.canPutBack) {
                    Button("Put All Back") { model.putBackItems(cleanup.id) }.disabled(model.puttingBack)
                }
                Spacer()
                if moved > 0 { Button("Open Trash") { openTrash() } }
                Button("Done") { model.closeReview() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
    }
}
/// What became of each item in a cleanup, with Put Back for what the Trash still holds. In the review and in History.
struct CleanupItems: View {
    @ObservedObject var model: CleanerModel
    let cleanup: Cleanup
    var body: some View {
        let open = Date().timeIntervalSince(cleanup.copiedAt) < CleanerModel.TrashWatch.lifetime
        VStack(alignment: .leading, spacing: 5) {
            ForEach(cleanup.items, id: \.path) { item in
                let status = self.status(item, open: open)
                HStack(spacing: 8) {
                    Image(systemName: status.symbol).foregroundStyle(status.tint).frame(width: 16).accessibilityHidden(true)
                    Text(model.displayName(item.path)).lineLimit(1).truncationMode(.middle)
                    if let hint = locationHint(item.path) { Text(hint).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    Spacer(minLength: 8)
                    Text(model.putBackProblems[item.path] ?? status.text).font(.caption).foregroundStyle(model.putBackProblems[item.path] == nil ? Color.secondary : Color.caution).lineLimit(2)
                    if item.canPutBack { Button("Put Back") { model.putBackItems(cleanup.id, paths: [item.path]) }.controlSize(.small).disabled(model.puttingBack) }
                    Text(byteLabel(item.bytes)).monospacedDigit().frame(minWidth: 80, alignment: .trailing)
                }.font(.callout).help(item.path)
            }
        }
    }
    private func status(_ item: Cleanup.Item, open: Bool) -> (text: String, symbol: String, tint: Color) {
        switch item.status {
        case .moved: return item.emptied == true ? ("Emptied from the Trash", "checkmark.circle.fill", .secondary) : item.trashed == nil ? ("Moved to the Trash", "checkmark.circle.fill", .stable) : ("In the Trash", "trash", .stable)
        case .putBack: return ("Put back", "arrow.uturn.backward.circle", .accentColor)
        case .notMoved: return (item.note.map { "Still in place: " + $0.prefix(1).lowercased() + $0.dropFirst() } ?? "Still in place", "circle", .caution)
        case .leftOut: return ("Left out: " + (item.note ?? "rechecked").lowercased(), "minus.circle", .secondary)
        case .waiting: return open ? ("Waiting", "clock", .secondary) : ("Not confirmed", "questionmark.circle", .secondary)
        }
    }
}
/// What an agent or script suggests removing, waiting for you. Its own words, then a review like any other.
struct ProposalNotice: View {
    @ObservedObject var model: CleanerModel
    var body: some View {
        ForEach(model.proposals.prefix(3)) { proposal in
            HStack(spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                Text("\(visibleName(proposal.from)) suggests removing \(proposal.items.count == 1 ? "1 item" : "\(proposal.items.count) items"), \(ageText(proposal.at))").font(.callout).lineLimit(1)
                Spacer(minLength: 8)
                Button("Dismiss") { model.dismiss(proposal) }.controlSize(.small)
                Button("Review…") { model.review(proposal) }.controlSize(.small).buttonStyle(.borderedProminent)
            }.padding(.horizontal, 12).padding(.vertical, 8).background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
