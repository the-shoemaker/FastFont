import AppKit
import FastFontCore
import SwiftUI

/// One card or row, from the library or from Google.
enum BrowserItem: Identifiable {
    case fonts(FontEntry), google(GoogleFamily)
    var id: String { switch self { case .fonts(let e): e.id; case .google(let f): "google:" + f.name } }
    var name: String { switch self { case .fonts(let e): e.family.name; case .google(let f): f.name } }
    @MainActor var faces: [FontFace] { switch self { case .fonts(let e): e.faces; case .google(let f): Library.shared.faces(of: f) } }
    /// A downloaded family shows its real file.
    @MainActor var sample: FontSample {
        switch self { case .fonts(let e): .face(e.sample); case .google(let f): .google(f) }
    }
    @MainActor func text(_ text: String) -> String { if case .google(let f) = self { GoogleFonts.text(text, for: f) } else { text } }
}

/// What the main window shows: the place, the search, the filters, and the fonts that fit.
@MainActor @Observable
final class Browser {
    static let shared = Browser()

    private(set) var place: LibraryLocation = .all
    var search = "" { didSet { if search != oldValue { refresh(keepsPlace: false) } } }
    var criteria = SmartFilterCriteria() { didSet { if criteria != oldValue { refresh(keepsPlace: false) } } }
    var sort = FontQuery.Sort.name { didSet { if sort != oldValue { refresh(keepsPlace: false) } } }
    var isReversed = false { didSet { if isReversed != oldValue { refresh(keepsPlace: false) } } }

    enum GoogleSort: String, CaseIterable { case popular, trending, newest, name }
    struct GoogleFilter: Equatable { var category: String?, script: String?, variable = false, downloaded = false, sort = GoogleSort.popular
        var isPlain: Bool { category == nil && script == nil && !variable && !downloaded } }
    var google = GoogleFilter() { didSet { if google != oldValue { refresh(keepsPlace: false) } } }

    private(set) var items: [BrowserItem] = []
    /// Counts up with every new list. `turn` only when it should be shown from the top.
    private(set) var version = 0
    private(set) var turn = 0
    private(set) var isReady = false
    /// While searching at home: how many families Google has for it.
    private(set) var googleHits = 0
    var selection: Set<String> = []
    /// Fonts put side by side.
    var compared: [FontFace] = []
    /// The saved filter that is being changed right now.
    private(set) var editing: UUID?
    /// Asks the list for the keyboard, or to scroll to what is chosen.
    @ObservationIgnored var focusList: (() -> Void)?
    @ObservationIgnored var showSelection: (() -> Void)?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private(set) var byID: [String: BrowserItem] = [:]
    /// The search field, so ⌘F can reach it.
    @ObservationIgnored var focusSearch: (() -> Void)?

    static let googlePlace = LibraryLocation.provider("google-fonts")
    var isGoogle: Bool { place == Self.googlePlace }
    /// Comparing and finding are pages of their own, without a list.
    var hasList: Bool { place != .playground && place != .finder }
    var selected: [BrowserItem] { items.filter { selection.contains($0.id) } }
    var selectedFaces: [FontFace] { selected.flatMap(\.faces) }

    /// Places that can be named in the settings. Folders and collections aren't among them, because they come and go.
    static let named: [(String, LibraryLocation)] = [("all", .all), ("active", .active), ("favorites", .favorites), ("recent", .recentlyAdded), ("duplicates", .duplicates), ("issues", .issues), ("google", googlePlace), ("finder", .finder), ("compare", .playground)]
    static func name(_ place: LibraryLocation) -> String {
        switch place { case .source(let id): "source:\(id)"; case .folder(let id, let path): "folder:\(id):\(path)"; case .collection(let id): "collection:\(id)"; case .smartFilter(let id): "filter:\(id)"; default: named.first { $0.1 == place }?.0 ?? "all" }
    }
    /// The page that was open last.
    private static var kept: String? { get { Place.defaults.string(forKey: "lastPlace") } set { Place.defaults.set(newValue, forKey: "lastPlace") } }
    /// Where FastFont begins. What isn't there any more leads to all fonts.
    func open() {
        guard place == .all else { return } // Somebody was quicker.
        let wanted = Prefs.shared.startsWith == "last" ? Self.kept ?? "all" : Prefs.shared.startsWith, parts = wanted.split(separator: ":", maxSplits: 2).map(String.init), id = parts.count > 1 ? UUID(uuidString: parts[1]) : nil, d = Library.shared.document
        if let p = Self.named.first(where: { $0.0 == wanted })?.1 { go(p); return }
        switch (parts[0], id) {
        case ("source", let id?) where d.sources.contains { $0.id == id }: go(.source(id))
        case ("folder", let id?) where parts.count > 2 && !Library.shared.fonts.fonts(in: id, folder: parts[2]).isEmpty: go(.folder(id, parts[2]))
        case ("collection", let id?) where d.collections.contains { $0.id == id }: go(.collection(id))
        case ("filter", let id?) where d.smartFilters.contains { $0.id == id }: go(.smartFilter(id))
        default: go(.all)
        }
    }

