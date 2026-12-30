import AppKit
import FastFontCore
import SwiftUI

/// Google Fonts, as if all of them were in the library already: switching one on downloads it first.
@MainActor @Observable
final class GoogleFonts {
    static let shared = GoogleFonts()
    static var folder: URL { Prefs.shared.providerFolder.appendingPathComponent("Google Fonts", isDirectory: true) }

    private(set) var families: [GoogleFamily] = []
    private(set) var isLoading = false
    private(set) var problem: String?
    private(set) var fetched: Date?
    /// Families on their way.
    private(set) var busy: Set<String> = []
    /// Families of which Google has a newer version than the downloaded one.
    private(set) var updates: [GoogleFamily] = []
    /// Folders of the downloaded families.
    private(set) var downloaded: Set<String> = []

    @ObservationIgnored let previews = GooglePreviews(folder: Place.cache.appendingPathComponent("Google-1", isDirectory: true))
    @ObservationIgnored let service = GoogleFontsService(cache: Place.data)
    @ObservationIgnored private(set) var byName: [String: GoogleFamily] = [:]
    @ObservationIgnored private(set) var search: [String: [UInt8]] = [:]
    @ObservationIgnored private var tasks: [String: Task<String?, Never>] = [:]

    /// The kept catalogue at once, a new one at most once a day.
    func open() async {
        if families.isEmpty, let saved = await service.saved() { await take(saved) }
        if fetched.map({ Date().timeIntervalSince($0) > 86400 }) ?? true { await refresh() }
    }
    func refresh() async {
        guard !isLoading else { return }
        isLoading = true; problem = nil
        do { await take(try await service.refresh(key: Prefs.shared.googleKey)) } catch { problem = error.localizedDescription }
        isLoading = false
    }
    private func take(_ catalog: GoogleCatalog) async {
        search = await Task.detached(priority: .userInitiated) {
            Dictionary(catalog.families.map { ($0.id, Array(($0.name + " " + $0.designers.joined(separator: " ") + " " + $0.category).plain.utf8)) }, uniquingKeysWith: { a, _ in a })
        }.value
        byName = Dictionary(catalog.families.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        families = catalog.families; fetched = catalog.fetched
        libraryChanged()
    }

    /// What is downloaded, and what has become old.
    func libraryChanged() {
        let library = Library.shared
        guard let source = library.googleSource else { downloaded = []; updates = []; return }
        let folders = Set((library.fonts.folders[source.id] ?? []).map(\.path))
        if folders != downloaded { downloaded = folders }
        let new = families.filter { f in
            guard folders.contains(f.folderName), let changed = PartDate.from(f.changed) else { return false }
            guard let newest = library.faces(of: f).map(\.modified).max(), newest > 0 else { return false }
            return changed.timeIntervalSinceReferenceDate > newest + 86400
        }
        if new != updates { updates = new }
    }
    func has(_ f: GoogleFamily) -> Bool { downloaded.contains(f.folderName) }

    // MARK: Fetching

    /// Downloads what isn't there yet, several at a time, then switches it on.
    func setOn(_ on: Bool, _ families: [GoogleFamily]) {
        let library = Library.shared
        if !on { library.setOn(false, families.flatMap(library.faces)); return }
        let missing = families.filter { !has($0) }
        if missing.isEmpty { library.setOn(true, families.flatMap(library.faces)); return }
        Task {
            let there = await fetch(missing)
            library.setOn(true, (families.filter { !missing.contains($0) } + there).flatMap(library.faces))
        }
    }
    func toggle(_ families: [GoogleFamily]) {
        let faces = families.flatMap(Library.shared.faces)
        setOn(!(families.allSatisfy(has) && Library.shared.state(faces) == .on), families)
    }
    func download(_ families: [GoogleFamily]) {
        Task {
            let there = await fetch(families.filter { !has($0) })
            if !there.isEmpty { Library.shared.notice = .init(text: String(localized: "\(there.count) families downloaded")) }
        }
    }
    func update(_ families: [GoogleFamily]) {
        Task {
            let there = await fetch(families)
            if !there.isEmpty { Library.shared.notice = .init(text: String(localized: "\(there.count) families updated")) }
        }
    }
    /// Runs `use` with the families' fonts, and fetches them first if needed.
    func with(_ families: [GoogleFamily], _ use: @escaping ([FontFace]) -> Void) {
        let missing = families.filter { !has($0) }
        if missing.isEmpty { use(families.flatMap(Library.shared.faces)); return }
        Task { _ = await fetch(missing); let faces = families.flatMap(Library.shared.faces); if !faces.isEmpty { use(faces) } }
    }
    func stop(_ family: GoogleFamily) { stopped.insert(family.id); tasks[family.id]?.cancel() }
    /// Families that were stopped before it was their turn.
    @ObservationIgnored private var stopped: Set<String> = []

    private func fetch(_ wanted: [GoogleFamily]) async -> [GoogleFamily] {
        let new = wanted.filter { !busy.contains($0.id) }
        guard !new.isEmpty else { return [] }
        guard new.count <= 25 || Ask.sure(String(localized: "Download \(new.count) families?"), String(localized: "This can take a while and use some disk space."), String(localized: "Download")) else { return [] }
        busy.formUnion(new.map(\.id))
        let service = service, folder = Self.folder, variable = Prefs.shared.variableFiles
        var done: [GoogleFamily] = [], problems: [String] = []
        // Four at a time: each lane takes the next family once it is done with one.
        var rest = new[...]
        let lane: @MainActor () async -> Void = { [self] in
            while let f = rest.popFirst() {
                if stopped.remove(f.id) != nil { busy.remove(f.id); continue }
                let work = Task { () -> String? in
                    // Opened to try it out before: then the files are here already.
                    if await Trials.shared.hand(over: f, to: folder, variable: variable) { return nil }
                    do { _ = try await service.download(f, variable: variable, into: folder); return nil }
                    catch is CancellationError { return "" } catch { return Task.isCancelled ? "" : error.localizedDescription }
                }
                tasks[f.id] = work
                let problem = await work.value
                tasks[f.id] = nil; stopped.remove(f.id)
                if let problem { if !problem.isEmpty { problems.append(problem) }; busy.remove(f.id) } else { done.append(f) }
            }
        }
        let lanes = (0..<min(4, new.count)).map { _ in Task { await lane() } }
        for l in lanes { await l.value }
        if !done.isEmpty { await Library.shared.took(done); Trials.shared.forget(done) }
        busy.subtract(new.map(\.id)); libraryChanged()
        if let first = problems.first { Library.shared.notice = .init(text: problems.count == 1 ? first : String(localized: "\(problems.count) families couldn’t be downloaded. \(first)"), isProblem: true) }
        return done
    }

    // MARK: Clearing downloads

    /// The folder of the download a font belongs to.
    static func download(of face: FontFace) -> String? {
        guard face.sourceID == Library.shared.googleSource?.id, face.relativePath.contains("/") else { return nil }
        return face.relativePath.split(separator: "/").first.map(String.init)
    }
    private func files(in folders: Set<String>) -> [FontFace] {
        let library = Library.shared
        return (library.googleSource.flatMap { library.fonts.bySource[$0.id] } ?? []).filter { Self.download(of: $0).map(folders.contains) ?? false }
    }
    /// Downloads that are off, not a favorite and in no collection.
    var unused: Set<String> {
        let all = Set(downloaded.compactMap { $0.split(separator: "/").first.map(String.init) })
        return all.subtracting(files(in: all).filter(Library.shared.isUsed).compactMap(Self.download)).subtracting(busy.compactMap { byName[$0]?.folderName })
    }
    static func size(of faces: [FontFace]) -> String { Dictionary(faces.map { ($0.fileID, Int64($0.size)) }, uniquingKeysWith: { a, _ in a }).values.reduce(0, +).formatted(.byteCount(style: .file)) }
    func size(_ folders: Set<String>) -> String { Self.size(of: files(in: folders)) }

    /// Deletes downloads, as Google has them again at any time. Folders Google doesn't know were put there by hand and go to the Trash.
    /// Asks if there are several, or if one is still in use.
    func remove(_ wanted: Set<String>) {
        let library = Library.shared, folders = wanted.subtracting(busy.compactMap { byName[$0]?.folderName }), faces = files(in: folders)
        let known = Set(families.map(\.folderName)), own = folders.subtracting(known)
        guard !faces.isEmpty else { return }
        let on = Set(faces.filter(library.isOn).map(\.fileID)).count, isUsed = faces.contains(where: library.isUsed)
        if folders.count > 1 || isUsed {
            var text = [String(localized: "This frees \(Self.size(of: faces)). You can download them from Google again at any time.")]
            if !own.isEmpty { text.append(String(localized: "Folders that aren’t from Google go to the Trash.")) }
            if on > 0 { text.append(String(localized: "\(on) active font files will be switched off.")) }
            if isUsed { text.append(String(localized: "They also leave your favorites and collections.")) }
            guard Ask.sure(String(localized: "Remove \(folders.count) downloads?"), text.joined(separator: " "), String(localized: "Remove")) else { return }
        }
        Task {
            // Tests keep out of the user's Trash.
            let root = Self.folder, trash = Place.test?.appendingPathComponent("Trash", isDirectory: true)
            let (gone, problem) = await Task.detached(priority: .userInitiated) { () -> (Set<String>, String?) in
                var gone = Set<String>(), problem: String?
                // Only folders right inside FastFont's own one, never a link to somewhere else.
                for name in folders where !name.isEmpty && !name.hasPrefix(".") {
                    let url = root.appendingPathComponent(name, isDirectory: true)
                    guard let kind = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]), kind.isDirectory == true, kind.isSymbolicLink != true else { continue }
                    do {
                        if known.contains(name) { try FileManager.default.removeItem(at: url) } else if let trash {
                            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true); try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(name))
                        } else { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
                        gone.insert(name)
                    } catch { problem = error.localizedDescription }
                }
                return (gone, problem)
            }.value
            if !gone.isEmpty { await library.removed(faces.filter { Self.download(of: $0).map(gone.contains) ?? false }) }
            library.notice = problem.map { .init(text: String(localized: "Not every download could be removed. \($0)"), isProblem: true) } ?? .init(text: String(localized: "\(gone.count) downloads removed"))
        }
    }

    // MARK: Words

    static let categories: [(String, LocalizedStringResource)] = [("Sans Serif", "Sans Serif"), ("Serif", "Serif"), ("Display", "Display"), ("Handwriting", "Handwriting"), ("Monospace", "Monospace")]
    static func category(_ id: String) -> String { categories.first { $0.0 == id }.map { String(localized: $0.1) } ?? id }
    /// "latin-ext" as "Latin (Extended)", in the user's language.
    static func script(_ id: String) -> String {
        let codes = ["latin": "Latn", "cyrillic": "Cyrl", "greek": "Grek", "arabic": "Arab", "hebrew": "Hebr", "devanagari": "Deva", "thai": "Thai", "japanese": "Jpan", "korean": "Kore", "chinese-simplified": "Hans", "chinese-traditional": "Hant", "bengali": "Beng",
                     "tamil": "Taml", "telugu": "Telu", "khmer": "Khmr", "gujarati": "Gujr", "gurmukhi": "Guru", "kannada": "Knda", "malayalam": "Mlym", "sinhala": "Sinh", "armenian": "Armn", "georgian": "Geor", "ethiopic": "Ethi", "lao": "Laoo", "myanmar": "Mymr", "oriya": "Orya", "tibetan": "Tibt"]
        if id == "vietnamese" { return Locale.current.localizedString(forLanguageCode: "vi") ?? "Vietnamese" }
        if id.hasSuffix("-ext") { return String(localized: "\(script(String(id.dropLast(4)))) (extended)") }
        return codes[id].flatMap { Locale.current.localizedString(forScriptCode: $0) } ?? id.replacingOccurrences(of: "-", with: " ").capitalized
    }
    static let commonScripts = ["latin", "latin-ext", "cyrillic", "greek", "vietnamese", "arabic", "hebrew", "devanagari", "bengali", "tamil", "telugu", "thai", "khmer", "japanese", "korean", "chinese-simplified", "chinese-traditional", "armenian", "georgian", "ethiopic"]

    /// Fonts for other scripts can't show a Latin text. They show their own.
    static func text(_ text: String, for f: GoogleFamily) -> String {
        if f.scripts.contains("latin") || !text.unicodeScalars.contains(where: { $0.isASCII && $0.properties.isAlphabetic }) { return text }
        let own = ["arabic": "نص حكيم له سر قاطع وذو شأن", "hebrew": "דג סקרן שט בים מאוכזב", "devanagari": "सभी मनुष्य जन्म से स्वतंत्र हैं", "bengali": "সমস্ত মানুষ স্বাধীনভাবে জন্মগ্রহণ করে", "tamil": "மனிதப் பிறிவியினர் சகலரும் சுதந்திரமாகவே", "telugu": "మనుష్యులందరు జన్మతః స్వతంత్రులు",
                   "thai": "มนุษย์ทั้งหลายเกิดมามีอิสระ", "khmer": "មនុស្សទាំងអស់កើតមកមានសេរីភាព", "japanese": "すべての人間は自由である", "korean": "모든 인간은 자유로우며", "chinese-simplified": "人人生而自由", "chinese-traditional": "人人生而自由", "armenian": "Բոլոր մարդիկ ծնվում են", "georgian": "ყველა ადამიანი იბადება თავისუფალი",
                   "ethiopic": "የሰው ልጅ ሁሉ ሲወለድ ነፃ", "greek": "Ξεσκεπάζω την ψυχοφθόρα βδελυγμία", "cyrillic": "Съешь ещё этих мягких булок"]
        return f.scripts.lazy.compactMap { own[$0] }.first ?? text
    }
}
