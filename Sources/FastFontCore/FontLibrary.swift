import Foundation

/// The same style in one or more files.
public struct FontStyle: Sendable {
    public let key: String, copies: [FontFace]
    public init(key: String, copies: [FontFace]) { self.key = key; self.copies = copies }
    /// The copy that is switched on, or the first one.
    public func best(_ active: Set<String>) -> FontFace { copies.count == 1 ? copies[0] : copies.first { active.contains($0.fileID) } ?? copies[0] }
}

public final class FontFamily: Sendable, Identifiable {
    public let id: String, name: String, styles: [FontStyle], isVariable: Bool, added: Date
    public let faceCount: Int
    init(id: String, faces: [FontFace]) {
        self.id = id
        var byKey: [String: [FontFace]] = [:], order: [String] = []
        for f in faces { if byKey[f.styleKey] == nil { order.append(f.styleKey) }; byKey[f.styleKey, default: []].append(f) }
        styles = order.map { key in let c = byKey[key]!; return FontStyle(key: key, copies: c.count == 1 ? c : c.sorted { $0.path < $1.path }) }.sorted { FontFace.inOrder($0.copies[0], $1.copies[0]) }
        name = faces[0].family; isVariable = faces.contains(where: \.isVariable); faceCount = faces.count
        added = faces.compactMap(\.added).max() ?? .distantPast
    }
}

public struct FontFolder: Sendable, Identifiable {
    public let path: String, name: String
    public internal(set) var children: [FontFolder] = []
    public var id: String { path }
}

/// All fonts and every way of finding them, built once in the background and then only read.
public final class FontLibrary: Sendable {
    public let faces: [FontFace], families: [FontFamily]
    public let byID: [String: FontFace]
    public let byFamily: [String: FontFamily]
    public let bySource: [UUID: [FontFace]]
    public let folders: [UUID: [FontFolder]]
    /// How many files have the same style, for styles in more than one file.
    public let copies: [String: Int]
    public let duplicateCount: Int, issueCount: Int
    let byFolder: [String: [FontFace]]

    public static let empty = FontLibrary([])

    public init(_ faces: [FontFace]) {
        self.faces = faces
        var ids = [String: FontFace](minimumCapacity: faces.count), sources: [UUID: [FontFace]] = [:], groups: [String: [FontFace]] = [:], order: [String] = [], copies: [String: Int] = [:], issues = 0
        var folders: [String: [FontFace]] = [:]
        for f in faces {
            ids[f.id] = f
            sources[f.sourceID, default: []].append(f)
            if groups[f.familyKey] == nil { order.append(f.familyKey) }
            groups[f.familyKey, default: []].append(f)
            if f.health == .valid { copies[f.styleKey, default: 0] += 1 } else { issues += 1 }
            let folder = f.folder
            if !folder.isEmpty { folders[Self.key(f.sourceID, folder), default: []].append(f) }
        }
        byID = ids; bySource = sources; issueCount = issues
        // A style that is in one file twice, or a file that is in two folders of the library at once, isn't a copy.
        var twice: [String: Set<String>] = [:]
        for f in faces where f.health == .valid && copies[f.styleKey]! > 1 { twice[f.styleKey, default: []].insert(f.path) }
        self.copies = twice.mapValues(\.count).filter { $0.value > 1 }
        duplicateCount = self.copies.count
        families = order.map { FontFamily(id: $0, faces: groups[$0]!) }
        byFamily = Dictionary(families.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        // Fonts directly in a folder were collected above. Now each folder also gets what lies deeper.
        var trees: [UUID: [FontFolder]] = [:], all = folders
        for source in sources.keys {
            let prefix = source.uuidString + ":"
            var paths = Set<String>()
            for (key, list) in folders where key.hasPrefix(prefix) {
                var path = String(key.dropFirst(prefix.count)), first = true
                while !path.isEmpty {
                    paths.insert(path)
                    if !first { all[prefix + path, default: []].append(contentsOf: list) }
                    first = false
                    path = (path as NSString).deletingLastPathComponent
                }
            }
            trees[source] = Self.tree(paths)
        }
        byFolder = all; self.folders = trees
    }

    public func fonts(in source: UUID, folder: String) -> [FontFace] { byFolder[Self.key(source, folder)] ?? [] }
    /// Every file with the same style as this one.
    public func occurrences(of face: FontFace) -> [FontFace] { byFamily[face.familyKey]?.styles.first { $0.key == face.styleKey }?.copies ?? [face] }

    static func key(_ source: UUID, _ folder: String) -> String { source.uuidString + ":" + folder }

    private static func tree(_ paths: Set<String>) -> [FontFolder] {
        var children: [String: [String]] = [:]
        for p in paths { children[(p as NSString).deletingLastPathComponent, default: []].append(p) }
        func build(_ parent: String) -> [FontFolder] {
            (children[parent] ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { FontFolder(path: $0, name: ($0 as NSString).lastPathComponent, children: build($0)) }
        }
        return build("")
    }

    /// By family, and in a family from light to heavy. The library file keeps this order, so opening doesn't sort.
    public static func sorted(_ faces: [FontFace]) -> [FontFace] {
        var groups: [String: [FontFace]] = [:]
        for f in faces { groups[f.familyKey, default: []].append(f) }
        return groups.values.map { $0.sorted(by: FontFace.inOrder) }.sorted {
            let order = $0[0].family.localizedStandardCompare($1[0].family)
            return order == .orderedSame ? $0[0].familyKey < $1[0].familyKey : order == .orderedAscending
        }.flatMap { $0 }
    }
}
