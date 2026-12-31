import AppKit
import FastFontCore
import SwiftUI

/// What takes up room: the user's folders, the downloads from Google and what FastFont keeps for itself. Measured when the page is open.
@MainActor @Observable
final class Storage {
    static let shared = Storage()
    private(set) var folders: [UUID: FolderSize] = [:]
    /// The user's folders together. One inside another counts once.
    private(set) var allFolders: Int64 = 0
    private(set) var google = FolderSize()
    private(set) var active = FolderSize()
    private(set) var previews = FolderSize()
    /// Files with styles that another file has as well.
    private(set) var copies: Int64 = 0
    private(set) var free: Int64 = 0
    private(set) var isMeasured = false
    /// How long measuring took, for the checks.
    @ObservationIgnored private(set) var took = 0.0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var turn = 0

    /// "0 kB" and not "Zero kB".
    static func text(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file, spellsOutZero: false)) }
    /// Nothing is said before it is known.
    func shown(_ bytes: Int64) -> String { isMeasured ? Self.text(bytes) : "…" }

    /// For a page that opens. What is being measured already isn't started again.
    func look() { if task == nil { measure() } }
    /// A few changes in a row are measured once.
    func measure(after pause: Double = 0) {
        task?.cancel()
        let library = Library.shared, fonts = library.fonts, googleFolder = GoogleFonts.folder, activeFolder = Prefs.shared.activationFolder, cache = Place.cache
        let roots = library.document.sources.filter { !library.isGoogle($0) }.map { ($0.id, $0.rootURL) }
        turn += 1; let own = turn
        task = Task {
            defer { if own == turn { task = nil } }
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)); if Task.isCancelled { return } }
            let work = Task.detached(priority: .userInitiated) { () -> ([UUID: FolderSize], Int64, [FolderSize], Int64, Int64)? in
                // What has a line of its own isn't counted with the user's folders.
                let own = [googleFolder, activeFolder, cache], outer = Set(FolderSize.outermost(roots.map(\.1)))
                var sizes: [UUID: FolderSize] = [:], all: Int64 = 0, counted: Set<URL> = []
                for (id, url) in roots {
                    sizes[id] = FolderSize.of(url, without: own)
                    if outer.contains(url), counted.insert(url).inserted { all += sizes[id]?.bytes ?? 0 }
                }
                let rest = own.prefix(2).map { FolderSize.of($0) ?? FolderSize() } + [FolderSize.of(cache.appendingPathComponent("Google-1")) ?? FolderSize()]
                let free = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
                return Task.isCancelled ? nil : (sizes, all, rest, fonts.sizeOfCopies(), free)
            }
            let begun = Date()
            guard let new = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() }), !Task.isCancelled else { return }
            withAnimation(isMeasured && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .smooth(duration: 0.3) : nil) {
                (folders, allFolders, copies, free) = (new.0, new.1, new.3, new.4)
                (google, active, previews) = (new.2[0], new.2[1], new.2[2])
                isMeasured = true; took = Date().timeIntervalSince(begun)
            }
        }
    }
    /// All families together, without what else lies in the folder.
    var downloads: Int64 { google.parts.reduce(0) { $1.name == nil ? $0 : $0 + $1.bytes } }
    func size(ofDownloads names: Set<String>) -> Int64 { google.parts.reduce(0) { $1.name.map(names.contains) == true ? $0 + $1.bytes : $0 } }
    func clearPreviews() { Task { await GoogleFonts.shared.previews.clear(); measure() } }
}

/// Measures when a page about storage opens, when something changed, and when the user comes back from the Finder.
private struct Measures: ViewModifier {
    private var library: Library { .shared }
    func body(content: Content) -> some View {
        content.onAppear { Storage.shared.look(); Merge.logsChanged() }
            .onChange(of: library.document.sources.map(\.rootURL)) { Storage.shared.measure(after: 0.3) }
            .onChange(of: library.fonts.faces.count) { Storage.shared.measure(after: 0.3) }
            .onChange(of: library.active) { Storage.shared.measure(after: 0.6) }
            .onChange(of: GoogleFonts.shared.downloaded) { Storage.shared.measure(after: 0.3) }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Storage.shared.measure() }
    }
}

struct StoragePage: View {
    private var storage: Storage { .shared }
    private var google: GoogleFonts { .shared }
    private var library: Library { .shared }
    private var sources: [FontSource] { library.document.sources.filter { !library.isGoogle($0) } }

