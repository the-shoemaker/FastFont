import AppKit
import FastFontCore
import SwiftUI

/// Cleans up fonts that lie in several folders: which folders keep them, what goes, and the way back.
@MainActor @Observable
final class Merge: Identifiable {
    @Observable final class Now {
        fileprivate(set) var sheet: Merge?
        /// What was put away and is still there, newest first.
        fileprivate(set) var logs: [FontMerge.Log] = []
        fileprivate(set) var isBusy = false
    }
    static let now = Now()
    enum Step: Equatable { case looking, ready, working, done, back }

    private(set) var step = Step.looking
    private(set) var list: [FontMerge.Pairing] = []
    /// What goes in every row. Counted when a row changes, not whenever something is drawn.
    private(set) var sums: [(files: Int, bytes: Int64)] = []
    private(set) var part = 0.0
    private(set) var result = FontMerge.Result()
    private(set) var problem: String?
    private(set) var folders: [Folder] = []
    @ObservationIgnored private var work: Task<Void, Never>?

    /// A folder that can be preferred with one click, and how many of the fonts it has.
    struct Folder: Identifiable { let path: String, name: String, fonts: Int; var id: String { path } }

    static func start() {
        guard now.sheet == nil, Library.shared.isLoaded else { return }
        MainWindow.shared.show()
        let new = Merge(); now.sheet = new
        new.work = Task { await new.look() }
    }
    func close() { guard step != .working else { return }; work?.cancel(); Self.now.sheet = nil }
    /// For tests.
    func settled() async { await work?.value }

    private func look() async {
        let new = await Library.shared.pairings()
        guard !Task.isCancelled else { return }
        list = new; sums = new.map(\.goes)
        var all: [String: (name: String, fonts: Int)] = [:]
        for p in new where p.places.count > 1 {
            // Two steps down is enough: “Fonts › Archive” and not each folder inside.
            var seen = Set<String>()
            for place in p.places {
                let parts = place.name.components(separatedBy: " › "), extra = max(0, parts.count - 2)
                let path = place.path.split(separator: "/").dropLast(extra).reduce("") { $0 + "/" + $1 }
                if seen.insert(path).inserted { all[path, default: (parts.prefix(2).joined(separator: " › "), 0)].fonts += p.fonts.count }
            }
        }
        folders = all.map { Folder(path: $0.key, name: $0.value.name, fonts: $0.value.fonts) }.sorted { ($1.fonts, $0.name) < ($0.fonts, $1.name) }
        step = .ready
    }

    // MARK: Choosing

    var goes: (files: Int, bytes: Int64) { sums.reduce((0, 0)) { ($0.0 + $1.files, $0.1 + $1.bytes) } }
    func isKept(_ i: Int, _ place: Int) -> Bool { list[i].keep.contains(place) }
    /// One copy always stays. Whoever takes away the last one means the other folder.
    func keep(_ i: Int, _ place: Int, _ on: Bool) {
        var p = list[i], new = p.keep
        if on { new.insert(place) } else { new.remove(place); if new.isEmpty, let other = p.places.indices.first(where: { $0 != place }) { new = [other] } }
        p.keep = new; p.isOn = p.keep.count < p.places.count
        change(i, p)
    }
    /// For copies in one and the same folder.
    func setOn(_ i: Int, _ on: Bool) { var p = list[i]; p.isOn = on; change(i, p) }
    private func change(_ i: Int, _ p: FontMerge.Pairing) { list[i] = p; sums[i] = p.goes }
    func prefer(_ f: Folder) { var new = list; FontMerge.prefer(f.path, in: &new); list = new; sums = new.map(\.goes) }

    // MARK: Doing it

    func go() {
        let g = goes
        guard step == .ready, g.files > 0, Ask.sure(String(localized: "Put away \(g.files) files?"), String(localized: "They leave your folders, but nothing is deleted. FastFont keeps them with a list of where they were, and you can bring them back at any time in the settings under Storage."), String(localized: "Clean Up")) else { return }
        step = .working; part = 0
        work = Task {
            do {
                result = try await Library.shared.merge(list) { p in Task { @MainActor in if let m = Merge.now.sheet, p > m.part { m.part = p } } }
                step = .done
            } catch { problem = String(localized: "Nothing was changed. \(error.localizedDescription)"); step = .ready }
            Self.logsChanged(); Library.shared.notice = nil
        }
    }
    func undo() {
        guard step == .done else { return }
        step = .working; part = 0
        work = Task { result.failed = await Library.shared.bringBack(result.log); step = .back }
    }

    // MARK: What was put away

