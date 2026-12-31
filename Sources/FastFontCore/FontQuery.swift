import Foundation

/// One line or card in the browser: a family with the styles that fit, or a single style.
public struct FontEntry: Identifiable, Sendable {
    public let id: String, family: FontFamily, faces: [FontFace], isWholeFamily: Bool
    init(id: String, family: FontFamily, faces: [FontFace], isWholeFamily: Bool) { self.id = id; self.family = family; self.faces = faces; self.isWholeFamily = isWholeFamily }
    /// A family with all its styles, wherever it was found.
    public init(_ family: FontFamily, active: Set<String>) { self.init(id: family.id, family: family, faces: family.styles.map { $0.best(active) }, isWholeFamily: true) }
    /// Stands for the family in its preview.
    public var sample: FontFace {
        faces.min { a, b in Self.distance(a) < Self.distance(b) } ?? faces[0]
    }
    private static func distance(_ f: FontFace) -> Int { abs(f.weight - 400) + (f.traits.contains(.italic) ? 1000 : 0) + (f.traits.isDisjoint(with: [.condensed, .expanded]) ? 0 : 500) + (f.health == .broken ? 9000 : 0) }
}

/// What is asked for, with everything it depends on, so it can run in the background.
public struct FontQuery: Sendable {
    public enum Sort: String, Sendable, CaseIterable { case name, styles, added, copies, source, status }
    public var library: FontLibrary, document: LibraryDocument, active: Set<String>
    public var location: LibraryLocation, criteria: SmartFilterCriteria
    public var byFamily = true, sort = Sort.name, isReversed = false
    public init(library: FontLibrary, document: LibraryDocument, active: Set<String>, location: LibraryLocation, criteria: SmartFilterCriteria, byFamily: Bool = true, sort: Sort = .name, isReversed: Bool = false) {
        self.library = library; self.document = document; self.active = active; self.location = location; self.criteria = criteria; self.byFamily = byFamily; self.sort = sort; self.isReversed = isReversed
    }

    /// The fonts of a place, whatever is being searched for.
    public static func fonts(at location: LibraryLocation, library: FontLibrary, document: LibraryDocument, active: Set<String>) -> [FontFace] {
        switch location {
        case .all:
            let hidden = Set(document.sources.filter { !$0.includeInGlobalSearch }.map(\.id))
            return hidden.isEmpty ? library.faces : library.faces.filter { !hidden.contains($0.sourceID) }
        case .active: return library.faces.filter { active.contains($0.fileID) }
        case .inactive: return library.faces.filter { !active.contains($0.fileID) }
        case .favorites: return library.faces.filter { document.favorites.contains($0.id) }
        case .issues: return library.faces.filter { $0.health != .valid }
        case .recentlyAdded:
            let since = Date().addingTimeInterval(-30 * 86400)
            return library.faces.filter { ($0.added ?? .distantPast) >= since }
        case .duplicates: return library.faces.filter { $0.health == .valid && library.copies[$0.styleKey] != nil }
        case .source(let id): return library.bySource[id] ?? []
        case .folder(let id, let path): return library.fonts(in: id, folder: path)
        case .collection(let id):
            guard let c = document.collections.first(where: { $0.id == id }) else { return [] }
            if c.familyNames.isEmpty { return c.faceIDs.compactMap { library.byID[$0] } }
            return library.faces.filter { c.faceIDs.contains($0.id) || c.familyNames.contains($0.family) }
        case .smartFilter(let id):
            guard let f = document.smartFilters.first(where: { $0.id == id }) else { return [] }
            return matching(library.faces, f.criteria, library: library, favorites: document.favorites, active: active)
        case .playground, .finder, .provider: return []
        }
    }

    /// The one place that decides whether a font fits a filter.
    public static func matching(_ faces: [FontFace], _ c: SmartFilterCriteria, library: FontLibrary, favorites: Set<String>, active: Set<String>) -> [FontFace] {
        let traits = StyleTraits(named: c.styleTraits), formats = Set(c.formats.map { $0.uppercased() }), tables = Set(c.requiredTableTags.map { $0.trimmingCharacters(in: .whitespaces).uppercased() })
        let words = FontSearch(c.searchText)
        var fits: [FontFace] = faces.filter { f in
            if c.activation != .any, active.contains(f.fileID) != (c.activation == .active) { return false }
            if !formats.isEmpty, !formats.contains(f.format) { return false }
            if c.variableOnly, !f.isVariable { return false }
            if c.favoritesOnly, !favorites.contains(f.id) { return false }
            if !c.sourceIDs.isEmpty, !c.sourceIDs.contains(f.sourceID) { return false }
            if !traits.isEmpty, f.traits.isDisjoint(with: traits) { return false }
            if !tables.isEmpty, !tables.isSubset(of: f.tables.lazy.map { $0.trimmingCharacters(in: .whitespaces).uppercased() }) { return false }
            if !c.scripts.isEmpty, !f.scripts.contains(where: c.scripts.contains) { return false }
            if c.minimumStyles != nil || c.maximumStyles != nil {
                let count = library.byFamily[f.familyKey]?.styles.count ?? 1
                if let least = c.minimumStyles, count < least { return false }
                if let most = c.maximumStyles, count > most { return false }
            }
            return true
        }
        if let wanted = c.licences, !wanted.isEmpty { fits = fits.filter { wanted.contains($0.licence) } }
        if !words.isEmpty {
            let exact = fits.filter { words.matches($0.search) }
            // Only when nothing is spelled like that: what comes close.
            if exact.isEmpty {
                var known: [String: Bool] = [:]
                fits = fits.filter { f in
                    if let k = known[f.familyKey] { return k }
                    let k = words.comesClose(to: f.familyKey); known[f.familyKey] = k
                    return k
                }
            } else { fits = exact }
        }
        return fits
    }

