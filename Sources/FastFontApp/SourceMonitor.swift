import CoreServices
import FastFontCore
import Foundation

private let fastFontFSEventsCallback: FSEventStreamCallback = { _, clientInfo, _, eventPaths, _, _ in
    guard let clientInfo else { return }
    let monitor = Unmanaged<SourceMonitor>.fromOpaque(clientInfo).takeUnretainedValue()
    let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
    monitor.receive(paths: paths)
}

/// Recursive, event-driven monitoring for local and synced font folders.
/// FSEvents coalesces bursts; Library adds a second debounce before rescanning.
final class SourceMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "fastfont.folders", qos: .utility)
    private let onChange: @Sendable (Set<UUID>) -> Void
    private var watchedPaths: [UUID: String] = [:]
    private var stream: FSEventStreamRef?

    init(onChange: @escaping @Sendable (Set<UUID>) -> Void) {
        self.onChange = onChange
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    func update(sources: [FontSource]) {
        queue.async { [weak self] in
        let available = Dictionary(uniqueKeysWithValues: sources.compactMap { source -> (UUID, String)? in
            let path = source.rootURL.standardizedFileURL.path
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
            // The system reports real paths, also for a folder behind a link.
            return (source.id, realpath(path, nil).map { p in defer { free(p) }; return String(cString: p) } ?? path)
        })
        self?.replaceStream(with: available)
        }
    }

    fileprivate func receive(paths: [String]) {
        let changed = Set(watchedPaths.compactMap { id, root in
            paths.contains(where: { $0 == root || $0.hasPrefix(root + "/") }) ? id : nil
        })
        if !changed.isEmpty { onChange(changed) }
    }

    private func replaceStream(with paths: [UUID: String]) {
        guard paths != watchedPaths else { return }
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        watchedPaths = paths
        guard !paths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagWatchRoot
        )
        guard let newStream = FSEventStreamCreate(
            kCFAllocatorDefault,
            fastFontFSEventsCallback,
            &context,
            Array(paths.values) as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            1.0,
            flags
        ) else { return }
        FSEventStreamSetDispatchQueue(newStream, queue)
        guard FSEventStreamStart(newStream) else {
            FSEventStreamInvalidate(newStream)
            FSEventStreamRelease(newStream)
            return
        }
        stream = newStream
    }
}
