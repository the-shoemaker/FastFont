import Foundation

/// What the user made: folders, collections, saved filters, favourites and what is switched on. Small, and saved after every change.
public struct LibraryDocument: Codable, Equatable, Sendable {
    public var version = 3
    public var sources: [FontSource] = []
    public var collections: [FontCollection] = []
    public var claims = ActivationClaimSet()
    public var smartFilters: [SmartFontFilter] = []
    public var folderRules: [FolderActivationRule] = []
    public var favorites: Set<String> = []
    public init() {}

    enum CodingKeys: String, CodingKey { case version, sources, collections, claims, smartFilters, folderRules, favorites }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 3
        sources = try c.decodeIfPresent([FontSource].self, forKey: .sources) ?? []
        collections = try c.decodeIfPresent([FontCollection].self, forKey: .collections) ?? []
        claims = try c.decodeIfPresent(ActivationClaimSet.self, forKey: .claims) ?? ActivationClaimSet()
        smartFilters = try c.decodeIfPresent([SmartFontFilter].self, forKey: .smartFilters) ?? []
        folderRules = try c.decodeIfPresent([FolderActivationRule].self, forKey: .folderRules) ?? []
        favorites = try c.decodeIfPresent(Set<String>.self, forKey: .favorites) ?? []
    }
}

/// Two files: `library-3.json` with what the user made and `faces-3.bin` with what the scans found.
/// The big `library.json` of older versions is read once and then left alone, as a way back.
public actor LibraryStore {
    public struct Loaded: Sendable {
        public var document: LibraryDocument, faces: [FontFace], cameFromOldLibrary = false
        /// The saved file was damaged and the copy before it was used.
        public var usedBackup = false
        /// The list of fonts is gone, but the folders are known: scan them again.
        public var needsScan = false
    }
    public nonisolated let folder: URL
    private var documentURL: URL { folder.appendingPathComponent("library-3.json") }
    private var backupURL: URL { folder.appendingPathComponent("library-3.backup.json") }
    private var facesURL: URL { folder.appendingPathComponent("faces-3.bin") }
    private var oldURL: URL { folder.appendingPathComponent("library.json") }
    private var lastBackup = Date.distantPast

    public static var usualFolder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FastFont", isDirectory: true) }
    public init(folder: URL = usualFolder) { self.folder = folder }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    public func load() throws -> Loaded {
        guard exists(documentURL) || exists(backupURL) else {
            return exists(oldURL) ? try migrate() : Loaded(document: LibraryDocument(), faces: [])
        }
        var loaded: Loaded
        do { loaded = Loaded(document: try Self.decoder.decode(LibraryDocument.self, from: Data(contentsOf: documentURL)), faces: []) }
        catch {
            guard let data = try? Data(contentsOf: backupURL), let document = try? Self.decoder.decode(LibraryDocument.self, from: data) else { throw error }
            // Keep the damaged one, in case something can still be saved from it.
            try? FileManager.default.moveItem(at: documentURL, to: folder.appendingPathComponent("library-3.damaged-\(Int(Date().timeIntervalSince1970)).json"))
            loaded = Loaded(document: document, faces: [], usedBackup: true)
        }
        if let data = try? Data(contentsOf: facesURL, options: .mappedIfSafe), let faces = try? FaceFile(data).faces() { loaded.faces = faces }
        else { loaded.needsScan = !loaded.document.sources.isEmpty }
        return loaded
    }

    private func migrate() throws -> Loaded {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode(LibraryState.self, from: Data(contentsOf: oldURL, options: .mappedIfSafe))
        var document = LibraryDocument()
        document.sources = old.sources; document.collections = old.collections; document.smartFilters = old.smartFilters ?? []; document.folderRules = old.folderRules ?? []
        document.favorites = Set(old.fonts.lazy.filter(\.isFavorite).map(\.id))
        if let claims = old.activationClaims { document.claims = claims } else {
            for font in old.fonts where font.isActive { document.claims.add(owner: "face:" + font.id, faces: [font.id]) }
        }
        let roots = Dictionary(old.sources.map { ($0.id, $0.rootURL.standardizedFileURL.path) }, uniquingKeysWith: { a, _ in a })
        let faces = FontLibrary.sorted(old.fonts.map { FontFace(old: $0, root: roots[$0.sourceID]) })
        try save(document); try save(faces)
        // The old cache only repeated library.json.
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("library.cache"))
        return Loaded(document: document, faces: faces, cameFromOldLibrary: true)
    }

    /// A copy of what the user made, before something big is changed. The last three stay.
    @discardableResult public func keepCopy(_ why: String, of document: LibraryDocument) throws -> URL {
        let start = "before-\(why)-", url = folder.appendingPathComponent(start + String(Int(Date().timeIntervalSince1970)) + ".json"), fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encoder.encode(document).write(to: url, options: .atomic)
        let old = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(start) && $0.hasSuffix(".json") }.sorted()
        for name in old.dropLast(3) { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
        return url
    }

    public func save(_ document: LibraryDocument) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // One step back, at most every ten minutes, so a bad moment can't take both.
        if Date().timeIntervalSince(lastBackup) > 600, let now = try? Data(contentsOf: documentURL), (try? Self.decoder.decode(LibraryDocument.self, from: now)) != nil {
            try? now.write(to: backupURL, options: .atomic); lastBackup = Date()
        }
        try Self.encoder.encode(document).write(to: documentURL, options: .atomic)
    }
    public func save(_ faces: [FontFace]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FaceFile.write(faces).write(to: facesURL, options: .atomic)
    }

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = .sortedKeys; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}
