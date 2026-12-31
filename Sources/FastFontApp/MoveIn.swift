import AppKit
import FastFontCore
import SwiftUI

/// Brings folder, collections and active fonts over from another font manager. The other app keeps everything it has.
@MainActor @Observable
final class MoveIn: Identifiable {
    enum App: String, CaseIterable { case fontBase, fontBook
        var name: String { self == .fontBase ? "FontBase" : String(localized: "Font Book") }
    }
    /// The window that is open.
    @Observable final class Now { fileprivate(set) var sheet: MoveIn? }
    static let now = Now()
    enum Step: Equatable { case looking, ready, closing, reading, switching, done }
    struct Result { var on = 0, groups = 0, favorites = 0, folder: String?, missing: [String] = [], refused = 0, closed = false }

    let app: App
    private(set) var step = Step.looking
    private(set) var setup: OtherSetup?
    private(set) var problem: String?
    private(set) var result = Result()
    var takesGroups = true
    var takesActive = true
    var takesLook: Bool
    @ObservationIgnored private var work: Task<Void, Never>?
    private var library: Library { .shared }

    private init(_ app: App) { self.app = app; takesLook = Library.shared.document.sources.isEmpty }

    // MARK: Where it is

    private static let data: URL = {
        #if DEV
        if let test = ProcessInfo.processInfo.environment["FASTFONT_FONTBASE"], Place.test != nil { return URL(fileURLWithPath: test, isDirectory: true) }
        #endif
        return FontBase.data(home: FileManager.default.homeDirectoryForCurrentUser)
    }()
    /// Collections that macOS brings along aren't anybody's own.
    private static let usual: Set<String> = ["Fixed Width", "Fun", "Modern", "PDF", "Traditional", "Web"]
    private static var bookNames: [String] { NSFontCollection.allFontCollectionNames.map(\.rawValue).filter { !$0.hasPrefix("com.apple") && !usual.contains($0) && NSFontCollection(name: .init($0), visibility: .user) != nil } }
    static func isThere(_ app: App) -> Bool {
        switch app { case .fontBase: FileManager.default.fileExists(atPath: data.appendingPathComponent("IndexedDB").path); case .fontBook: !bookNames.isEmpty }
    }
    private static var running: [NSRunningApplication] { Place.test == nil ? NSRunningApplication.runningApplications(withBundleIdentifier: FontBase.bundleID) : [] }
    var isRunning: Bool { app == .fontBase && !Self.running.isEmpty }

    static func start(_ app: App) {
        guard now.sheet == nil, Library.shared.isLoaded else { return }
        MainWindow.shared.show()
        let new = MoveIn(app); now.sheet = new
        new.work = Task { await new.look() }
    }
    func close() { guard step == .looking || step == .ready || step == .done else { return }; work?.cancel(); Self.now.sheet = nil }
    /// For tests.
    func settled() async { await work?.value }

    private static func read(_ app: App) async throws -> OtherSetup {
        if app == .fontBook { return book() }
        let data = data, temp = Place.cache.appendingPathComponent("FontBase-\(UUID().uuidString)", isDirectory: true)
        var new = try await Task.detached(priority: .userInitiated) { try FontBase.read(data, home: FileManager.default.homeDirectoryForCurrentUser, temp: temp) }.value
        // In tests nothing may touch the real links.
        if let test = Place.test { new.links = test.appendingPathComponent("Library/Fonts/FontBase", isDirectory: true) }
        return new
    }
    private static func book() -> OtherSetup {
        var new = OtherSetup()
        new.groups = bookNames.sorted().compactMap { name in
            guard let c = NSFontCollection(name: .init(name), visibility: .user) else { return nil }
            let fonts = Set((c.queryDescriptors ?? []).compactMap(\.postscriptName) + (c.matchingDescriptors ?? []).compactMap(\.postscriptName))
            return fonts.isEmpty ? nil : .init(name: name, fonts: fonts.sorted().map { .init(name: $0, path: nil) })
        }
        return new
    }
    private func look() async {
        do { setup = try await Self.read(app) } catch { problem = error.localizedDescription }
        if let root = setup?.root, !FileManager.default.fileExists(atPath: root.path) { problem = String(localized: "The folder “\((root.path as NSString).abbreviatingWithTildeInPath)” can’t be reached right now. If it is on another disk, plug that in and try again.") }
        step = .ready
    }
    func again() { problem = nil; step = .looking; work = Task { await look() } }

