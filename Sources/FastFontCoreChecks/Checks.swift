@testable import FastFontCore
import CoreText
import Foundation

nonisolated(unsafe) var passed = 0
func check(_ ok: @autoclosure () throws -> Bool, _ what: String) {
    guard (try? ok()) == true else { FileHandle.standardError.write(Data("FAILED: \(what)\n".utf8)); exit(1) }
    passed += 1
}
func ms(_ d: Duration) -> String { String(format: "%.0f ms", Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15) }

let fm = FileManager.default, env = ProcessInfo.processInfo.environment
let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("FastFontChecks-\(UUID())")
func finish(_ code: Int32 = 0) -> Never { try? fm.removeItem(at: root); exit(code) }

let system = URL(fileURLWithPath: "/System/Library/Fonts")
func fixture(_ name: String, _ files: [String]) throws -> FontSource {
    let folder = root.appendingPathComponent(name)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    for f in files { try fm.copyItem(at: system.appendingPathComponent(f), to: folder.appendingPathComponent((f as NSString).lastPathComponent)) }
    return FontSource(name: name, rootURL: folder)
}

func checkClaims() throws {
    var c = ActivationClaimSet()
    c.activate(owner: "folder:a", faces: ["A", "B"]); c.activate(owner: "collection:b", faces: ["B", "C"]); c.pause(owner: "folder:a")
    check(c.effectivelyActiveFaceIDs == ["B", "C"], "a font two groups want stays on when one lets go")
    check(c.restore(owner: "folder:a", validFaces: ["B", "D"]) == ["B"], "restoring skips fonts that are gone")
    c.deactivateEverywhere(faces: ["B"])
    check(c.effectivelyActiveFaceIDs == ["C"] && c.activeFaces(owner: "folder:a") == nil, "off everywhere, and no empty group left behind")
    check(try JSONDecoder().decode(ActivationClaimSet.self, from: JSONEncoder().encode(c)) == c, "claims survive saving")
    c.add(owner: "collection:c", faces: ["C", "D"]); c.subtract(owner: "collection:c", faces: ["C", "D"])
    check(c.activeFaces(owner: "collection:c") == nil, "an empty group isn't active")
    c.add(owner: "face:X", faces: ["X"]); c.add(owner: "collection:b", faces: ["X"]); c.rename(["X": "Y"])
    check(c.activeFaces(owner: "face:Y") == ["Y"] && c.activeFaces(owner: "collection:b") == ["C", "Y"], "a renamed font keeps who switched it on")
    c.replace(["Y"], with: ["Z1", "Z2"])
    check(c.activeFaces(owner: "face:Z1") == ["Z1"] && c.activeFaces(owner: "face:Z2") == ["Z2"] && c.activeFaces(owner: "collection:b") == ["C", "Z1", "Z2"], "updated files take over")
}

