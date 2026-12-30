import Foundation

/// How much room a folder takes, and what in it takes the most.
public struct FolderSize: Sendable, Equatable {
    public struct Part: Sendable, Equatable, Identifiable {
        /// The folder's name. Nil for the files that lie right in the measured folder.
        public let name: String?
        public var bytes: Int64 = 0, files = 0
        public var id: String { name ?? "/" }
    }
    public private(set) var bytes: Int64 = 0, files = 0
    /// The folders right inside, the largest first.
    public private(set) var parts: [Part] = []
    public init() {}
    public subscript(name: String) -> Int64 { parts.first { $0.name == name }?.bytes ?? 0 }

    /// Reads every file's size, which takes a moment for a large folder. Links aren't followed. Nil if the folder isn't there or the task was cancelled.
    /// - Parameter without: folders that are counted somewhere else.
    public static func of(_ folder: URL, without: [URL] = []) -> FolderSize? {
        let root = folder.resolvingSymlinksInPath(), keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey]
        guard (try? root.checkResourceIsReachable()) == true, let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), errorHandler: { _, _ in true }) else { return nil }
        let depth = root.standardizedFileURL.pathComponents.count, skipped = Set(without.map { $0.resolvingSymlinksInPath().standardizedFileURL.path })
        var size = FolderSize(), parts: [String: Part] = [:], seen = 0
        for case let url as URL in all {
            seen += 1
            if seen % 256 == 0, Task.isCancelled { return nil }
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            if values.isDirectory == true {
                if !skipped.isEmpty, skipped.contains(url.standardizedFileURL.path) { all.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true else { continue }
            // A file that only lies in the cloud takes nothing here, whatever its size says.
            let bytes = values.totalFileAllocatedSize == 0 ? 0 : Int64(values.fileSize ?? 0)
            let path = url.standardizedFileURL.pathComponents, name = path.count > depth + 1 ? path[depth] : nil
            size.bytes += bytes; size.files += 1
            parts[name ?? "/", default: Part(name: name)].bytes += bytes; parts[name ?? "/"]!.files += 1
        }
        size.parts = parts.values.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id < $1.id }
        return size
    }

    /// The folders that aren't inside another one of them, so that nothing is counted twice.
    public static func outermost(_ folders: [URL]) -> [URL] {
        var kept: [(url: URL, path: String)] = []
        for f in folders.map({ (url: $0, path: $0.resolvingSymlinksInPath().standardizedFileURL.path) }).sorted(by: { $0.path.count < $1.path.count })
        where !kept.contains(where: { f.path == $0.path || f.path.hasPrefix($0.path == "/" ? "/" : $0.path + "/") }) { kept.append(f) }
        return kept.map(\.url)
    }
}

extension FontLibrary {
    /// Room taken by files that only have styles another file has as well. One file of each style isn't counted.
    public func sizeOfCopies() -> Int64 {
        var kept: Set<String> = [], extra: [String: Int64] = [:]
        for f in families { for s in f.styles { for (i, c) in s.copies.enumerated() { if i == 0 || c.health != .valid { kept.insert(c.path) } else { extra[c.path] = Int64(c.size) } } } }
        return extra.reduce(0) { kept.contains($1.key) ? $0 : $0 + $1.value }
    }
}