    static func logsChanged() {
        Task {
            let new = await Task.detached(priority: .userInitiated) { FontMerge.logs(in: Library.putAway) }.value
            if new.map(\.id) != now.logs.map(\.id) || new.map(\.bytes) != now.logs.map(\.bytes) { now.logs = new }
        }
    }
    static func bringBack(_ log: FontMerge.Log) {
        guard !now.isBusy else { return }
        now.isBusy = true
        Task { await Library.shared.bringBack(log); now.isBusy = false; Storage.shared.measure() }
    }
    static func forget(_ log: FontMerge.Log) {
        guard !now.isBusy, Ask.sure(String(localized: "Delete \(log.fonts) files for good?"), String(localized: "After that they can’t be brought back. The copies you kept stay where they are."), String(localized: "Delete for Good")) else { return }
        now.isBusy = true
        Task {
            do { try await Task.detached(priority: .userInitiated) { try FontMerge.forget(log, in: Library.putAway) }.value; Library.shared.forget(log) }
            catch { Library.shared.notice = .init(text: error.localizedDescription, isProblem: true) }
            now.isBusy = false; logsChanged(); Storage.shared.measure()
        }
    }
}

/// Every pair of folders once, a box for each folder, and at the end what was done.
struct MergeSheet: View {
    let merge: Merge
    @State private var open: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(sub).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if merge.step == .ready, merge.folders.count > 1 {
                    Menu("Keep All In") { ForEach(merge.folders.prefix(20)) { f in Button { merge.prefer(f) } label: { Text(verbatim: f.name); Text("\(f.fonts) fonts") } } }
                        .fixedSize().tip("Keeps the copies in this folder wherever it has one")
                }
            }
            .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 16)
            switch merge.step {
            case .looking: ProgressView { Text("Comparing the files…").foregroundStyle(.secondary) }.controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready: if merge.list.isEmpty { Text("No font lies in more than one folder.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) } else { rows }
            case .working:
                VStack(alignment: .leading, spacing: 10) { Text("Moving the files…"); ProgressView(value: merge.part > 0 ? merge.part : nil).progressViewStyle(.linear) }
                    .padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .done, .back: MergeDone(merge: merge).padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            foot
        }
        .font(.system(size: 13)).frame(width: 640, height: 580).interactiveDismissDisabled(merge.step == .working)
    }
    private var title: LocalizedStringKey { switch merge.step { case .done: "All Done"; case .back: "Everything Is Back"; default: "Clean Up Duplicates" } }
    private var sub: LocalizedStringKey {
        switch merge.step {
        case .done: "Every font is still there. The extra copies are put away."
        case .back: "The files are where they were before."
        default: "These folders have the same fonts. Tick where you want to keep them. Licenses and other details of the copies that go are added to the ones that stay."
        }
    }

    // MARK: The folders

    private var rows: some View {
        let same = merge.list.indices.filter { merge.list[$0].isSame }, other = merge.list.indices.filter { !merge.list[$0].isSame }
        return PartFadingScroll(behind: (14, 14)) {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let p = merge.problem { PartStatus(p, .problem) }
                if !same.isEmpty { head("Exactly the Same Files", "It makes no difference which copy stays."); ForEach(same, id: \.self) { row($0) } }
                if !other.isEmpty {
                    head("Same Font, Different File", "Another version or format. If you untick a folder, the best file stays: the newest version, or the one with more characters.").padding(.top, same.isEmpty ? 0 : 14)
                    ForEach(other, id: \.self) { row($0) }
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 6)
        }
        .frame(maxHeight: .infinity)
    }
    private func head(_ title: LocalizedStringKey, _ note: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader); Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }
    private func row(_ i: Int) -> some View {
        let p = merge.list[i], isOpen = open.contains(p.id)
        return MergeRow(pairing: p, sum: merge.sums[i], isOpen: isOpen) { withAnimation(still ? nil : .smooth(duration: 0.22)) { if open.remove(p.id) == nil { open.insert(p.id) } } }
            keep: { merge.keep(i, $0, $1) } turn: { merge.setOn(i, $0) }
    }

    private var foot: some View {
        HStack(spacing: 10) {
            if merge.step == .ready, !merge.list.isEmpty {
                let g = merge.goes
                Text(g.files == 0 ? String(localized: "Nothing goes") : String(localized: "\(g.files) files are put away") + " · " + Storage.text(g.bytes)).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
            }
            Spacer()
            switch merge.step {
            case .looking: Button("Cancel") { merge.close() }.keyboardShortcut(.cancelAction)
            case .ready:
                Button("Cancel") { merge.close() }.keyboardShortcut(.cancelAction)
                Button("Clean Up…") { merge.go() }.keyboardShortcut(.defaultAction).disabled(merge.goes.files == 0)
            case .working: EmptyView()
            case .done:
                Button("Bring Everything Back") { merge.undo() }.disabled(merge.result.log.isEmpty)
                Button("Done") { merge.close() }.keyboardShortcut(.defaultAction)
            case .back: Button("Done") { merge.close() }.keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large).padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 22)
    }
}

/// One set of folders with the fonts they share.
private struct MergeRow: View {
    let pairing: FontMerge.Pairing, sum: (files: Int, bytes: Int64), isOpen: Bool, unfold: () -> Void
    let keep: (Int, Bool) -> Void, turn: (Bool) -> Void

