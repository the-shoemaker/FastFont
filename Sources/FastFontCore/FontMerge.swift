import Foundation
import Synchronization

/// Finds fonts that lie in several places, and puts all but the wanted copies away. What goes isn't deleted: it moves into a folder of its own with a log, and comes back from there.
/// Folders are paired where their paths part, so that two big folders with the same thousand fonts are one question and not a thousand.
public enum FontMerge {
    /// A folder that has one of the copies.
    public struct Place: Hashable, Sendable {
        public let path: String, source: UUID, name: String
        /// Nothing can be taken out of here, such as the system's folder. Its copies always stay.
        public let isLocked: Bool
    }
    public struct File: Sendable, Identifiable {
        public let path: String, faces: [FontFace], place: Int
        public var id: String { path }
        /// “2.031” out of “Version 2.031;PS 002.000”.
        public var version: String? { FontMerge.digits(faces[0].details.version) }
        public var size: Int64 { faces[0].size }
        var url: URL { URL(fileURLWithPath: path, isDirectory: false) }
        var folder: String { (path as NSString).deletingLastPathComponent }
        var relative: String { faces[0].relativePath }
        /// The top of the library's folder it is in.
        var root: String { String(path.dropLast(relative.count + 1)) }
    }
    /// One font with all its copies.
    public struct Twins: Sendable, Identifiable {
        public let files: [File]
        public var id: String { files[0].path }
        public var name: String { files[0].faces.count > 1 ? files[0].faces[0].family : files[0].faces[0].fullName }
        public var family: String { files[0].faces[0].family }
    }
    /// Folders that have the same fonts, and which of them keep theirs.
    public struct Pairing: Sendable, Identifiable {
        public let places: [Place], fonts: [Twins]
        /// The files are the same to the last bit. Otherwise they are another version or format of the same font.
        public let isSame: Bool
        public var keep: Set<Int> { didSet { keep.formUnion(places.indices.filter { places[$0].isLocked }); if keep.isEmpty { keep = oldValue } } }
        public var isOn: Bool
        public var id: String { (isSame ? "=" : "~") + places.map(\.path).joined(separator: "|") }
        /// The files of a font that are still there afterwards.
        public func stays(_ t: Twins) -> Set<String> { guard isOn else { return Set(t.files.map(\.path)) }; let c = FontMerge.choice(t, self); return Set(c.keeps.map(\.path) + (c.comes.map { [$0.0.path] } ?? [])) }
        /// How many files go, and how much they take.
        public var goes: (files: Int, bytes: Int64) {
            guard isOn else { return (0, 0) }
            return fonts.reduce(into: (0, 0)) { sum, t in let c = FontMerge.choice(t, self); for f in c.goes { sum.0 += 1; sum.1 += f.size } }
        }
    }

    // MARK: Finding

