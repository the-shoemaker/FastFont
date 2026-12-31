import FastFontCore
import SwiftUI
import UniformTypeIdentifiers

/// Which parts and folders of the sidebar are open, kept between launches.
@MainActor @Observable
final class SidebarParts {
    static let shared = SidebarParts()
    @ObservationIgnored private let d = Place.defaults
    private(set) var closed: Set<String> { didSet { d.set(Array(closed), forKey: "sidebarClosedParts") } }
    private(set) var open: Set<String> { didSet { d.set(Array(open), forKey: "sidebarOpenFolders") } }
    /// Entries and parts that were taken out of the sidebar. All fonts always stay.
    private(set) var hidden: Set<String> { didSet { d.set(Array(hidden).sorted(), forKey: "sidebarHidden") } }
    private init() { hidden = Set(d.stringArray(forKey: "sidebarHidden") ?? []); closed = Set(d.stringArray(forKey: "sidebarClosedParts") ?? []); open = Set(d.stringArray(forKey: "sidebarOpenFolders") ?? []) }
    func isOpen(_ part: String) -> Bool { !closed.contains(part) }
    func toggle(_ part: String) { if closed.remove(part) == nil { closed.insert(part) } }

    static let parts = ["collections", "filters", "folders"]
    func shows(_ entry: String) -> Bool { !hidden.contains(entry) }
    func hide(_ entry: String, _ away: Bool = true) {
        guard hidden.contains(entry) != away else { return }
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .smooth(duration: 0.22)) { if away { hidden.insert(entry) } else { hidden.remove(entry) } }
        // Nobody should stand on something that is gone.
        if away, Browser.name(Browser.shared.place) == entry { Browser.shared.go(.all) }
    }
    static func title(_ entry: String) -> LocalizedStringResource {
        switch entry {
        case "active": "Active"; case "favorites": "Favorites"; case "recent": "Recently Added"; case "duplicates": "Duplicates"; case "issues": "Problems"; case "google": .ready("Google Fonts"); case "finder": "Find a Font"; case "compare": "Compare"
        case "collections": "Collections"; case "filters": "Smart Filters"; case "folders": "Folders"; default: "All Fonts"
        }
    }

    static func key(_ source: UUID, _ path: String) -> String { source.uuidString + ":" + path }
    /// With `deep`, everything inside opens or closes as well.
    func toggle(_ source: UUID, _ path: String, _ children: [FontFolder], deep: Bool) {
        var keys: Set = [Self.key(source, path)]
        let opens = !open.contains(Self.key(source, path))
        if deep { func walk(_ list: [FontFolder]) { for f in list where !f.children.isEmpty { keys.insert(Self.key(source, f.path)); walk(f.children) } }; walk(children) }
        if opens { open.formUnion(keys) } else { open.subtract(keys) }
    }
}

struct Sidebar: View {
    struct Row: Identifiable {
        let place: LibraryLocation, title: String, symbol: String
        var depth = 0, children: [FontFolder] = [], isOpen = false, isAway = false, source: UUID?, path = ""
        var id: LibraryLocation { place }
        var isGroup: Bool { Library.Owner.of(place) != nil }
    }
    private var library: Library { .shared }
    private var browser: Browser { .shared }
    private var parts: SidebarParts { .shared }