func checkScanner() async throws {
    var source = try fixture("Scan", ["Supplemental/Arial.ttf", "Helvetica.ttc", "Supplemental/Arial Bold.ttf"])
    let folder = source.rootURL
    try fm.createDirectory(at: folder.appendingPathComponent("Deep/Er"), withIntermediateDirectories: true)
    try fm.copyItem(at: system.appendingPathComponent("Supplemental/Georgia.ttf"), to: folder.appendingPathComponent("Deep/Er/Georgia.ttf"))
    try Data("not a font".utf8).write(to: folder.appendingPathComponent("SuisseNeue-RegularItalic-WebTrial.otf"))
    let first = await FontScanner.scan(source)
    check(first.faces.filter { $0.health == .valid }.count >= 5 && first.changed && !first.isAway, "reads TTF and TTC")
    let broken = first.faces.first { $0.health == .broken }
    check(broken?.family == "Suisse Neue" && broken?.style == "Regular Italic", "a broken file gets a readable name: \(broken?.family ?? "?") \(broken?.style ?? "?")")
    check(first.faces.filter { $0.health == .valid }.allSatisfy { $0.tables.contains("cmap") && $0.scripts.contains("Latin") }, "tables and scripts are read")
    check(first.faces.allSatisfy { $0.id == "\(source.id.uuidString):\($0.relativePath)#\($0.faceIndex)" }, "ids are the ones older versions used")
    let again = await FontScanner.scan(source, known: first.faces)
    check(!again.changed && again.added.isEmpty && again.faces.count == first.faces.count && Set(again.faces.map(ObjectIdentifier.init)) == Set(first.faces.map(ObjectIdentifier.init)), "nothing changed, nothing read again")
    // Moved, renamed, deleted, new
    try fm.moveItem(at: folder.appendingPathComponent("Arial.ttf"), to: folder.appendingPathComponent("Deep/My Arial.ttf"))
    try fm.removeItem(at: folder.appendingPathComponent("Arial Bold.ttf"))
    try fm.copyItem(at: system.appendingPathComponent("Supplemental/Courier New.ttf"), to: folder.appendingPathComponent("Courier New.ttf"))
    let id = source.id.uuidString, later = await FontScanner.scan(source, known: again.faces)
    check(later.moved == ["\(id):Arial.ttf#0": "\(id):Deep/My Arial.ttf#0"], "a moved font is recognised: \(later.moved)")
    check(later.removed == ["\(id):Arial Bold.ttf#0"] && later.added == ["\(id):Courier New.ttf#0"], "new and deleted fonts")
    // The disk is unplugged
    let hidden = root.appendingPathComponent("Unplugged")
    try fm.moveItem(at: folder, to: hidden)
    let away = await FontScanner.scan(source, known: later.faces)
    check(away.isAway && away.faces.count == later.faces.count && away.removed.isEmpty, "an unplugged disk loses nothing")
    source.rootURL = hidden
    let library = FontLibrary(FontLibrary.sorted(later.faces))
    check(library.fonts(in: source.id, folder: "Deep").count == 2 && library.fonts(in: source.id, folder: "Deep/Er").count == 1, "folders hold what lies deeper")
    check(library.folders[source.id]?.map(\.name) == ["Deep"] && library.folders[source.id]?.first?.children.map(\.path) == ["Deep/Er"], "folder tree")
}

func checkStore() async throws {
    let source = try fixture("Store", ["Supplemental/Arial.ttf", "Supplemental/Georgia.ttf", "Supplemental/Skia.ttf"]), folder = root.appendingPathComponent("Data")
    let faces = FontLibrary.sorted(await FontScanner.scan(source).faces)
    // As an older version saved it
    let old = LibraryState(sources: [source], fonts: faces.enumerated().map { i, f in f.record(isActive: i == 0, isFavorite: i == 1) }, collections: [FontCollection(name: "C", faceIDs: [faces[0].id])], activationClaims: nil,
                           smartFilters: [SmartFontFilter(name: "S", criteria: SmartFilterCriteria(searchText: "geo"))], folderRules: [FolderActivationRule(sourceID: source.id, relativePath: "a", autoActivateNewFonts: true)])
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    let oldData = try encoder.encode(old), oldURL = folder.appendingPathComponent("library.json")
    try oldData.write(to: oldURL)
    let moved = try await LibraryStore(folder: folder).load()
    check(moved.cameFromOldLibrary && moved.faces.map(\.id) == faces.map(\.id) && moved.faces.map(\.path) == faces.map(\.path), "an old library is taken over")
    check(moved.document.favorites == [faces[1].id] && moved.document.claims.effectivelyActiveFaceIDs == [faces[0].id] && moved.document.collections == old.collections && moved.document.smartFilters == old.smartFilters! && moved.document.folderRules == old.folderRules!, "with everything in it")
    check(try Data(contentsOf: oldURL) == oldData, "and the old file stays as it was")
    // Round trip
    let store = LibraryStore(folder: folder)
    try await store.save(faces)
    let loaded = try await store.load()
    check(!loaded.cameFromOldLibrary && loaded.faces.count == faces.count, "loads its own format")
    for (a, b) in zip(faces, loaded.faces) {
        check(a.id == b.id && a.path == b.path && a.family == b.family && a.style == b.style && a.fullName == b.fullName && a.postScriptName == b.postScriptName && a.format == b.format && a.isVariable == b.isVariable && a.glyphCount == b.glyphCount
              && a.health == b.health && a.tables == b.tables && a.scripts == b.scripts && a.axes == b.axes && a.added == b.added && a.size == b.size && a.modified == b.modified && a.search == b.search && a.weight == b.weight && a.traits == b.traits
              && a.familyKey == b.familyKey && a.styleKey == b.styleKey && a.details == b.details, "\(a.family) is the same after saving")
    }
    // Damage
    var document = loaded.document; document.favorites = Set(faces.map(\.id))
    try await store.save(document); try await LibraryStore(folder: folder).save(document)
    try Data("{oops".utf8).write(to: folder.appendingPathComponent("library-3.json"))
    let saved = try await LibraryStore(folder: folder).load()
    check(saved.usedBackup && saved.document.collections == document.collections, "a damaged file falls back to the copy before it")
    try Data([1, 2, 3]).write(to: folder.appendingPathComponent("faces-3.bin"))
    let without = try await LibraryStore(folder: folder).load()
    check(without.needsScan && without.faces.isEmpty, "a damaged font list asks for a new scan")
    var cut = FaceFile.write(faces); cut.removeLast(40)
    check((try? FaceFile(cut).faces()) == nil, "a cut off file is refused")
}

