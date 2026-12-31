@testable import FastFontCore
import Foundation

/// Two folders with the same fonts, one of them an old copy with a licence that the other one lacks.
func checkMerge() async throws {
    let base = root.appendingPathComponent("Merge"), new = base.appendingPathComponent("Fonts/New"), old = base.appendingPathComponent("Fonts/Old Stuff/Deep"), store = base.appendingPathComponent("Put Away")
    let source = FontSource(name: "Fonts", rootURL: base.appendingPathComponent("Fonts")), id = source.id.uuidString
    func put(_ from: String, _ folder: URL, _ name: String? = nil, more: String = "") throws {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try (Data(contentsOf: system.appendingPathComponent(from)) + Data(more.utf8)).write(to: folder.appendingPathComponent(name ?? (from as NSString).lastPathComponent))
    }
    for f in ["Supplemental/Georgia.ttf", "Supplemental/Georgia Bold.ttf", "Supplemental/Arial.ttf"] { try put(f, new); try put(f, old) }
    try put("Supplemental/Arial.ttf", old, "Arial copy.ttf"); try put("Supplemental/Courier New.ttf", new)
    try Data("SIL Open Font License".utf8).write(to: old.appendingPathComponent("OFL.txt"))
    func files() -> Set<String> { Set((fm.enumerator(atPath: base.appendingPathComponent("Fonts").path)?.allObjects as? [String] ?? []).filter { !$0.hasSuffix(".DS_Store") }) }
    func read() async -> [FontFace] { await FontScanner.scan(source, sure: true).faces }
    let before = files(), faces = await read()
    check(FontLibrary(faces).copies == ["georgia": 2, "georgia-bold": 2, "arialmt": 3], "how many files have a style: \(FontLibrary(faces).copies)")

    var list = await FontMerge.find(in: faces, sources: [source])
    check(list.count == 1 && list[0].fonts.count == 3 && list[0].isSame && list[0].places.map(\.name) == ["Fonts › New", "Fonts › Old Stuff"], "two folders are one question: \(list.map { $0.places.map(\.name) })")
    check(list[0].keep == [0] && list[0].isOn && list[0].goes.files == 4, "the folder that is called old isn't the one that stays: \(list[0].goes.files)")
    var other = list[0]; other.keep = []; check(other.keep == [0], "one copy always stays")
    other.keep = [0, 1]; check(other.goes.files == 1, "in a folder that keeps its fonts, the same file twice is still once too often")
    FontMerge.prefer(source.rootURL.path + "/Old Stuff", in: &list); check(list[0].keep == [1], "a folder can be preferred"); FontMerge.prefer(new.path, in: &list)

    // Favourites, a collection and a folder that is switched on go on with the copy that stays.
    let was = "\(id):Old Stuff/Deep/Georgia.ttf#0", stays = "\(id):New/Georgia.ttf#0", folder = "folder:\(id):Old Stuff", bold = "\(id):Old Stuff/Deep/Georgia Bold.ttf#0"
    var doc = LibraryDocument(); doc.sources = [source]; doc.favorites = [was]; doc.collections = [FontCollection(name: "C", faceIDs: [was, stays])]
    doc.claims.activate(owner: folder, faces: [was, bold]); doc.claims.add(owner: "collection:x", faces: [bold]); let start = doc
    var r = await FontMerge.run(list, store: store)
    check(r.failed.isEmpty && r.log.fonts == 4 && files() == ["New", "New/Georgia.ttf", "New/Georgia Bold.ttf", "New/Arial.ttf", "New/Courier New.ttf", "New/OFL.txt"], "only one copy is left, the license moved along and the empty folders are gone: \(files().sorted()) \(r.failed)")
    doc.merge(&r.log); try FontMerge.save(r.log, in: store)
    check(doc.favorites == [stays] && doc.collections[0].faceIDs == [stays] && doc.claims.effectivelyActiveFaceIDs == [stays, "\(id):New/Georgia Bold.ttf#0"], "what was chosen for a copy goes on for the one that stays")
    check(doc.claims.activeFaces(owner: folder) == nil && doc.claims.activeFaces(owner: "face:" + stays) == [stays] && doc.claims.activeFaces(owner: "collection:x")?.count == 1, "no folder holds on to a font that isn't in it")
    let logs = FontMerge.logs(in: store); check(logs.count == 1 && logs[0].fonts == 4 && logs[0].sources == [source.id] && logs[0].ids == r.log.ids, "the log can be read again")

    // And all of it back, with what was done since then.
    doc.favorites.insert("later")
    let failed = await FontMerge.restore(logs[0], in: store); doc.unmerge(logs[0])
    check(failed.isEmpty && files() == before && FontMerge.logs(in: store).isEmpty, "everything is back where it was: \(failed)")
    check(doc.favorites == start.favorites.union(["later"]) && doc.collections == start.collections && doc.claims == start.claims, "favorites, collections and active fonts too")

    // A file that changed since the look isn't touched, and neither is its copy.
    list = await FontMerge.find(in: await read(), sources: [source]); try put("Supplemental/Arial.ttf", new, more: "changed")
    r = await FontMerge.run(list, store: store); check(r.failed.count == 1 && fm.fileExists(atPath: old.appendingPathComponent("Arial.ttf").path) && r.log.fonts == 2, "a file that changed meanwhile stays: \(r.failed)")
    _ = await FontMerge.restore(r.log, in: store)

    // Another version of the same font: nothing goes by itself, and if one folder is chosen, the better file ends up there.
    try put("Supplemental/Arial.ttf", new); try put("Supplemental/Arial.ttf", old, more: "a bit more"); try fm.removeItem(at: old.appendingPathComponent("Arial copy.ttf"))
    list = await FontMerge.find(in: await read(), sources: [source]); let i = list.firstIndex { !$0.isSame }!
    check(list.count == 2 && !list[i].isOn && list[i].goes.files == 0, "different files are only a suggestion")
    let size = Int64((try fm.attributesOfItem(atPath: old.appendingPathComponent("Arial.ttf").path)[.size] as? Int) ?? 0)
    list = [list[i]]; FontMerge.prefer(new.path, in: &list); list[0].isOn = true
    r = await FontMerge.run(list, store: store)
    let there = await read().filter { $0.styleKey == "arialmt" }
    check(r.failed.isEmpty && there.map(\.relativePath) == ["New/Arial.ttf"] && there[0].size == size && r.log.ids["\(id):Old Stuff/Deep/Arial.ttf#0"] == "\(id):New/Arial.ttf#0", "the better file takes the place of the other one: \(there.map(\.relativePath)) \(r.failed)")
    let left = await FontMerge.restore(r.log, in: store)
    check(try left.isEmpty && Int64((try fm.attributesOfItem(atPath: old.appendingPathComponent("Arial.ttf").path)[.size] as? Int) ?? 0) == size, "and goes back")

    // A folder that can't be changed keeps its fonts.
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: old.path); defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: old.path) }
    list = await FontMerge.find(in: await read(), sources: [source])
    check(list.allSatisfy { p in p.places.contains(where: \.isLocked) && !p.isOn }, "a locked folder is left alone")
    list[0].keep = [0]; list[0].isOn = true; check(list[0].keep == [0, 1], "even if somebody unticks it")
    // The same folder twice in the library is still one file.
    let inner = FontSource(name: "Inner", rootURL: new), both = await FontScanner.scan(inner, sure: true).faces + FontScanner.all(in: FontSource(name: "Only", rootURL: new))
    check(FontLibrary(both).duplicateCount == 0, "a file that is in the library twice is no duplicate"); let none = await FontMerge.find(in: both, sources: [inner]); check(none.isEmpty, "and never goes")

    // A linked folder leads to the same files. If they went there, they would be gone everywhere.
    let link = base.appendingPathComponent("Link"); try fm.createSymbolicLink(at: link, withDestinationURL: base.appendingPathComponent("Fonts"))
    let linked = FontSource(name: "Link", rootURL: link.appendingPathComponent("New")), plain = await FontScanner.scan(inner, sure: true).faces
    let twice = plain + (await FontScanner.scan(linked, sure: true).faces)
    let same = await FontMerge.find(in: twice, sources: [inner, linked]); check(!plain.isEmpty && twice.count == 2 * plain.count && same.isEmpty, "a linked folder has no copies: \(twice.count) \(plain.count) \(same.count)")
    try fm.removeItem(at: link)

    // The Mac went off before the log was written: what lies there still finds its way back.
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: old.path)
    let whole = files(); list = await FontMerge.find(in: await read(), sources: [source]); r = await FontMerge.run(list, store: store)
    var lost = r.log; let gone = lost.away.count; lost.away = Array(lost.away.prefix(1))
    let back = await FontMerge.restore(lost, in: store); check(gone > 1 && back.isEmpty && files() == whole, "files the log doesn't know come back too: \(whole.symmetricDifference(files()))")

    // What only another copy knew.
    var known = FontTexts(); known.designer = "Somebody"; let more = both[0].with(texts: known, added: Date(timeIntervalSince1970: 0))
    check(more.details.designer == "Somebody" && more.id == both[0].id && more.added == Date(timeIntervalSince1970: 0) && more.search == both[0].search, "a style can learn from another copy")
}