    func start() {
        Library.shared.onChange = { [weak self] change in
            guard let self else { return }
            switch change {
            case .fonts: GoogleFonts.shared.libraryChanged(); compared = compared.compactMap { Library.shared.fonts.byID[$0.id] ?? (Trials.shared.has($0) ? $0 : nil) }; refresh()
            case .document: refresh()
            case .active: if place == .active || place == .inactive || criteria.activation != .any || sort == .status { refresh() } else if case .smartFilter = place { refresh() }
            }
        }
    }

    func go(_ new: LibraryLocation) {
        if new != place { Self.kept = Self.name(new); selection = []; editing = nil; search = ""; if !new.keepsFilters { criteria = SmartFilterCriteria() }; place = new }
        if isGoogle { Task { await GoogleFonts.shared.open(); refresh(keepsPlace: false) } }
        refresh(keepsPlace: false)
    }
    /// The same words, but at Google.
    func searchGoogle() { let words = search; google = GoogleFilter(sort: google.sort); go(Self.googlePlace); search = words }

    var filterCount: Int {
        let c = criteria
        return c.formats.count + c.styleTraits.count + c.requiredTableTags.count + c.scripts.count + c.sourceIDs.count + (c.licences?.count ?? 0) + (c.variableOnly ? 1 : 0) + (c.favoritesOnly ? 1 : 0) + (c.minimumStyles == nil ? 0 : 1) + (c.maximumStyles == nil ? 0 : 1)
    }
    /// Search and filters together, as they are saved.
    var wanted: SmartFilterCriteria { var c = criteria; c.searchText = search; return c }
    func clearFilters() { let on = criteria.activation; criteria = SmartFilterCriteria(activation: on); google = GoogleFilter(sort: google.sort) }

    func refresh(keepsPlace: Bool = true) {
        work?.cancel()
        let library = Library.shared
        guard library.isLoaded else { return }
        let query = FontQuery(library: library.fonts, document: library.document, active: library.active, location: place, criteria: wanted, byFamily: Prefs.shared.byFamily, sort: sort, isReversed: isReversed)
        let families = GoogleFonts.shared.families, index = GoogleFonts.shared.search, filter = google, isGoogle = isGoogle, words = search, there = GoogleFonts.shared.downloaded
        work = Task {
            let (new, hits) = await Task.detached(priority: .userInitiated) { () -> ([BrowserItem], Int) in
                if isGoogle { return (Self.google(families, index, filter, words, there).map(BrowserItem.google), 0) }
                let own = query.run()
                return (own.map(BrowserItem.fonts), words.isEmpty ? 0 : Self.google(families, index, GoogleFilter(), words, there).count)
            }.value
            guard !Task.isCancelled else { return }
            items = new; googleHits = hits
            byID = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let left = selection.filter { byID[$0] != nil }
            if left != selection { selection = left }
            version += 1
            if !keepsPlace { turn += 1 }
            isReady = true
        }
    }
    /// For tests: until the list is up to date.
    func settled() async { while true { let now = work; await now?.value; if now == work { return } } }

    nonisolated private static func google(_ all: [GoogleFamily], _ index: [String: [UInt8]], _ filter: GoogleFilter, _ text: String, _ there: Set<String>) -> [GoogleFamily] {
        var list = all.filter { f in
            (filter.category == nil || f.category == filter.category) && (filter.script == nil || f.scripts.contains(filter.script!)) && (!filter.variable || f.isVariable) && (!filter.downloaded || there.contains(f.folderName))
        }
        let words = FontSearch(text)
        if !words.isEmpty {
            let exact = list.filter { words.matches(index[$0.id] ?? []) }
            list = exact.isEmpty ? list.filter { words.comesClose(to: $0.name.plain) } : exact
        }
        switch filter.sort {
        case .popular: list.sort { $0.popularity < $1.popularity }
        case .trending: list.sort { $0.trending < $1.trending }
        case .newest: list.sort { $0.added != $1.added ? $0.added > $1.added : $0.popularity < $1.popularity }
        case .name: break
        }
        return words.isEmpty ? list : list.filter { words.leads($0.name.plain) } + list.filter { !words.leads($0.name.plain) }
    }

    // MARK: What the user does with the chosen fonts