    private var start: [Row] {
        let places = library.counts.places
        var rows = [Row(place: .all, title: String(localized: "All Fonts"), symbol: "textformat"), Row(place: .active, title: String(localized: "Active"), symbol: "checkmark.circle"),
                    Row(place: .favorites, title: String(localized: "Favorites"), symbol: "heart"), Row(place: .recentlyAdded, title: String(localized: "Recently Added"), symbol: "clock")]
        // Only there when there is something to see.
        if places[.duplicates]?.all ?? 0 > 0 || browser.place == .duplicates { rows.append(Row(place: .duplicates, title: String(localized: "Duplicates"), symbol: "square.on.square")) }
        if places[.issues]?.all ?? 0 > 0 || browser.place == .issues { rows.append(Row(place: .issues, title: String(localized: "Problems"), symbol: "exclamationmark.triangle")) }
        return rows.filter(shows)
    }
    /// What was taken out still shows while it is open, for example from the menu.
    private func shows(_ row: Row) -> Bool { parts.shows(Browser.name(row.place)) || browser.place == row.place }
    private var more: [Row] { Self.more.filter(shows) }
    private static let more = [Row(place: Browser.googlePlace, title: "Google Fonts", symbol: "globe"), Row(place: .finder, title: String(localized: "Find a Font"), symbol: "text.viewfinder"), Row(place: .playground, title: String(localized: "Compare"), symbol: "rectangle.split.1x2")]
    private var folders: [Row] {
        var rows: [Row] = []
        for s in library.document.sources where !library.isGoogle(s) {
            let tree = library.fonts.folders[s.id] ?? [], isOpen = parts.open.contains(SidebarParts.key(s.id, ""))
            rows.append(Row(place: .source(s.id), title: s.name, symbol: "folder", children: tree, isOpen: isOpen, isAway: library.away.contains(s.id), source: s.id))
            guard isOpen else { continue }
            func walk(_ list: [FontFolder], _ depth: Int) {
                for f in list {
                    let open = !f.children.isEmpty && parts.open.contains(SidebarParts.key(s.id, f.path))
                    rows.append(Row(place: .folder(s.id, f.path), title: f.name, symbol: "folder", depth: depth, children: f.children, isOpen: open, source: s.id, path: f.path))
                    if open { walk(f.children, depth + 1) }
                }
            }
            walk(tree, 1)
        }
        return rows
    }
    private var all: [Row] {
        var rows = start + more
        if parts.shows("collections"), parts.isOpen("collections") { rows += collections }
        if parts.shows("filters"), parts.isOpen("filters") { rows += filters }
        if parts.shows("folders"), parts.isOpen("folders") { rows += folders }
        return rows
    }
    private var collections: [Row] { library.document.collections.map { Row(place: .collection($0.id), title: $0.name, symbol: "square.stack") } }
    private var filters: [Row] { library.document.smartFilters.map { Row(place: .smartFilter($0.id), title: $0.name, symbol: "line.3.horizontal.decrease.circle") } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                PartFadingScroll(behind: (22, 20)) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(start) { SidebarRow(row: $0) }
                        if !more.isEmpty { Color.clear.frame(height: 14) }
                        ForEach(more) { SidebarRow(row: $0) }
                        if parts.shows("collections") {
                            header("Collections", "collections", "New Collection…") { NameSheet.newCollection() }
                            if parts.isOpen("collections") { ForEach(collections) { SidebarRow(row: $0) } }
                        }
                        if !filters.isEmpty, parts.shows("filters") {
                            header("Smart Filters", "filters", nil) {}
                            if parts.isOpen("filters") { ForEach(filters) { SidebarRow(row: $0) } }
                        }
                        if parts.shows("folders") {
                            header("Folders", "folders", "Add Folder…") { AppMenu.addFolder() }
                            if parts.isOpen("folders") { ForEach(folders) { SidebarRow(row: $0) } }
                        }
                    }
                    .padding(.horizontal, 10).padding(.bottom, 4)
                }
                .onChange(of: browser.place) { proxy.scrollTo(browser.place) }
            }
            .focusable().focusEffectDisabled()
            .onKeyPress(.upArrow) { move(-1) }.onKeyPress(.downArrow) { move(1) }
            .onKeyPress(.leftArrow) { fold(false) }.onKeyPress(.rightArrow) { fold(true) }
            SidebarFoot().zIndex(1)
        }
        .background { ZStack { SidebarMaterial(); if let c = Stage.worn { c.paper; Color.primary.opacity(0.045) } }.ignoresSafeArea() }
        .modifier(TakesFiles(shows: false))
        .accessibilityLabel("Sidebar")
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let rows = all
        guard let at = rows.firstIndex(where: { $0.place == browser.place }) else { return .ignored }
        browser.go(rows[min(max(at + step, 0), rows.count - 1)].place)
        return .handled
    }
    private func fold(_ opens: Bool) -> KeyPress.Result {
        guard let row = all.first(where: { $0.place == browser.place }), let source = row.source, !row.children.isEmpty, row.isOpen != opens else { return .ignored }
        parts.toggle(source, row.path, row.children, deep: false)
        return .handled
    }
    private func header(_ title: LocalizedStringKey, _ part: String, _ add: LocalizedStringKey?, _ action: @escaping () -> Void) -> some View { SidebarHeader(title: title, part: part, add: add, action: action) }
}

struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar; view.blendingMode = .behindWindow; view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct SidebarHeader: View {
    let title: LocalizedStringKey, part: String, add: LocalizedStringKey?, action: () -> Void
    @State private var isOver = false
    var body: some View {
        let isOpen = SidebarParts.shared.isOpen(part)
        HStack(spacing: 4) {
            Button { SidebarParts.shared.toggle(part) } label: {
                HStack(spacing: 5) {
                    Text(title).font(.system(size: 11, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(isOpen ? 90 : 0)).opacity(isOver || !isOpen ? 1 : 0)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.tertiary).contentShape(.rect)
            }
            .accessibilityValue(isOpen ? Text("Unfolded") : Text("Folded"))
            if let add {
                Button(action: action) { Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 26, height: 26).contentShape(.rect) }.buttonStyle(Felt())
                    .tip(add).accessibilityLabel(add)
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 10).padding(.trailing, 3).padding(.top, 14).frame(height: 38)
        .contentShape(.rect).onHover { isOver = $0 }
        .contextMenu { HideMenu(entry: part) }
    }
}

/// Takes an entry out of the sidebar. It comes back in the settings.
private struct HideMenu: View {
    let entry: String
    var body: some View {
        if entry != "all" { Button("Remove from Sidebar", systemImage: "eye.slash") { SidebarParts.shared.hide(entry) } }
        Button("Choose What the Sidebar Shows…", systemImage: "sidebar.left") { AppSettings.show("sidebar") }
    }
}

private struct SidebarRow: View {
    let row: Sidebar.Row
    @State private var isOver = false
    @State private var isTarget = false
    private var library: Library { .shared }
    private var browser: Browser { .shared }

    var body: some View {
        let isChosen = browser.place == row.place, count = library.counts.places[row.place], isOn = row.isGroup && library.isGroupOn(row.place)
        HStack(spacing: 8) {
            if row.source != nil {
                Button { SidebarParts.shared.toggle(row.source!, row.path, row.children, deep: NSEvent.modifierFlags.contains(.option)) } label: {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary).rotationEffect(.degrees(row.isOpen ? 90 : 0)).frame(width: 24, height: 30).contentShape(.rect)
                }
                .buttonStyle(.plain).opacity(row.children.isEmpty ? 0 : 1).disabled(row.children.isEmpty).padding(.leading, -9).padding(.trailing, -10)
                .accessibilityLabel(row.isOpen ? Text("Fold") : Text("Unfold"))
            }
            Image(systemName: row.isAway ? "externaldrive.badge.questionmark" : row.symbol).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 18)
            Text(verbatim: row.title).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            if row.isGroup, isOver || isOn {
                Toggle(isOn: Binding { isOn } set: { _ in library.toggleGroup(row.place) }) { Text("\(row.title) active") }
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            } else if row.place == Browser.googlePlace, !GoogleFonts.shared.updates.isEmpty {
                Text(GoogleFonts.shared.updates.count, format: .number).font(.system(size: 10.5, weight: .semibold)).monospacedDigit().padding(.horizontal, 6).padding(.vertical, 1.5).background(.primary.opacity(0.12), in: .capsule).accessibilityLabel("Newer versions are available")
            } else if row.place == .playground {
                if !browser.compared.isEmpty { number(browser.compared.count) }
            } else if let count, count.all > 0 { number(count.all) }
        }
        .padding(.leading, 10 + CGFloat(row.depth) * 11).padding(.trailing, 9).frame(height: 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(isTarget ? 0.2 : isChosen ? 0.1 : isOver ? 0.045 : 0), in: .rect(cornerRadius: 9, style: .continuous))
        .contentShape(.rect)
        .onTapGesture { browser.go(row.place) }
        .onHover { isOver = $0 }
        .contextMenu {
            PlaceMenu(place: row.place)
            if !row.isGroup {
                if ![.all, .active, .favorites, .recentlyAdded, .issues].contains(row.place) { Divider() }
                HideMenu(entry: Browser.name(row.place))
            }
        }
        .modifier(TakesFonts(place: row.place, spot: row.isAway ? nil : row.source.map { .init(source: $0, path: row.path) }, isTarget: $isTarget))
        // Held over a folder for a moment, it opens.
        .task(id: isTarget) {
            guard isTarget, let source = row.source, !row.children.isEmpty, !row.isOpen else { return }
            try? await Task.sleep(for: .seconds(0.7))
            if !Task.isCancelled { SidebarParts.shared.toggle(source, row.path, row.children, deep: false) }
        }
        .opacity(row.isAway ? 0.55 : 1)
        .hoverCard { PlaceCard(place: row.place, title: row.title, symbol: row.symbol, isAway: row.isAway) }
        .accessibilityHint(row.isAway ? Text("This folder can’t be reached right now. Active fonts stay on.") : count.map { $0.on > 0 ? Text("\($0.all) families, \($0.on) styles active") : Text("\($0.all) families") } ?? Text(verbatim: ""))
        .accessibilityElement(children: .contain).accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton).accessibilityLabel(Text(verbatim: row.title)).accessibilityAction { browser.go(row.place) }
        .id(row.place)
    }
    private func number(_ n: Int) -> some View { Text(n, format: .number).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.tertiary) }
}

