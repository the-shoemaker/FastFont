import AppKit
import FastFontCore
import SwiftUI
import UniformTypeIdentifiers

/// Fonts from outside: dropped on a folder in the sidebar they go right in, everywhere else a window asks where they should go.
@MainActor @Observable
final class AddFonts: Identifiable {
    /// A folder of the library, or one inside it.
    struct Spot: Hashable { var source: UUID, path = "" }
    enum Goal: Hashable {
        /// Dropped folders can also stay where they are.
        case stay
        case folder(Spot)
        /// A folder that isn't in the library yet.
        case new(URL)
    }

    // MARK: What was dropped

    let urls: [URL]
    /// Only folders, so nothing has to be copied.
    let areFolders: Bool
    private(set) var found: FontImport?
    private(set) var isCopying = false
    var goal: Goal { didSet { if goal != .stay { Self.last = goal } } }
    var left: Set<String> = []
    var version: FontImport.Version? = .variable
    /// Also the ones the library has already.
    var again = false
    var tidy: Bool { didSet { Prefs.shared.tidyFonts = tidy } }
    var activates = false
    @ObservationIgnored private let stop = FontImport.Stop()
    @ObservationIgnored private let temp = AddFonts.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
    @ObservationIgnored private var looking: Task<Void, Never>?

    /// The window that is open, and whether something is on its way without one.
    @Observable final class Now { fileprivate(set) var sheet: AddFonts?; fileprivate(set) var busy = 0 }
    static let now = Now()
    private static var last: Goal?
    nonisolated private static let folder = Place.cache.appendingPathComponent("Import", isDirectory: true)
    /// At the start nothing of it is needed.
    nonisolated static func clear() { try? FileManager.default.removeItem(at: folder) }

    private var library: Library { .shared }

    private init(_ urls: [URL], _ goal: Goal?) {
        self.urls = urls
        areFolders = urls.allSatisfy(\.isFolder)
        tidy = Prefs.shared.tidyFonts
        self.goal = .stay
        self.goal = goal ?? usualGoal
    }

    /// Folders stay where they are, unless they are only a download. Everything else goes where the last fonts went, or to the folder that is open.
    private var usualGoal: Goal {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.standardizedFileURL.path ?? "/Downloads"
        if areFolders, !urls.contains(where: { $0.standardizedFileURL.path.hasPrefix(downloads + "/") }) { return .stay }
        if let open = Self.goal(Browser.shared.place) { return open }
        if let last = Self.last, Self.isThere(last) { return last }
        if let first = spots.first { return .folder(first) }
        return .new(Place.fonts)
    }
    /// The folder of the library that is shown right now.
    static func goal(_ place: LibraryLocation) -> Goal? {
        let goal: Goal
        switch place { case .source(let id): goal = .folder(Spot(source: id)); case .folder(let id, let path): goal = .folder(Spot(source: id, path: path)); default: return nil }
        return isThere(goal) ? goal : nil
    }
    private static func isThere(_ goal: Goal) -> Bool {
        guard case .folder(let p) = goal else { return true }
        let l = Library.shared
        return l.document.sources.contains { $0.id == p.source && !l.isGoogle($0) } && !l.away.contains(p.source)
    }
    /// The folders to choose from: the ones of the library, and the one that was chosen.
    var spots: [Spot] {
        var all = library.document.sources.filter { !library.isGoogle($0) && !library.away.contains($0.id) }.map { Spot(source: $0.id) }
        for case .folder(let p)? in [Self.goal(Browser.shared.place), goal] where !p.path.isEmpty && !all.contains(p) { all.insert(p, at: (all.firstIndex { $0.source == p.source } ?? all.count - 1) + 1) }
        return all
    }
    func name(_ p: Spot) -> String {
        let source = library.document.sources.first { $0.id == p.source }?.name ?? ""
        return p.path.isEmpty ? source : source + " › " + p.path.split(separator: "/").joined(separator: " › ")
    }

    // MARK: Starting