    /// A double-click does what the settings say, and everywhere the same.
    func doubleClicked(_ item: BrowserItem) {
        switch Prefs.shared.doubleClick {
        case .details: DetailsWindow.show(item)
        case .activate: toggle([item])
        case .compare: compare([item])
        }
    }
    /// The entry for one style, with its whole family. Also for a family from Google that is only being tried.
    func item(of face: FontFace) -> BrowserItem? {
        if let f = Trials.shared.family(of: face) { return .google(f) }
        return Library.shared.fonts.byFamily[face.familyKey].map { .fonts(FontEntry($0, active: Library.shared.active)) }
    }
    func showDetails(of face: FontFace) { if let i = item(of: face) { DetailsWindow.show(i, tab: .text, style: face.styleKey) } }

    func toggle(_ items: [BrowserItem]) {
        let families = items.compactMap { if case .google(let f) = $0 { f } else { nil } }
        if families.isEmpty { Library.shared.toggle(items.flatMap(\.faces)) } else { GoogleFonts.shared.toggle(families) }
    }
    func setOn(_ on: Bool, _ items: [BrowserItem]) {
        let families = items.compactMap { if case .google(let f) = $0 { f } else { nil } }
        if families.isEmpty { Library.shared.setOn(on, items.flatMap(\.faces)) } else { GoogleFonts.shared.setOn(on, families) }
    }
    /// With the fonts of these items. Google's are fetched first.
    func with(_ items: [BrowserItem], _ use: @escaping ([FontFace]) -> Void) {
        let families = items.compactMap { if case .google(let f) = $0 { f } else { nil } }
        if families.isEmpty { use(items.flatMap(\.faces)) } else { GoogleFonts.shared.with(families, use) }
    }
    /// One family with all its styles, or several with one each. Families from Google are only borrowed for it.
    func compare(_ items: [BrowserItem]) {
        guard !items.isEmpty, items.count <= 25 || Ask.sure(String(localized: "Compare \(items.count) families?"), String(localized: "They will all be below each other on one page."), String(localized: "Compare")) else { return }
        func pick(_ i: BrowserItem) -> [FontFace] {
            var all = i.faces
            if all.isEmpty, case .google(let f) = i { all = Trials.shared.faces[f.id] ?? [] }
            if items.count == 1, all.count <= 12 { return all }
            if case .face(let f) = i.sample { return [f] }
            return all.min { abs($0.weight - 400) + ($0.traits.contains(.italic) ? 1000 : 0) < abs($1.weight - 400) + ($1.traits.contains(.italic) ? 1000 : 0) }.map { [$0] } ?? []
        }
        let away = items.compactMap { i -> GoogleFamily? in if case .google(let f) = i, i.faces.isEmpty { f } else { nil } }
        if away.isEmpty { compare(items.flatMap(pick)); return }
        go(.playground)
        Task {
            await withTaskGroup(of: Void.self) { group in for f in away { group.addTask { await Trials.shared.open(f) } } }
            if let problem = away.lazy.compactMap({ Trials.shared.problems[$0.id] }).first { Library.shared.notice = .init(text: problem, isProblem: true) }
            let faces = items.flatMap(pick)
            for f in faces where !compared.contains(f) { compared.append(f) }
        }
    }
    func compare(_ faces: [FontFace]) {
        for f in faces where !compared.contains(f) { compared.append(f) }
        go(.playground)
    }

    // MARK: Saved filters

    /// Opens a saved filter's rules in the filter bar. What is changed there only counts once it is saved.
    func edit(_ filter: SmartFontFilter) {
        go(.all); editing = filter.id
        criteria = filter.criteria; search = filter.criteria.searchText
    }
    func finishEditing(saves: Bool) {
        guard let id = editing else { return }
        if saves { Library.shared.change(filter: id, criteria: wanted) }
        editing = nil; search = ""; criteria = SmartFilterCriteria()
        go(.smartFilter(id))
    }

    var title: String {
        let d = Library.shared.document
        switch place {
        case .all: return String(localized: "All Fonts")
        case .active: return String(localized: "Active")
        case .inactive: return String(localized: "Inactive")
        case .favorites: return String(localized: "Favorites")
        case .recentlyAdded: return String(localized: "Recently Added")
        case .duplicates: return String(localized: "Duplicates")
        case .issues: return String(localized: "Problems")
        case .playground: return String(localized: "Compare")
        case .finder: return String(localized: "Find a Font")
        case .provider: return "Google Fonts"
        case .source(let id): return d.sources.first { $0.id == id }?.name ?? ""
        case .folder(_, let path): return (path as NSString).lastPathComponent
        case .collection(let id): return d.collections.first { $0.id == id }?.name ?? ""
        case .smartFilter(let id): return d.smartFilters.first { $0.id == id }?.name ?? ""
        }
    }
}

private extension LibraryLocation {
    var keepsFilters: Bool { switch self { case .smartFilter, .playground, .finder, .provider: false; default: true } }
}