func checkSearch() async throws {
    let source = try fixture("Search", ["Helvetica.ttc", "Supplemental/Arial.ttf", "Supplemental/Arial Bold.ttf", "Supplemental/Arial Italic.ttf", "Supplemental/Georgia.ttf", "Supplemental/Skia.ttf", "Supplemental/Times New Roman.ttf"])
    try fm.createDirectory(at: source.rootURL.appendingPathComponent("Copy"), withIntermediateDirectories: true)
    try fm.copyItem(at: system.appendingPathComponent("Supplemental/Arial.ttf"), to: source.rootURL.appendingPathComponent("Copy/Arial.ttf"))
    let library = FontLibrary(FontLibrary.sorted(await FontScanner.scan(source).faces))
    var document = LibraryDocument(); document.sources = [source]
    func run(_ text: String = "", at place: LibraryLocation = .all, active: Set<String> = [], byFamily: Bool = true, sort: FontQuery.Sort = .name, _ change: (inout SmartFilterCriteria) -> Void = { _ in }) -> [String] {
        var c = SmartFilterCriteria(searchText: text); change(&c)
        return FontQuery(library: library, document: document, active: active, location: place, criteria: c, byFamily: byFamily, sort: sort).run().map { byFamily ? $0.family.name : $0.faces[0].style }
    }
    check(run() == ["Arial", "Georgia", "Helvetica", "Skia", "Times New Roman"], "families by name: \(run())")
    check(run("arial bold") == ["Arial"] && run("ÁRIAL") == ["Arial"] && run("roman times") == ["Times New Roman"], "words in any order, without accents")
    check(run("helvtica") == ["Helvetica"] && run("hlvtca") == ["Helvetica"] && run("goergia") == ["Georgia"], "small mistakes")
    check(run("qqqq").isEmpty, "nothing for nonsense")
    check(run(at: .duplicates) == ["Arial"], "the same style twice")
    check(run(byFamily: false) { $0.styleTraits = ["Italic"] }.contains("Italic"), "by trait")
    check(run { $0.variableOnly = true } == ["Skia"], "variable fonts")
    check(run { $0.minimumStyles = 3; $0.maximumStyles = 3 } == ["Arial"], "copies don't count as styles")
    check(run { $0.formats = ["TTC"] } == ["Helvetica"], "by format")
    check(run(at: .folder(source.id, "Copy")) == ["Arial"], "a folder")
    let copy = library.faces.first { $0.folder == "Copy" }!
    check(library.occurrences(of: copy).count == 2, "both places of a copy")
    let arial = FontQuery(library: library, document: document, active: [copy.fileID], location: .all, criteria: SmartFilterCriteria(searchText: "arial")).run()[0]
    check(arial.faces.contains(copy) && arial.faces.count == 3, "the copy that is on stands for the style")
    check(arial.faces.map(\.style) == ["Regular", "Italic", "Bold"], "light to heavy: \(arial.faces.map(\.style))")
    check(run(active: [copy.fileID]) { $0.activation = .active } == ["Arial"] && run(at: .inactive, active: [copy.fileID]).count == 5, "active and inactive")
    let filter = SmartFontFilter(name: "x", criteria: SmartFilterCriteria(searchText: "geo")); document.smartFilters = [filter]
    check(run(at: .smartFilter(filter.id)) == ["Georgia"] && run("arial", at: .smartFilter(filter.id)).isEmpty, "searching inside a saved filter")
    document.favorites = [copy.id]
    check(run(at: .favorites) == ["Arial"] && run { $0.favoritesOnly = true } == ["Arial"], "favourites")
    document.collections = [FontCollection(name: "old", familyNames: ["Georgia"], faceIDs: [copy.id])]
    check(run(at: .collection(document.collections[0].id)) == ["Arial", "Georgia"], "collections of older versions with whole families")
    document.sources[0].includeInGlobalSearch = false
    check(run().isEmpty && !run(at: .source(source.id)).isEmpty, "a folder left out of All Fonts")
    check(run(at: .source(source.id), sort: .styles).prefix(3) == ["Skia", "Helvetica", "Arial"], "sorted by styles")
}