    /// Opens the window. It looks through what was dropped while it is already there.
    static func start(_ urls: [URL], to goal: Goal? = nil) {
        guard !urls.isEmpty, now.sheet == nil else { return }
        let new = AddFonts(urls, goal)
        MainWindow.shared.show()
        now.sheet = new
        new.looking = Task { await new.look() }
    }
    /// Right into a folder. A lot of fonts is shown first.
    static func start(_ urls: [URL], into spot: Spot) {
        guard !urls.isEmpty, now.sheet == nil else { return }
        let new = AddFonts(urls, .folder(spot))
        now.busy += 1
        Task {
            await new.look()
            now.busy -= 1
            guard let found = new.found else { return }
            if found.families.isEmpty { new.library.notice = .init(text: new.nothing, isProblem: true); new.tidyUp() }
            else if found.families.count > 40 || new.styles > max(Prefs.shared.warnAbove, 40), now.sheet == nil { MainWindow.shared.show(); now.sheet = new }
            else { now.busy += 1; await new.copy(); now.busy -= 1; new.tidyUp() }
        }
    }
    /// The dialog for files, folders and archives.
    static func choose(to goal: Goal? = nil) {
        guard now.sheet == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = true; panel.prompt = String(localized: "Choose")
        panel.allowedContentTypes = [.font, .folder, .zip] + FontImport.archives.sorted().compactMap { UTType(filenameExtension: $0) }
        panel.message = String(localized: "Choose fonts, folders or archives such as a ZIP. You can pick several.")
        if panel.runModal() == .OK { start(panel.urls, to: goal) }
    }
    /// What the system hands over in a drop.
    static func urls(_ providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for p in providers { if let data = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) { urls.append(url.standardizedFileURL) } }
        return urls
    }

    private func look() async {
        let result = await FontImport.look(at: urls, temp: temp, known: library.fonts.faces, stop: stop)
        guard !stop.isOn else { return }
        // Offered first is what the last choice was, if there is one.
        version = result.versions.contains(Prefs.shared.fontVersion) ? Prefs.shared.fontVersion : result.versions.first ?? .variable
        // Everything is there already: then they have to be wanted once more.
        found = result
    }

    // MARK: What will happen

    /// The families that are chosen, and their files.
    var files: [FontImport.File] {
        guard let found else { return [] }
        return found.chosen(version, families: Set(found.families.map(\.id)).subtracting(left), again: again)
    }
    var styles: Int { files.reduce(0) { $0 + $1.faces.count } }
    var known: Int { found?.families.flatMap(\.files).filter { $0.known != nil }.count ?? 0 }
    var canStart: Bool { found != nil && !isCopying && (goal == .stay ? found?.families.isEmpty == false : !files.isEmpty) }
    /// An example for what the names will look like.
    var example: String? {
        guard let found, let first = files.first(where: { $0.faces.contains { $0.weight == 400 } }) ?? files.first else { return nil }
        return found.steps([first], tidy: true, into: root ?? Place.fonts).first?.to
    }
    private var root: URL? {
        switch goal {
        case .stay: nil
        case .new(let url): url
        case .folder(let p): library.document.sources.first { $0.id == p.source }.map { p.path.isEmpty ? $0.rootURL : $0.rootURL.appendingPathComponent(p.path, isDirectory: true) }
        }
    }
    /// Why there is nothing to add.
    var nothing: String {
        guard let f = found else { return "" }
        if let first = f.locked.first { return String(localized: "“\(first)” is locked with a password. Open it in the Finder first and then add the folder.") }
        if let first = f.unreadable.first { return String(localized: "“\(first)” can’t be opened. It may be damaged.") }
        if f.webFonts > 0 { return String(localized: "There are only web fonts in there. macOS can’t use those.") }
        if f.damaged > 0 { return String(localized: "The font files in there are damaged.") }
        return String(localized: "There are no fonts in there.")
    }

    // MARK: Doing it

    func choosesOther() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true; panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose the folder the fonts should go into, or make a new one.")
        if let root { panel.directoryURL = root }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        goal = Self.goal(for: url)
    }
    /// A folder inside the library is known by its place there.
    static func goal(for url: URL) -> Goal {
        let path = url.standardizedFileURL.path, library = Library.shared
        for s in library.document.sources where !library.isGoogle(s) {
            let root = s.rootURL.standardizedFileURL.path
            if path == root { return .folder(Spot(source: s.id)) }
            if path.hasPrefix(root + "/") { return .folder(Spot(source: s.id, path: String(path.dropFirst(root.count + 1)))) }
        }
        return .new(url)
    }

    func cancel() { stop.now(); Self.now.sheet = nil; tidyUp() }
    func add() {
        guard canStart else { return }
        if goal == .stay { Self.now.sheet = nil; tidyUp(); library.addFolders(urls); return }
        guard !activates || styles <= Prefs.shared.warnAbove || Ask.many(styles) else { return }
        isCopying = true
        if let found, !found.versions.isEmpty, let version { Prefs.shared.fontVersion = version }
        Task {
            let worked = await copy()
            isCopying = false
            if worked { Self.now.sheet = nil; tidyUp() }
        }
    }
    /// Unpacked archives aren't needed any more.
    private func tidyUp() { let temp = temp; Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: temp) } }

    @discardableResult private func copy() async -> Bool {
        guard let found, let root else { return false }
        let files = files
        // Nothing new: show where they are.
        guard !files.isEmpty else {
            let old = found.families.flatMap(\.files).compactMap(\.known)
            library.notice = .init(text: old.count == 1 ? String(localized: "“\(old[0].family)” is already in your library.") : String(localized: "These fonts are already in your library."))
            await library.show(old, at: .all)
            return true
        }
        // A test may know the folders of a real library. Nothing is ever put into those.
        if let test = Place.test, !root.standardizedFileURL.path.hasPrefix(test.standardizedFileURL.path + "/") { return false }
        let steps = found.steps(files, tidy: tidy, into: root)
        do {
            let copied = try await FontImport.copy(steps, into: root)
            await library.took(copied, count: files.reduce(0) { $0 + $1.faces.count }, goal: goal, root: root, activates: activates)
            return true
        } catch {
            library.notice = .init(text: String(localized: "The fonts can’t be added: \(error.localizedDescription)"), isProblem: true)
            return false
        }
    }
}

