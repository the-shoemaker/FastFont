import CoreText
import Foundation

/// A family in the Google Fonts catalogue.
public struct GoogleFamily: Identifiable, Hashable, Codable, Sendable {
    public struct Axis: Hashable, Codable, Sendable { public let tag: String, min: Double, max: Double, usual: Double }
    public let name: String, category: String, scripts: [String]
    /// "400", "700", "400i"
    public let styles: [String]
    public let axes: [Axis], designers: [String]
    /// As "2026-11-05".
    public let changed: String, added: String
    /// 1 is the most used one.
    public let popularity: Int, trending: Int
    public let primaryScript: String
    public var id: String { name }
    public var isVariable: Bool { !axes.isEmpty }
    /// The usual upright style, or the closest one there is.
    public var plainStyle: String {
        styles.min { a, b in Self.distance(a) < Self.distance(b) } ?? "400"
    }
    private static func distance(_ s: String) -> Int { abs((Int(s.filter(\.isNumber)) ?? 400) - 400) + (s.hasSuffix("i") ? 10_000 : 0) }
    /// The folder older versions of FastFont use too, so earlier downloads are found.
    public var folderName: String { Self.folderName(name) }
    public static func folderName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }).replacingOccurrences(of: "-+", with: "-", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
    public init(name: String, category: String = "", scripts: [String] = ["latin"], styles: [String] = ["400"], axes: [Axis] = [], designers: [String] = [], changed: String = "", added: String = "", popularity: Int = 0, trending: Int = 0, primaryScript: String = "") {
        self.name = name; self.category = category; self.scripts = scripts; self.styles = styles; self.axes = axes; self.designers = designers; self.changed = changed; self.added = added
        self.popularity = popularity; self.trending = trending; self.primaryScript = primaryScript
    }
}

public struct GoogleCatalog: Codable, Sendable {
    public let families: [GoogleFamily], fetched: Date
    public init(families: [GoogleFamily], fetched: Date) { self.families = families; self.fetched = fetched }
}

public enum GoogleFontsError: LocalizedError, Equatable {
    case unreachable, unreadable, badFile(String)
    public var errorDescription: String? {
        switch self {
        case .unreachable: String(localized: "Google Fonts can’t be reached right now.")
        case .unreadable: String(localized: "Google Fonts sent an answer FastFont can’t read.")
        case .badFile(let name): String(localized: "The files for “\(name)” didn’t arrive in one piece. Try again.")
        }
    }
}

