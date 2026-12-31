import Foundation

/// What another font manager knows: its folder, its collections and what is switched on there.
public struct OtherSetup: Sendable {
    /// A font as the other app names it. Not every app knows the file.
    public struct Font: Hashable, Sendable {
        public let name: String, path: String?
        public init(name: String, path: String?) { self.name = name; self.path = path }
    }
    public struct Group: Sendable { public let name: String, fonts: [Font]; public init(name: String, fonts: [Font]) { self.name = name; self.fonts = fonts } }
    /// How things looked there. Only what somebody has changed.
    public struct Look: Equatable, Sendable {
        public var text: String?, size: Double?, byFamily: Bool?, isDark: Bool?
        /// Paper and ink, 0xRRGGBB.
        public var ground: UInt32?, ink: UInt32?
        public init() {}
        public var isEmpty: Bool { self == Look() }
    }
    public var root: URL?
    public var active: [Font] = [], favorites: [Font] = [], groups: [Group] = []
    public var look = Look()
    /// Where it puts the fonts that are on, so that macOS finds them.
    public var links: URL?
    /// Files of it that it knows about, for saying how many there are.
    public var files = 0
    public var opensAtLogin = false
    public init() {}
}

public enum FontBase {
    public static let bundleID = "com.dominiklevitsky.fontbase"
    /// Where it keeps its data.
    public static func data(home: URL) -> URL { home.appendingPathComponent("Library/Application Support/FontBase", isDirectory: true) }

    public enum Problem: LocalizedError { case unreadable; public var errorDescription: String? { String(localized: "FontBase’s data can’t be read. You can still add its folder, and FastFont shows all the fonts in it.") } }

    /// Reads a copy, because FontBase may be writing at the same time. `temp` is for that copy and is gone afterwards.
    public static func read(_ data: URL, home: URL, temp: URL) throws -> OtherSetup {
        let fm = FileManager.default
        try fm.createDirectory(at: temp, withIntermediateDirectories: true); defer { try? fm.removeItem(at: temp) }
        let copy = temp.appendingPathComponent("IndexedDB")
        do { try fm.copyItem(at: data.appendingPathComponent("IndexedDB"), to: copy) } catch { throw Problem.unreadable }
        guard let all = try? ChromiumStore.read(copy), let settings = all["fontbase_settings"], let root = settings["rootFolder"].string, !root.isEmpty else { throw Problem.unreadable }
        return setup(all, settings, root: root)
    }
    static func setup(_ all: [String: ChromiumStore.Value], _ settings: ChromiumStore.Value, root: String) -> OtherSetup {
        var new = OtherSetup()
        new.root = URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL
        // Every file with the name of the font in it. FontBase knows a font by its PostScript name, and the file by its way from the root.
        var places: [String: [String]] = [:]
        for (path, file) in all["fontbase_pathsAll"]?.fields ?? [:] { if let id = file["id"].string { places[id, default: []].append(path) } }
        new.files = all["fontbase_pathsAll"]?.fields.count ?? 0
        func full(_ path: String) -> String { new.root!.path + (path.hasPrefix("/") ? "" : "/") + path }
        let on = (all["fontbase_fontsStatus"]?.fields ?? [:]).compactMapValues(\.string)
        func font(_ id: String) -> OtherSetup.Font { .init(name: id, path: (on[id] ?? places[id]?.min()).map(full)) }
        new.active = on.keys.sorted().map(font)
        var groups: [OtherSetup.Group] = []
        for (_, c) in all["fontbase_collectionsAll"]?.fields ?? [:] {
            let fonts = c["query"]["ids"].items.compactMap(\.string).map(font), type = c["type"].string ?? ""
            if type == "favorites" { new.favorites = fonts } else if type != "default", !fonts.isEmpty, let name = c["name"].string, !name.isEmpty { groups.append(.init(name: name, fonts: fonts)) }
        }
        // Tags of one's own are collections as well, only by another name.
        var tags: [String: [OtherSetup.Font]] = [:]
        for (id, list) in all["fontbase_fontsTagsUser"]?.fields ?? [:] { for tag in list.items.compactMap(\.string) { tags[tag, default: []].append(font(id)) } }
        for (tag, fonts) in tags where !groups.contains(where: { $0.name == tag }) { groups.append(.init(name: tag, fonts: fonts.sorted { $0.name < $1.name })) }
        new.groups = groups.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        let style = all["fontbase_style"] ?? .none
        if let t = style["sample"].string?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t != "The quick brown fox jumps over the lazy dog." { new.look.text = t }
        if let s = style["fontSize"].double ?? settings["fontSize"].double, s != 42 { new.look.size = s }
        if case .bool(let b) = settings["groupFonts"] { new.look.byFamily = b }
        if let theme = settings["theme"].string?.lowercased(), theme.contains("dark") || theme.contains("light") { new.look.isDark = theme.contains("dark") }
        if let g = colour(style["background"].string), let i = colour(style["color"].string), g != 0xFAFAFA || i != 0x222222 { new.look.ground = g; new.look.ink = i }
        new.links = settings["fontBaseDir"].string.map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
        new.opensAtLogin = settings["autostart"].isTrue
        return new
    }
    static func colour(_ s: String?) -> UInt32? {
        guard var h = s, h.hasPrefix("#") else { return nil }
        h.removeFirst(); if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        return h.count == 6 ? UInt32(h, radix: 16) : nil
    }