extension URL {
    var isFolder: Bool { (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
}

extension Library {
    /// New files lie in a folder of the library: finds them, switches them on if wanted, and shows them.
    func took(_ copied: FontImport.Copied, count: Int, goal: AddFonts.Goal, root: URL, activates: Bool) async {
        var made: UUID?
        let source: UUID, path: String
        if case .folder(let p) = goal { source = p.source; path = p.path } else {
            source = newSource(root); path = ""; made = source
        }
        await scan(source, sure: true)
        let paths = Set((copied.files + copied.there).map { $0.standardizedFileURL.path }), faces = (fonts.bySource[source] ?? []).filter { paths.contains($0.path) }
        // One step back takes everything away again: the switches, the files and a folder that was only made for them.
        undo.beginUndoGrouping()
        undo.registerUndo(withTarget: self) { lib in MainActor.assumeIsolated { lib.takeBack(copied, source, made) } }
        undo.setActionName(String(localized: "Add Fonts"))
        if activates { setOn(true, faces, asks: false) }
        undo.setActionName(String(localized: "Add Fonts"))
        undo.endUndoGrouping()
        // A single family has a folder of its own that shows just it.
        let folders = Set(faces.map(\.folder))
        await show(faces, at: folders.count == 1 && folders.first?.isEmpty == false ? .folder(source, folders.first!) : path.isEmpty ? .source(source) : .folder(source, path))
        if activates { await switched() }
        let families = Set(faces.map(\.familyKey)), name = path.isEmpty ? document.sources.first { $0.id == source }?.name ?? "" : (path as NSString).lastPathComponent
        notice = Notice(text: families.count == 1 ? String(localized: "“\(faces[0].family)” added to “\(name)”") : String(localized: "\(families.count) families added to “\(name)”"), canUndo: true)
    }
    private func takeBack(_ copied: FontImport.Copied, _ source: UUID, _ made: UUID?) {
        Task {
            // First the switches, which are a step of their own.
            await switched()
            await FontImport.takeBack(copied, toTrash: Place.test == nil)
            if let made, (fonts.bySource[made] ?? []).allSatisfy({ f in copied.files.contains { $0.path == f.path } }) { edit(nil) { $0.sources.removeAll { $0.id == made } } }
            else { await scan(source, sure: true) }
            // The files are in the Trash, so there is nothing to go forward to.
            undo.removeAllActions()
            let there = { (p: LibraryLocation) in !FontQuery.fonts(at: p, library: self.fonts, document: self.document, active: self.active).isEmpty }
            switch Browser.shared.place { case .source(let id) where id == made: Browser.shared.go(.all); case .folder(source, _) where !there(Browser.shared.place): Browser.shared.go(made == nil ? .source(source) : .all); default: break }
            notice = Notice(text: String(localized: "The added fonts are in the Trash."))
        }
    }
    /// Goes to a place and chooses these fonts there.
    func show(_ faces: [FontFace], at place: LibraryLocation) async {
        let browser = Browser.shared, ids = Set(faces.map(\.id))
        browser.go(place); browser.search = ""; browser.clearFilters(); browser.criteria.activation = .any
        await browser.settled()
        browser.selection = Set(browser.items.filter { $0.faces.contains { ids.contains($0.id) } }.map(\.id))
        try? await Task.sleep(for: .milliseconds(80))
        browser.showSelection?()
    }
}

// MARK: The window

struct AddFontsSheet: View {
    @Bindable var add: AddFonts
    private var library: Library { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Add Fonts").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(sub).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            if let found = add.found {
                if found.families.isEmpty { message(add.nothing) } else {
                    Families(add: add, families: found.families)
                    options(found).padding(.horizontal, 24).padding(.top, 16)
                }
            } else {
                ProgressView { Text("Looking for fonts…").foregroundStyle(.secondary) }.controlSize(.small).frame(maxWidth: .infinity, minHeight: 240)
            }
            HStack(spacing: 10) {
                if add.isCopying { ProgressView().controlSize(.small) }
                Text(add.goal == .stay ? "FastFont only reads the folder." : "Your originals stay where they are.").font(.caption).lineLimit(1).foregroundStyle(.secondary).opacity(add.found?.families.isEmpty == false ? 1 : 0)
                Spacer(minLength: 10)
                Button("Cancel", role: .cancel) { add.cancel() }.keyboardShortcut(.cancelAction).disabled(add.isCopying)
                if add.found?.families.isEmpty != true { Button { add.add() } label: { Text(verb) }.keyboardShortcut(.defaultAction).disabled(!add.canStart) }
            }
            .controlSize(.large).padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 20)
        }
        .frame(width: 560)
        .interactiveDismissDisabled(add.isCopying)
    }

    private var sub: String {
        let from = add.urls.count == 1 ? add.urls[0].lastPathComponent : String(localized: "\(add.urls.count) items")
        guard let found = add.found, !found.families.isEmpty else { return from }
        return String(localized: "\(found.families.count) families") + " · " + from
    }
    private var verb: String {
        if add.goal == .stay { return add.urls.count == 1 ? String(localized: "Add Folder") : String(localized: "Add \(add.urls.count) Folders") }
        return add.files.isEmpty ? String(localized: "Add") : String(localized: "Add \(add.files.count) Fonts")
    }
    private func message(_ text: String) -> some View {
        VStack(spacing: 10) { Image(systemName: "questionmark.folder").font(.system(size: 30)).foregroundStyle(.tertiary); Text(text).multilineTextAlignment(.center).frame(maxWidth: 360) }.frame(maxWidth: .infinity, minHeight: 200)
    }

    private func options(_ found: FontImport) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 11) {
            GridRow { Text("Add to").gridColumnAlignment(.trailing); goalMenu.frame(maxWidth: .infinity, alignment: .leading) }
            if add.goal != .stay {
                if !found.versions.isEmpty {
                    GridRow {
                        Text("Version")
                        VStack(alignment: .leading, spacing: 3) {
                            Picker("Version", selection: $add.version) {
                                ForEach(found.versions, id: \.self) { Text(Self.name($0)).tag(Optional($0)) }
                                Divider()
                                Text("All of them").tag(FontImport.Version?.none)
                            }
                            .labelsHidden().fixedSize()
                            Text("The same styles are in there more than once.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    VStack(alignment: .leading, spacing: 9) {
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Tidy up names, with a folder for each family", isOn: $add.tidy)
                            if add.tidy, let example = add.example { Text(verbatim: example).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).padding(.leading, 20) }
                        }
                        Toggle("Activate right away", isOn: $add.activates)
                        if add.known > 0 { Toggle("Also add \(add.known) files you already have", isOn: $add.again) }
                    }
                    .toggleStyle(.checkbox).fixedSize(horizontal: true, vertical: false)
                }
            }
            if let note = note(found) { GridRow { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]); Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
        }
    }
    private static func name(_ v: FontImport.Version) -> LocalizedStringKey { switch v { case .variable: "Variable fonts"; case .otf: "OTF"; case .ttf: "TTF" } }

    private var goalMenu: some View {
        Menu {
            if add.areFolders { Button { add.goal = .stay } label: { Text("Leave it where it is") }; Divider() }
            ForEach(add.spots, id: \.self) { spot in Button { add.goal = .folder(spot) } label: { Text(verbatim: add.name(spot)) } }
            if case .new(let url) = add.goal { Button(url.lastPathComponent) {} }
            Divider()
            Button("Other Folder…") { add.choosesOther() }
        } label: {
            switch add.goal {
            case .stay: Text("Leave it where it is")
            case .folder(let spot): Text(verbatim: add.name(spot))
            case .new(let url): Text("New: \((url.path as NSString).abbreviatingWithTildeInPath)")
            }
        }
        .frame(maxWidth: 330, alignment: .leading).fixedSize(horizontal: true, vertical: false).accessibilityLabel("Add to")
    }

    /// What doesn't come along, and why.
    private func note(_ f: FontImport) -> String? {
        var lines: [String] = []
        if f.webFonts > 0, add.goal != .stay { lines.append(String(localized: "\(f.webFonts) web fonts are left out, macOS can’t use them.")) }
        if f.damaged > 0 { lines.append(String(localized: "\(f.damaged) files are damaged.")) }
        if let first = f.locked.first { lines.append(String(localized: "“\(first)” is locked with a password. Open it in the Finder first and then add the folder.")) }
        if let first = f.unreadable.first { lines.append(String(localized: "“\(first)” can’t be opened. It may be damaged.")) }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
}

