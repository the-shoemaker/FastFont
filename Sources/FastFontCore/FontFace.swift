import Foundation

/// Everything about a font that is only read on its own page. Kept in the library file and read when asked for.
public struct FontTexts: Hashable, Sendable {
    public var version, copyright, trademark, manufacturer, designer, designerURL, vendorURL, license, licenseURL, about: String?
    public init() {}

    static let fields: [WritableKeyPath<FontTexts, String?> & Sendable] = [\.version, \.copyright, \.trademark, \.manufacturer, \.designer, \.designerURL, \.vendorURL, \.license, \.licenseURL, \.about]
    public init(_ old: FontMetadata) {
        version = old.version; copyright = old.copyright; trademark = old.trademark; manufacturer = old.manufacturer; designer = old.designer
        designerURL = old.designerURL; vendorURL = old.vendorURL; license = old.license; licenseURL = old.licenseURL; about = old.fontDescription
    }
}

public struct StyleTraits: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let italic = StyleTraits(rawValue: 1), condensed = StyleTraits(rawValue: 2), expanded = StyleTraits(rawValue: 4)
    public static let mono = StyleTraits(rawValue: 8), bold = StyleTraits(rawValue: 16), light = StyleTraits(rawValue: 32), upright = StyleTraits(rawValue: 64)
    /// The names saved filters use.
    public static let names: [(String, StyleTraits)] = [("Upright", .upright), ("Italic", .italic), ("Bold", .bold), ("Light", .light), ("Condensed", .condensed), ("Expanded", .expanded), ("Monospaced", .mono)]
    public init(named names: Set<String>) { self = Self.names.reduce(into: []) { if names.contains($1.0) { $0.insert($1.1) } } }

    init(style: String, family: String) {
        let s = style.lowercased(), has = { (words: [String]) in words.contains { s.contains($0) } }
        var t: StyleTraits = []
        if has(["italic", "oblique", "slanted"]) { t.insert(.italic) }
        if has(["condensed", "narrow", "compressed"]) { t.insert(.condensed) }
        if has(["expanded", "extended", "wide"]) { t.insert(.expanded) }
        if s.contains("mono") || family.lowercased().contains("mono") { t.insert(.mono) }
        if has(["bold", "black", "heavy"]) { t.insert(.bold) }
        if has(["thin", "light"]) { t.insert(.light) }
        self = t.isEmpty ? .upright : t
    }
}

/// One style in one file. It never changes: what is switched on or a favourite is kept by the library, so a click doesn't copy thousands of these.
public final class FontFace: Sendable, Identifiable, Hashable {
    public let id: String, fileID: String, sourceID: UUID
    public let path: String, relativePath: String, faceIndex: Int
    public let family: String, style: String, fullName: String, postScriptName: String?
    public let format: String, isVariable: Bool, glyphCount: Int, health: FontHealth
    public let tables: [String], scripts: [String], axes: [FontAxisMetadata]
    public let added: Date?, size: Int64, modified: Double
    public let traits: StyleTraits
    /// 100 to 900, from the name of the style.
    public let weight: Int
    /// The same for every way of writing the family.
    public let familyKey: String
    /// The same for every copy of this style.
    public let styleKey: String
    /// Names, file and folder, without capitals and accents.
    public let search: [UInt8]
    let texts: Texts