    var body: some View {
        let unused = google.unused
        PartPage("Storage") {
            PartCard { StorageBar() }
            if !sources.isEmpty {
                PartCard("Your Folders", note: "FastFont never deletes files in your folders by itself. To make room here, clean up duplicates or delete files in the Finder.") {
                    ForEach(sources) { s in
                        if library.away.contains(s.id) { LabeledContent(s.name) { PartStatus("Can’t be reached", .problem) } }
                        else { PartLink(s.name, value: storage.folders[s.id].map { Storage.text($0.bytes) } ?? "…", page: "storage/" + s.id.uuidString) }
                    }
                    if library.fonts.duplicateCount > 0 {
                        LabeledContent {
                            Button("Show") { go(.duplicates) }
                            Button("Clean Up…") { Merge.start() }
                        } label: { Text("Duplicates"); Text("\(library.fonts.duplicateCount) styles are in more than one file. The extra files take \(storage.shown(storage.copies)).") }.partSpot("duplicates")
                    }
                }
            }
            if !Merge.now.logs.isEmpty {
                PartCard("Duplicates Put Away", note: "Copies you didn’t want any more. They still take up room here until you delete them.") {
                    ForEach(Merge.now.logs) { log in
                        LabeledContent {
                            Button("Bring Back") { Merge.bringBack(log) }
                            Button { Merge.forget(log) } label: { Image(systemName: "trash").frame(width: 28, height: 28).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(.secondary).tip("Delete for Good").accessibilityLabel("Delete for Good")
                        } label: { Text(verbatim: PartDate.dayAndTime(log.date)); Text(verbatim: String(localized: "\(log.fonts) files") + " · " + Storage.text(log.bytes)) }.disabled(Merge.now.isBusy)
                    }
                }
            }
            PartCard("Google Fonts") {
                PartLink("Manage Downloads", value: google.downloaded.isEmpty ? String(localized: "None") : storage.shown(storage.downloads), page: "storage/google").partSpot("manage")
                LabeledContent {
                    Button("Remove Unused") { google.remove(unused) }.disabled(unused.isEmpty)
                } label: { Text("Unused Downloads"); Text(unused.isEmpty ? "Every download is active, a favorite or in a collection." : "\(unused.count) families, \(storage.shown(storage.size(ofDownloads: unused)))") }.partSpot("unused")
                LabeledContent {
                    Text(storage.shown(storage.previews.bytes)).foregroundStyle(.secondary).monospacedDigit()
                    Button("Clear Previews") { storage.clearPreviews() }.disabled(storage.previews.files == 0)
                } label: { Text("Previews"); Text("Tiny files that show the catalog without waiting. They come back as you look through it.") }.partSpot("previews")
            }
            PartCard("Active Fonts", note: "macOS needs a copy of every active font. It goes away when you deactivate the font.") {
                LabeledContent {
                    Text(storage.shown(storage.active.bytes)).foregroundStyle(.secondary).monospacedDigit()
                    Button("Show") { go(.active) }
                } label: { Text("Copies of Active Fonts") }.partSpot("copies")
            }
        }
        .modifier(Measures())
    }
    private func go(_ place: LibraryLocation) { Browser.shared.go(place); MainWindow.shared.show() }
}

/// Every downloaded family, to see what takes up room and get rid of it.
struct DownloadsPage: View {
    private enum Order: String { case size, name }
    @State private var order = Order.size
    private var storage: Storage { .shared }
    private var google: GoogleFonts { .shared }
    private struct Row: Identifiable { let id: String, name: String, bytes: Int64, state: String }