extension UTType { static let fastFontItems = UTType(exportedAs: "ch.fastfont.items") }

/// Files from the Finder, dropped anywhere in the window.
struct TakesFiles: ViewModifier {
    /// Says so while they are held over it.
    let shows: Bool
    @State private var isTarget = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content
            .overlay {
                if shows, isTarget {
                    VStack(spacing: 10) { Image(systemName: Browser.shared.place == .finder ? "text.viewfinder" : "plus.circle.fill").font(.system(size: 34)); Text(Browser.shared.place == .finder ? "Drop to find the font" : "Drop to add fonts").font(.title3.bold()) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.regularMaterial).ignoresSafeArea().allowsHitTesting(false).transition(.opacity)
                }
            }
            .animation(still ? nil : .easeOut(duration: 0.15), value: isTarget)
            .onDrop(of: [.fileURL, .image], delegate: FileDrop(isTarget: $isTarget, takesPictures: true) { FileDrop.take($0) })
            .sheet(isPresented: Binding { shows && AddFonts.now.sheet != nil } set: { if !$0 { AddFonts.now.sheet?.cancel() } }) { if let add = AddFonts.now.sheet { AddFontsSheet(add: add) } }
    }
}
/// Only takes what comes from outside. FastFont's own fonts are files as well, but they are in the library already.
struct FileDrop: DropDelegate {
    @Binding var isTarget: Bool
    /// Also a picture straight out of a website or another app.
    var takesPictures = false
    let use: @MainActor ([URL]) -> Void
    func validateDrop(info: DropInfo) -> Bool { FontListCoordinator.dragged.isEmpty && info.hasItemsConforming(to: takesPictures ? [.fileURL, .image] : [.fileURL]) }
    func dropEntered(info: DropInfo) { isTarget = validateDrop(info: info) }
    func dropExited(info: DropInfo) { isTarget = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: validateDrop(info: info) ? .copy : .cancel) }
    func performDrop(info: DropInfo) -> Bool {
        isTarget = false
        let files = info.itemProviders(for: [.fileURL])
        guard validateDrop(info: info) else { return false }
        if files.isEmpty {
            guard takesPictures, let picture = info.itemProviders(for: [.image]).first else { return false }
            _ = picture.loadDataRepresentation(for: .image) { data, _ in Task { @MainActor in if let image = data.flatMap(NSImage.init(data:)) { FontFinder.shared.take(image) } } }
            return true
        }
        Task { use(await AddFonts.urls(files)) }
        return true
    }
    /// A picture shows a font, everything else has some in it.
    @MainActor static func take(_ urls: [URL]) {
        if !urls.isEmpty, urls.allSatisfy(FontFinder.isPicture) { FontFinder.shared.take(urls[0]) } else { AddFonts.start(urls) }
    }
}