    enum Texts: Sendable { case here(FontTexts), stored(FaceFile, Int) }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: false) }
    public var folder: String { (relativePath as NSString).deletingLastPathComponent }
    public var details: FontTexts {
        switch texts { case .here(let t): t; case .stored(let file, let at): file.texts(at) }
    }
    /// Draws in its own colours, like an emoji font.
    public var hasColour: Bool { tables.contains { $0 == "COLR" || $0 == "sbix" || $0 == "CBDT" || $0 == "SVG " } }

    public static func == (a: FontFace, b: FontFace) -> Bool { a === b || a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    init(source: UUID, path: String, relativePath: String, faceIndex: Int, family: String, style: String, fullName: String, postScriptName: String?, format: String,
         isVariable: Bool, glyphCount: Int, health: FontHealth, tables: [String], scripts: [String], axes: [FontAxisMetadata], added: Date?, size: Int64, modified: Double, texts: Texts,
         fast: (traits: StyleTraits, weight: Int, familyKey: String, styleKey: String, search: [UInt8])? = nil) {
        fileID = source.uuidString + ":" + relativePath
        id = fileID + "#" + String(faceIndex)
        sourceID = source; self.path = path; self.relativePath = relativePath; self.faceIndex = faceIndex
        self.family = family; self.style = style; self.fullName = fullName; self.postScriptName = postScriptName; self.format = format
        self.isVariable = isVariable; self.glyphCount = glyphCount; self.health = health; self.tables = tables; self.scripts = scripts; self.axes = axes
        self.added = added; self.size = size; self.modified = modified; self.texts = texts
        if let fast {
            traits = fast.traits; weight = fast.weight; familyKey = fast.familyKey; styleKey = fast.styleKey; search = fast.search
        } else {
            traits = StyleTraits(style: style, family: family)
            weight = Self.weight(of: style)
            familyKey = family.plain
            styleKey = (postScriptName ?? fullName).plain
            let name = (relativePath as NSString).lastPathComponent, folder = ((relativePath as NSString).deletingLastPathComponent as NSString).lastPathComponent
            search = Array([family, style, fullName, postScriptName ?? "", name, folder].joined(separator: " ").plain.utf8)
        }
    }

    /// From a library saved by an older version.
    public convenience init(old: FontRecord, root: String?) {
        var relative = String(old.fileID.drop { $0 != ":" }.dropFirst())
        if relative.isEmpty { relative = old.url.lastPathComponent }
        let m = old.metadata
        self.init(source: old.sourceID, path: root.map { $0 + "/" + relative } ?? old.url.path, relativePath: relative, faceIndex: old.faceIndex, family: old.familyName, style: old.styleName, fullName: old.fullName,
                  postScriptName: old.postScriptName, format: old.format, isVariable: old.isVariable, glyphCount: old.glyphCount, health: old.health, tables: m?.tableTags ?? [], scripts: m?.supportedScripts ?? [],
                  axes: m?.variationAxes ?? [], added: old.dateAdded, size: 0, modified: 0, texts: .here(m.map(FontTexts.init) ?? FontTexts()))
    }

    func with(added: Date?, health: FontHealth? = nil) -> FontFace {
        FontFace(source: sourceID, path: path, relativePath: relativePath, faceIndex: faceIndex, family: family, style: style, fullName: fullName, postScriptName: postScriptName, format: format, isVariable: isVariable,
                 glyphCount: glyphCount, health: health ?? self.health, tables: tables, scripts: scripts, axes: axes, added: added, size: size, modified: modified, texts: texts, fast: (traits, weight, familyKey, styleKey, search))
    }

    /// Knows more about itself than its file says, because another copy of it did.
    public func with(texts: FontTexts?, added: Date?) -> FontFace {
        FontFace(source: sourceID, path: path, relativePath: relativePath, faceIndex: faceIndex, family: family, style: style, fullName: fullName, postScriptName: postScriptName, format: format, isVariable: isVariable,
                 glyphCount: glyphCount, health: health, tables: tables, scripts: scripts, axes: axes, added: added ?? self.added, size: size, modified: modified, texts: texts.map(Texts.here) ?? self.texts, fast: (traits, weight, familyKey, styleKey, search))
    }

    /// The record older versions and the export use.
    public func record(isActive: Bool, isFavorite: Bool) -> FontRecord {
        let t = details
        return FontRecord(id: id, fileID: fileID, sourceID: sourceID, url: url, faceIndex: faceIndex, familyName: family, styleName: style, fullName: fullName, postScriptName: postScriptName, format: format,
                          isVariable: isVariable, glyphCount: glyphCount, health: health,
                          metadata: FontMetadata(version: t.version, copyright: t.copyright, trademark: t.trademark, manufacturer: t.manufacturer, designer: t.designer, designerURL: t.designerURL, vendorURL: t.vendorURL,
                                                 license: t.license, licenseURL: t.licenseURL, fontDescription: t.about, tableTags: tables, variationAxes: axes, supportedScripts: scripts),
                          dateAdded: added, isActive: isActive, isFavorite: isFavorite)
    }

    public static func weight(of style: String) -> Int {
        let s = style.lowercased().filter { $0 != " " && $0 != "-" }
        for (word, value) in [("extralight", 200), ("ultralight", 200), ("hairline", 100), ("thin", 100), ("semilight", 350), ("demilight", 350), ("light", 300), ("book", 390),
                              ("extrabold", 800), ("ultrabold", 800), ("semibold", 600), ("demibold", 600), ("demi", 600), ("extrablack", 950), ("ultrablack", 950), ("black", 900), ("heavy", 900), ("bold", 700), ("medium", 500)] where s.contains(word) { return value }
        return 400
    }
    /// Light to heavy, upright before italic, usual width first.
    public static func inOrder(_ a: FontFace, _ b: FontFace) -> Bool {
        let wa = a.traits.isDisjoint(with: [.condensed, .expanded]) ? 0 : 1, wb = b.traits.isDisjoint(with: [.condensed, .expanded]) ? 0 : 1
        if wa != wb { return wa < wb }
        if a.weight != b.weight { return a.weight < b.weight }
        let ia = a.traits.contains(.italic), ib = b.traits.contains(.italic)
        if ia != ib { return !ia }
        if a.style != b.style { return a.style.localizedStandardCompare(b.style) == .orderedAscending }
        return a.path < b.path
    }
}

extension String {
    /// Small letters without accents, for comparing and searching.
    public var plain: String {
        if utf8.allSatisfy({ $0 < 0x80 }) { return lowercased().trimmingCharacters(in: .whitespaces) }
        return folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension FontFace {
    /// Its file is gone, but FastFont's own copy is still on.
    public var asMissing: FontFace { with(added: added, health: .missing) }
}
