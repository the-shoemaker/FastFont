import AppKit
import FastFontCore

/// Google families that were only opened to try them out. Their files lie in the cache and not in the library, and go away again by themselves.
/// Whoever switches one on, likes it, puts it into a collection or downloads it keeps it: then the files move over, without a second download.
@MainActor @Observable
final class Trials {
    static let shared = Trials()
    static let folder = Place.cache.appendingPathComponent("Trials", isDirectory: true)
    /// How long a family stays after it was last needed.
    static var rest: TimeInterval = 30 * 60, look: TimeInterval = 60

    private(set) var faces: [String: [FontFace]] = [:]
    private(set) var loading: Set<String> = []
    private(set) var problems: [String: String] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var needed: [String: Date] = [:]
    @ObservationIgnored private var sweeper: Task<Void, Never>?

    /// Fetches a family that isn't downloaded, so that its window can show all of it.
    func open(_ f: GoogleFamily) async {
        let google = GoogleFonts.shared
        guard !google.has(f), !google.busy.contains(f.id) else { return }
        needed[f.id] = Date()
        if faces[f.id] != nil { return }
        if let running = tasks[f.id] { await running.value; return }
        loading.insert(f.id); problems[f.id] = nil
        let task = Task {
            do {
                // With all axes, whatever the settings say about downloads: they are what is worth trying.
                _ = try await google.service.download(f, variable: true, into: Self.folder)
                let source = FontSource(name: f.name, rootURL: Self.folder.appendingPathComponent(f.folderName, isDirectory: true))
                let found = await FontScanner.scan(source, sure: true).faces.filter { $0.health == .valid }
                if found.isEmpty { problems[f.id] = String(localized: "Damaged file") } else { faces[f.id] = found.sorted(by: FontFace.inOrder); sweep() }
            } catch { problems[f.id] = error.localizedDescription }
            loading.remove(f.id); tasks[f.id] = nil
        }
        tasks[f.id] = task
        await task.value
    }

    func family(of face: FontFace) -> GoogleFamily? {
        faces.first { $0.value.contains { $0.sourceID == face.sourceID } }.flatMap { GoogleFonts.shared.byName[$0.key] }
    }
    func has(_ face: FontFace) -> Bool { !faces.isEmpty && faces.values.contains { $0.contains { $0.sourceID == face.sourceID } } }

    /// Runs `use` with fonts of the library. What was only there to try is kept first.
    func kept(_ faces: [FontFace], _ use: @escaping ([FontFace]) -> Void) {
        guard let first = faces.first, let f = family(of: first) else { use(faces); return }
        let keys = Set(faces.map(\.styleKey))
        GoogleFonts.shared.with([f]) { all in
            let same = all.filter { keys.contains($0.styleKey) }
            use(same.isEmpty ? all : same)
        }
    }

    // MARK: Moving over

    /// Hands the files over to the library's folder. False if they have to be downloaded after all.
    func hand(over f: GoogleFamily, to root: URL, variable: Bool) async -> Bool {
        await tasks[f.id]?.value
        // Someone who wants a file for each style doesn't get the variable one.
        guard faces[f.id] != nil, variable || !f.isVariable else { return false }
        let from = Self.folder.appendingPathComponent(f.folderName, isDirectory: true), to = root.appendingPathComponent(f.folderName, isDirectory: true)
        return await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            guard !fm.fileExists(atPath: to.path) else { return false }
            do { try fm.createDirectory(at: root, withIntermediateDirectories: true); try fm.moveItem(at: from, to: to); return true } catch { return false }
        }.value
    }
    /// The library has them now.
    func forget(_ families: [GoogleFamily]) {
        for f in families {
            guard let old = faces[f.id], let source = old.first?.sourceID else { continue }
            let new = Library.shared.faces(of: f), browser = Browser.shared
            if browser.compared.contains(where: { $0.sourceID == source }) {
                browser.compared = browser.compared.compactMap { c in c.sourceID != source ? c : new.first { $0.styleKey == c.styleKey } ?? new.first }
            }
            remove(f.id)
        }
    }

    // MARK: Going away again

    private func isNeeded(_ id: String) -> Bool {
        guard let source = faces[id]?.first?.sourceID else { return true }
        return DetailsWindow.isOpen("google:" + (GoogleFonts.shared.byName[id]?.name ?? id)) || QuickLook.state.fixed?.sourceID == source || Browser.shared.compared.contains { $0.sourceID == source } || GoogleFonts.shared.busy.contains(id)
    }
    private func sweep() {
        guard sweeper == nil else { return }
        sweeper = Task {
            while !faces.isEmpty {
                try? await Task.sleep(for: .seconds(Self.look))
                if Task.isCancelled { return }
                for id in faces.keys { if isNeeded(id) { needed[id] = Date() } else if Date().timeIntervalSince(needed[id] ?? .distantPast) > Self.rest { remove(id) } }
            }
            sweeper = nil
        }
    }
    #if DEV
    func lookNow() { sweeper?.cancel(); sweeper = nil; sweep() }
    #endif
    private func remove(_ id: String) {
        faces[id] = nil; needed[id] = nil
        guard let name = GoogleFonts.shared.byName[id]?.folderName, !name.isEmpty, !name.hasPrefix("."), !name.contains("/") else { return }
        let url = Self.folder.appendingPathComponent(name, isDirectory: true)
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: url) }
    }
    /// At the start and at the end nothing of it is needed. It is only a cache.
    nonisolated static func clear() { try? FileManager.default.removeItem(at: Place.cache.appendingPathComponent("Trials", isDirectory: true)) }
}