/// Fonts dropped on a collection go into it, on Favorites become favourites, on Compare are put side by side. Folders take files from the Finder.
private struct TakesFonts: ViewModifier {
    let place: LibraryLocation, spot: AddFonts.Spot?
    @Binding var isTarget: Bool
    func body(content: Content) -> some View {
        switch place {
        case .collection, .favorites, .playground:
            content.onDrop(of: [.fastFontItems], isTargeted: $isTarget) { _ in
                let items = FontListCoordinator.dragged, library = Library.shared
                guard !items.isEmpty else { return false }
                if place == .playground { Browser.shared.compare(items); return true }
                Browser.shared.with(items) { faces in
                    switch place {
                    case .collection(let id): library.add(faces, to: id)
                    default: if !library.isFavorite(faces) { library.toggleFavorite(faces) }
                    }
                }
                return true
            }
        case .finder: content.onDrop(of: [.fileURL, .image], delegate: FileDrop(isTarget: $isTarget, takesPictures: true) { FileDrop.take($0) })
        default:
            if let spot { content.onDrop(of: [.fileURL], delegate: FileDrop(isTarget: $isTarget) { AddFonts.start($0, into: spot) }) } else { content }
        }
    }
}

/// What can be done with a place, by right-clicking it.
struct PlaceMenu: View {
    let place: LibraryLocation
    private var library: Library { .shared }