    /// `active`: the files that are on. `used`: styles that are favourites or in a collection. `managed`: folders that somebody else looks after, such as the one for Google Fonts.
    public static func find(in faces: [FontFace], sources: [FontSource], active: Set<String> = [], used: Set<String> = [], managed: Set<UUID> = []) async -> [Pairing] {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: look(faces, sources, active, used, managed)) } }
    }
    private static func look(_ faces: [FontFace], _ sources: [FontSource], _ active: Set<String>, _ used: Set<String>, _ managed: Set<UUID>) -> [Pairing] {
        struct Raw { let faces: [FontFace], folder: [String], root: Int }
        let names = Dictionary(sources.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        // The same file through two folders of the library, one inside the other, is still one file.
        var byFile: [String: [FontFace]] = [:], bySet: [String: [Raw]] = [:], taken = Set<String>(), order: [String] = []
        for f in faces { byFile[f.fileID, default: []].append(f) }
        for (_, list) in byFile.sorted(by: { $0.key < $1.key }) where list.allSatisfy({ $0.health == .valid }) && taken.insert(list[0].path).inserted {
            let list = list.sorted { $0.faceIndex < $1.faceIndex }, key = Set(list.map(\.styleKey)).sorted().joined(separator: "\n"), folder = (list[0].path as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)
            let depth = max(0, folder.count - list[0].relativePath.split(separator: "/").count + 1)
            if bySet[key] == nil { order.append(key) }
            bySet[key, default: []].append(Raw(faces: list, folder: folder, root: depth))
        }
        // Two ways to one file, through a linked folder or a hard link, are one copy. If one went, the other would be gone too.
        let groups = order.compactMap { key -> [Raw]? in
            guard bySet[key]!.count > 1 else { return nil }
            var seen = Set<String>(); let real = bySet[key]!.filter { r in mark(r.faces[0].path).map { seen.insert($0).inserted } ?? false }
            return real.count > 1 ? real : nil
        }

        var writable: [String: Bool] = [:]
        for g in groups { for r in g { let folder = "/" + r.folder.joined(separator: "/"); if writable[folder] == nil { writable[folder] = FileManager.default.isWritableFile(atPath: folder) } } }
        let canWrite = writable; @Sendable func isLocked(_ r: Raw) -> Bool { canWrite["/" + r.folder.joined(separator: "/")] != true || managed.contains(r.faces[0].sourceID) }

        // What is the same to the last bit. Only files of the same size have to be opened.
        let split = Mutex<[Int: [(files: [Raw], isSame: Bool)]]>([:]); let all = groups
        DispatchQueue.concurrentPerform(iterations: groups.count) { i in
            var classes: [[Raw]] = []
            for r in all[i] {
                if let c = classes.firstIndex(where: { $0[0].faces[0].size == r.faces[0].size && FileManager.default.contentsEqual(atPath: $0[0].faces[0].path, andPath: r.faces[0].path) }) { classes[c].append(r) } else { classes.append([r]) }
            }
            // First the ones that are the same. What still differs then is a question of its own the next time. Without a choice between the same ones, it is asked right away.
            let same = classes.filter { $0.count > 1 }, new = classes.count == 1 ? [(classes[0], true)] : same.contains { $0.count { !isLocked($0) } > 1 } ? same.map { ($0, true) } : [(all[i], false)]
            split.withLock { $0[i] = new }
        }
        var rows: [String: (places: [Place], fonts: [Twins], isSame: Bool)] = [:]
        for (_, sets) in split.withLock({ $0 }).sorted(by: { $0.key < $1.key }) { for (raw, isSame) in sets {
            // Every path only as far as it differs from all others, but never shorter than the library's folder. Copies side by side in one folder don't count for this.
            let own = raw.indices.map { i -> [String] in
                let common = raw.indices.filter { raw[$0].folder != raw[i].folder }.map { j in zip(raw[i].folder, raw[j].folder).prefix { $0 == $1 }.count }.max() ?? raw[i].folder.count
                return Array(raw[i].folder.prefix(max(common + 1, raw[i].root)))
            }
            var paths: [String: Place] = [:]
            for (i, parts) in own.enumerated() {
                let path = "/" + parts.joined(separator: "/"), f = raw[i].faces[0]
                let inside = parts.dropFirst(raw[i].root), name = ([names[f.sourceID] ?? parts.last ?? ""] + inside).joined(separator: " › ")
                // One closed folder inside closes the whole place: half of it would be a surprise.
                paths[path] = Place(path: path, source: f.sourceID, name: name, isLocked: isLocked(raw[i]) || paths[path]?.isLocked == true)
            }
            let places = paths.values.sorted { $0.path < $1.path }, index = Dictionary(uniqueKeysWithValues: places.enumerated().map { ($1.path, $0) })
            let twins = Twins(files: raw.enumerated().map { File(path: $1.faces[0].path, faces: $1.faces, place: index["/" + own[$0].joined(separator: "/")]!) }.sorted { ($0.place, $0.path) < ($1.place, $1.path) })
            let key = (isSame ? "=" : "~") + (places.contains(where: \.isLocked) ? "!" : "") + places.map(\.path).joined(separator: "|")
            rows[key, default: (places, [], isSame)].fonts.append(twins)
        } }
        // Which folder should keep them: not the one that is called old, then the one that is used, then the bigger one.
        var on: [String: Int] = [:], likes: [String: Int] = [:], many: [String: Int] = [:]
        func value(_ p: Place) -> (Int, Int, Int, Int) {
            if many[p.path] == nil {
                let inside = faces.lazy.filter { $0.path.hasPrefix(p.path + "/") }
                var a = 0, u = 0, n = 0; for f in inside { n += 1; if active.contains(f.fileID) { a += 1 }; if used.contains(f.id) { u += 1 } }
                on[p.path] = a; likes[p.path] = u; many[p.path] = n
            }
            return (isLeftover(p.name) ? 0 : 1, on[p.path]!, likes[p.path]!, many[p.path]!)
        }
        return rows.values.map { row in
            let open = row.places.indices.filter { !row.places[$0].isLocked }, best = open.max { a, b in let x = value(row.places[a]), y = value(row.places[b]); return x == y ? a > b : x < y } ?? 0, suggests = row.isSame && (open.count > 1 || row.places.count == 1 && !open.isEmpty)
            var p = Pairing(places: row.places, fonts: row.fonts, isSame: row.isSame, keep: suggests ? [best] : Set(row.places.indices), isOn: suggests)
            p.keep = p.keep // Takes the closed ones in.
            return p
        }.sorted { ($0.isSame ? 0 : 1, -$0.fonts.count, $0.id) < ($1.isSame ? 0 : 1, -$1.fonts.count, $1.id) }
    }
    /// Which file on the disk a path leads to.
    static func mark(_ path: String) -> String? { var s = stat(); return stat(path, &s) == 0 ? "\(s.st_dev):\(s.st_ino)" : nil }
    /// Words people give to folders they don't want to keep.
    static func isLeftover(_ name: String) -> Bool {
        name.lowercased().split { !$0.isLetter }.contains { ["legacy", "old", "alt", "alte", "altes", "archiv", "archive", "backup", "backups", "sicherung", "copy", "kopie", "duplicates", "duplikate", "doppelt", "temp", "tmp", "trash", "papierkorb", "downloads", "unsorted", "unsortiert"].contains($0) }
    }
    /// Keeps everything that is in this folder there, wherever that is possible.
    public static func prefer(_ folder: String, in list: inout [Pairing]) {
        for i in list.indices {
            let inside = list[i].places.indices.filter { list[i].places[$0].path == folder || list[i].places[$0].path.hasPrefix(folder + "/") }
            guard !inside.isEmpty, inside.count < list[i].places.count else { continue }
            list[i].keep = Set(inside); if list[i].isSame { list[i].isOn = true }
        }
    }

    // MARK: Which copy stays

    struct Choice { var keeps: [File] = [], goes: [File] = []; /// A better file from a folder that doesn't keep its copy. It takes the place of the one that is there.
        var comes: (File, instead: File)? }
    static func choice(_ t: Twins, _ p: Pairing) -> Choice {
        var c = Choice()
        for (place, list) in Dictionary(grouping: t.files, by: \.place).sorted(by: { $0.key < $1.key }) {
            guard p.keep.contains(place) else { c.goes += list; continue }
            if p.places[place].isLocked { c.keeps += list; continue }
            let best = list.min { p.isSame ? tidier($0, $1) : better($0, $1) }!
            c.keeps.append(best); c.goes += list.filter { $0.path != best.path }
        }
        if !p.isSame, c.keeps.count == 1, !p.places[c.keeps[0].place].isLocked, let best = c.goes.min(by: better), better(best, c.keeps[0]) {
            c.comes = (best, c.keeps[0]); c.goes.removeAll { $0.path == best.path }; c.goes.append(c.keeps[0]); c.keeps = []
        }
        return c
    }
    /// “Font.otf” before “Font copy.otf” and “Font 2.otf”.
    private static func tidier(_ a: File, _ b: File) -> Bool {
        let x = (a.path as NSString).lastPathComponent, y = (b.path as NSString).lastPathComponent
        return a.folder.count != b.folder.count ? a.folder.count < b.folder.count : x.count != y.count ? x.count < y.count : a.path < b.path
    }
    /// Newer, then more letters, then more said about itself.
    static func better(_ a: File, _ b: File) -> Bool {
        let x = a.faces[0], y = b.faces[0], v = number(x.details.version), w = number(y.details.version)
        if let v, let w, v != w, x.format == y.format { let newer = v > w ? x : y, older = v > w ? y : x; if Double(newer.glyphCount) >= Double(older.glyphCount) * 0.9 { return v > w } }
        if x.glyphCount != y.glyphCount { return x.glyphCount > y.glyphCount }
        let n = said(x), m = said(y); if n != m { return n > m }
        if x.format != y.format { return x.format == "OTF" || y.format != "OTF" && x.format < y.format }
        return a.size != b.size ? a.size > b.size : a.path < b.path
    }
    private static func said(_ f: FontFace) -> Int { let t = f.details; return FontTexts.fields.count { t[keyPath: $0] != nil } }
    private static func digits(_ version: String?) -> String? { version?.firstMatch(of: /[0-9]+(\.[0-9]+)?/).map { String($0.output.0) } }
    static func number(_ version: String?) -> Double? { digits(version).flatMap(Double.init) }

    // MARK: Putting away

    /// What was done, so that it can be taken back.
    public struct Log: Codable, Sendable, Identifiable {
        public struct Entry: Codable, Sendable, Equatable { public let from: String, to: String, size: Int64, isFont: Bool }
        public struct Moved: Codable, Sendable, Equatable { public let from: String, to: String }
        public var id = UUID(), date = Date()
        /// Files that were put away: where they were, and where they are inside the log's folder.
        public internal(set) var away: [Entry] = []
        /// Better files that took the place of another one.
        public internal(set) var moved: [Moved] = []
        /// Licences that were copied to the fonts that stayed.
        public internal(set) var papers: [Moved] = []
        public internal(set) var folders: [String] = []
        /// Which style goes on as which.
        public internal(set) var ids: [String: String] = [:]
        public var before = Holds(), after = Holds()
        /// The library's folders it was about.
        public var sources: Set<UUID> { Set((ids.keys.map { $0 } + ids.values).compactMap { UUID(uuidString: String($0.prefix(36))) }) }
        public var isEmpty: Bool { away.isEmpty && moved.isEmpty && papers.isEmpty }
        public var fonts: Int { away.count { $0.isFont } }
        public var bytes: Int64 { away.reduce(0) { $0 + $1.size } }
    }
    public struct Result: Sendable {
        public var log = Log(), failed: [String] = []
        /// What the copies that went knew and the one that stayed didn't.
        public var texts: [String: FontTexts] = [:], added: [String: Date] = [:]
        public init() {}
    }

    /// Puts away every copy that isn't wanted any more. `store`: the folder for all logs.
    public static func run(_ list: [Pairing], store: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async -> Result {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: Work(store).run(list, progress)) } }
    }

    private final class Work {
        let fm = FileManager.default, home: URL; var r = Result(), touched = Set<String>(), roots: [String: String] = [:], given: [String: [String]] = [:], known: [String: [String]] = [:]
        init(_ store: URL) { home = store.appendingPathComponent(r.log.id.uuidString, isDirectory: true) }

        func run(_ list: [Pairing], _ progress: (Double) -> Void) -> Result {
            let jobs = list.filter(\.isOn).flatMap { p in p.fonts.map { ($0, FontMerge.choice($0, p), p) } }.filter { !$0.1.goes.isEmpty || $0.1.comes != nil }
            guard !jobs.isEmpty else { return r }
            do { try fm.createDirectory(at: home, withIntermediateDirectories: true); try save() } catch { r.failed = [error.localizedDescription]; return r }
            for (i, (twins, choice, p)) in jobs.enumerated() {
                do { try one(twins, choice, p) } catch { r.failed.append(twins.name + ": " + error.localizedDescription) }
                // Now and then, so that hardly anything is unknown if the Mac goes off.
                if i % 50 == 49 { try? save(); progress(Double(i) / Double(jobs.count)) }
            }
            for folder in touched.sorted(by: { $0.count > $1.count }) { clear(folder) }
            try? save(); progress(1)
            if r.log.away.isEmpty, r.log.moved.isEmpty, r.log.papers.isEmpty { try? fm.removeItem(at: home) }
            return r
        }
        func save() throws { try FontMerge.encoder.encode(r.log).write(to: home.appendingPathComponent("log.json"), options: .atomic) }

        func one(_ twins: Twins, _ c: Choice, _ p: Pairing) throws {
            // A lot can have happened since the look. Nothing goes unless what stays is there, and is what it was.
            let stays = c.comes.map { [$0.0] } ?? c.keeps
            for f in stays + c.goes {
                let v = try f.url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard v.isRegularFile == true, Int64(v.fileSize ?? -1) == f.size else { throw CocoaError(.fileReadUnknown) }
            }
            guard let first = stays.first else { return }
            let safe = Set(stays.compactMap { FontMerge.mark($0.path) })
            for f in c.goes { guard let m = FontMerge.mark(f.path), !safe.contains(m) else { throw CocoaError(.fileReadUnknown) } }
            if p.isSame { for f in c.goes where !fm.contentsEqual(atPath: f.path, andPath: first.path) { throw CocoaError(.fileReadCorruptFile) } }

            // Every copy that stays gets the licences of all others. Not in folders that somebody else looks after.
            for s in c.comes.map({ [$0.instead] }) ?? c.keeps where !p.places[s.place].isLocked { for f in twins.files where f.path != s.path { papers(of: f, to: s) } }
            var keptRelative = first.relative
            if let (best, old) = c.comes {
                let folder = old.folder, start = (old.relative as NSString).deletingLastPathComponent
                try away(old)
                var name = (best.path as NSString).lastPathComponent; let base = (name as NSString).deletingPathExtension, end = (name as NSString).pathExtension; var n = 2
                while fm.fileExists(atPath: folder + "/" + name) { name = "\(base) \(n).\(end)"; n += 1 }
                do { try fm.moveItem(atPath: best.path, toPath: folder + "/" + name) } catch { try? back(old); throw error }
                r.log.moved.append(.init(from: best.path, to: folder + "/" + name)); touch(best)
                keptRelative = start.isEmpty ? name : start + "/" + name
                let source = old.faces[0].sourceID.uuidString
                for f in best.faces { r.log.ids[f.id] = "\(source):\(keptRelative)#\(f.faceIndex)" }
            }
            for f in c.goes where f.path != c.comes?.instead.path { try away(f) }
            // The styles go on as those of the file that stayed.
            let source = c.comes?.instead.faces[0].sourceID ?? first.faces[0].sourceID
            for f in c.goes { for face in f.faces {
                guard let to = first.faces.first(where: { $0.styleKey == face.styleKey && $0.faceIndex == face.faceIndex }) ?? first.faces.first(where: { $0.styleKey == face.styleKey }) else { continue }
                r.log.ids[face.id] = "\(source.uuidString):\(keptRelative)#\(to.faceIndex)"
            } }
            for face in stays.flatMap(\.faces) {
                let id = c.comes == nil ? face.id : "\(source.uuidString):\(keptRelative)#\(face.faceIndex)"; var t = face.details, day = face.added; let had = t
                for other in twins.files.flatMap(\.faces) where other.styleKey == face.styleKey {
                    let o = other.details; for k in FontTexts.fields where t[keyPath: k] == nil { t[keyPath: k] = o[keyPath: k] }
                    if let a = other.added, day.map({ a < $0 }) ?? true { day = a }
                }
                if t != had { r.texts[id] = t }
                if let day, day != face.added { r.added[id] = day }
            }
        }
        private func touch(_ f: File) { touched.insert(f.folder); roots[f.folder] = f.root }
        private func spot(_ path: String) -> URL { home.appendingPathComponent("Files" + path, isDirectory: false) }
        private func away(_ f: File) throws { try away(f.path, f.size, isFont: true); touch(f) }
        private func away(_ path: String, _ size: Int64, isFont: Bool) throws {
            let to = spot(path)
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(atPath: path, toPath: to.path)
            r.log.away.append(.init(from: path, to: "Files" + path, size: size, isFont: isFont))
        }
        private func back(_ f: File) throws { try fm.moveItem(atPath: spot(f.path).path, toPath: f.path); r.log.away.removeAll { $0.from == f.path } }

        /// Licences and readme files next to a font that goes are copied to the one that stays, unless they are there already.
        private func papers(of f: File, to kept: File) {
            guard f.folder != kept.folder else { return }
            func near(_ f: File) -> [String] { if let k = known[f.folder] { return k }; let new = FontMerge.papers(near: f); known[f.folder] = new; return new }
            let top = FontMerge.top(kept), there = near(kept) + (given[top] ?? []), mine = near(f).filter { p in fm.fileExists(atPath: p) && !there.contains { fm.contentsEqual(atPath: $0, andPath: p) } }
            guard !mine.isEmpty else { return }
            // In a folder with many families it has to say whose it is.
            let isShared = Set(((try? fm.contentsOfDirectory(atPath: top)) ?? []).filter { FontScanner.supportedExtensions.contains(($0 as NSString).pathExtension.lowercased()) }.map { $0.prefix { $0 != "-" && $0 != "_" && $0 != " " && $0 != "." }.lowercased() }).count > 3
            for p in mine {
                let old = (p as NSString).lastPathComponent, name = isShared && !old.plain.contains(f.faces[0].family.plain) ? FontImport.clean(f.faces[0].family) + " " + old : old
                let base = (name as NSString).deletingPathExtension, end = (name as NSString).pathExtension; var to = top + "/" + name, n = 2
                while fm.fileExists(atPath: to) { to = top + "/\(base) \(n)" + (end.isEmpty ? "" : "." + end); n += 1 }
                if (try? fm.copyItem(atPath: p, toPath: to)) != nil { r.log.papers.append(.init(from: p, to: to)); given[top, default: []].append(to) }
            }
        }
        /// A folder that has nothing but licences left goes too, and so does the one above. The library's own folder never does.
        private func clear(_ folder: String) {
            guard let root = roots[folder], folder.hasPrefix(root + "/") else { return }
            guard let names = try? fm.contentsOfDirectory(atPath: folder) else { return }
            let rest = names.filter { $0 != ".DS_Store" }
            guard rest.allSatisfy({ n in var d: ObjCBool = false; return fm.fileExists(atPath: folder + "/" + n, isDirectory: &d) && !d.boolValue && FontImport.isPaper(URL(fileURLWithPath: folder + "/" + n)) }) else { return }
            // Papers of one that stayed in a folder beside it, or that nobody got, stay.
            for n in rest { let p = folder + "/" + n; guard (try? away(p, Int64((try? fm.attributesOfItem(atPath: p)[.size] as? Int64) ?? 0), isFont: false)) != nil else { return } }
            try? fm.removeItem(atPath: folder + "/.DS_Store")
            guard rmdir(folder) == 0 else { return }
            r.log.folders.append(folder)
            let above = (folder as NSString).deletingLastPathComponent; roots[above] = root
            if above != root { empty(above) }
        }
        private func empty(_ folder: String) {
            guard let root = roots[folder], folder.hasPrefix(root + "/"), let names = try? fm.contentsOfDirectory(atPath: folder), names.allSatisfy({ $0 == ".DS_Store" }) else { return }
            clear(folder)
        }
    }

    /// Folders that only sort by format belong to the one above.
    private static let sorts: Set<String> = ["otf", "ttf", "static", "variable", "desktop", "fonts", "font", "woff", "web", "trial", "truetype", "opentype", "postscript"]
    private static func top(_ f: File) -> String {
        var folder = f.folder
        for _ in 0..<3 where folder.count > f.root.count && sorts.contains((folder as NSString).lastPathComponent.lowercased()) { folder = (folder as NSString).deletingLastPathComponent }
        return folder
    }
    /// Not where many different fonts lie together: there it doesn't say whose it is.
    static func papers(near f: File) -> [String] {
        let end = top(f); var folder = f.folder, all: [String] = []
        while true {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            if names.count(where: { FontScanner.supportedExtensions.contains(($0 as NSString).pathExtension.lowercased()) }) <= 80 {
                all += names.filter { !$0.hasPrefix(".") && !FontScanner.supportedExtensions.contains(($0 as NSString).pathExtension.lowercased()) }.sorted().map { folder + "/" + $0 }.filter { p in var d: ObjCBool = false; return FileManager.default.fileExists(atPath: p, isDirectory: &d) && !d.boolValue && (FontImport.isPaper(URL(fileURLWithPath: p)) || FontLicence.isLicence((p as NSString).lastPathComponent)) }
            }
            if folder == end { return all }
            folder = (folder as NSString).deletingLastPathComponent
        }
    }

    // MARK: Bringing back

    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return e }()
    /// All logs, newest first.
    public static func logs(in store: URL) -> [Log] {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return ((try? FileManager.default.contentsOfDirectory(at: store, includingPropertiesForKeys: nil)) ?? []).compactMap { try? d.decode(Log.self, from: Data(contentsOf: $0.appendingPathComponent("log.json"))) }.sorted { $0.date > $1.date }
    }
    public static func save(_ log: Log, in store: URL) throws { try encoder.encode(log).write(to: store.appendingPathComponent(log.id.uuidString + "/log.json"), options: .atomic) }
    /// Deletes what was put away for good.
    public static func forget(_ log: Log, in store: URL) throws { try FileManager.default.removeItem(at: store.appendingPathComponent(log.id.uuidString)) }

    /// Puts every file back where it was. What can't go back stays in the log. Returns the names of those.
    public static func restore(_ log: Log, in store: URL) async -> [String] {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: putBack(log, store)) } }
    }
    private static func putBack(_ log: Log, _ store: URL) -> [String] {
        let fm = FileManager.default, home = store.appendingPathComponent(log.id.uuidString); var left = log, failed: [String] = []
        func make(_ path: String) { try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true) }
        /// Something else may lie there by now. It stays, and this one gets a number.
        func free(_ path: String) -> String {
            let base = (path as NSString).deletingPathExtension, end = (path as NSString).pathExtension; var to = path, n = 2
            while fm.fileExists(atPath: to) { to = "\(base) \(n)" + (end.isEmpty ? "" : "." + end); n += 1 }
            return to
        }
        for m in log.moved.reversed() {
            guard fm.fileExists(atPath: m.to) else { left.moved.removeAll { $0 == m }; continue }
            make(m.from)
            if (try? fm.moveItem(atPath: m.to, toPath: free(m.from))) != nil { left.moved.removeAll { $0 == m } } else { failed.append((m.from as NSString).lastPathComponent) }
        }
        for e in log.away {
            let from = home.appendingPathComponent(e.to).path
            guard fm.fileExists(atPath: from) else { left.away.removeAll { $0 == e }; continue }
            if fm.contentsEqual(atPath: from, andPath: e.from) { try? fm.removeItem(atPath: from); left.away.removeAll { $0 == e }; continue }
            make(e.from)
            if (try? fm.moveItem(atPath: from, toPath: free(e.from))) != nil { left.away.removeAll { $0 == e } } else { failed.append((e.from as NSString).lastPathComponent) }
        }
        // If the Mac went off in the middle, some files are here that the log doesn't know. Where they were is their path in here.
        let files = home.appendingPathComponent("Files").path
        for case let name as String in fm.enumerator(atPath: files) ?? .init() {
            var isFolder: ObjCBool = false; let from = files + "/" + name, to = "/" + name
            guard fm.fileExists(atPath: from, isDirectory: &isFolder), !isFolder.boolValue, !left.away.contains(where: { $0.from == to }) else { continue }
            make(to)
            if (try? fm.moveItem(atPath: from, toPath: free(to))) == nil { failed.append((to as NSString).lastPathComponent) }
        }
        // Copied licences go again, unless somebody wrote in them.
        for p in log.papers where fm.contentsEqual(atPath: p.from, andPath: p.to) { try? fm.removeItem(atPath: p.to) }
        if failed.isEmpty { try? fm.removeItem(at: home) } else { try? save(left, in: store) }
        return failed
    }
}