func checkActivation() async throws {
    let source = try fixture("Activate", ["Supplemental/Arial.ttf", "Supplemental/Georgia.ttf"]), managed = root.appendingPathComponent("Managed")
    let faces = await FontScanner.scan(source).faces, face = faces.first { $0.family == "Arial" }!, before = try Data(contentsOf: face.url), service = ActivationService()
    let target = ActivationService.managedURL(fileID: face.fileID, name: "Arial.ttf", in: managed)
    try fm.createDirectory(at: managed, withIntermediateDirectories: true)
    try fm.copyItem(at: face.url, to: target)
    try await service.prepareCopy(face, in: managed)
    check(fm.fileExists(atPath: managed.appendingPathComponent(".fastfont-manifest.json").path), "a copy left behind by a crash is taken back")
    try fm.removeItem(at: target); try await service.prepareCopy(face, in: managed)
    check(fm.contentsEqual(atPath: target.path, andPath: face.path), "a missing copy is made again")
    // Really switches on, off again, in a folder of its own.
    let on = try await service.apply(faces, in: managed)
    check(on.failures.isEmpty && on.activated.count == 2, "switches on: \(on.failures)")
    let active = await service.active(in: managed)
    check(active == Set(faces.map(\.fileID)), "macOS has them")
    let nothing = try await service.apply(faces, in: managed)
    check(nothing.activated.isEmpty && nothing.deactivated.isEmpty, "a second time does nothing")
    let kept = try await service.apply([], keep: [face.fileID], in: managed)
    check(kept.deactivated.count == 1, "fonts of an unplugged disk stay on")
    let off = try await service.apply([], in: managed)
    let none = await service.active(in: managed)
    check(off.deactivated == [face.fileID] && none.isEmpty && !fm.fileExists(atPath: target.path), "switches off and tidies up")
    check(try Data(contentsOf: face.url) == before, "the original is never touched")
    // Left behind by an interrupted older version, and next to it things that aren't FastFont's.
    let other = faces.first { $0.family == "Georgia" }!, otherTarget = ActivationService.managedURL(fileID: other.fileID, name: "Georgia.ttf", in: managed), stranger = managed.appendingPathComponent("0123456789abcdef-Arial.ttf")
    try fm.copyItem(at: face.url, to: target); try fm.copyItem(at: face.url, to: stranger); try Data("changed".utf8).write(to: otherTarget)
    let taken = try await service.adopt(faces, in: managed), tidied = try await service.apply([], in: managed)
    check(taken == [face.fileID] && tidied.deactivated == [face.fileID] && !fm.fileExists(atPath: target.path), "a copy left on by an older version is found and switched off")
    check(fm.fileExists(atPath: stranger.path) && (try? Data(contentsOf: otherTarget)) == Data("changed".utf8), "files that only look like FastFont's stay")
    try fm.removeItem(at: stranger); try fm.removeItem(at: otherTarget)
    try Data("somebody else's".utf8).write(to: target)
    let refused = try await service.apply([face], in: managed)
    check(refused.activated.isEmpty && refused.failures.count == 1 && (try? Data(contentsOf: target)) == Data("somebody else's".utf8), "a strange file is left alone")
    try fm.removeItem(at: target); try fm.createSymbolicLink(at: target, withDestinationURL: face.url)
    let link = try await service.apply([face], in: managed)
    check(try link.failures.count == 1 && (try Data(contentsOf: face.url)) == before, "a link is left alone")
    try fm.removeItem(at: target); try Data("bad".utf8).write(to: managed.appendingPathComponent(".fastfont-manifest.json"))
    do { _ = try await service.apply([face], in: managed); check(false, "a damaged list isn't overwritten") } catch {}
}

