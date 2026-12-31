import AppKit
import FastFontCore
import SwiftUI

/// The whole library: fonts, folders, collections, and what is switched on. Everything slow happens somewhere else and only its result arrives here.
@MainActor @Observable
final class Library {
    static let shared = Library()

    private(set) var document = LibraryDocument()
    private(set) var fonts = FontLibrary.empty
    /// The files that are switched on.
    private(set) var active: Set<String> = []
    private(set) var isLoaded = false
    /// Folders being looked through, and how far.
    private(set) var scanning: [UUID: Double] = [:]
    /// Folders that can't be reached right now, such as an unplugged disk.
    private(set) var away: Set<UUID> = []
    /// Switching many fonts at once: done and all.
    private(set) var switching: (done: Int, all: Int)?
    private(set) var counts = Counts()
    var notice: Notice?

    struct Notice: Equatable, Identifiable {
        let id = UUID(), text: String, isProblem: Bool, canUndo: Bool
        init(text: String, isProblem: Bool = false, canUndo: Bool = false) { self.text = text; self.isProblem = isProblem; self.canUndo = canUndo }
        static func == (a: Notice, b: Notice) -> Bool { a.id == b.id }
    }
    struct Counts: Equatable, Sendable {
        struct One: Equatable, Sendable { var all = 0, on = 0 }
        var places: [LibraryLocation: One] = [:]
    }

    @ObservationIgnored let undo = { let u = UndoManager(); u.groupsByEvent = false; u.levelsOfUndo = 50; return u }()
    @ObservationIgnored private let store = LibraryStore(folder: Place.data)
    @ObservationIgnored private let service = ActivationService(tellsSystem: Place.test == nil)
    @ObservationIgnored private lazy var monitor = SourceMonitor { ids in Task { @MainActor in Library.shared.changed(ids) } }
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var counting: Task<Void, Never>?
    @ObservationIgnored private var waiting: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var generation: [UUID: Int] = [:]
    @ObservationIgnored private var needsFaceSave = false
    @ObservationIgnored private var switchTask: Task<Void, Never>?
    @ObservationIgnored private var switchTurn = 0
    /// Tells the browser that its list may be out of date.
    @ObservationIgnored var onChange: ((Change) -> Void)?
    enum Change { case fonts, document, active }

    // MARK: Opening