/// Everything that holds on to certain styles: favourites, collections, and what is switched on by whom.
public struct Holds: Codable, Equatable, Sendable {
    var favorites: Set<String> = [], collections: [String: Set<String>] = [:], claims: [String: Set<String>] = [:], paused: [String: Set<String>] = [:]
    public init() {}
}
extension LibraryDocument {
    func holds(on ids: Set<String>) -> Holds {
        var h = Holds(); func part(_ d: [String: Set<String>]) -> [String: Set<String>] { d.mapValues { $0.intersection(ids) }.filter { !$0.value.isEmpty } }
        h.favorites = favorites.intersection(ids); h.collections = part(Dictionary(collections.map { ($0.id.uuidString, $0.faceIDs) }, uniquingKeysWith: { a, _ in a })); h.claims = part(claims.claimsByOwner); h.paused = part(claims.pausedSnapshots)
        return h
    }
    /// Copies went and these styles take over everything they were in.
    public mutating func merge(_ log: inout FontMerge.Log) {
        let map = log.ids, all = Set(map.keys).union(map.values)
        log.before = holds(on: all)
        func new(_ ids: Set<String>) -> Set<String> { Set(ids.map { map[$0] ?? $0 }) }
        favorites = new(favorites)
        for i in collections.indices { collections[i].faceIDs = new(collections[i].faceIDs) }
        func moved(_ groups: [String: Set<String>]) -> [String: Set<String>] {
            var out: [String: Set<String>] = [:]
            for (owner, ids) in groups {
                for id in ids {
                    guard let to = map[id] else { out[owner, default: []].insert(id); continue }
                    // A folder can only keep on what is in it. Otherwise nobody could switch it off there any more.
                    let parts = owner.split(separator: ":", maxSplits: 1).map(String.init), isIn = parts[0] == "source" ? to.hasPrefix(parts[1] + ":") : parts[0] == "folder" ? to.hasPrefix(parts[1] + "/") : parts[0] != "face"
                    out[isIn ? owner : "face:" + to, default: []].insert(to)
                }
            }
            return out
        }
        claims = ActivationClaimSet(claimsByOwner: moved(claims.claimsByOwner), pausedSnapshots: moved(claims.pausedSnapshots))
        log.after = holds(on: all)
    }
    /// Only takes back what the merge changed. What was done since then stays.
    public mutating func unmerge(_ log: FontMerge.Log) {
        let b = log.before, a = log.after
        func undo(_ now: Set<String>, _ before: Set<String>, _ after: Set<String>) -> Set<String> { now.subtracting(after.subtracting(before)).union(before.subtracting(after)) }
        func undo(_ now: [String: Set<String>], _ before: [String: Set<String>], _ after: [String: Set<String>]) -> [String: Set<String>] {
            var out = now; for k in Set(before.keys).union(after.keys) { let s = undo(now[k] ?? [], before[k] ?? [], after[k] ?? []); out[k] = s.isEmpty ? nil : s }; return out
        }
        favorites = undo(favorites, b.favorites, a.favorites)
        for i in collections.indices { let k = collections[i].id.uuidString; collections[i].faceIDs = undo(collections[i].faceIDs, b.collections[k] ?? [], a.collections[k] ?? []) }
        claims = ActivationClaimSet(claimsByOwner: undo(claims.claimsByOwner, b.claims, a.claims), pausedSnapshots: undo(claims.pausedSnapshots, b.paused, a.paused))
    }
}