    public func run() -> [FontEntry] {
        let faces = Self.matching(Self.fonts(at: location, library: library, document: document, active: active), criteria, library: library, favorites: document.favorites, active: active)
        guard !Task.isCancelled else { return [] }
        var groups: [String: [FontFace]] = [:]
        for f in faces { groups[f.familyKey, default: []].append(f) }
        let words = FontSearch(criteria.searchText)
        var entries: [FontEntry] = []
        entries.reserveCapacity(groups.count)
        for family in library.families {
            guard let found = groups[family.id] else { continue }
            var chosen: [FontFace]
            if found.count == family.faceCount { chosen = family.styles.map { $0.best(active) } } else {
                let ids = Set(found.map(\.id))
                chosen = family.styles.compactMap { s in let c = s.copies.filter { ids.contains($0.id) }; return c.isEmpty ? nil : FontStyle(key: s.key, copies: c).best(active) }
            }
            if byFamily { entries.append(FontEntry(id: family.id, family: family, faces: chosen, isWholeFamily: chosen.count == family.styles.count)) }
            else { entries += chosen.map { FontEntry(id: $0.id, family: family, faces: [$0], isWholeFamily: false) }; chosen = [] }
        }
        guard !Task.isCancelled else { return [] }
        switch sort {
        case .name:
            // Families that start with what was typed come first.
            if !words.isEmpty, !isReversed { entries = entries.filter { words.leads($0.family.id) } + entries.filter { !words.leads($0.family.id) } }
        case .styles: entries = stable(entries) { $0.faces.count }
        case .added: entries = stable(entries) { $0.faces.compactMap { $0.added?.timeIntervalSinceReferenceDate }.max() ?? 0 }
        case .copies: entries = stable(entries) { library.occurrences(of: $0.faces[0]).count }
        case .status: entries = stable(entries) { e in e.faces.lazy.filter { active.contains($0.fileID) }.count }
        case .source:
            let names = Dictionary(document.sources.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            let ranked = entries.map { ($0, names[$0.faces[0].sourceID] ?? "") }
            entries = ranked.enumerated().sorted { a, b in let o = a.element.1.localizedStandardCompare(b.element.1); return o == .orderedSame ? a.offset < b.offset : o == .orderedAscending }.map(\.element.0)
        }
        return isReversed ? entries.reversed() : entries
    }

    /// Most first, equal ones by name.
    private func stable<V: Comparable>(_ entries: [FontEntry], _ value: (FontEntry) -> V) -> [FontEntry] {
        entries.map { ($0, value($0)) }.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }.map(\.element.0)
    }
}

/// The words somebody typed.
public struct FontSearch: Sendable {
    private let words: [[UInt8]]
    public init(_ text: String) { words = text.plain.split { $0.isWhitespace || $0 == "-" || $0 == "_" }.map { Array($0.utf8) } }
    public var isEmpty: Bool { words.isEmpty }

    public func matches(_ text: [UInt8]) -> Bool {
        text.withUnsafeBytes { t in words.allSatisfy { w in w.withUnsafeBytes { memmem(t.baseAddress, t.count, $0.baseAddress, $0.count) != nil } } }
    }
    public func leads(_ name: String) -> Bool { words.first.map { name.utf8.starts(with: $0) } ?? false }

    /// "helvtica" finds Helvetica, "rbto" finds Roboto.
    public func comesClose(to name: String) -> Bool {
        let parts = name.split { !$0.isLetter && !$0.isNumber }.map { Array($0.utf8) } + [Array(name.utf8).filter { $0 != 32 }]
        return words.allSatisfy { w in
            guard w.count >= 3 else { return false }
            return parts.contains { p in
                if p.count >= w.count, p.count - w.count <= max(4, w.count / 2), p.first == w.first {
                    var i = 0
                    for c in p where i < w.count && c == w[i] { i += 1 }
                    if i == w.count { return true }
                }
                guard w.count >= 4 else { return false }
                let most = w.count >= 8 ? 2 : 1
                return Self.distance(w, p) <= most || (p.count > w.count && Self.distance(w, Array(p.prefix(w.count))) <= most)
            }
        }
    }
    /// Letters to change, add, leave out or swap.
    static func distance(_ a: [UInt8], _ b: [UInt8]) -> Int {
        guard abs(a.count - b.count) <= 2, !a.isEmpty, !b.isEmpty else { return 99 }
        var before = [Int](), last = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + [Int](repeating: 0, count: b.count)
            for j in 1...b.count {
                row[j] = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { row[j] = min(row[j], before[j - 2] + 1) }
            }
            before = last; last = row
        }
        return last[b.count]
    }
}
