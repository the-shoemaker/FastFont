import CoreText
import CryptoKit
import Foundation

public enum ActivationError: LocalizedError, Equatable {
    case missingSource(String), unsupported(String), registrationFailed(String, String), ownershipMismatch(String)
    public var errorDescription: String? {
        switch self {
        case .missingSource(let name): String(localized: "“\(name)” can’t be found any more.")
        case .unsupported(let name): String(localized: "macOS can’t use the format of “\(name)”.")
        case .registrationFailed(let name, let why): String(localized: "macOS refused “\(name)”: \(why)")
        case .ownershipMismatch(let name): String(localized: "“\(name)” in the activation folder isn’t from FastFont, so it was left alone.")
        }
    }
}

public struct ActivationOutcome: Sendable {
    public var activated: Set<String> = [], deactivated: Set<String> = []
    public var failures: [String: String] = [:]
}

/// Switches fonts on and off: copies a file into FastFont's own folder and registers it with macOS, which keeps it on without FastFont running.
/// The user's files are only ever read.
public actor ActivationService {
    private struct Manifest: Codable { var entries: [String: Entry] = [:] }
    private struct Entry: Codable, Equatable { let filename: String, sourceSize: Int, sourceModifiedAt: TimeInterval? }
    /// False only for tests of the app, which mustn't switch on hundreds of fonts on this Mac.
    private let tellsSystem: Bool
    public init(tellsSystem: Bool = true) { self.tellsSystem = tellsSystem }

    public nonisolated static func managedURL(fileID: String, name: String, in folder: URL) -> URL {
        folder.appendingPathComponent(SHA256.hash(data: Data(fileID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() + "-" + name)
    }
    private nonisolated static func managedURL(_ face: FontFace, in folder: URL) -> URL { managedURL(fileID: face.fileID, name: (face.path as NSString).lastPathComponent, in: folder) }

    /// The files that really are switched on right now.
    public func active(in folder: URL) -> Set<String> {
        guard let manifest = try? load(folder) else { return [] }
        return Set(manifest.entries.compactMap { id, entry in
            let url = folder.appendingPathComponent(entry.filename)
            return FileManager.default.fileExists(atPath: url.path) && (!tellsSystem || CTFontManagerGetScopeForURL(url as CFURL) != .none) ? id : nil
        })
    }

    /// Copies in the folder that nobody has written down, left behind when an older version was interrupted. The next `apply` can remove them again.
    /// Only a file with the very name FastFont gives this font, byte for byte the same as the original, counts as FastFont's.
    @discardableResult public func adopt(_ known: [FontFace], in folder: URL) throws -> Set<String> {
        var manifest = try load(folder), found: Set<String> = []
        let owned = Set(manifest.entries.values.map(\.filename))
        let loose = Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.firstIndex(of: "-") == $0.index($0.startIndex, offsetBy: 16, limitedBy: $0.endIndex) && !owned.contains($0) })
        guard !loose.isEmpty else { return [] }
        let names = Set(loose.map { $0.dropFirst(17) })
        for face in known where manifest.entries[face.fileID] == nil && !found.contains(face.fileID) && names.contains(Substring((face.path as NSString).lastPathComponent)) {
            let target = Self.managedURL(face, in: folder)
            guard loose.contains(target.lastPathComponent), (try? own(face, target, manifest)) != nil else { continue }
            manifest.entries[face.fileID] = Entry(filename: target.lastPathComponent, sourceSize: Int(face.size), sourceModifiedAt: face.modified); found.insert(face.fileID)
        }
        if !found.isEmpty { try save(manifest, folder) }
        return found
    }

    /// Makes exactly `wanted` active. One file that fails doesn't hold up the others.
    /// `keep`: files that stay on although they aren't in the list, because their folder can't be reached.
    public func apply(_ wanted: [FontFace], keep: Set<String> = [], in folder: URL, progress: (@Sendable (Int, Int) -> Void)? = nil) throws -> ActivationOutcome {
        var outcome = ActivationOutcome(), manifest = try load(folder)
        var files: [String: FontFace] = [:]
        for face in wanted where files[face.fileID] == nil { files[face.fileID] = face }
        let now = active(in: folder)
        // Also those whose file was replaced by a newer one.
        let on = files.values.filter { f in !now.contains(f.fileID) || (f.size > 0 && f.health == .valid && manifest.entries[f.fileID].map { $0.sourceSize != f.size || abs(($0.sourceModifiedAt ?? f.modified) - f.modified) > 1 } == true) }.sorted { $0.path < $1.path }
        let off = Set(manifest.entries.keys).subtracting(files.keys).subtracting(keep)
        let all = on.count + off.count
        guard all > 0 else { return outcome }
        var done = 0
        func step() { done += 1; progress?(done, all) }

        for id in off {
            do { try remove(id, &manifest, folder); outcome.deactivated.insert(id) } catch { outcome.failures[id] = error.localizedDescription }
            step()
        }
        // First who owns what, then the copies: after a crash it is still known which files are FastFont's.
        var ready: [(FontFace, URL)] = []
        for face in on {
            do { ready.append((face, try prepare(face, &manifest, folder))) } catch { outcome.failures[face.fileID] = error.localizedDescription; step() }
        }
        if FileManager.default.fileExists(atPath: folder.path) { try save(manifest, folder) }
        for (face, url) in ready {
            var problem: Unmanaged<CFError>?
            let works = !tellsSystem || CTFontManagerRegisterFontsForURL(url as CFURL, .persistent, &problem)
            let why = problem?.takeRetainedValue().localizedDescription
            if works || CTFontManagerGetScopeForURL(url as CFURL) != .none { outcome.activated.insert(face.fileID) }
            else { outcome.failures[face.fileID] = ActivationError.registrationFailed((face.path as NSString).lastPathComponent, why ?? "").localizedDescription }
            step()
        }
        return outcome
    }

    /// Only the copy, without telling macOS. For the checks.
    @discardableResult public func prepareCopy(_ face: FontFace, in folder: URL) throws -> URL {
        var manifest = try load(folder)
        let url = try prepare(face, &manifest, folder)
        try save(manifest, folder)
        return url
    }

    private func prepare(_ face: FontFace, _ manifest: inout Manifest, _ folder: URL) throws -> URL {
        let fm = FileManager.default, source = face.url, name = source.lastPathComponent, target = Self.managedURL(face, in: folder)
        guard fm.fileExists(atPath: source.path) else {
            // Its own copy is still there: good enough to stay on.
            if manifest.entries[face.fileID]?.filename == target.lastPathComponent, fm.fileExists(atPath: target.path) { return target }
            throw ActivationError.missingSource(name)
        }
        guard FontScanner.supportedExtensions.contains(source.pathExtension.lowercased()) else { throw ActivationError.unsupported(name) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        guard target.resolvingSymlinksInPath() != source.resolvingSymlinksInPath() else { throw ActivationError.ownershipMismatch(target.lastPathComponent) }
        let values = try source.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let entry = Entry(filename: target.lastPathComponent, sourceSize: values.fileSize ?? 0, sourceModifiedAt: values.contentModificationDate?.timeIntervalSinceReferenceDate)
        let exists = (try? target.resourceValues(forKeys: [.isSymbolicLinkKey])) != nil
        if exists { try own(face, target, manifest) }
        if !exists || manifest.entries[face.fileID] != entry {
            let staging = folder.appendingPathComponent(".\(UUID().uuidString).staging")
            defer { try? fm.removeItem(at: staging) }
            try fm.copyItem(at: source, to: staging)
            if exists {
                CTFontManagerUnregisterFontsForURL(target as CFURL, .persistent, nil)
                _ = try fm.replaceItemAt(target, withItemAt: staging)
            } else { try fm.moveItem(at: staging, to: target) }
        }
        manifest.entries[face.fileID] = entry
        return target
    }

    /// A file is only touched if it is FastFont's: written down, or byte for byte the copy a crash left behind.
    private func own(_ face: FontFace, _ target: URL, _ manifest: Manifest) throws {
        let values = try target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw ActivationError.ownershipMismatch(target.lastPathComponent) }
        if manifest.entries[face.fileID]?.filename == target.lastPathComponent { return }
        guard manifest.entries[face.fileID] == nil, !manifest.entries.values.contains(where: { $0.filename == target.lastPathComponent }), FileManager.default.contentsEqual(atPath: face.path, andPath: target.path) else {
            throw ActivationError.ownershipMismatch(target.lastPathComponent)
        }
    }

    private func remove(_ id: String, _ manifest: inout Manifest, _ folder: URL) throws {
        guard let entry = manifest.entries[id] else { return }
        // A name from the file must never lead out of the folder.
        guard !entry.filename.contains("/"), !entry.filename.hasPrefix(".") else { throw ActivationError.ownershipMismatch(entry.filename) }
        let url = folder.appendingPathComponent(entry.filename)
        if FileManager.default.fileExists(atPath: url.path) {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw ActivationError.ownershipMismatch(entry.filename) }
            var problem: Unmanaged<CFError>?
            let works = !tellsSystem || CTFontManagerUnregisterFontsForURL(url as CFURL, .persistent, &problem)
            let why = problem?.takeRetainedValue().localizedDescription
            guard works || CTFontManagerGetScopeForURL(url as CFURL) == .none else { throw ActivationError.registrationFailed(entry.filename, why ?? "") }
            try FileManager.default.removeItem(at: url)
        }
        manifest.entries[id] = nil
    }

    private nonisolated func file(_ folder: URL) -> URL { folder.appendingPathComponent(".fastfont-manifest.json") }
    private func load(_ folder: URL) throws -> Manifest {
        guard FileManager.default.fileExists(atPath: file(folder).path) else { return Manifest() }
        return try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: file(folder)))
    }
    private func save(_ manifest: Manifest, _ folder: URL) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: file(folder), options: .atomic)
    }
}
