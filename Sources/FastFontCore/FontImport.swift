import Foundation
import Synchronization

/// Fonts from outside, such as a download, on their way into a folder of the library.
/// It looks into folders and archives, sorts what it finds by family and copies it. The originals are never changed.
public struct FontImport: Sendable {
    /// The same style often comes in several of these.
    public enum Version: String, Sendable, CaseIterable { case variable, otf, ttf }

    public struct File: Sendable, Identifiable {
        public let url: URL, faces: [FontFace], version: Version
        /// Which of the dropped things it came from, and where it lay in there.
        let scope: Int, relative: String
        /// The same file that is in the library already.
        public let known: FontFace?
        public var id: String { url.path }
        /// What the file should be called: family and style, and nothing else.
        public var name: String { FontImport.name(for: faces, ending: url.pathExtension) }
        var isItalic: Bool { faces.contains { $0.traits.contains(.italic) } }
    }
    public struct Family: Sendable, Identifiable {
        public let name: String, files: [File]
        /// Licence and readme files that belong to it.
        public let papers: [URL]
        public var id: String { name.plain }
        public var isKnown: Bool { files.allSatisfy { $0.known != nil } }
    }
    public private(set) var families: [Family] = []
    /// Fonts for websites only. macOS can't use them.
    public private(set) var webFonts = 0
    public private(set) var damaged = 0
    /// Archives that need a password, and ones that can't be opened.
    public private(set) var locked: [String] = [], unreadable: [String] = []
    private var papers: [Paper] = []

    init(families: [Family] = []) { self.families = families }

    private struct Paper: Sendable { let url: URL, scope: Int, relative: String }

    // MARK: Looking

    /// Ends a look that takes too long.
    public final class Stop: Sendable {
        private let flag = Atomic(false)
        public init() {}
        public func now() { flag.store(true, ordering: .relaxed) }
        public var isOn: Bool { flag.load(ordering: .relaxed) }
    }