    // MARK: What there is

    /// The folder of the library that already holds all of it.
    var known: FontSource? {
        guard let root = setup?.root?.standardizedFileURL.path else { return nil }
        return library.document.sources.first { let p = $0.rootURL.standardizedFileURL.path; return root == p || root.hasPrefix(p + "/") }
    }
    var canStart: Bool { step == .ready && problem == nil && setup != nil && (known == nil && setup?.root != nil || takesGroups && hasGroups || takesActive && setup?.active.isEmpty == false || takesLook && setup?.look.isEmpty == false) }
    var hasGroups: Bool { setup.map { !$0.groups.isEmpty || !$0.favorites.isEmpty } ?? false }

    // MARK: Doing it

    func go() { guard canStart else { return }; work = Task { await run() } }
    private func fail(_ text: String) { problem = text; step = .ready }

    private func run() async {
        guard var setup else { return }
        result = Result()
        if isRunning {
            // Two apps that switch the same fonts on and off get in each other's way.
            step = .closing; result.closed = true
            for a in Self.running { a.terminate() }
            for _ in 0..<150 where isRunning { try? await Task.sleep(for: .milliseconds(100)) }
            if isRunning { return fail(String(localized: "FontBase doesn’t close. Close it yourself and try again. Nothing has been changed yet.")) }
            // What it wrote down at the end counts. Only not if closing emptied the list of active fonts.
            if let new = try? await Self.read(app) { let on = new.active.isEmpty ? setup.active : new.active; setup = new; setup.active = on; self.setup = setup }
        }
        var added: UUID?, id = known?.id
        if app == .fontBase {
            guard let root = setup.root else { return }
            step = .reading
            if id == nil { added = library.newSource(root); id = added }
            // Whoever knew the folder already has most of it read. Then only what is new is looked at.
            await library.scan(id!, sure: added != nil)
            if library.away.contains(id!) { return fail(String(localized: "The folder can’t be reached right now. Nothing else has been changed.")) }
        }
        step = .switching
        let faces = library.fonts.faces, root = setup.root, wanted = setup
        struct Plan: Sendable { var groups: [(String, Set<String>)] = [], favorites: Set<String> = [], active: Set<String> = [], missing: [String] = [] }
        let takesGroups = takesGroups, takesActive = takesActive
        let plan = await Task.detached(priority: .userInitiated) { () -> Plan in
            let m = OtherMatcher(faces, root: root); var p = Plan(), gone = Set<String>()
            func ids(_ list: [OtherSetup.Font]) -> Set<String> { Set(list.compactMap { f in let x = m.face(f)?.id; if x == nil { gone.insert(f.name) }; return x }) }
            if takesGroups { p.groups = wanted.groups.map { ($0.name, ids($0.fonts)) }; p.favorites = ids(wanted.favorites) }
            if takesActive { p.active = ids(wanted.active) }
            p.missing = gone.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            return p
        }.value
        // Its own links go first, or the same font would be on twice.
        if app == .fontBase, takesActive { let left = FontBase.leftovers(setup); if !left.isEmpty { await Task.detached { for url in left { try? FileManager.default.removeItem(at: url) } }.value } }
        do {
            try await library.moveIn(String(localized: "Import from \(app.name)"), from: app.rawValue, new: added) { d in
                var held = Set<String>()
                for (name, ids) in plan.groups where !ids.isEmpty {
                    // A second time it goes on with the collections from the first.
                    let at = d.collections.firstIndex { $0.name == name } ?? { d.collections.append(FontCollection(name: name)); return d.collections.count - 1 }()
                    d.collections[at].faceIDs.formUnion(ids)
                    // All of it was on, so here it is on as a whole as well.
                    if ids.isSubset(of: plan.active) { d.claims.add(owner: Library.Owner.collection(d.collections[at].id), faces: ids); held.formUnion(ids) }
                }
                d.favorites.formUnion(plan.favorites)
                let on = d.claims.effectivelyActiveFaceIDs
                for id in plan.active where !held.contains(id) && !on.contains(id) { d.claims.add(owner: Library.Owner.face(id), faces: [id]) }
            }
        } catch { return fail(String(localized: "The library can’t be saved: \(error.localizedDescription)")) }
        await library.switched()
        if takesLook { wear(setup.look) }
        // Counted afterwards, not promised beforehand.
        result.on = plan.active.filter { library.active.contains(Library.file($0)) }.count; result.refused = plan.active.count - result.on
        result.groups = plan.groups.filter { !$0.1.isEmpty }.count; result.favorites = plan.favorites.count; result.missing = plan.missing
        result.folder = id.flatMap { i in library.document.sources.first { $0.id == i }?.name }
        library.notice = nil; step = .done
        if app == .fontBase, let id { Browser.shared.go(result.on > 0 ? .active : .source(id)) }
    }
    private func wear(_ look: OtherSetup.Look) {
        let p = Prefs.shared
        if let t = look.text { p.text = t; if !p.texts.contains(where: { $0.text == t }) { p.ownTexts[app.name] = t } }
        if let s = look.size { p.size = min(max(s, Prefs.sizes.lowerBound), Prefs.sizes.upperBound) }
        if let b = look.byFamily { p.byFamily = b }
        if let d = look.isDark { p.look = d ? .dark : .light }
        if let g = look.ground, let i = look.ink { Stage.compare.keep(Colours(id: Colours.ownID, ground: g, ink: i)) }
        Browser.shared.refresh(keepsPlace: false)
    }
}

