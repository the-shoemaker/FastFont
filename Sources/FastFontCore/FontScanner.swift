import CoreText
import Foundation
import Synchronization

/// What a look into a folder brought.
public struct ScanResult: Sendable {
    public var faces: [FontFace] = []
    /// New since the last look.
    public var added: Set<String> = []
    /// Gone since the last look.
    public var removed: Set<String> = []
    /// Same font, other place: old and new id. What was chosen for the old one goes on for the new one.
    public var moved: [String: String] = [:]
    /// The folder can't be reached, or is suddenly empty. Then nothing is thrown away.
    public var isAway = false
    public var changed = false
}

public enum FontScanner {
    public static let supportedExtensions: Set<String> = ["ttf", "otf", "ttc", "otc"]

    private struct Found: Sendable { let path: String, relative: String, size: Int64, modified: Double }

    /// Looks through a folder. Files that are the same as last time aren't opened again.
    /// `sure`: also believe a folder that is empty all of a sudden.
    public static func scan(_ source: FontSource, known: [FontFace] = [], sure: Bool = false, progress: (@Sendable (Double) -> Void)? = nil) async -> ScanResult {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: known.isEmpty ? .userInitiated : .utility).async { done.resume(returning: look(source, known, sure, progress)) }
        }
    }

    private static func look(_ source: FontSource, _ known: [FontFace], _ sure: Bool, _ progress: (@Sendable (Double) -> Void)?) -> ScanResult {
        var result = ScanResult()
        let root = source.rootURL.standardizedFileURL.path, fm = FileManager.default
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: root, isDirectory: &isFolder), isFolder.boolValue, fm.isReadableFile(atPath: root) else {
            result.faces = known; result.isAway = true
            return result
        }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var closed: [String] = [], files: [Found] = []
        let list = fm.enumerator(at: URL(fileURLWithPath: root, isDirectory: true), includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants, .producesRelativePathURLs]) { url, _ in closed.append(url.relativePath); return true }
        while let url = list?.nextObject() as? URL {
            guard supportedExtensions.contains(url.pathExtension.lowercased()) else { continue }
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            let relative = url.relativePath
            files.append(Found(path: root + "/" + relative, relative: relative, size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0))
        }
        if files.isEmpty, known.count > 20, !sure { result.faces = known; result.isAway = true; return result }

        let before = Dictionary(grouping: known, by: \.relativePath)
        var open: [Found] = [], kept: [FontFace] = []
        for file in files {
            if let old = before[file.relative], old[0].size == file.size, old[0].modified == file.modified, old[0].path == file.path, old[0].health != .missing { kept += old } else { open.append(file) }
        }
        // A folder that couldn't be read says nothing about the fonts in it.
        if !closed.isEmpty {
            let seen = Set(files.map(\.relative))
            kept += known.filter { f in !seen.contains(f.relativePath) && closed.contains { f.relativePath.hasPrefix($0 + "/") } }
        }

        let read = Mutex<[FontFace]>([]), count = Atomic<Int>(0), toRead = open
        let chunk = max(1, min(32, toRead.count / 64 + 1)), chunks = (toRead.count + chunk - 1) / chunk
        if chunks > 0 {
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                let part = toRead[(c * chunk)..<min((c + 1) * chunk, toRead.count)]
                let faces = part.flatMap { file in autoreleasepool { self.read(file, source.id) } }
                read.withLock { $0 += faces }
                let now = count.add(part.count, ordering: .relaxed).newValue
                progress?(Double(now) / Double(toRead.count))
            }
        }
        let fresh = read.withLock { $0 }

        let old = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Set(kept.map(\.id)).union(fresh.map(\.id))
        let gone = known.filter { !now.contains($0.id) }
        // A font that disappeared here and turned up there was moved or renamed.
        var lost: [String: [FontFace]] = [:]
        for f in gone { lost["\(f.styleKey)|\(f.faceIndex)|\(f.format)", default: []].append(f) }
        let today = Date()
        for f in fresh {
            if let was = old[f.id] { result.faces.append(f.with(added: was.added ?? today)); continue }
            let same = (lost["\(f.styleKey)|\(f.faceIndex)|\(f.format)"] ?? []).filter { $0.size == f.size || ($0.size == 0 && ($0.path as NSString).lastPathComponent == (f.path as NSString).lastPathComponent) }
            if same.count == 1, !result.moved.keys.contains(same[0].id) {
                result.moved[same[0].id] = f.id
                result.faces.append(f.with(added: same[0].added ?? today))
            } else { result.added.insert(f.id); result.faces.append(f.with(added: today)) }
        }
        result.faces += kept
        result.removed = Set(gone.map(\.id)).subtracting(result.moved.keys)
        result.changed = !fresh.isEmpty || gone.contains { $0.health != .missing }
        return result
    }

    /// Everything in a folder, once and without remembering it.
    public static func all(in source: FontSource) -> [FontFace] { look(source, [], true, nil).faces }

    /// One file on its own, that isn't in a folder of the library.
    static func read(_ url: URL, relative: String, source: UUID) -> [FontFace] {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return read(Found(path: url.path, relative: relative, size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0), source)
    }
    private static func read(_ file: Found, _ source: UUID) -> [FontFace] {
        let url = URL(fileURLWithPath: file.path), format = url.pathExtension.uppercased()
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor], !descriptors.isEmpty else {
            let names = fallbackNames(for: url)
            return [FontFace(source: source, path: file.path, relativePath: file.relative, faceIndex: 0, family: names.family, style: names.style, fullName: names.family + " " + names.style, postScriptName: nil, format: format,
                             isVariable: false, glyphCount: 0, health: .broken, tables: [], scripts: [], axes: [], added: nil, size: file.size, modified: file.modified, texts: .here(FontTexts()))]
        }
        // The styles inside a variable font share everything but their name, and asking Core Text for the axes is slow.
        var shared: (tables: [String], glyphs: Int, axes: [FontAxisMetadata], scripts: [String], texts: FontTexts)?
        return descriptors.enumerated().map { index, descriptor in
            let font = CTFontCreateWithFontDescriptor(descriptor, 16, nil)
            var family = (CTFontCopyFamilyName(font) as String).trimmingCharacters(in: .whitespacesAndNewlines)
            var style = ((CTFontCopyName(font, kCTFontStyleNameKey) as String?) ?? "Regular").trimmingCharacters(in: .whitespacesAndNewlines)
            if !usableName(family) || !usableName(style) {
                let names = fallbackNames(for: url)
                if !usableName(family) { family = names.family }
                if !usableName(style) { style = names.style }
            }
            let full = (CTFontCopyName(font, kCTFontFullNameKey) as String?)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let ps = CTFontCopyPostScriptName(font) as String
            let tables = tables(of: font), glyphs = CTFontGetGlyphCount(font)
            let same = shared.flatMap { $0.tables == tables && $0.glyphs == glyphs && !$0.axes.isEmpty ? $0 : nil }
            let axes = same?.axes ?? (tables.contains("fvar") ? axes(of: font) : []), scripts = same?.scripts ?? scripts(in: CTFontCopyCharacterSet(font) as CharacterSet), texts = same?.texts ?? texts(of: font)
            shared = (tables, glyphs, axes, scripts, texts)
            return FontFace(source: source, path: file.path, relativePath: file.relative, faceIndex: index, family: family, style: style, fullName: full.flatMap { usableName($0) ? $0 : nil } ?? family + " " + style,
                            postScriptName: usableName(ps) ? ps : nil, format: format, isVariable: !axes.isEmpty, glyphCount: glyphs, health: .valid, tables: tables,
                            scripts: scripts, axes: axes, added: nil, size: file.size, modified: file.modified, texts: .here(texts))
        }
    }

    private static func texts(of font: CTFont) -> FontTexts {
        func name(_ key: CFString) -> String? {
            let text = (CTFontCopyName(font, key) as String?)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return text?.isEmpty == false ? text : nil
        }
        var t = FontTexts()
        t.version = name(kCTFontVersionNameKey); t.copyright = name(kCTFontCopyrightNameKey); t.trademark = name(kCTFontTrademarkNameKey); t.manufacturer = name(kCTFontManufacturerNameKey); t.designer = name(kCTFontDesignerNameKey)
        t.designerURL = name(kCTFontDesignerURLNameKey); t.vendorURL = name(kCTFontVendorURLNameKey); t.license = name(kCTFontLicenseNameKey); t.licenseURL = name(kCTFontLicenseURLNameKey); t.about = name(kCTFontDescriptionNameKey)
        return t
    }
    /// Core Text hands these over as plain numbers in the array, not as objects.
    private static func tables(of font: CTFont) -> [String] {
        guard let list = CTFontCopyAvailableTables(font, []) else { return [] }
        return (0..<CFArrayGetCount(list)).map { i in
            let v = UInt32(truncatingIfNeeded: UInt(bitPattern: CFArrayGetValueAtIndex(list, i)))
            return String(bytes: [UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)], encoding: .macOSRoman) ?? ""
        }.sorted()
    }
    public static func axes(of font: CTFont) -> [FontAxisMetadata] {
        ((CTFontCopyVariationAxes(font) as? [[CFString: Any]]) ?? []).compactMap { axis in
            guard let name = axis[kCTFontVariationAxisNameKey] as? String, let id = axis[kCTFontVariationAxisIdentifierKey] as? NSNumber, let low = axis[kCTFontVariationAxisMinimumValueKey] as? NSNumber,
                  let high = axis[kCTFontVariationAxisMaximumValueKey] as? NSNumber, let usual = axis[kCTFontVariationAxisDefaultValueKey] as? NSNumber else { return nil }
            return FontAxisMetadata(name: name, identifier: id.intValue, minimum: low.doubleValue, maximum: high.doubleValue, defaultValue: usual.doubleValue)
        }
    }
    public static let scriptNames = probes.map(\.0)
    private static let probes: [(String, Unicode.Scalar)] = [("Latin", "A"), ("Greek", "Ω"), ("Cyrillic", "Ж"), ("Hebrew", "א"), ("Arabic", "ع"), ("Devanagari", "अ"), ("Thai", "ก"), ("Armenian", "Ա"), ("Georgian", "ა"),
                                                             ("Japanese", "あ"), ("Korean", "한"), ("CJK", "漢")]
    private static func scripts(in set: CharacterSet) -> [String] { probes.compactMap { set.contains($0.1) ? $0.0 : nil } }

    private static func usableName(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    static func fallbackNames(for url: URL) -> (family: String, style: String) {
        var base = url.deletingPathExtension().lastPathComponent
        let disposableSuffix = #"(?i)(?:[-_ ]?(?:web)?trial|[-_ ]?demo|[-_ ]?free)$"#
        while true {
            let stripped = base.replacingOccurrences(of: disposableSuffix, with: "", options: .regularExpression)
            guard stripped != base, !stripped.isEmpty else { break }
            base = stripped
        }

        let parts = base.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        let rawFamily: String
        let rawStyle: String
        if parts.count > 1, looksLikeStyle(parts.last ?? "") {
            rawFamily = parts.dropLast().joined(separator: " ")
            rawStyle = parts.last ?? "Regular"
        } else {
            rawFamily = base
            rawStyle = "Regular"
        }
        return (humanized(rawFamily), humanized(rawStyle))
    }

    private static func looksLikeStyle(_ value: String) -> Bool {
        let normalized = value.lowercased()
        let markers = ["regular", "roman", "italic", "oblique", "thin", "light", "book", "medium", "semi", "demi", "bold", "black", "heavy", "condensed", "expanded", "narrow"]
        return markers.contains { normalized.contains($0) }
    }

    private static func humanized(_ value: String) -> String {
        value
            .replacingOccurrences(of: #"([a-z0-9])([A-Z])"#, with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