    /// Finds the fonts in files, folders and archives. Archives are unpacked into `temp`, which has to stay until everything is copied.
    /// `known`: the fonts of the library, to notice what is there already.
    public static func look(at urls: [URL], temp: URL, known: [FontFace] = [], stop: Stop = Stop()) async -> FontImport {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: find(urls, temp, known, stop)) } }
    }

    private static func find(_ urls: [URL], _ temp: URL, _ known: [FontFace], _ stop: Stop) -> FontImport {
        struct Raw: Sendable { let url: URL, scope: Int, relative: String }
        var result = FontImport(), fonts: [Raw] = [], unpacked = 0, scope = 0
        let fm = FileManager.default

        func isFolder(_ url: URL) -> Bool { let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]); return v?.isDirectory == true && v?.isSymbolicLink != true }
        func take(_ url: URL, _ relative: String, _ scope: Int, _ depth: Int) {
            let kind = url.pathExtension.lowercased()
            if FontScanner.supportedExtensions.contains(kind) { fonts.append(Raw(url: url, scope: scope, relative: relative)) }
            else if ["woff", "woff2", "eot"].contains(kind) { result.webFonts += 1 }
            else if isArchive(url) { open(url, (relative as NSString).deletingLastPathComponent, scope, depth) }
            else if isPaper(url) { result.papers.append(Paper(url: url, scope: scope, relative: relative)) }
        }
        func walk(_ folder: URL, _ inside: String, _ scope: Int, _ depth: Int) {
            let list = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants, .producesRelativePathURLs]) { _, _ in true }
            while !stop.isOn, let url = list?.nextObject() as? URL {
                if url.lastPathComponent == "__MACOSX" { list?.skipDescendants(); continue }
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                take(url.absoluteURL.standardizedFileURL, inside.isEmpty ? url.relativePath : inside + "/" + url.relativePath, scope, depth)
            }
        }
        func open(_ archive: URL, _ inside: String, _ scope: Int, _ depth: Int) {
            guard depth < 3, !stop.isOn else { return }
            unpacked += 1
            let to = temp.appendingPathComponent(String(unpacked), isDirectory: true)
            switch unpack(archive, to, stop) {
            case .locked: result.locked.append(archive.lastPathComponent)
            case .unreadable: result.unreadable.append(archive.lastPathComponent)
            case .done: walk(to, inside, scope, depth + 1)
            }
        }
        // Single files belong together, whatever was dropped with them.
        for url in urls.map(\.standardizedFileURL) {
            if isFolder(url) { scope += 1; walk(url, "", scope, 0) }
            else if isArchive(url) { scope += 1; open(url, "", scope, 0) }
            else { take(url, url.lastPathComponent, 0, 0) }
        }

        // Reading, on all cores.
        let source = UUID(), read = Mutex<[(Int, [FontFace])]>([]), all = fonts
        DispatchQueue.concurrentPerform(iterations: all.count) { i in
            guard !stop.isOn else { return }
            let faces = autoreleasepool { FontScanner.read(all[i].url, relative: "\(i)/" + all[i].url.lastPathComponent, source: source) }
            read.withLock { $0.append((i, faces)) }
        }
        let there = Dictionary(grouping: known.filter { $0.health == .valid }, by: \.styleKey)
        var byFamily: [String: [File]] = [:], names: [String: String] = [:], seen: [String: [File]] = [:]
        for (i, faces) in read.withLock({ $0 }).sorted(by: { fonts[$0.0].relative.localizedStandardCompare(fonts[$1.0].relative) == .orderedAscending }) {
            guard let first = faces.first, first.health == .valid else { result.damaged += 1; continue }
            // The very same file twice in one download is one file.
            if seen[first.styleKey]?.contains(where: { $0.faces[0].size == first.size && fm.contentsEqual(atPath: $0.url.path, andPath: all[i].url.path) }) == true { continue }
            let same = there[first.styleKey]?.first { $0.path == first.path || $0.size == first.size && fm.contentsEqual(atPath: $0.path, andPath: first.path) }
            let file = File(url: all[i].url, faces: faces, version: first.isVariable ? .variable : ["OTF", "OTC"].contains(first.format) ? .otf : .ttf, scope: all[i].scope, relative: all[i].relative, known: same)
            seen[first.styleKey, default: []].append(file)
            byFamily[first.familyKey, default: []].append(file); names[first.familyKey] = names[first.familyKey] ?? first.family
        }
        result.families = byFamily.map { key, files in Family(name: names[key] ?? key, files: files.sorted { FontFace.inOrder($0.faces[0], $1.faces[0]) }, papers: []) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        result.handOutPapers()
        return result
    }

    /// A licence belongs to the fonts beside and below it. If there are none, to the ones of the folder above.
    private mutating func handOutPapers() {
        var of: [Int: [URL]] = [:]
        for p in papers {
            var folder = (p.relative as NSString).deletingLastPathComponent
            while true {
                let near = families.indices.filter { i in families[i].files.contains { $0.scope == p.scope && (folder.isEmpty || $0.relative.hasPrefix(folder + "/")) } }
                if !near.isEmpty { for i in near { of[i, default: []].append(p.url) }; break }
                if folder.isEmpty { if p.scope == 0 { for i in families.indices { of[i, default: []].append(p.url) } }; break }
                folder = (folder as NSString).deletingLastPathComponent
            }
        }
        for (i, urls) in of { families[i] = Family(name: families[i].name, files: families[i].files, papers: urls) }
    }

    // MARK: Archives

    public static let archives: Set<String> = ["zip", "rar", "7z", "tar", "tgz", "tbz", "txz"]
    static func isArchive(_ url: URL) -> Bool { archives.contains(url.pathExtension.lowercased()) || [".tar.gz", ".tar.xz", ".tar.bz2"].contains { url.lastPathComponent.lowercased().hasSuffix($0) } }

    private static let papersEnd: Set<String> = ["txt", "md", "pdf", "html", "htm", "rtf", "doc", "docx", ""]
    static func isPaper(_ url: URL) -> Bool {
        guard papersEnd.contains(url.pathExtension.lowercased()) else { return false }
        let name = url.deletingPathExtension().lastPathComponent.plain
        if ["licen", "lizenz", "eula", "readme", "read me", "read_me", "read-me", "liesmich", "copying", "copyright", "fontlog", "agreement", "terms", "authors", "contributors", "trademark"].contains(where: name.contains) { return true }
        return name.split { !$0.isLetter }.contains { $0 == "ofl" || $0 == "sil" }
    }

    private enum Unpacked { case done, locked, unreadable }
    /// The system's `tar` opens all of these. It refuses paths that lead out of the folder and never follows links out of an archive.
    /// Only fonts, licences and further archives are taken out.
    private static func unpack(_ archive: URL, _ to: URL, _ stop: Stop) -> Unpacked {
        let fm = FileManager.default, tar = Process(), errors = to.appendingPathExtension("log")
        do { try fm.createDirectory(at: to, withIntermediateDirectories: true) } catch { return .unreadable }
        func any(_ word: String) -> String { word.map { $0.isLetter ? "[\($0.lowercased())\($0.uppercased())]" : String($0) }.joined() }
        let ends = FontScanner.supportedExtensions.union(["woff", "woff2", "eot"]).union(archives).union(papersEnd.filter { !$0.isEmpty }).union(["tar.gz", "tar.xz", "tar.bz2"])
        let wanted = ends.map { "*." + any($0) } + ["licen[sc]e", "copying", "authors", "readme", "ofl"].map { "*" + $0.replacingOccurrences(of: "[sc]", with: "?").map { $0 == "?" ? "?" : any(String($0)) }.joined() }
        // Without a wrong password it would ask for one for ever.
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-x", "-f", archive.path, "-C", to.path, "--passphrase", "-"] + wanted.flatMap { ["--include", $0] }
        tar.environment = ["LC_ALL": "en_US.UTF-8"]
        tar.standardInput = FileHandle.nullDevice; tar.standardOutput = FileHandle.nullDevice
        fm.createFile(atPath: errors.path, contents: nil)
        guard let log = try? FileHandle(forWritingTo: errors) else { return .unreadable }
        tar.standardError = log
        do { try tar.run() } catch { return .unreadable }
        // An archive that would fill the disk is stopped, like one nobody wants to wait for.
        let end = Date().addingTimeInterval(600); var isFull = false, turn = 0
        while tar.isRunning {
            turn += 1
            if turn % 10 == 0 { isFull = ((try? URL(fileURLWithPath: to.path).resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity ?? .max) < 1 << 30 }
            if stop.isOn || isFull || Date() > end { tar.terminate(); tar.waitUntilExit(); return .unreadable }
            Thread.sleep(forTimeInterval: 0.02)
        }
        try? log.close()
        guard tar.terminationStatus != 0 else { return .done }
        let said = (try? String(decoding: Data(contentsOf: errors).prefix(100_000), as: UTF8.self)) ?? ""
        if said.localizedCaseInsensitiveContains("passphrase") || said.localizedCaseInsensitiveContains("encrypt") { return .locked }
        // It also complains about every kind of file that isn't in there. Only one it can't open at all is a problem.
        return said.contains("Error opening archive") ? .unreadable : .done
    }

    // MARK: Choosing

    /// The versions somebody can choose between, because styles are there more than once.
    public var versions: [Version] {
        let all = families.flatMap(\.files), there = Version.allCases.filter { v in all.contains { $0.version == v } }
        guard there.count > 1 else { return [] }
        return there.contains { chosen($0).count < all.count } ? there : []
    }
    /// The files to copy. Of a style that comes in several versions only the wanted one, if there is one. `nil` takes all of them.
    public func chosen(_ version: Version?, families only: Set<String>? = nil, again: Bool = false) -> [File] {
        let all = families.filter { only?.contains($0.id) ?? true }.flatMap(\.files)
        guard let version else { return all.filter { again || $0.known == nil } }
        let order = [version] + Version.allCases.filter { $0 != version }
        var taken: [File] = [], styles: [String: Version] = [:]
        for v in order {
            // Two different files of the same version and style both stay: they may well be different fonts.
            // Only a file with a whole family in it isn't needed beside the single ones.
            for hasMany in [false, true] {
                let these = all.filter { $0.version == v && ($0.faces.count > 1 && v != .variable) == hasMany }
                taken += these.filter { f in !f.faces.allSatisfy { styles[$0.styleKey] != nil } && !isCovered(f, by: taken) }
                for f in these { for face in f.faces where styles[face.styleKey] == nil { styles[face.styleKey] = v } }
            }
        }
        let ids = Set(taken.map(\.id))
        return all.filter { ids.contains($0.id) && (again || $0.known == nil) }
    }
    /// Whether a style is there already in the other kind of file, even if it has another name there.
    private func isCovered(_ file: File, by taken: [File]) -> Bool {
        let key = file.faces[0].familyKey, near = taken.filter { $0.isItalic == file.isItalic }
        // Instead of a variable font: a file for each of its styles.
        if file.version == .variable {
            let weights = Set(near.filter { $0.version != .variable && $0.faces[0].familyKey == key }.flatMap(\.faces).map(\.weight))
            return !weights.isEmpty && file.faces.allSatisfy { weights.contains($0.weight) }
        }
        let axes = { (f: File, tag: Int) in f.faces[0].axes.contains { $0.identifier == tag } }, wght = 0x77676874, wdth = 0x77647468
        if near.contains(where: { v in v.version == .variable && v.faces[0].familyKey == key && file.faces.allSatisfy { ($0.weight == 400 || axes(v, wght)) && ($0.traits.isDisjoint(with: [.condensed, .expanded]) || axes(v, wdth)) } }) { return true }
        // Downloads from Google have the variable font on top, and in a folder called “static” the same styles as single files with other names.
        let folder = { (f: File) in (f.relative as NSString).deletingLastPathComponent }, parts = folder(file).split(separator: "/", omittingEmptySubsequences: false)
        guard let at = parts.lastIndex(where: { $0.lowercased() == "static" }) else { return false }
        let top = parts[..<at].joined(separator: "/")
        return near.contains { $0.version == .variable && $0.scope == file.scope && folder($0) == top }
    }

    // MARK: Names

    static func name(for faces: [FontFace], ending: String) -> String {
        guard let first = faces.first else { return "Font" }
        let family = clean(first.family).filter { $0 != " " }, style = clean(first.style).filter { $0 != " " }
        var name = family
        if first.isVariable {
            if faces.allSatisfy({ $0.traits.contains(.italic) }) { name += "-Italic" }
            if !family.plain.contains("variable") { name += "-Variable" }
        } else if faces.count == 1 { name += "-" + (style.isEmpty ? "Regular" : style) }
        return String(name.prefix(120)) + "." + ending.lowercased()
    }
    /// Without anything that means something else in a path.
    static func clean(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        let text = String(String.UnicodeScalarView(name.unicodeScalars.map { bad.contains($0) ? " " : $0 })).split(separator: " ").joined(separator: " ")
        let whole = String(text.drop { $0 == "." }.prefix(120)).trimmingCharacters(in: .whitespaces)
        return whole.isEmpty ? "Font" : whole
    }

    // MARK: Copying

    public struct Step: Sendable, Equatable { public let from: URL, to: String }

    /// Where every file goes. `tidy`: a folder for each family and names by family and style. Otherwise everything stays as it was.
    public func steps(_ files: [File], tidy: Bool, into folder: URL) -> [Step] {
        let ids = Set(files.map(\.id)); var steps: [Step] = []
        for f in families {
            let own = f.files.filter { ids.contains($0.id) }
            guard !own.isEmpty else { continue }
            // Dropped on the folder of this family, it doesn't need another one.
            let name = Self.clean(f.name), home = folder.lastPathComponent.plain == name.plain ? "" : name + "/"
            for file in own { steps.append(Step(from: file.url, to: tidy ? home + file.name : file.relative)) }
            for paper in f.papers {
                let to = tidy ? home + paper.lastPathComponent : papers.first { $0.url == paper }?.relative ?? paper.lastPathComponent
                if tidy || !steps.contains(where: { $0.from == paper }) { steps.append(Step(from: paper, to: to)) }
            }
        }
        return steps
    }

    public struct Copied: Sendable {
        /// The new files, and the folders that were made for them.
        public var files: [URL] = [], folders: [URL] = []
        /// These lay there already.
        public var there: [URL] = []
    }
    /// Copies everything, or nothing. What is there already is never replaced: another file with the same name gets a number.
    public static func copy(_ steps: [Step], into folder: URL) async throws -> Copied {
        try await withCheckedThrowingContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(with: Result { try run(steps, folder.standardizedFileURL) }) } }
    }
    private static func run(_ steps: [Step], _ folder: URL) throws -> Copied {
        let fm = FileManager.default; var made = Copied()
        func make(_ url: URL) throws {
            guard !fm.fileExists(atPath: url.path) else { return }
            try make(url.deletingLastPathComponent())
            try fm.createDirectory(at: url, withIntermediateDirectories: false); made.folders.append(url)
        }
        do {
            for step in steps {
                let wanted = folder.appendingPathComponent(step.to, isDirectory: false).standardizedFileURL
                guard wanted.path.hasPrefix(folder.path + "/") else { throw CocoaError(.fileWriteInvalidFileName) }
                try make(wanted.deletingLastPathComponent())
                let base = wanted.deletingPathExtension().lastPathComponent, end = wanted.pathExtension.isEmpty ? "" : "." + wanted.pathExtension
                var to = wanted, n = 2, isThere = false
                while fm.fileExists(atPath: to.path) {
                    if fm.contentsEqual(atPath: to.path, andPath: step.from.path) { isThere = true; break }
                    to = wanted.deletingLastPathComponent().appendingPathComponent("\(base) \(n)\(end)", isDirectory: false); n += 1
                }
                if isThere { made.there.append(to) } else { try fm.copyItem(at: step.from, to: to); made.files.append(to) }
            }
            return made
        } catch {
            for url in made.files { try? fm.removeItem(at: url) }
            // Only folders that are empty go away.
            for url in made.folders.reversed() { rmdir(url.path) }
            throw error
        }
    }
    /// Takes back what was copied. The files go to the Trash. Tests keep out of the user's Trash.
    public static func takeBack(_ copied: Copied, toTrash: Bool = true) async {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                for url in copied.files { if toTrash { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) } else { try? FileManager.default.removeItem(at: url) } }
                for url in copied.folders.reversed() { rmdir(url.path) }
                done.resume()
            }
        }
    }
}