    func open() async {
        do {
            let store = store
            let loaded = try await store.load()
            let index = await Task.detached(priority: .userInitiated) { FontLibrary(loaded.faces) }.value
            document = loaded.document; fonts = index
            active = wantedFiles()
            isLoaded = true
            Browser.shared.open()
            onChange?(.fonts); count()
            if loaded.usedBackup { notice = Notice(text: String(localized: "The library file was damaged. FastFont opened the last good copy."), isProblem: true) }
            _ = try? await service.adopt(fonts.faces, in: Prefs.shared.activationFolder)
            await settle(quiet: true)
            // What changed while FastFont was closed. A look that finds nothing new takes about a second.
            if !loaded.needsScan { try? await Task.sleep(for: .seconds(Place.test == nil ? 2 : 0.1)) }
            for source in document.sources { await scan(source.id) }
            watch()
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Library.shared.disksChanged() } }
        } catch {
            isLoaded = true
            Ask.tell(String(localized: "The library can’t be opened"), String(localized: "Nothing was changed. \(error.localizedDescription)"))
        }
    }

    private func watch() { monitor.update(sources: document.sources) }
    /// A disk was plugged in: its folders are read again.
    private func disksChanged() { for id in away { Task { await scan(id) } } }
    private func changed(_ ids: Set<UUID>) {
        for id in ids {
            waiting[id]?.cancel()
            waiting[id] = Task { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { await scan(id) } }
        }
    }

    // MARK: Saving

    private func save() {
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { await write() }
        }
    }
    private func write() async {
        let document = document, faces = needsFaceSave ? fonts.faces : nil
        needsFaceSave = false
        do {
            try await store.save(document)
            if let faces { try await store.save(faces) }
        } catch {
            if faces != nil { needsFaceSave = true }
            notice = Notice(text: String(localized: "The library can’t be saved: \(error.localizedDescription)"), isProblem: true)
        }
    }
    /// Before quitting: what is still waiting is written now.
    func finish() async { saving?.cancel(); await switchTask?.value; await write() }

    // MARK: Changing

    /// Every change of the user goes through here, so each can be undone and none is forgotten to be saved.
    func edit(_ name: String?, _ change: (inout LibraryDocument) -> Void) {
        var new = document
        change(&new)
        guard new != document else { return }
        let old = document
        document = new
        if let name {
            // One step for each change, also for two in a row.
            let isStep = !undo.isUndoing && !undo.isRedoing
            if isStep { undo.beginUndoGrouping() }
            undo.registerUndo(withTarget: self) { lib in MainActor.assumeIsolated { lib.edit(name) { now in Self.restore(old, in: &now) } } }
            undo.setActionName(name)
            if isStep { undo.endUndoGrouping() }
        }
        let isOther = old.claims != new.claims
        // Shown at once. macOS follows in the background, and if it refuses, the switch goes back.
        if isOther { active = wantedFiles(); onChange?(.active) }
        save(); onChange?(.document)
        if old.sources.map(\.id) != new.sources.map(\.id) {
            watch()
            let known = Set(new.sources.map(\.id))
            if old.sources.contains(where: { !known.contains($0.id) }) { publish(fonts.faces.filter { known.contains($0.sourceID) }, isSorted: true) }
            for source in new.sources where fonts.bySource[source.id] == nil && !old.sources.contains(where: { $0.id == source.id }) { Task { await scan(source.id, sure: true) } }
        }
        count()
        if isOther { Task { await settle() } }
    }
    private static func restore(_ old: LibraryDocument, in now: inout LibraryDocument) {
        let looks = Dictionary(now.sources.map { ($0.id, $0.lastScan) }, uniquingKeysWith: { a, _ in a })
        now = old
        for i in now.sources.indices { if let look = looks[now.sources[i].id] { now.sources[i].lastScan = look } }
    }

    // MARK: Looking through folders

    /// `isOwn`: files that FastFont itself has just moved.
    func scan(_ id: UUID, sure: Bool = false, isOwn: Bool = false) async {
        if isPaused, !isOwn { missed.insert(id); return }
        guard let source = document.sources.first(where: { $0.id == id }) else { return }
        let turn = (generation[id] ?? 0) + 1
        generation[id] = turn
        let known = fonts.bySource[id] ?? []
        scanning[id] = 0
        let result = await FontScanner.scan(source, known: known, sure: sure) { part in
            Task { @MainActor in if let now = Library.shared.scanning[id], part - now > 0.02 { Library.shared.scanning[id] = part } }
        }
        guard generation[id] == turn else { return }
        scanning[id] = nil
        guard let at = document.sources.firstIndex(where: { $0.id == id }) else { return }
        if result.isAway { away.insert(id); return }
        if away.remove(id) != nil { watch() }
        document.sources[at].lastScan = Date()
        guard result.changed else { save(); return }

        // Moved or renamed files go on as before.
        if !result.moved.isEmpty {
            let new = { (ids: Set<String>) in Set(ids.map { result.moved[$0] ?? $0 }) }
            document.claims.rename(result.moved)
            document.favorites = new(document.favorites)
            for i in document.collections.indices { document.collections[i].faceIDs = new(document.collections[i].faceIDs) }
            undo.removeAllActions()
        }
        // The file is gone, but the font is still on: it stays in the list, so it can be switched off.
        let claimed = document.claims.effectivelyActiveFaceIDs
        let missing = known.filter { result.removed.contains($0.id) && claimed.contains($0.id) }.map(\.asMissing)
        needsFaceSave = true
        await publishAll(fonts.faces.filter { $0.sourceID != id } + result.faces + missing)

        // Fonts that turn up in a folder or filter that switches on new ones by itself.
        if !known.isEmpty, !result.added.isEmpty, !isOwn { switchOnNew(result.added, in: source) }
        save()
        if document.claims.effectivelyActiveFaceIDs != claimed || !result.moved.isEmpty || !missing.isEmpty { await settle(quiet: true) }
        else if result.faces.contains(where: { result.added.contains($0.id) == false && active.contains($0.fileID) }) { await settle(quiet: true) }
    }
    func scanAll() async {
        guard !document.sources.isEmpty else { return }
        for source in document.sources { await scan(source.id, sure: true) }
        if away.isEmpty { notice = Notice(text: String(localized: "All folders are up to date.")) }
    }

    private func switchOnNew(_ added: Set<String>, in source: FontSource) {
        let new = added.compactMap { fonts.byID[$0] }.filter { $0.health == .valid }
        func on(_ owner: String, _ faces: [FontFace]) { if !faces.isEmpty { document.claims.add(owner: owner, faces: Set(faces.map(\.id))) } }
        if source.autoActivateNewFonts { on(Owner.source(source.id), new) }
        for rule in document.folderRules where rule.sourceID == source.id && rule.autoActivateNewFonts { on(Owner.folder(source.id, rule.relativePath), new.filter { $0.relativePath.hasPrefix(rule.relativePath + "/") }) }
        for c in document.collections where c.autoActivateNewFonts { on(Owner.collection(c.id), new.filter { c.familyNames.contains($0.family) || c.faceIDs.contains($0.id) }) }
        for f in document.smartFilters where f.autoActivateNewMatches { on(Owner.smart(f.id), FontQuery.matching(new, f.criteria, library: fonts, favorites: document.favorites, active: active)) }
    }

    private func publishAll(_ faces: [FontFace]) async {
        fonts = await Task.detached(priority: .userInitiated) { FontLibrary(FontLibrary.sorted(faces)) }.value
        onChange?(.fonts); count()
    }
    private func publish(_ faces: [FontFace], isSorted: Bool) {
        needsFaceSave = true
        Task { fonts = await Task.detached(priority: .userInitiated) { FontLibrary(faces) }.value; onChange?(.fonts); count(); save() }
    }

    // MARK: Switching on and off

    func isOn(_ face: FontFace) -> Bool { active.contains(face.fileID) }
    enum State { case off, some, on }
    func state(_ faces: [FontFace]) -> State {
        let n = faces.lazy.filter { self.active.contains($0.fileID) }.count
        return n == 0 ? .off : n == faces.count ? .on : .some
    }

    func setOn(_ on: Bool, _ faces: [FontFace], asks: Bool = true) {
        let usable = on ? faces.filter { $0.health == .valid } : faces
        guard !usable.isEmpty else {
            if on { notice = Notice(text: String(localized: "This file is damaged, so macOS can’t use it."), isProblem: true) }
            return
        }
        if on {
            guard !asks || usable.count <= Prefs.shared.warnAbove || Ask.many(usable.count) else { return }
            edit(String(localized: "Activate")) { d in for f in usable { d.claims.add(owner: Owner.face(f.id), faces: [f.id]) } }
        } else {
            // A file with several styles is on or off as a whole.
            let files = Set(usable.map(\.fileID)), ids = Set(document.claims.effectivelyActiveFaceIDs.filter { files.contains(Self.file($0)) })
            let groups = Set(ids.flatMap { document.claims.owners(claiming: $0) }).filter { !$0.hasPrefix("face:") }
            if asks, !groups.isEmpty {
                let names = groups.map(ownerName).sorted().map { "“\($0)”" }.formatted(.list(type: .and))
                guard Ask.sure(String(localized: "Deactivate here too?"), String(localized: "These fonts are also on because of \(names). They will be switched off there as well."), String(localized: "Deactivate")) else { return }
            }
            edit(String(localized: "Deactivate")) { $0.claims.deactivateEverywhere(faces: ids) }
        }
    }
    func toggle(_ faces: [FontFace]) { setOn(state(faces) != .on, faces) }

    /// Folders, collections and saved filters are switched as a whole. What another group still wants stays on.
    func isGroupOn(_ place: LibraryLocation) -> Bool { Owner.of(place).map { document.claims.activeFaces(owner: $0) != nil } ?? false }
    func toggleGroup(_ place: LibraryLocation) {
        guard let owner = Owner.of(place) else { return }
        if isGroupOn(place) { edit(String(localized: "Deactivate")) { $0.claims.remove(owner: owner) } } else {
            let faces = FontQuery.fonts(at: place, library: fonts, document: document, active: active).filter { $0.health == .valid }
            guard !faces.isEmpty else { return }
            guard faces.count <= Prefs.shared.warnAbove || Ask.many(faces.count) else { return }
            edit(String(localized: "Activate")) { $0.claims.activate(owner: owner, faces: Set(faces.map(\.id))) }
        }
    }

    static func file(_ id: String) -> String { id.lastIndex(of: "#").map { String(id[..<$0]) } ?? id }
    private func wantedFiles() -> Set<String> { Set(document.claims.effectivelyActiveFaceIDs.map(Self.file)) }

    /// Makes macOS match what is wanted. One after the other, and only the newest wish counts.
    private func settle(quiet: Bool = false) async {
        active = wantedFiles(); onChange?(.active); count()
        switchTurn += 1
        let turn = switchTurn, before = switchTask
        let task = Task {
            await before?.value
            guard turn == switchTurn else { return }
            await apply(quiet: quiet)
        }
        switchTask = task
        await task.value
    }
    /// Until macOS has followed.
    func switched() async { try? await Task.sleep(for: .milliseconds(30)); await switchTask?.value }
    private func apply(quiet: Bool) async {
        let wanted = wantedFiles(), claims = document.claims.effectivelyActiveFaceIDs
        var faces: [String: FontFace] = [:], keep = wanted
        for id in claims { if let f = fonts.byID[id] { faces[f.fileID] = f; keep.remove(f.fileID) } }
        do {
            let result = try await service.apply(Array(faces.values), keep: keep, in: Prefs.shared.activationFolder) { done, all in
                guard all > 12 else { return }
                Task { @MainActor in Library.shared.switching = done < all ? (done, all) : nil }
            }
            switching = nil
            if !result.failures.isEmpty {
                // What macOS doesn't take isn't on. Saying otherwise would be a lie.
                let bad = Set(result.failures.keys).subtracting(result.deactivated), lost = claims.filter { bad.contains(Self.file($0)) }
                document.claims.deactivateEverywhere(faces: lost)
                active = wantedFiles(); save(); onChange?(.active)
                let first = result.failures.values.sorted().first ?? ""
                notice = Notice(text: result.failures.count == 1 ? first : String(localized: "\(result.failures.count) fonts couldn’t be switched. \(first)"), isProblem: true)
            } else if !quiet, !result.activated.isEmpty || !result.deactivated.isEmpty {
                let on = result.activated.count, off = result.deactivated.count
                notice = Notice(text: off == 0 ? String(localized: "\(on) font files activated") : on == 0 ? String(localized: "\(off) font files deactivated") : String(localized: "\(on) font files activated, \(off) deactivated"), canUndo: undo.canUndo)
            }
            // Gone and now off as well: nothing left to show.
            let claimed = document.claims.effectivelyActiveFaceIDs
            if fonts.faces.contains(where: { $0.health == .missing && !claimed.contains($0.id) }) { publish(fonts.faces.filter { $0.health != .missing || claimed.contains($0.id) }, isSorted: true) }
        } catch {
            switching = nil
            active = await service.active(in: Prefs.shared.activationFolder); onChange?(.active)
            notice = Notice(text: String(localized: "Fonts can’t be switched right now: \(error.localizedDescription)"), isProblem: true)
        }
        count()
    }
    /// The folder for active fonts changed: everything moves there.
    func moveActivation(to folder: URL) async {
        let old = Prefs.shared.activationFolder
        guard old != folder else { return }
        await switchTask?.value
        _ = try? await service.apply([], in: old)
        Prefs.shared.activationFolder = folder
        await settle(quiet: true)
    }

    // MARK: Who switched it on

    enum Owner {
        static func face(_ id: String) -> String { "face:" + id }
        static func source(_ id: UUID) -> String { "source:" + id.uuidString }
        static func folder(_ id: UUID, _ path: String) -> String { "folder:\(id.uuidString):\(path)" }
        static func collection(_ id: UUID) -> String { "collection:" + id.uuidString }
        static func smart(_ id: UUID) -> String { "smart:" + id.uuidString }
        static func of(_ place: LibraryLocation) -> String? {
            switch place {
            case .source(let id): source(id)
            case .folder(let id, let path): folder(id, path)
            case .collection(let id): collection(id)
            case .smartFilter(let id): smart(id)
            default: nil
            }
        }
    }
    func ownerName(_ owner: String) -> String {
        let parts = owner.split(separator: ":", maxSplits: 2).map(String.init), id = parts.count > 1 ? UUID(uuidString: parts[1]) : nil
        switch parts.first {
        case "source": return document.sources.first { $0.id == id }?.name ?? String(localized: "Folder")
        case "folder": return parts.count > 2 ? (parts[2] as NSString).lastPathComponent : String(localized: "Folder")
        case "collection": return document.collections.first { $0.id == id }?.name ?? String(localized: "Collection")
        case "smart": return document.smartFilters.first { $0.id == id }?.name ?? String(localized: "Smart Filter")
        default: return String(localized: "You")
        }
    }
    /// Groups that keep this font on.
    func groups(holding faces: [FontFace]) -> [String] {
        let files = Set(faces.map(\.fileID))
        return document.claims.claimsByOwner.filter { !$0.key.hasPrefix("face:") && $0.value.contains { files.contains(Self.file($0)) } }.keys.map(ownerName).sorted()
    }

    // MARK: Folders

    func addFolders(_ urls: [URL]) {
        for url in urls {
            let root = url.standardizedFileURL
            if let same = document.sources.first(where: { $0.rootURL.standardizedFileURL.path == root.path }) { Browser.shared.go(.source(same.id)); continue }
            if let outer = document.sources.first(where: { root.path.hasPrefix($0.rootURL.standardizedFileURL.path + "/") }) {
                notice = Notice(text: String(localized: "“\(root.lastPathComponent)” is already part of “\(outer.name)”."))
                Browser.shared.go(.folder(outer.id, String(root.path.dropFirst(outer.rootURL.standardizedFileURL.path.count + 1)))); continue
            }
            let source = FontSource(name: root.lastPathComponent, rootURL: root, bookmark: try? root.bookmarkData(options: [.withSecurityScope]))
            edit(String(localized: "Add Folder")) { $0.sources.append(source) }
            SidebarParts.shared.hide("folders", false)
            Browser.shared.go(.source(source.id))
        }
    }
    /// A folder that was made just now for added fonts. Whoever calls this reads it as well.
    func newSource(_ root: URL) -> UUID {
        let new = FontSource(name: root.lastPathComponent, rootURL: root.standardizedFileURL, bookmark: try? root.bookmarkData(options: [.withSecurityScope]))
        document.sources.append(new); watch(); save(); onChange?(.document)
        return new.id
    }
    /// What comes over from another app, as one step that can be undone. A folder that was added for it just now belongs to that step.
    func moveIn(_ name: String, from app: String, new: UUID?, _ change: (inout LibraryDocument) -> Void) async throws {
        let source = new.flatMap { id in document.sources.first { $0.id == id } }
        if let source { document.sources.removeAll { $0.id == source.id } }
        do { try await store.keepCopy(app, of: document) } catch { if let source { document.sources.append(source) }; throw error }
        edit(name) { d in if let source { d.sources.append(source) }; change(&d) }
    }
    func removeSource(_ id: UUID) {
        guard let source = document.sources.first(where: { $0.id == id }) else { return }
        let ids = Set((fonts.bySource[id] ?? []).map(\.id)), on = (fonts.bySource[id] ?? []).filter(isOn).count
        guard Ask.sure(String(localized: "Remove “\(source.name)” from FastFont?"), on == 0 ? String(localized: "The folder and its fonts stay where they are.") : String(localized: "The folder and its fonts stay where they are, but \(on) active fonts will be switched off."), String(localized: "Remove")) else { return }
        edit(String(localized: "Remove Folder")) { d in
            d.sources.removeAll { $0.id == id }; d.folderRules.removeAll { $0.sourceID == id }
            for owner in d.claims.claimsByOwner.keys where owner.hasPrefix("source:\(id.uuidString)") || owner.hasPrefix("folder:\(id.uuidString):") { d.claims.remove(owner: owner) }
            d.claims.deactivateEverywhere(faces: ids)
        }
        away.remove(id)
        switch Browser.shared.place { case .source(id), .folder(id, _): Browser.shared.go(.all); default: break }
    }
    func setIncluded(_ id: UUID, _ on: Bool) { edit(String(localized: "Show in All Fonts")) { d in if let i = d.sources.firstIndex(where: { $0.id == id }) { d.sources[i].includeInGlobalSearch = on } } }

    /// Whether a group switches on new fonts by itself.
    func isAutomatic(_ place: LibraryLocation) -> Bool {
        switch place {
        case .source(let id): document.sources.first { $0.id == id }?.autoActivateNewFonts ?? false
        case .folder(let id, let path): document.folderRules.first { $0.sourceID == id && $0.relativePath == path }?.autoActivateNewFonts ?? false
        case .collection(let id): document.collections.first { $0.id == id }?.autoActivateNewFonts ?? false
        case .smartFilter(let id): document.smartFilters.first { $0.id == id }?.autoActivateNewMatches ?? false
        default: false
        }
    }
    func setAutomatic(_ place: LibraryLocation, _ on: Bool) {
        edit(String(localized: "Activate New Fonts Automatically")) { d in
            switch place {
            case .source(let id): if let i = d.sources.firstIndex(where: { $0.id == id }) { d.sources[i].autoActivateNewFonts = on }
            case .folder(let id, let path):
                d.folderRules.removeAll { $0.sourceID == id && $0.relativePath == path }
                if on { d.folderRules.append(FolderActivationRule(sourceID: id, relativePath: path, autoActivateNewFonts: true)) }
            case .collection(let id): if let i = d.collections.firstIndex(where: { $0.id == id }) { d.collections[i].autoActivateNewFonts = on }
            case .smartFilter(let id): if let i = d.smartFilters.firstIndex(where: { $0.id == id }) { d.smartFilters[i].autoActivateNewMatches = on }
            default: break
            }
        }
    }

    // MARK: Collections, filters, favourites

    @discardableResult func newCollection(_ name: String, automatic: Bool = false, with ids: Set<String> = []) -> UUID {
        var free = name, n = 2
        while document.collections.contains(where: { $0.name == free }) { free = "\(name) \(n)"; n += 1 }
        let new = FontCollection(name: free, faceIDs: ids, autoActivateNewFonts: automatic)
        edit(String(localized: "New Collection")) { d in d.collections.append(new); if automatic, !ids.isEmpty { d.claims.add(owner: Owner.collection(new.id), faces: ids) } }
        SidebarParts.shared.hide("collections", false)
        return new.id
    }
    func rename(collection id: UUID, _ name: String) { edit(String(localized: "Rename")) { d in if let i = d.collections.firstIndex(where: { $0.id == id }) { d.collections[i].name = name } } }
    func add(_ faces: [FontFace], to id: UUID) {
        guard let c = document.collections.first(where: { $0.id == id }) else { return }
        let new = Set(faces.filter { !c.faceIDs.contains($0.id) && !c.familyNames.contains($0.family) }.map(\.id))
        guard !new.isEmpty else { notice = Notice(text: String(localized: "Already in “\(c.name)”.")); return }
        // A collection that is on, or switches on new fonts by itself, does so with these as well.
        let owner = Owner.collection(id), switches = (c.autoActivateNewFonts || document.claims.activeFaces(owner: owner) != nil) && (new.count <= Prefs.shared.warnAbove || Ask.many(new.count))
        edit(String(localized: "Add to Collection")) { d in
            if let i = d.collections.firstIndex(where: { $0.id == id }) { d.collections[i].faceIDs.formUnion(new) }
            if switches { d.claims.add(owner: owner, faces: new) }
        }
        notice = Notice(text: String(localized: "\(new.count) styles added to “\(c.name)”"), canUndo: true)
    }
    func remove(_ faces: [FontFace], from id: UUID) {
        guard let c = document.collections.first(where: { $0.id == id }) else { return }
        // Older versions kept whole families by name. They become single styles, or removing one would remove nothing.
        let ids = Set(faces.flatMap { fonts.occurrences(of: $0) }.map(\.id)), families = c.familyNames.intersection(faces.map(\.family)), rest = Set(fonts.faces.filter { families.contains($0.family) }.map(\.id))
        edit(String(localized: "Remove from Collection")) { d in
            guard let i = d.collections.firstIndex(where: { $0.id == id }) else { return }
            d.collections[i].familyNames.subtract(families); d.collections[i].faceIDs.formUnion(rest); d.collections[i].faceIDs.subtract(ids)
            d.claims.subtract(owner: Owner.collection(id), faces: ids)
        }
    }
    func delete(collection id: UUID) {
        edit(String(localized: "Delete Collection")) { d in d.collections.removeAll { $0.id == id }; d.claims.remove(owner: Owner.collection(id)) }
        if Browser.shared.place == .collection(id) { Browser.shared.go(.all) }
    }

    @discardableResult func newFilter(_ name: String, _ criteria: SmartFilterCriteria, automatic: Bool) -> UUID {
        let new = SmartFontFilter(name: name, criteria: criteria, autoActivateNewMatches: automatic)
        edit(String(localized: "New Smart Filter")) { $0.smartFilters.append(new) }
        SidebarParts.shared.hide("filters", false)
        return new.id
    }
    func change(filter id: UUID, name: String? = nil, criteria: SmartFilterCriteria? = nil) {
        edit(String(localized: "Change Smart Filter")) { d in
            guard let i = d.smartFilters.firstIndex(where: { $0.id == id }) else { return }
            if let name { d.smartFilters[i].name = name }
            if let criteria { d.smartFilters[i].criteria = criteria }
        }
    }
    func delete(filter id: UUID) {
        edit(String(localized: "Delete Smart Filter")) { d in d.smartFilters.removeAll { $0.id == id }; d.claims.remove(owner: Owner.smart(id)) }
        if Browser.shared.place == .smartFilter(id) { Browser.shared.go(.all) }
    }

    func isFavorite(_ faces: [FontFace]) -> Bool { !faces.isEmpty && faces.allSatisfy { document.favorites.contains($0.id) } }
    func toggleFavorite(_ faces: [FontFace]) {
        let ids = Set(faces.map(\.id)), on = !isFavorite(faces)
        edit(on ? String(localized: "Add to Favorites") : String(localized: "Remove from Favorites")) { d in if on { d.favorites.formUnion(ids) } else { d.favorites.subtract(ids) } }
    }

    // MARK: Files

    func reveal(_ faces: [FontFace]) {
        let urls = Array(Set(faces.filter { $0.health != .missing }.map(\.url)))
        if urls.isEmpty { notice = Notice(text: String(localized: "The file isn’t there any more."), isProblem: true) } else { NSWorkspace.shared.activateFileViewerSelecting(Array(urls.prefix(50))) }
    }
    func copyPath(_ faces: [FontFace]) {
        var seen = Set<String>()
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(faces.map(\.path).filter { seen.insert($0).inserted }.joined(separator: "\n"), forType: .string)
    }
    /// Copies of the files, for example to send them to somebody.
    func copyFiles(_ faces: [FontFace]) {
        let files = Array(Set(faces.filter { $0.health != .missing }.map(\.url))).sorted { $0.path < $1.path }, folder = Prefs.shared.downloadsFolder
        guard !files.isEmpty else { return }
        Task {
            do {
                let made = try await Task.detached(priority: .userInitiated) {
                    let fm = FileManager.default
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    return try files.map { file in
                        let base = file.deletingPathExtension().lastPathComponent, end = file.pathExtension
                        var to = folder.appendingPathComponent(file.lastPathComponent), n = 2
                        while fm.fileExists(atPath: to.path) { to = folder.appendingPathComponent("\(base) \(n).\(end)"); n += 1 }
                        try fm.copyItem(at: file, to: to)
                        return to
                    }
                }.value
                NSWorkspace.shared.activateFileViewerSelecting(Array(made.prefix(50)))
                notice = Notice(text: String(localized: "\(made.count) files copied"))
            } catch { notice = Notice(text: String(localized: "The files can’t be copied: \(error.localizedDescription)"), isProblem: true) }
        }
    }
    func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = String(localized: "FastFont Library") + ".json"; panel.allowedContentTypes = [.json]; panel.prompt = String(localized: "Export")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let d = document, faces = fonts.faces, active = active
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    let state = LibraryState(sources: d.sources, fonts: faces.map { $0.record(isActive: active.contains($0.fileID), isFavorite: d.favorites.contains($0.id)) }, collections: d.collections, activationClaims: d.claims, smartFilters: d.smartFilters, folderRules: d.folderRules)
                    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
                    try encoder.encode(state).write(to: url, options: .atomic)
                }.value
                notice = Notice(text: String(localized: "Library exported"))
            } catch { notice = Notice(text: String(localized: "The library can’t be exported: \(error.localizedDescription)"), isProblem: true) }
        }
    }

    // MARK: Google Fonts in the library

    func isGoogle(_ source: FontSource) -> Bool { source.rootURL.standardizedFileURL.path == GoogleFonts.folder.standardizedFileURL.path }
    var googleSource: FontSource? { document.sources.first(where: isGoogle) }
    func faces(of family: GoogleFamily) -> [FontFace] { googleSource.map { fonts.fonts(in: $0.id, folder: family.folderName) } ?? [] }

    /// After a download: finds the new files. Where a new version took the place of an old one, it is switched on where the old one was.
    func took(_ families: [GoogleFamily]) async {
        let source: FontSource
        if let known = googleSource { source = known } else {
            source = FontSource(name: "Google Fonts", rootURL: GoogleFonts.folder)
            document.sources.append(source); watch()
        }
        let before = Dictionary(families.map { ($0.id, Set(faces(of: $0).map(\.id))) }, uniquingKeysWith: { a, _ in a })
        let claims = document.claims, favorites = document.favorites, collections = document.collections
        await scan(source.id)
        for f in families {
            let old = before[f.id] ?? [], now = Set(faces(of: f).filter { $0.health == .valid }.map(\.id)), gone = old.subtracting(now), new = now.subtracting(old)
            guard !gone.isEmpty, !new.isEmpty else { continue }
            if gone.contains(where: { claims.effectivelyActiveFaceIDs.contains($0) }) { document.claims.replace(gone, with: new) }
            if !favorites.isDisjoint(with: gone) { document.favorites = document.favorites.subtracting(gone).union(new) }
            for c in collections where !c.faceIDs.isDisjoint(with: gone) { if let i = document.collections.firstIndex(where: { $0.id == c.id }) { document.collections[i].faceIDs = document.collections[i].faceIDs.subtracting(gone).union(new) } }
        }
        save(); onChange?(.document); await settle(quiet: true)
    }

    /// On, a favorite or in a collection.
    func isUsed(_ face: FontFace) -> Bool { isOn(face) || document.favorites.contains(face.id) || document.collections.contains { $0.faceIDs.contains(face.id) } }
    /// Downloads were removed: nothing holds on to them any more.
    func removed(_ faces: [FontFace]) async {
        guard let source = googleSource else { return }
        let ids = Set(faces.map(\.id))
        document.claims.deactivateEverywhere(faces: ids); document.favorites.subtract(ids)
        for i in document.collections.indices { document.collections[i].faceIDs.subtract(ids) }
        // An older step would bring back fonts that aren't there.
        undo.removeAllActions()
        save(); onChange?(.document)
        await scan(source.id, sure: true); await settle(quiet: true)
    }

    // MARK: Cleaning up duplicates

    /// Files are being put away or brought back. Until that is done nobody looks into the folders.
    @ObservationIgnored private var isPaused = false
    @ObservationIgnored private var missed: Set<UUID> = []
    /// What was put away lies here with its log, until it is brought back or deleted for good.
    nonisolated static let putAway = Place.data.appendingPathComponent("Put Away", isDirectory: true)

    private func pause() async {
        await switchTask?.value
        isPaused = true
        for id in scanning.keys { generation[id, default: 0] += 1; missed.insert(id) }
        scanning = [:]
    }
    /// Reads the folders again and goes on.
    private func goOn(_ log: FontMerge.Log, texts: [String: FontTexts] = [:], added: [String: Date] = [:]) async {
        let own = log.sources
        for s in document.sources where own.contains(s.id) { await scan(s.id, sure: true, isOwn: true) }
        if !texts.isEmpty || !added.isEmpty {
            needsFaceSave = true
            let faces = fonts.faces
            await publishAll(await Task.detached(priority: .userInitiated) { faces.map { f in let t = texts[f.id], d = added[f.id]; return t == nil && d == nil ? f : f.with(texts: t, added: d) } }.value)
        }
        isPaused = false
        let rest = missed.subtracting(own); missed = []
        // An older step would bring back files that aren't there.
        undo.removeAllActions()
        save(); onChange?(.document); await settle(quiet: true)
        for id in rest { await scan(id) }
    }

    /// Folders with the same fonts. What can't be reached right now is left out.
    func pairings() async -> [FontMerge.Pairing] {
        let used = document.collections.reduce(into: document.favorites) { $0.formUnion($1.faceIDs) }, away = away
        return await FontMerge.find(in: away.isEmpty ? fonts.faces : fonts.faces.filter { !away.contains($0.sourceID) }, sources: document.sources, active: active, used: used, managed: Set([googleSource?.id].compactMap { $0 }))
    }
    /// Puts the copies away that aren't wanted. Whatever was chosen for them goes on for the one that stays.
    func merge(_ list: [FontMerge.Pairing], progress: @escaping @Sendable (Double) -> Void) async throws -> FontMerge.Result {
        await pause()
        do { try await store.keepCopy("merge", of: document) } catch { isPaused = false; throw error }
        var result = await FontMerge.run(list, store: Self.putAway, progress: progress)
        guard !result.log.isEmpty else { await goOn(result.log); return result }
        document.merge(&result.log)
        let log = result.log
        do { try await Task.detached(priority: .userInitiated) { try FontMerge.save(log, in: Self.putAway) }.value } catch { result.failed.append(error.localizedDescription) }
        await write()
        await goOn(log, texts: result.texts, added: result.added)
        undo.beginUndoGrouping()
        undo.registerUndo(withTarget: self) { lib in MainActor.assumeIsolated { _ = Task { await lib.bringBack(log) } } }
        undo.setActionName(String(localized: "Clean Up Duplicates")); undo.endUndoGrouping()
        return result
    }
    /// The copies were deleted, so the last step can't be taken back any more.
    func forget(_ log: FontMerge.Log) { undo.removeAllActions() }
    /// Puts everything back where it was, also what was chosen for each copy. Returns the names of files that can't go back.
    @discardableResult func bringBack(_ log: FontMerge.Log) async -> [String] {
        guard !isPaused else { return [] }
        await pause()
        let failed = await FontMerge.restore(log, in: Self.putAway)
        if failed.isEmpty { document.unmerge(log) }
        await goOn(log)
        notice = failed.isEmpty ? Notice(text: String(localized: "\(log.fonts) files are back")) : Notice(text: String(localized: "\(failed.count) files couldn’t go back: \(failed.prefix(3).formatted(.list(type: .and)))"), isProblem: true)
        Merge.logsChanged()
        return failed
    }

    // MARK: Numbers for the sidebar

    private func count() {
        counting?.cancel()
        let fonts = fonts, document = document, active = active
        counting = Task {
            // Several changes in a row are counted once.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            let new = await Task.detached(priority: .utility) { Self.count(fonts, document, active) }.value
            if !Task.isCancelled, new != counts { counts = new }
        }
    }
    nonisolated private static func count(_ fonts: FontLibrary, _ document: LibraryDocument, _ active: Set<String>) -> Counts {
        var result = Counts()
        func add(_ place: LibraryLocation, _ faces: [FontFace]) {
            var families = Set<String>(), on = 0
            for f in faces { families.insert(f.familyKey); if active.contains(f.fileID) { on += 1 } }
            result.places[place] = .init(all: families.count, on: on)
        }
        var places: [LibraryLocation] = [.all, .active, .favorites, .recentlyAdded, .duplicates, .issues]
        places += document.collections.map { .collection($0.id) } + document.smartFilters.map { .smartFilter($0.id) } + document.sources.map { .source($0.id) }
        for (id, folders) in fonts.folders { func walk(_ list: [FontFolder]) { for f in list { places.append(.folder(id, f.path)); walk(f.children) } }; walk(folders) }
        for place in places { add(place, FontQuery.fonts(at: place, library: fonts, document: document, active: active)) }
        return result
    }
}

/// The few questions the app asks. Tests answer them by themselves.
@MainActor
enum Ask {
    static var answer: Bool?
    static func sure(_ title: String, _ text: String, _ verb: String) -> Bool {
        if let answer { return answer }
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = text
        alert.addButton(withTitle: verb); alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }
    static func many(_ count: Int) -> Bool {
        sure(String(localized: "Activate \(count) styles?"), String(localized: "Many active fonts can make the font menus of other apps slow. Your files stay untouched."), String(localized: "Activate"))
    }
    static func tell(_ title: String, _ text: String) {
        guard answer == nil else { print("ASK: \(title): \(text)"); return }
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = text; alert.runModal()
    }
}