    var body: some View {
        switch place {
        case .source(let id):
            if let s = library.document.sources.first(where: { $0.id == id }) {
                group
                Divider()
                Button("Add Fonts…", systemImage: "plus") { AddFonts.choose(to: .folder(.init(source: id))) }.disabled(library.away.contains(id))
                Button("Look for Changes", systemImage: "arrow.clockwise") { Task { await library.scan(id, sure: true) } }
                Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([s.rootURL]) }
                Toggle("Show in All Fonts", isOn: Binding { s.includeInGlobalSearch } set: { library.setIncluded(id, $0) })
                Divider()
                Button("Remove Folder…", systemImage: "minus.circle") { library.removeSource(id) }
            }
        case .folder(let id, let path):
            group
            Divider()
            Button("Add Fonts…", systemImage: "plus") { AddFonts.choose(to: .folder(.init(source: id, path: path))) }.disabled(library.away.contains(id))
            if let s = library.document.sources.first(where: { $0.id == id }) { Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([s.rootURL.appendingPathComponent(path)]) } }
        case .collection(let id):
            if let c = library.document.collections.first(where: { $0.id == id }) {
                group
                Divider()
                Button("Add Selected Fonts", systemImage: "plus") { let b = Browser.shared; b.with(b.selected) { library.add($0, to: id) } }.disabled(Browser.shared.selection.isEmpty)
                Button("Rename…", systemImage: "pencil") { NameSheet.rename(c) }
                Button("Delete Collection", systemImage: "trash") { library.delete(collection: id) }
            }
        case .smartFilter(let id):
            if let f = library.document.smartFilters.first(where: { $0.id == id }) {
                group
                Divider()
                Button("Change Rules…", systemImage: "slider.horizontal.3") { Browser.shared.edit(f) }
                Button("Use Current Filters", systemImage: "arrow.down.to.line") { library.change(filter: id, criteria: Browser.shared.wanted) }.disabled(Browser.shared.wanted == SmartFilterCriteria())
                Button("Rename…", systemImage: "pencil") { NameSheet.rename(f) }
                Button("Delete Smart Filter", systemImage: "trash") { library.delete(filter: id) }
            }
        case Browser.googlePlace:
            Button("Refresh Catalog", systemImage: "arrow.clockwise") { Task { await GoogleFonts.shared.refresh(); Browser.shared.refresh() } }
            if let s = library.googleSource {
                Divider()
                Button("Show Downloaded", systemImage: "arrow.down.circle") { Browser.shared.go(Browser.googlePlace); Browser.shared.google.downloaded = true }
                Button(library.isGroupOn(.source(s.id)) ? "Deactivate Downloaded" : "Activate Downloaded", systemImage: "checkmark.circle") { library.toggleGroup(.source(s.id)) }
                Toggle("Activate New Fonts Automatically", isOn: Binding { library.isAutomatic(.source(s.id)) } set: { library.setAutomatic(.source(s.id), $0) })
                Toggle("Show in All Fonts", isOn: Binding { s.includeInGlobalSearch } set: { library.setIncluded(s.id, $0) })
                Button("Look for Changes", systemImage: "arrow.clockwise") { Task { await library.scan(s.id, sure: true) } }
                Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([s.rootURL]) }
                Divider()
                Button("Remove Unused Downloads", systemImage: "trash") { GoogleFonts.shared.remove(GoogleFonts.shared.unused) }.disabled(GoogleFonts.shared.unused.isEmpty)
            }
        case .finder:
            Button("Choose Picture…", systemImage: "photo") { PictureSource.choose() }
            Button("Part of the Screen", systemImage: "rectangle.dashed") { PictureSource.screen() }
            Button("Camera", systemImage: "camera") { AppMenu.shared.cameraPicture(nil) }
            Button("Paste", systemImage: "doc.on.clipboard") { PictureSource.paste() }.disabled(!PictureSource.canPaste)
        case .duplicates: Button("Clean Up Duplicates…", systemImage: "square.on.square") { Merge.start() }.disabled(library.fonts.duplicateCount == 0)
        case .playground: Button("Remove All", systemImage: "xmark") { Browser.shared.compared = [] }.disabled(Browser.shared.compared.isEmpty)
        default: EmptyView()
        }
    }
    @ViewBuilder private var group: some View {
        Button(library.isGroupOn(place) ? "Deactivate" : "Activate", systemImage: library.isGroupOn(place) ? "circle.slash" : "checkmark.circle") { library.toggleGroup(place) }
        Toggle("Activate New Fonts Automatically", isOn: Binding { library.isAutomatic(place) } set: { library.setAutomatic(place, $0) })
    }
}

/// What is going on right now, and the way to the settings.
private struct SidebarFoot: View {
    private var library: Library { .shared }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let s = library.switching { line(Text("Switching fonts…"), Double(s.done) / Double(max(s.all, 1))) }
            else if AddFonts.now.busy > 0 { Late { line(Text("Adding fonts…"), nil) } }
            else if let id = library.scanning.keys.first, let part = library.scanning[id] {
                let name = library.document.sources.first { $0.id == id }?.name ?? ""
                // A look that takes no time doesn't need to be mentioned.
                Late { line(Text("Reading “\(name)”…"), part) }.id(id)
            }
            Button { AppSettings.show() } label: {
                HStack(spacing: 8) { Image(systemName: "gearshape").font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 18); Text("Settings"); Spacer(minLength: 0) }
                    .padding(.horizontal, 20).frame(height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain).tip("Settings", "⌘,")
        }
    }
    private func line(_ text: Text, _ part: Double?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            text.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            ProgressView(value: part.map { min(max($0, 0), 1) }).progressViewStyle(.linear).controlSize(.small)
        }
        .padding(.horizontal, 20).padding(.vertical, 6).accessibilityElement(children: .combine)
    }
}
private struct Late<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var isThere = false
    var body: some View { Group { if isThere { content } else { Color.clear.frame(height: 0) } }.task { try? await Task.sleep(for: .seconds(1.5)); if !Task.isCancelled { isThere = true } } }
}
