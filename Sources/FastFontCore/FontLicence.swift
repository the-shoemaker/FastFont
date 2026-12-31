import Foundation
import Synchronization

/// What somebody may do with a font, as far as the font or a file next to it says.
public enum FontLicence: String, Codable, Sendable, CaseIterable {
    /// The SIL Open Font License, which almost all Google Fonts use.
    case open
    /// Apache, MIT, GPL, Creative Commons, public domain, freeware.
    case free
    /// Only for trying out, or only for private use.
    case personal
    /// The terms of whoever sells it.
    case own
    /// Nothing says anything.
    case none

    /// Reads it off what a font says about itself. Nothing if it says nothing.
    static func read(_ text: String?, link: String?, copyright: String? = nil) -> FontLicence? {
        let whole = (text ?? "").lowercased(), link = (link ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines), rights = (copyright ?? "").lowercased()
        func has(_ s: String, _ words: [String]) -> Bool { words.contains { s.contains($0) } }
        let open = ["open font license", "open font licence", "sil ofl", "openfontlicense", "sil.org/ofl", "ofl-1.1", "ofl 1.1", "ofl.txt"]
        if has(whole, open) || has(link, open) || has(rights, open) { return .open }
        // Long agreements mention everything somewhere. What it is stands at the beginning.
        let start = String(whole.prefix(500)), both = start + " " + link
        // "industrial" isn't one.
        if has(" " + both, ["personal use", "personal and non", "private use", "private zwecke", " trial", "-trial", "_trial", "testing and experimenting", "evaluation", "non-commercial", "noncommercial", "non commercial", "by-nc", "not for commercial", "educational", "recreational", "demo version"]) {
            if !has(start, ["personal use and commercial", "personal and commercial", "personally and commercially"]) { return .personal }
        }
        let free = ["apache license", "apache.org/licenses", "mit license", "opensource.org", "gnu ", "gnu.org", "gpl", "creative commons", "creativecommons.org", "cc0", "cc by", "cc-by", "public domain", "free software", "ubuntu font", "bitstream vera", "free of charge", "fontshare.com", "unlicense", "personally and commercially", "free for commercial", "free for personal and commercial", "100% free"]
        if has(both, free) || (has(start, ["freeware", "free font"]) && !has(start, ["keine freeware", "not freeware", "no freeware", "not a free"])) { return .free }
        if !start.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !link.isEmpty { return .own }
        if has(rights, ["public domain", "apache license", "gnu general", "freeware", "creative commons"]) { return .free }
        if has(rights, ["personal use only", "trial version", "for personal use"]) { return .personal }
        return nil
    }

    // MARK: A file next to it

    /// Whether a file's name says that it is a licence.
    static func isLicence(_ name: String) -> Bool {
        let n = name.lowercased(), kind = (n as NSString).pathExtension, base = (n as NSString).deletingPathExtension
        guard ["txt", "md", "rtf", "pdf", "html", "htm", "doc", "docx", "webloc", "url", ""].contains(kind) else { return false }
        return base == "ofl" || base.hasPrefix("ofl-") || base.hasPrefix("ofl_") || base.hasPrefix("ofl ") || base == "eula" || base == "copying" || ["licen", "lizenz", "eula", "terms of use", "terms-of-use", "font terms"].contains { base.contains($0) }
    }
    /// The licence in the font's folder. A folder that only sorts by format, such as "otf", counts as part of the one above it.
    /// Not where many different fonts lie together: there it doesn't say whose it is.
    public static func file(for face: FontFace) -> URL? {
        var folder = face.url.deletingLastPathComponent(), depth = face.relativePath.split(separator: "/").count - 1
        for _ in 0..<3 where depth > 0 {
            if let found = shelf(folder.path) { return found.file.map { folder.appendingPathComponent($0) } }
            guard ["otf", "ttf", "static", "variable", "desktop", "fonts", "font", "woff", "web", "trial", "truetype", "opentype", "postscript"].contains(folder.lastPathComponent.lowercased()) else { return nil }
            folder.deleteLastPathComponent(); depth -= 1
        }
        return nil
    }
    private struct Shelf { var file: String?, kind: FontLicence?, looked: Date }
    private static let shelves = Mutex<[String: Shelf]>([:])
    /// Nothing if there is no licence and it may lie further up.
    private static func shelf(_ path: String) -> Shelf? {
        if let known = shelves.withLock({ $0[path] }), known.looked.timeIntervalSinceNow > -60 { return known.file == nil ? nil : known }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        var new = Shelf(file: nil, kind: nil, looked: Date())
        if names.lazy.filter({ FontScanner.supportedExtensions.contains(($0 as NSString).pathExtension.lowercased()) }).count <= 80, let name = names.filter(isLicence).min(by: { $0.count < $1.count }) {
            new.file = name
            var text = name
            if ["txt", "md", "html", "htm", "rtf", ""].contains((name as NSString).pathExtension.lowercased()), let f = FileHandle(forReadingAtPath: path + "/" + name) {
                if let d = try? f.read(upToCount: 6000) { text = String(decoding: d, as: UTF8.self) }
                try? f.close()
            }
            new.kind = read(text, link: name.lowercased().hasPrefix("ofl") ? "ofl.txt" : name) ?? .own
        }
        shelves.withLock { $0[path] = new }
        return new.file == nil ? nil : new
    }
    static func beside(_ face: FontFace) -> FontLicence? { file(for: face).flatMap { shelf($0.deletingLastPathComponent().path)?.kind } }
}

extension FontFace {
    /// Opens files the first time it is asked, so never on the main thread for many fonts.
    public var licence: FontLicence {
        let said: FontLicence? = switch texts { case .here(let t): FontLicence.read(t.license, link: t.licenseURL, copyright: t.copyright); case .stored(let file, let at): file.licence(at) }
        return said ?? FontLicence.beside(self) ?? .none
    }
}