/// Catalogue and downloads. Works without an account or key.
public actor GoogleFontsService {
    private let cache: URL, session: URLSession
    /// `cache`: where the catalogue is kept, so it opens at once and without a connection.
    public init(cache: URL, session: URLSession? = nil) { self.cache = cache; self.session = session ?? Self.quiet }

    /// Says nothing about who is asking.
    static let quiet: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpAdditionalHeaders = ["User-Agent": "FontManager/1.0"]
        c.timeoutIntervalForRequest = 20; c.httpMaximumConnectionsPerHost = 8; c.httpShouldSetCookies = false
        return URLSession(configuration: c)
    }()

    private var catalogURL: URL { cache.appendingPathComponent("google-catalog-3.plist") }
    public func saved() -> GoogleCatalog? { (try? Data(contentsOf: catalogURL)).flatMap { try? PropertyListDecoder().decode(GoogleCatalog.self, from: $0) } }

    /// `key`: only a way out in case the public catalogue stops working.
    public func refresh(key: String = "") async throws -> GoogleCatalog {
        var families: [GoogleFamily]
        do { families = try Self.read(try await get(URL(string: "https://fonts.google.com/metadata/fonts")!)) } catch {
            try Task.checkCancellation()
            guard !key.isEmpty else { throw error }
            var url = URLComponents(string: "https://www.googleapis.com/webfonts/v1/webfonts")!
            url.queryItems = [URLQueryItem(name: "key", value: key), URLQueryItem(name: "sort", value: "popularity"), URLQueryItem(name: "capability", value: "VF")]
            families = try Self.readAPI(try await get(url.url!))
        }
        // The name becomes a folder, so there has to be something left of it.
        families.removeAll { $0.folderName.isEmpty }
        guard !families.isEmpty else { throw GoogleFontsError.unreadable }
        let catalog = GoogleCatalog(families: families, fetched: Date())
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        try? encoder.encode(catalog).write(to: catalogURL, options: .atomic)
        return catalog
    }

    private func get(_ url: URL) async throws -> Data {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(from: url) } catch is CancellationError { throw CancellationError() } catch { try Task.checkCancellation(); throw GoogleFontsError.unreachable }
        guard (response as? HTTPURLResponse).map({ 200..<300 ~= $0.statusCode }) == true else { throw GoogleFontsError.unreachable }
        return data
    }

    // MARK: Reading

    /// Google puts a guard line in front of its JSON.
    private static func json(_ data: Data) throws -> Data {
        guard let start = data.firstIndex(of: UInt8(ascii: "{")) else { throw GoogleFontsError.unreadable }
        return data[start...]
    }
    public static func read(_ data: Data) throws -> [GoogleFamily] {
        struct Answer: Decodable { let familyMetadataList: [Family] }
        struct Style: Decodable {}
        struct Axis: Decodable { let tag: String, min: Double, max: Double, defaultValue: Double }
        struct Family: Decodable {
            let family: String, category: String?, subsets: [String]?, fonts: [String: Style]?, axes: [Axis]?, designers: [String]?, lastModified: String?, dateAdded: String?, popularity: Int?, trending: Int?, primaryScript: String?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: json(data)) else { throw GoogleFontsError.unreadable }
        return answer.familyMetadataList.map { f in
            GoogleFamily(name: f.family, category: f.category ?? "", scripts: (f.subsets ?? []).filter { $0 != "menu" }, styles: (f.fonts ?? [:]).keys.sorted(), axes: (f.axes ?? []).map { .init(tag: $0.tag, min: $0.min, max: $0.max, usual: $0.defaultValue) },
                         designers: f.designers ?? [], changed: f.lastModified ?? "", added: f.dateAdded ?? "", popularity: f.popularity ?? .max, trending: f.trending ?? .max, primaryScript: f.primaryScript ?? "")
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    public static func readAPI(_ data: Data) throws -> [GoogleFamily] {
        struct Answer: Decodable { let items: [Item] }
        struct Axis: Decodable { let tag: String, start: Double, end: Double }
        struct Item: Decodable { let family: String, variants: [String]?, subsets: [String]?, lastModified: String?, category: String?, axes: [Axis]? }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw GoogleFontsError.unreadable }
        let kinds = ["sans-serif": "Sans Serif", "serif": "Serif", "display": "Display", "handwriting": "Handwriting", "monospace": "Monospace"]
        return answer.items.enumerated().map { i, f in
            GoogleFamily(name: f.family, category: kinds[f.category ?? ""] ?? "", scripts: f.subsets ?? [],
                         styles: (f.variants ?? []).map { v in v == "regular" ? "400" : v == "italic" ? "400i" : v.replacingOccurrences(of: "italic", with: "i") }.sorted(),
                         axes: (f.axes ?? []).map { .init(tag: $0.tag, min: $0.start, max: $0.end, usual: $0.start) }, changed: f.lastModified ?? "", popularity: i + 1, trending: i + 1)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Downloading

    struct File: Equatable, Sendable { let name: String, url: URL }
    private var running: [String: Task<[URL], Error>] = [:]

    /// Fetches a family into `root/<Family>` together with its licence. All of it or nothing: a broken connection leaves no half family behind.
    /// `variable`: one file with all styles if there is one, otherwise a file for every style.
    public func download(_ family: GoogleFamily, variable: Bool, into root: URL) async throws -> [URL] {
        if let same = running[family.id] { return try await same.value }
        let task = Task { try await self.fetch(family, variable, root) }
        running[family.id] = task
        defer { running[family.id] = nil }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func fetch(_ family: GoogleFamily, _ variable: Bool, _ root: URL) async throws -> [URL] {
        var url = URLComponents(string: "https://fonts.google.com/download/list")!
        url.queryItems = [URLQueryItem(name: "family", value: family.name)]
        let list = try Self.list(try await get(url.url!), variable: variable)
        guard !list.fonts.isEmpty else { throw GoogleFontsError.badFile(family.name) }
        let fm = FileManager.default, folder = root.appendingPathComponent(family.folderName, isDirectory: true), staging = root.appendingPathComponent(".download-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            var rest = list.fonts[...]
            func add() {
                guard let file = rest.popFirst() else { return }
                group.addTask {
                    let data = try await self.get(file.url)
                    guard let fonts = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor], !fonts.isEmpty else { throw GoogleFontsError.badFile(family.name) }
                    try data.write(to: staging.appendingPathComponent(file.name))
                }
            }
            for _ in 0..<6 { add() }
            while try await group.next() != nil { add() }
        }
        try Task.checkCancellation()
        for (name, text) in list.texts { try Data(text.utf8).write(to: staging.appendingPathComponent(name)) }
        // Now the new files take the place of the old ones.
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let new = Set(list.fonts.map(\.name))
        for name in new.union(list.texts.keys) {
            let to = folder.appendingPathComponent(name), from = staging.appendingPathComponent(name)
            if fm.fileExists(atPath: to.path) { _ = try fm.replaceItemAt(to, withItemAt: from) } else { try fm.moveItem(at: from, to: to) }
        }
        for old in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where FontScanner.supportedExtensions.contains(old.pathExtension.lowercased()) && !new.contains(old.lastPathComponent) { try? fm.removeItem(at: old) }
        return new.sorted().map { folder.appendingPathComponent($0) }
    }

    static func list(_ data: Data, variable: Bool) throws -> (fonts: [File], texts: [String: String]) {
        struct Answer: Decodable { let manifest: Manifest }
        struct Manifest: Decodable { let files: [Text]?, fileRefs: [Ref]? }
        struct Text: Decodable { let filename: String, contents: String }
        struct Ref: Decodable { let filename: String, url: URL }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: json(data)) else { throw GoogleFontsError.unreadable }
        // Only names, never paths, and only from Google over a safe connection.
        func safe(_ name: String) -> String? { let n = (name as NSString).lastPathComponent; return n.isEmpty || n.hasPrefix(".") ? nil : n }
        let all: [(File, Bool)] = (answer.manifest.fileRefs ?? []).compactMap { ref in
            guard ref.url.scheme == "https", let host = ref.url.host(), host == "gstatic.com" || host.hasSuffix(".gstatic.com"), let name = safe(ref.filename), FontScanner.supportedExtensions.contains((name as NSString).pathExtension.lowercased()) else { return nil }
            return (File(name: name, url: ref.url), name.contains("-VariableFont"))
        }
        let moving = all.filter(\.1).map(\.0), still = all.filter { !$0.1 }.map(\.0)
        let texts = Dictionary((answer.manifest.files ?? []).compactMap { f in safe(f.filename).map { ($0, f.contents) } }.filter { ["txt", "md"].contains(($0.0 as NSString).pathExtension.lowercased()) }, uniquingKeysWith: { a, _ in a })
        return (moving.isEmpty ? still : still.isEmpty || variable ? moving : still, texts)
    }
}

/// Tiny versions of Google's fonts with only the letters a preview needs, a few kilobytes each. Several families go into one request, and all are kept.
public actor GooglePreviews {
    private let folder: URL, session: URLSession
    private var waiting: [(key: String, family: GoogleFamily, letters: String, done: CheckedContinuation<Data, Error>, id: UUID)] = []
    private var running = 0

    public init(folder: URL, session: URLSession? = nil) { self.folder = folder; self.session = session ?? GoogleFontsService.quiet }

    private static let usual: String = String((0x21...0x7e).map { Character(Unicode.Scalar($0)!) }) + "äöüÄÖÜéèêàçñßøå’“”«»…€£·"
    /// One small file serves every ordinary text. Others get their own.
    static func letters(for text: String) -> String {
        let more = Set(text.filter { !$0.isWhitespace && !usual.contains($0) })
        return more.isEmpty ? usual : more.count == Set(text.filter { !$0.isWhitespace }).count ? String(more.sorted()) : usual + String(more.sorted())
    }

    /// Makes room. Whatever is looked at next comes anew.
    public func clear() { try? FileManager.default.removeItem(at: folder) }

    public func font(for family: GoogleFamily, text: String) async throws -> LoadedFont {
        let letters = Self.letters(for: text)
        var key = family.folderName + "-" + family.plainStyle
        if letters != Self.usual {
            let sum: UInt64 = letters.utf8.reduce(5381) { (a: UInt64, b: UInt8) in a &* 33 &+ UInt64(b) }
            key += "-" + String(sum, radix: 36)
        }
        let file = folder.appendingPathComponent(key + ".ttf")
        if let data = try? Data(contentsOf: file), let font = Self.descriptor(data) { return font }
        let id = UUID()
        let data = try await withTaskCancellationHandler { try await wait(key, family, letters, id) } onCancel: { Task { await self.drop(id) } }
        guard let font = Self.descriptor(data) else { throw GoogleFontsError.badFile(family.name) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return font
    }
    /// Several styles at once with only some letters, for a closer look at fonts that may be the one in a picture. What can't be had is left out.
    public func fonts(for wanted: [(family: GoogleFamily, style: String)], letters: String) async -> [Int: LoadedFont] {
        let letters = String(Set(letters.filter { !$0.isWhitespace }).sorted()), sum: UInt64 = letters.utf8.reduce(5381) { (a: UInt64, b: UInt8) in a &* 33 &+ UInt64(b) }
        var found: [Int: LoadedFont] = [:], families: [(family: GoogleFamily, styles: [(style: String, at: Int)])] = []
        func file(_ f: GoogleFamily, _ s: String) -> URL { folder.appendingPathComponent("\(f.folderName)-\(s)-\(String(sum, radix: 36)).ttf") }
        for (i, w) in wanted.enumerated() {
            if let data = try? Data(contentsOf: file(w.family, w.style)), let font = Self.descriptor(data) { found[i] = font; continue }
            if let at = families.firstIndex(where: { $0.family == w.family }) { families[at].styles.append((w.style, i)) } else { families.append((w.family, [(w.style, i)])) }
        }
        guard !families.isEmpty, !letters.isEmpty else { return found }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let session = session
        await withTaskGroup(of: [(Int, URL, Data)].self) { group in
            for start in stride(from: 0, to: families.count, by: 8) {
                let part = Array(families[start..<min(start + 8, families.count)])
                group.addTask {
                    func css(_ part: [(family: GoogleFamily, styles: [(style: String, at: Int)])]) async -> [String: URL] {
                        guard let url = Self.address(part.map { ($0.family.name, $0.styles.map(\.style)) }, letters), let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 else { return [:] }
                        return Self.styleLinks(String(decoding: data, as: UTF8.self))
                    }
                    var links = await css(part)
                    // One name Google doesn't like spoils the whole request, so then each on its own.
                    if links.isEmpty, part.count > 1 { for one in part { links.merge(await css([one])) { a, _ in a } } }
                    let all = links
                    return await withTaskGroup(of: (Int, URL, Data)?.self) { files in
                        for p in part { for (s, i) in p.styles { if let url = all[p.family.name + "|" + s] { let to = file(p.family, s); files.addTask { (try? await session.data(from: url)).flatMap { ($1 as? HTTPURLResponse)?.statusCode == 200 ? (i, to, $0) : nil } } } } }
                        return await files.reduce(into: []) { if let one = $1 { $0.append(one) } }
                    }
                }
            }
            for await part in group { for (i, to, data) in part { if let font = Self.descriptor(data) { found[i] = font; try? data.write(to: to, options: .atomic) } } }
        }
        return found
    }
    static func address(_ wanted: [(name: String, styles: [String])], _ letters: String) -> URL? {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        func escaped(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: safe) ?? "" }
        var url = URLComponents(string: "https://fonts.googleapis.com/css2")!
        url.percentEncodedQuery = (wanted.map { name, styles in
            // Upright before italic, light before heavy: Google insists on the order.
            let all = Set(styles).map { (italic: $0.hasSuffix("i") ? 1 : 0, weight: Int($0.filter(\.isNumber)) ?? 400) }.sorted { ($0.italic, $0.weight) < ($1.italic, $1.weight) }
            return "family=" + escaped(name) + (all.contains { $0.italic == 1 } ? ":ital,wght@" + all.map { "\($0.italic),\($0.weight)" }.joined(separator: ";") : ":wght@" + all.map { "\($0.weight)" }.joined(separator: ";"))
        } + ["text=" + escaped(letters)]).joined(separator: "&")
        return url.url
    }
    /// By family and style, as in "Inter|700i".
    static func styleLinks(_ css: String) -> [String: URL] {
        var result: [String: URL] = [:]
        for block in css.components(separatedBy: "@font-face").dropFirst() {
            guard let name = block.firstMatch(of: /font-family:\s*['"]([^'"]+)['"]/)?.1, let link = block.firstMatch(of: /url\((https:[^)]+)\)/)?.1, let weight = block.firstMatch(of: /font-weight:\s*(\d+)/)?.1, let url = URL(string: String(link)) else { continue }
            let key = "\(name)|\(weight)" + (block.contains(/font-style:\s*italic/) ? "i" : "")
            if result[key] == nil { result[key] = url }
        }
        return result
    }

    private static func descriptor(_ data: Data) -> LoadedFont? { (CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor])?.first.map(LoadedFont.init) }

    private func wait(_ key: String, _ family: GoogleFamily, _ letters: String, _ id: UUID) async throws -> Data {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Data, Error>) in
            if Task.isCancelled { done.resume(throwing: CancellationError()) } else {
                waiting.append((key, family, letters, done, id))
                start()
            }
        }
    }

    /// Scrolled past before it was its turn.
    private func drop(_ id: UUID) {
        guard let i = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: i).done.resume(throwing: CancellationError())
    }

    private func start() {
        guard running < 3 else { return }
        running += 1
        Task {
            // A moment, so that a whole screen of cards goes into one request.
            try? await Task.sleep(for: .milliseconds(20))
            while !waiting.isEmpty {
                // What came last is what is on screen now.
                let letters = waiting.last!.letters
                var batch: [String: [CheckedContinuation<Data, Error>]] = [:], families: [GoogleFamily] = []
                for i in waiting.indices.reversed() where waiting[i].letters == letters {
                    let one = waiting[i]
                    if batch[one.family.name] == nil { guard families.count < 12 else { continue }; families.append(one.family) }
                    batch[one.family.name, default: []].append(one.done)
                    waiting.remove(at: i)
                }
                await fetch(families, letters, batch)
            }
            running -= 1
        }
    }

    private func fetch(_ families: [GoogleFamily], _ letters: String, _ batch: [String: [CheckedContinuation<Data, Error>]]) async {
        var links = (try? await self.links(families, letters)) ?? [:]
        // One name Google doesn't like spoils the whole request, so then each on its own.
        if links.isEmpty, families.count > 1 {
            await withTaskGroup(of: [String: URL].self) { group in
                for f in families { group.addTask { (try? await self.links([f], letters)) ?? [:] } }
                for await one in group { links.merge(one) { a, _ in a } }
            }
        }
        let found = links
        await withTaskGroup(of: (String, Data?).self) { group in
            for (name, url) in found { group.addTask { (name, try? await self.load(url)) } }
            for await (name, data) in group { for done in batch[name] ?? [] { if let data { done.resume(returning: data) } else { done.resume(throwing: GoogleFontsError.unreachable) } } }
        }
        for (name, list) in batch where found[name] == nil { for done in list { done.resume(throwing: GoogleFontsError.unreachable) } }
    }

    private func load(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw GoogleFontsError.unreachable }
        return data
    }
    private func links(_ families: [GoogleFamily], _ letters: String) async throws -> [String: URL] {
        var url = URLComponents(string: "https://fonts.googleapis.com/css2")!
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        func escaped(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: safe) ?? "" }
        url.percentEncodedQuery = (families.map { f in
            let style = f.plainStyle, weight = style.filter(\.isNumber)
            return "family=" + escaped(f.name) + ":ital,wght@" + (style.hasSuffix("i") ? "1," : "0,") + weight
        } + ["text=" + escaped(letters)]).joined(separator: "&")
        // Fonts without italics don't know "ital", so it is only asked for where it is needed.
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: ":ital,wght@0,", with: ":wght@")
        return Self.links(String(decoding: try await load(url.url!), as: UTF8.self))
    }
    static func links(_ css: String) -> [String: URL] {
        var result: [String: URL] = [:]
        for block in css.components(separatedBy: "@font-face").dropFirst() {
            guard let name = block.firstMatch(of: /font-family:\s*['"]([^'"]+)['"]/)?.1, let link = block.firstMatch(of: /url\((https:[^)]+)\)/)?.1, result[String(name)] == nil, let url = URL(string: String(link)) else { continue }
            result[String(name)] = url
        }
        return result
    }
}

/// A font in memory. Descriptors never change, so any thread may use one.
public struct LoadedFont: @unchecked Sendable { public let descriptor: CTFontDescriptor }