/// Shows what would come over, asks, and says at the end what did.
struct MoveInSheet: View {
    @Bindable var move: MoveIn
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(move.step == .done ? "All Done" : "Import from \(move.app.name)").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(sub).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 18)
            switch move.step {
            case .looking: ProgressView { Text("Looking at what is there…").foregroundStyle(.secondary) }.controlSize(.small).frame(maxWidth: .infinity, minHeight: 170)
            case .ready: if let s = move.setup { offer(s) }; if let p = move.problem { PartStatus(p, .problem).padding(.top, move.setup == nil ? 0 : 14) }
            case .closing, .reading, .switching: steps
            case .done: Done(move: move)
            }
            buttons.padding(.top, 22)
        }
        .font(.system(size: 13)).padding(24).frame(width: 500).interactiveDismissDisabled(move.step != .ready && move.step != .done)
    }
    private var sub: String {
        if move.step == .done { return String(localized: "Everything from \(move.app.name) that could be brought over is here.") }
        return String(localized: "\(move.app.name) keeps everything it has. Your font files stay where they are.")
    }

    // MARK: Before

    private func offer(_ s: OtherSetup) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 0) {
                if let root = s.root {
                    row("folder", Text("Folder"), Text(verbatim: (root.path as NSString).abbreviatingWithTildeInPath) + Text(verbatim: " · ") + (move.known == nil ? Text("\(s.files) font files") : Text("is in your library already")), nil)
                }
                if move.hasGroups { line; row("square.stack", Text("Collections"), Text(verbatim: groups(s)), $move.takesGroups) }
                if !s.active.isEmpty { line; row("checkmark.circle", Text("Active Fonts"), Text("\(s.active.count) fonts are on in \(move.app.name). FastFont switches the same ones on."), $move.takesActive) }
                if !s.look.isEmpty { line; row("slider.horizontal.3", Text("Settings"), Text(verbatim: look(s.look)), $move.takesLook) }
            }
            .partCard()
            if move.isRunning { note("power", "FontBase is open. It’s closed first, so that no font is on twice.") }
            else if s.active.count > Prefs.shared.warnAbove, move.takesActive { note("info.circle", "Many active fonts can make the font menus of other apps slow.") }
        }
    }
    private var line: some View { Divider().padding(.leading, 46) }
    private func row(_ symbol: String, _ title: Text, _ about: Text, _ isOn: Binding<Bool>?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) { title.fontWeight(.medium); about.font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 8)
            if let isOn { Toggle(isOn: isOn) { title }.toggleStyle(.switch).controlSize(.small).labelsHidden() } else { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary).frame(width: 32).accessibilityHidden(true) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
    private func note(_ symbol: String, _ text: LocalizedStringKey) -> some View { Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: symbol) }.font(.system(size: 12)).foregroundStyle(.secondary) }
    private func groups(_ s: OtherSetup) -> String {
        let names = s.groups.prefix(4).map { "\($0.name) (\($0.fonts.count))" } + (s.groups.count > 4 ? [String(localized: "\(s.groups.count - 4) more")] : [])
        return (names + (s.favorites.isEmpty ? [] : [String(localized: "\(s.favorites.count) favorites")])).joined(separator: ", ")
    }
    private func look(_ l: OtherSetup.Look) -> String {
        [l.text.map { "“\($0.prefix(30))”" }, l.size.map { "\(Int($0)) pt" }, l.byFamily.map { $0 ? String(localized: "grouped by family") : String(localized: "every style on its own") }, l.isDark.map { $0 ? String(localized: "dark look") : String(localized: "light look") }, l.ground == nil ? nil : String(localized: "colors for comparing")].compactMap { $0 }.joined(separator: ", ").firstUp
    }

    // MARK: Meanwhile

    private var steps: some View {
        VStack(alignment: .leading, spacing: 12) {
            if move.result.closed { step("Closing FontBase", .closing) }
            if move.app == .fontBase { step("Reading the folder", .reading) }
            step("Collections and active fonts", .switching)
            let library = Library.shared
            ProgressView(value: move.step == .reading ? library.scanning.values.first.map { min(max($0, 0), 1) } : library.switching.map { Double($0.done) / Double(max($0.all, 1)) }).progressViewStyle(.linear).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
    }
    private static let order: [MoveIn.Step] = [.closing, .reading, .switching, .done]
    private func step(_ text: LocalizedStringKey, _ which: MoveIn.Step) -> some View {
        let now = Self.order.firstIndex(of: move.step) ?? 0, own = Self.order.firstIndex(of: which) ?? 0
        return HStack(spacing: 10) {
            Group { if own < now { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) } else if own == now { ProgressView().controlSize(.small) } else { Image(systemName: "circle").foregroundStyle(.tertiary) } }.frame(width: 20)
            Text(text).foregroundStyle(own > now ? .secondary : .primary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 10) {
            Spacer()
            switch move.step {
            case .looking: Button("Cancel") { move.close() }.keyboardShortcut(.cancelAction)
            case .ready:
                Button("Cancel") { move.close() }.keyboardShortcut(.cancelAction)
                if move.problem != nil { Button("Try Again") { move.again() }.keyboardShortcut(.defaultAction) } else { Button("Import") { move.go() }.keyboardShortcut(.defaultAction).disabled(!move.canStart) }
            case .done: Button("Done") { move.close() }.keyboardShortcut(.defaultAction)
            default: EmptyView()
            }
        }
        .controlSize(.large)
    }
}