final class FakeGoogle: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var answers: [String: Data] = [:]
    nonisolated(unsafe) static var asked: [String] = []
    static let lock = NSLock()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!.absoluteString
        let data = Self.lock.withLock { Self.asked.append(url); return Self.answers.first { url.contains($0.key) }?.value }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: data == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        if let data { client?.urlProtocol(self, didLoad: data) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func checkGoogle() async throws {
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [FakeGoogle.self]
    let session = URLSession(configuration: config), cache = root.appendingPathComponent("GoogleCache"), place = root.appendingPathComponent("Google Fonts"), service = GoogleFontsService(cache: cache, session: session)
    let catalog = """
    )]}'
    {"familyMetadataList":[{"family":"Zeta","category":"Serif","subsets":["menu","latin"],"fonts":{"300":{},"700i":{}},"axes":[],"designers":["A"],"lastModified":"2026-01-02","dateAdded":"2020-01-01","popularity":2,"trending":1},
    {"family":"Noto Sans/Display","category":"Sans Serif","subsets":["latin","greek"],"fonts":{"400":{},"400i":{}},"axes":[{"tag":"wght","min":100,"max":900,"defaultValue":400}],"popularity":1}]}
    """
    FakeGoogle.answers["metadata/fonts"] = Data(catalog.utf8)
    let families = try await service.refresh().families
    check(families.map(\.name) == ["Noto Sans/Display", "Zeta"] && families[0].isVariable && families[0].folderName == "Noto-Sans-Display" && families[1].plainStyle == "300", "catalogue")
    let axis = FontAxisMetadata(families[0].axes[0]), wide = FontAxisMetadata(name: "Weight", identifier: 0x77676874, minimum: 50, maximum: 700, defaultValue: 300), slant = FontAxisMetadata(name: "Slant", identifier: 0x736C6E74, minimum: -10, maximum: 0, defaultValue: 0)
    check(axis.identifier == wide.identifier && axis.tag == "wght" && slant.tag == "slnt", "an axis has the same identifier at Google and in a file")
    check(FontAxisMetadata.together([[wide], [wide], [], [axis, slant]]) == [.init(name: "Weight", identifier: wide.identifier, minimum: 50, maximum: 900, defaultValue: 300), slant] && FontAxisMetadata.together([[], []]).isEmpty, "axes of several files together")
    let saved = await GoogleFontsService(cache: cache, session: session).saved()
    check(saved?.families == families, "the catalogue is there without a connection")
    FakeGoogle.answers["metadata/fonts"] = Data("nonsense".utf8)
    do { _ = try await service.refresh(); check(false, "nonsense isn't a catalogue") } catch {}

    let arial = try Data(contentsOf: system.appendingPathComponent("Supplemental/Arial.ttf"))
    func list(_ names: [String], host: String = "fonts.gstatic.com") -> Data {
        Data((")]}'\n{\"manifest\":{\"files\":[{\"filename\":\"OFL.txt\",\"contents\":\"free\"},{\"filename\":\"../../evil.sh\",\"contents\":\"x\"}],\"fileRefs\":[" + names.map { "{\"filename\":\"\($0)\",\"url\":\"https://\(host)/\(($0 as NSString).lastPathComponent)\"}" }.joined(separator: ",") + "]}}").utf8)
    }
    let zeta = families[1], folder = place.appendingPathComponent("Zeta")
    FakeGoogle.answers["family=Zeta"] = list(["Zeta-Light.ttf", "../../Zeta-Bold.ttf"]); FakeGoogle.answers["Zeta-Light"] = arial; FakeGoogle.answers["Zeta-Bold"] = arial
    async let one = service.download(zeta, variable: true, into: place); async let two = service.download(zeta, variable: true, into: place)
    let both = try await (one, two)
    check(both.0 == both.1 && both.0.map(\.lastPathComponent) == ["Zeta-Bold.ttf", "Zeta-Light.ttf"], "two requests share one download")
    let there = { Set((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []) }
    check(there() == ["Zeta-Bold.ttf", "Zeta-Light.ttf", "OFL.txt"] && !fm.fileExists(atPath: root.appendingPathComponent("evil.sh").path), "with its licence, and nothing outside its folder: \(there())")
    FakeGoogle.answers["family=Zeta"] = list(["Zeta-Light.ttf", "Zeta-New.ttf"])
    do { _ = try await service.download(zeta, variable: true, into: place); check(false, "half a family isn't a success") } catch {}
    check(there() == ["Zeta-Bold.ttf", "Zeta-Light.ttf", "OFL.txt"] && ((try? fm.contentsOfDirectory(atPath: place.path)) ?? []) == ["Zeta"], "a failed download changes nothing and leaves nothing")
    FakeGoogle.answers["Zeta-New"] = arial
    _ = try await service.download(zeta, variable: true, into: place)
    check(there() == ["Zeta-Light.ttf", "Zeta-New.ttf", "OFL.txt"], "an update replaces the old files")
    FakeGoogle.answers["family=Zeta"] = list(["Zeta-Light.ttf"], host: "example.com")
    do { _ = try await service.download(zeta, variable: true, into: place); check(false, "only from Google") } catch {}
    let mixed = list(["static/N-Regular.ttf", "N-VariableFont_wght.ttf"])
    check(try GoogleFontsService.list(mixed, variable: true).fonts.map(\.name) == ["N-VariableFont_wght.ttf"] && GoogleFontsService.list(mixed, variable: false).fonts.map(\.name) == ["N-Regular.ttf"], "one variable file or one per style")

    FakeGoogle.lock.withLock { FakeGoogle.asked = []; FakeGoogle.answers["family=Zeta"] = nil }
    FakeGoogle.answers["css2"] = Data("@font-face { font-family: 'Zeta'; src: url(https://fonts.gstatic.com/pz) } @font-face { font-family: 'Noto Sans/Display'; src: url(https://fonts.gstatic.com/pz) }".utf8); FakeGoogle.answers["/pz"] = arial
    let previews = GooglePreviews(folder: root.appendingPathComponent("Small"), session: session)
    async let a = previews.font(for: families[0], text: "Hello"); async let b = previews.font(for: families[1], text: "World")
    _ = try await (a, b)
    let css = FakeGoogle.lock.withLock { FakeGoogle.asked.filter { $0.contains("css2") }.count }
    check(css == 1, "previews share a request: \(css)")
    _ = try await GooglePreviews(folder: root.appendingPathComponent("Small"), session: session).font(for: families[1], text: "Other words")
    check(FakeGoogle.lock.withLock { FakeGoogle.asked.count } == 3, "and are kept for other texts")
}

func checkRenderer() async throws {
    let source = try fixture("Draw", ["Supplemental/Arial.ttf", "Apple Color Emoji.ttc"]), faces = await FontScanner.scan(source).faces
    let renderer = FontRenderer(google: GooglePreviews(folder: root)), arial = FontSample.face(faces.first { $0.family == "Arial" }!)
    let a = try await renderer.draw(.init(arial, text: "Hamburg", size: 30, width: 300)), b = renderer.ready(.init(arial, text: "Hamburg", size: 30, width: 290, isDark: true))
    check(a.size.width > 80 && a.size.width < 160 && !a.isColour && a.image === b?.image, "one drawing for light, dark and similar widths")
    let many = try await renderer.draw(.init(arial, text: String(repeating: "word ", count: 80), size: 20, width: 320, lines: 4))
    check(many.size.height > 80 && many.size.height < 120, "several lines: \(many.size)")
    let emoji = faces.first { $0.hasColour }!
    let coloured = try await renderer.draw(.init(.face(emoji), text: "😀", size: 30, width: 200))
    check(coloured.isColour, "colour fonts keep their colours")
    let start = ContinuousClock.now
    try await withThrowingTaskGroup(of: Void.self) { g in
        for i in 0..<200 { g.addTask { _ = try await renderer.draw(.init(arial, text: "The quick brown fox \(i)", size: 32, width: 320)) } }
        try await g.waitForAll()
    }
    print("200 previews in \(ms(start.duration(to: .now)))")
    let slow = Task { try await renderer.draw(.init(arial, text: "never", size: 31, width: 320)) }; slow.cancel()
    _ = try? await slow.value
    _ = try await renderer.draw(.init(arial, text: "after", size: 31, width: 320))
}

func checkLive() async throws {
    let service = GoogleFontsService(cache: root.appendingPathComponent("live")), start = ContinuousClock.now
    let catalog = try await service.refresh()
    print("Google catalogue: \(catalog.families.count) families in \(ms(start.duration(to: .now)))")
    check(catalog.families.count > 1500 && catalog.families.filter(\.isVariable).count > 300, "live catalogue")
    let previews = GooglePreviews(folder: root.appendingPathComponent("small")), popular = Array(catalog.families.sorted { $0.popularity < $1.popularity }.prefix(40)), t = ContinuousClock.now
    let made = await withTaskGroup(of: String?.self) { g in
        for f in popular { g.addTask { (try? await previews.font(for: f, text: "The quick brown fox")) == nil ? f.name : nil } }
        return await g.reduce(into: [String]()) { if let n = $1 { $0.append(n) } }
    }
    print("40 live previews in \(ms(t.duration(to: .now))), failed: \(made)")
    check(made.count <= 2, "live previews")
    let d = ContinuousClock.now, files = try await service.download(catalog.families.first { $0.name == "Lato" }!, variable: true, into: root.appendingPathComponent("dl"))
    print("Lato: \(files.count) files in \(ms(d.duration(to: .now)))")
    check(files.count == 10, "live download")
}

/// Real numbers from a copy of a real library. Reads the fonts, changes nothing.
func measure(_ copy: URL) async throws {
    let store = LibraryStore(folder: copy)
    var t = ContinuousClock.now
    func lap(_ what: String) { print("\(what): \(ms(t.duration(to: .now)))"); t = .now }
    var loaded = try await store.load(); lap(loaded.cameFromOldLibrary ? "taking over the old library" : "loading")
    if loaded.cameFromOldLibrary { loaded = try await LibraryStore(folder: copy).load(); lap("loading") }
    var library = FontLibrary(loaded.faces); lap("indexes, \(library.faces.count) styles, \(library.families.count) families")
    print("claims \(loaded.document.claims.effectivelyActiveFaceIDs.count), favourites \(loaded.document.favorites.count), collections \(loaded.document.collections.count), folders \(loaded.document.sources.count), known claims \(loaded.document.claims.effectivelyActiveFaceIDs.filter { library.byID[$0] != nil }.count)")
    let active = Set(loaded.document.claims.effectivelyActiveFaceIDs.compactMap { library.byID[$0]?.fileID })
    for text in ["", "h", "helvetica", "bold it", "helvtica"] {
        t = .now
        let n = FontQuery(library: library, document: loaded.document, active: active, location: .all, criteria: SmartFilterCriteria(searchText: text)).run().count
        lap("search “\(text)” → \(n)")
    }
    try await store.save(loaded.document); lap("saving a change")
    for round in 1...2 {
        var faces: [FontFace] = []
        for source in loaded.document.sources {
            let r = await FontScanner.scan(source, known: library.bySource[source.id] ?? [])
            print("  \(r.faces.count) styles, +\(r.added.count) -\(r.removed.count) moved \(r.moved.count) away \(r.isAway)")
            faces += r.faces
        }
        lap(round == 1 ? "first full scan" : "scan with nothing new")
        library = FontLibrary(FontLibrary.sorted(faces)); lap("sorting and indexes")
        try await store.save(library.faces); lap("saving all fonts")
    }
    let renderer = FontRenderer(google: GooglePreviews(folder: root)), some = library.families.shuffled().prefix(200)
    t = .now
    await withTaskGroup(of: Void.self) { g in for f in some { g.addTask { _ = try? await renderer.draw(.init(.face(f.styles[0].copies[0]), text: "The quick brown fox jumps", size: 32, width: 320)) } } }
    lap("200 different previews")
}