/// The families that were found, each in its own font.
private struct Families: View {
    @Bindable var add: AddFonts
    let families: [FontImport.Family]
    private var chooses: Bool { families.count > 1 && add.goal != .stay }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(families) { f in row(f); if f.id != families.last?.id { Divider().padding(.leading, chooses ? 48 : 24) } }
            }
        }
        .frame(height: min(CGFloat(families.count) * 62, 290))
        .background(.primary.opacity(0.03))
        .overlay(alignment: .top) { Divider() }.overlay(alignment: .bottom) { Divider() }
    }
    private func row(_ f: FontImport.Family) -> some View {
        let isOn = !add.left.contains(f.id)
        return HStack(spacing: 10) {
            if chooses { Toggle(isOn: Binding { isOn } set: { if $0 { add.left.remove(f.id) } else { add.left.insert(f.id) } }) { Text(verbatim: f.name) }.toggleStyle(.checkbox).labelsHidden() }
            VStack(alignment: .leading, spacing: 1) {
                if let face = sample(f) { FontLine(sample: .face(face), text: f.name, size: 22).frame(height: 32) }
                Text(verbatim: about(f)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
            .opacity(isOn || !chooses ? 1 : 0.4)
        }
        .padding(.horizontal, 24).frame(maxWidth: .infinity, minHeight: 61, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
    /// The usual style, if there is one.
    private func sample(_ f: FontImport.Family) -> FontFace? {
        func far(_ x: FontFace) -> Int { abs(x.weight - 400) + (x.traits.contains(.italic) ? 1000 : 0) }
        return f.files.flatMap(\.faces).min { far($0) < far($1) }
    }
    private func about(_ f: FontImport.Family) -> String {
        var parts = [f.name, String(localized: "\(Set(f.files.flatMap(\.faces).filter { $0.familyKey == f.id }.map(\.styleKey)).count) styles")]
        parts.append(FontImport.Version.allCases.filter { v in f.files.contains { $0.version == v } }.map { $0 == .variable ? String(localized: "Variable") : $0.rawValue.uppercased() }.joined(separator: ", "))
        if !f.papers.isEmpty { parts.append(String(localized: "with license")) }
        if f.isKnown { parts.append(String(localized: "already in your library")) }
        return parts.joined(separator: " · ")
    }
}