private struct Done: View {
    let move: MoveIn
    @State private var showsMissing = false
    var body: some View {
        let r = move.result
        VStack(alignment: .leading, spacing: 12) {
            if let f = r.folder { good(Text("“\(f)” is in your library")) }
            if r.groups > 0 { good(Text("\(r.groups) collections")) }
            if r.favorites > 0 { good(Text("\(r.favorites) favorites")) }
            if r.on > 0 { good(Text("\(r.on) fonts are on")) }
            if r.refused > 0 { bad(Text("\(r.refused) fonts were refused by macOS")) }
            if !r.missing.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) { bad(Text("\(r.missing.count) fonts aren’t in the folder any more")); Button(showsMissing ? "Hide" : "Show") { showsMissing.toggle() }.buttonStyle(.link) }
                    if showsMissing { ScrollView { Text(verbatim: r.missing.joined(separator: "\n")).font(.system(size: 11.5)).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }.frame(height: 110).partCard() }
                }
            }
            if move.app == .fontBase {
                Text(move.setup?.opensAtLogin == true ? "FontBase opens by itself when you log in, and then switches its own fonts on again. Turn that off in its settings, so that no font is on twice." : "Nothing in FontBase was changed. If you open it again, it switches its own fonts on as well, and then they are on twice.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
    }
    private func good(_ t: Text) -> some View { mark(t, "checkmark.circle.fill", .green) }
    private func bad(_ t: Text) -> some View { mark(t, "exclamationmark.triangle.fill", .orange) }
    private func mark(_ t: Text, _ symbol: String, _ colour: Color) -> some View { HStack(spacing: 10) { Image(systemName: symbol).foregroundStyle(colour).frame(width: 20).accessibilityHidden(true); t }.accessibilityElement(children: .combine) }
}

private extension String { var firstUp: String { prefix(1).uppercased() + dropFirst() } }