    private var names: String {
        var seen = Set<String>(), first: [String] = []
        for t in pairing.fonts where seen.insert(t.family).inserted { if first.count < 4 { first.append(t.family) } }
        return first.joined(separator: ", ") + (seen.count > first.count ? " " + String(localized: "and \(seen.count - first.count) more families") : "")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: unfold) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(pairing.fonts.count) fonts").fontWeight(.semibold).monospacedDigit()
                        Text(verbatim: names).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if sum.files > 0 { Text(verbatim: "−" + Storage.text(sum.bytes)).font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit() }
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.horizontal, 14).padding(.vertical, 10).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityValue(isOpen ? Text("Unfolded") : Text("Folded"))
            Divider().padding(.horizontal, 14)
            VStack(alignment: .leading, spacing: 0) {
                if pairing.places.count == 1 {
                    line(Text(verbatim: pairing.places[0].name), Text("Several copies in this folder. Tick to keep only one."), isOn: Binding { pairing.isOn } set: { turn($0) }, isLocked: pairing.places[0].isLocked)
                } else {
                    ForEach(pairing.places.indices, id: \.self) { n in
                        let place = pairing.places[n]
                        line(Text(verbatim: place.name), place.isLocked ? Text("Always stays") : nil, isOn: Binding { pairing.keep.contains(n) } set: { keep(n, $0) }, isLocked: place.isLocked).help((place.path as NSString).abbreviatingWithTildeInPath)
                    }
                }
            }
            .padding(.vertical, 5)
            if isOpen { Divider().padding(.horizontal, 14); fonts }
        }
        .partCard()
    }
    private func line(_ name: Text, _ note: Text?, isOn: Binding<Bool>, isLocked: Bool) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 8) {
                name.lineLimit(1).truncationMode(.middle).foregroundStyle(isOn.wrappedValue ? .primary : .secondary)
                if let note { note.font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
            }
            .padding(.leading, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .toggleStyle(.checkbox).disabled(isLocked).padding(.horizontal, 14).frame(minHeight: 26)
    }

    // MARK: Its fonts

    private static let most = 60
    private var fonts: some View {
        VStack(alignment: .leading, spacing: pairing.isSame ? 3 : 9) {
            ForEach(pairing.fonts.prefix(Self.most)) { t in
                if pairing.isSame { Text(verbatim: t.name).lineLimit(1) } else { VStack(alignment: .leading, spacing: 2) { Text(verbatim: t.name).lineLimit(1); files(t) } }
            }
            if pairing.fonts.count > Self.most { Text("and \(pairing.fonts.count - Self.most) more fonts").foregroundStyle(.secondary) }
        }
        .font(.system(size: 12)).padding(.horizontal, 14).padding(.vertical, 10)
    }
    private func files(_ t: FontMerge.Twins) -> some View {
        let stays = pairing.stays(t)
        return ForEach(t.files) { f in
            let face = f.faces[0], isKept = stays.contains(f.path)
            HStack(spacing: 6) {
                Image(systemName: isKept ? "checkmark" : "arrow.right.to.line").font(.system(size: 9, weight: .bold)).frame(width: 14)
                Text(verbatim: ([face.format] + [f.version.map { String(localized: "version \($0)") }, String(localized: "\(face.glyphCount) glyphs"), Storage.text(f.size)].compactMap { $0 }).joined(separator: " · ")).monospacedDigit()
                Text(verbatim: pairing.places[f.place].name).lineLimit(1).truncationMode(.head)
            }
            .font(.system(size: 11.5)).foregroundStyle(isKept ? .primary : .secondary).accessibilityElement(children: .combine).accessibilityLabel(isKept ? Text("Stays: \(face.format), \(pairing.places[f.place].name)") : Text("Goes: \(face.format), \(pairing.places[f.place].name)"))
        }
    }
}

private struct MergeDone: View {
    let merge: Merge
    var body: some View {
        let log = merge.result.log
        VStack(alignment: .leading, spacing: 12) {
            if merge.step == .done {
                if log.fonts > 0 { good(Text(verbatim: String(localized: "\(log.fonts) files put away") + " · " + Storage.text(log.bytes))) }
                if !log.moved.isEmpty { good(Text("\(log.moved.count) better files took the place of another one")) }
                if !log.papers.isEmpty { good(Text("\(log.papers.count) licenses and notes copied to the fonts that stay")) }
                if !merge.result.texts.isEmpty { good(Text("\(merge.result.texts.count) styles got details that only another copy had")) }
                if !log.folders.isEmpty { good(Text("\(log.folders.count) empty folders removed")) }
                if log.fonts > 0 { Text("They still take up room until you delete them for good. You find them in the settings under Storage, also to bring them back later.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }
            }
            if !merge.result.failed.isEmpty {
                HStack(spacing: 10) { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).frame(width: 20).accessibilityHidden(true); Text("\(merge.result.failed.count) fonts stayed as they were") }.accessibilityElement(children: .combine)
                ScrollView { Text(verbatim: merge.result.failed.joined(separator: "\n")).font(.system(size: 11.5)).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }.frame(maxHeight: 180).partCard()
            }
        }
    }
    private func good(_ t: Text) -> some View { HStack(spacing: 10) { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).frame(width: 20).accessibilityHidden(true); t }.accessibilityElement(children: .combine) }
}