    private var rows: [Row] {
        let library = Library.shared, names = Dictionary(google.families.map { ($0.folderName, $0.name) }, uniquingKeysWith: { a, _ in a })
        let faces = Dictionary(grouping: library.googleSource.flatMap { library.fonts.bySource[$0.id] } ?? []) { GoogleFonts.download(of: $0) ?? "" }
        let all = google.downloaded.filter { !$0.contains("/") }.map { folder -> Row in
            let own = faces[folder] ?? [], ids = Set(own.map(\.id))
            let state = own.contains(where: library.isOn) ? String(localized: "Active") : !ids.isDisjoint(with: library.document.favorites) ? String(localized: "Favorite")
                : library.document.collections.contains { !ids.isDisjoint(with: $0.faceIDs) } ? String(localized: "In a collection") : String(localized: "Unused")
            return Row(id: folder, name: names[folder] ?? folder, bytes: storage.google[folder], state: state)
        }
        return all.sorted { order == .size && $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let rows = rows
        PartPage("Manage Downloads") {
            if rows.isEmpty { Text("Nothing downloaded yet.").foregroundStyle(.secondary).padding(.horizontal, PartStyle.inset) } else {
                PartCard {
                    PartPicker("Sort By", segmented: true, selection: $order) { Text("Size").tag(Order.size); Text("Name").tag(Order.name) }
                    LabeledContent("All Downloads") {
                        Text(storage.shown(storage.downloads)).foregroundStyle(.secondary).monospacedDigit()
                        Button("Remove All…") { google.remove(Set(rows.map(\.id))) }
                    }
                }
                StorageList(rows: rows) { row in
                    StorageLine(name: row.name, detail: row.state + " · " + storage.shown(row.bytes)) {
                        Button { google.remove([row.id]) } label: { Image(systemName: "trash").frame(width: 28, height: 28).contentShape(.rect) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).tip("Remove Download").accessibilityLabel(Text("Remove \(row.name)"))
                    }
                }
            }
        }
        .modifier(Measures())
    }
}

/// What is in one of the user's folders, the largest first.
struct FolderPage: View {
    let source: FontSource
    var body: some View {
        let size = Storage.shared.folders[source.id]
        PartPage(source.name) {
            PartCard {
                LabeledContent {
                    if let size { Text(Storage.text(size.bytes)).foregroundStyle(.secondary).monospacedDigit() }
                    Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([source.rootURL]) }
                } label: { Text(verbatim: source.name); Text(verbatim: (source.rootURL.path as NSString).abbreviatingWithTildeInPath) }
            }
            if let size, !size.parts.isEmpty {
                StorageList(rows: size.parts) { part in
                    StorageLine(name: part.name ?? String(localized: "Files outside of folders"), detail: String(localized: "\(part.files) files") + " · " + Storage.text(part.bytes)) {
                        Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([part.name.map { source.rootURL.appendingPathComponent($0, isDirectory: true) } ?? source.rootURL]) }
                            .controlSize(.small).accessibilityLabel(Text("Show “\(part.name ?? source.name)” in the Finder"))
                    }
                }
            }
        }
        .modifier(Measures())
    }
}

/// Not rows of a card, which would all be made at once: there can be hundreds.
private struct StorageList<Row: Identifiable, Line: View>: View {
    let rows: [Row]
    @ViewBuilder let line: (Row) -> Line
    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                VStack(spacing: 0) {
                    if row.id != rows.first?.id { Divider().padding(.horizontal, PartStyle.inset) }
                    line(row).padding(.horizontal, PartStyle.inset).padding(.vertical, 7)
                }
            }
        }
        .partCard()
    }
}
private struct StorageLine<End: View>: View {
    let name: String, detail: String
    @ViewBuilder let end: End
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                Text(verbatim: detail).font(.partSmall).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            end
        }
    }
}

/// Only what fonts take: beside a whole disk it would be a sliver.
private struct StorageBar: View {
    private var storage: Storage { .shared }
    private struct Piece { let name: LocalizedStringKey, bytes: Int64, shade: Double }
    private var pieces: [Piece] {
        [Piece(name: "Your Folders", bytes: storage.allFolders, shade: 0.85), Piece(name: "Google Fonts", bytes: storage.downloads, shade: 0.55),
         Piece(name: "Copies of Active Fonts", bytes: storage.active.bytes, shade: 0.35), Piece(name: "Previews", bytes: storage.previews.bytes, shade: 0.2)]
    }
    var body: some View {
        let shown = pieces.filter { $0.bytes > 0 }
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                // Even the smallest part can be seen, and the others share the rest.
                let least = 5.0, room = max(geo.size.width - 1.5 * Double(max(shown.count - 1, 0)) - least * Double(shown.count), 0), total = Double(max(shown.reduce(0) { $0 + $1.bytes }, 1))
                HStack(spacing: 1.5) { ForEach(shown, id: \.shade) { p in Rectangle().fill(.primary.opacity(p.shade)).frame(width: least + room * Double(p.bytes) / total) } }
                    .frame(maxWidth: .infinity, alignment: .leading).frame(maxHeight: .infinity).background(.primary.opacity(shown.isEmpty ? 0.1 : 0)).clipShape(.capsule)
            }
            .frame(height: 10).accessibilityHidden(true)
            VStack(spacing: 7) {
                ForEach(pieces, id: \.shade) { line($0.name, $0.bytes, $0.shade) }
                line("Free on This Mac", storage.free, nil)
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 6)
    }
    private func line(_ name: LocalizedStringKey, _ bytes: Int64, _ shade: Double?) -> some View {
        HStack(spacing: 8) {
            Circle().fill(.primary.opacity(shade ?? 0)).overlay { if shade == nil { Circle().strokeBorder(.primary.opacity(0.3), lineWidth: 1) } }.frame(width: 8, height: 8)
            Text(name)
            Spacer(minLength: 12)
            Text(verbatim: storage.shown(bytes)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
        }
        .lineLimit(1).accessibilityElement(children: .combine)
    }
}