    /// What FontBase left switched on when it was closed: links or copies that carry the name it gives them, and lead to or equal the original.
    /// Nothing else in that folder counts, and the originals are never touched.
    public static func leftovers(_ setup: OtherSetup) -> [URL] {
        guard let links = setup.links, let root = setup.root, links.path != root.path, !root.path.hasPrefix(links.path + "/"), !links.path.hasPrefix(root.path + "/") else { return [] }
        let fm = FileManager.default
        return setup.active.compactMap { f in
            guard let path = f.path, !f.name.contains("/") else { return nil }
            let file = links.appendingPathComponent(f.name + "." + (path as NSString).pathExtension.lowercased())
            guard let info = try? fm.attributesOfItem(atPath: file.path) else { return nil }
            if info[.type] as? FileAttributeType == .typeSymbolicLink { return (try? fm.destinationOfSymbolicLink(atPath: file.path)) == path || file.resolvingSymlinksInPath().path == URL(fileURLWithPath: path).resolvingSymlinksInPath().path ? file : nil }
            let original = try? fm.attributesOfItem(atPath: path)
            return info[.type] as? FileAttributeType == .typeRegular && original?[.size] as? Int == info[.size] as? Int ? file : nil
        }
    }
}

/// Finds the fonts of another app in this library.
public struct OtherMatcher: Sendable {
    private let byPath: [String: [FontFace]], byName: [String: [FontFace]], root: String?
    public init(_ faces: [FontFace], root: URL?) {
        var paths: [String: [FontFace]] = [:], names: [String: [FontFace]] = [:]
        for f in faces where f.health == .valid { paths[Self.plain(f.path), default: []].append(f); if let n = f.postScriptName { names[n, default: []].append(f) } }
        byPath = paths; byName = names; self.root = root?.path
    }
    /// The same letters can be written in two ways, and the disk doesn't tell capitals apart.
    private static func plain(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased() }

    /// The style in the very file the other app used. If that file is gone, the same font from another one, best from the same folder.
    public func face(_ f: OtherSetup.Font) -> FontFace? {
        if let path = f.path, let there = byPath[Self.plain(path)] { return there.first { $0.postScriptName == f.name } ?? there.min { $0.faceIndex < $1.faceIndex } }
        guard let same = byName[f.name] else { return nil }
        return same.min { a, b in let x = root.map { a.path.hasPrefix($0 + "/") } ?? false, y = root.map { b.path.hasPrefix($0 + "/") } ?? false; return x != y ? x : a.path < b.path }
    }
}
