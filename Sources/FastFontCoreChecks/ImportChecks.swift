@testable import FastFontCore
import Foundation

private func run(_ tool: String, _ arguments: [String], in folder: URL) throws {
    let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = arguments; p.currentDirectoryURL = folder; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    try p.run(); p.waitUntilExit()
}
private func put(_ font: String, _ to: URL) throws { try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true); try fm.copyItem(at: system.appendingPathComponent(font), to: to) }
private func write(_ text: String, _ to: URL) throws { try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(text.utf8).write(to: to) }
private func paths(_ folder: URL) -> Set<String> {
    Set((fm.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.producesRelativePathURLs])?.allObjects as? [URL] ?? []).filter { !$0.hasDirectoryPath }.map(\.relativePath))
}

func checkImport() async throws {
    let home = root.appendingPathComponent("Import"), pack = home.appendingPathComponent("My Fönts"), library = home.appendingPathComponent("Library")
    try put("Supplemental/Georgia.ttf", pack.appendingPathComponent("Serif/desktop/grg_x1.TTF")); try put("Supplemental/Georgia Bold Italic.ttf", pack.appendingPathComponent("Serif/desktop/grg_x4.ttf"))
    try write("Georgia's licence", pack.appendingPathComponent("Serif/License.txt"))
    try put("Supplemental/Arial.ttf", pack.appendingPathComponent("Sans/a.ttf")); try put("Supplemental/Arial.ttf", pack.appendingPathComponent("Sans/again.ttf"))
    try write("For all", pack.appendingPathComponent("READ ME.txt")); try write("no", pack.appendingPathComponent("shopping.txt")); try write("woff", pack.appendingPathComponent("web/x.woff2")); try write("not a font", pack.appendingPathComponent("broken.otf"))
    try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", "My Fönts", "pack.zip"], in: home)
    // An archive in an archive, one with a password, and one that is none.
    try write("x", home.appendingPathComponent("outer/OFL.txt")); try fm.copyItem(at: home.appendingPathComponent("pack.zip"), to: home.appendingPathComponent("outer/Inner.ZIP")); try run("/usr/bin/zip", ["-qr", "outer.zip", "outer"], in: home)
    try run("/usr/bin/zip", ["-qrP", "secret", "locked.zip", "My Fönts"], in: home); try write("junk", home.appendingPathComponent("junk.zip"))
    var temp = 0
    func look(_ names: [String], known: [FontFace] = []) async -> FontImport { temp += 1; return await FontImport.look(at: names.map { home.appendingPathComponent($0) }, temp: home.appendingPathComponent("temp\(temp)"), known: known) }

    let zip = await look(["pack.zip"]), folder = await look(["My Fönts"])
    check(zip.families.map(\.name) == ["Arial", "Georgia"] && folder.families.map(\.name) == ["Arial", "Georgia"], "fonts are found in a zip and in a folder: \(zip.families.map(\.name))")
    check(zip.families[0].files.count == 1 && zip.families[1].files.count == 2, "the same file twice is one")
    check(zip.webFonts == 1 && zip.damaged == 1, "web fonts and damaged files are counted")
    check(Set(zip.families[1].papers.map(\.lastPathComponent)) == ["License.txt", "READ ME.txt"] && zip.families[0].papers.map(\.lastPathComponent) == ["READ ME.txt"], "a licence goes to the fonts it belongs to")
    check(zip.families[1].files.map(\.name) == ["Georgia-Regular.ttf", "Georgia-BoldItalic.ttf"], "files get their real name: \(zip.families[1].files.map(\.name))")
    let nested = await look(["outer.zip"]); check(nested.families.count == 2 && nested.families.allSatisfy { $0.papers.contains { $0.lastPathComponent == "OFL.txt" } }, "an archive in an archive, with the licence beside it")
    let locked = await look(["locked.zip", "junk.zip"]); check(locked.families.isEmpty && locked.locked == ["locked.zip"] && locked.unreadable == ["junk.zip"], "a password and a broken archive are noticed: \(locked.locked) \(locked.unreadable)")
    let loose = await look(["My Fönts/Sans/a.ttf", "My Fönts/Serif/License.txt"]); check(loose.families.count == 1 && loose.families[0].papers.count == 1, "single files and the licence dropped with them")

    // Giving up in the middle leaves nothing hanging behind.
    for i in 0..<80 {
        let stop = FontImport.Stop(), task = Task { await FontImport.look(at: [home.appendingPathComponent("pack.zip")], temp: home.appendingPathComponent("stopped\(i)"), stop: stop) }
        try await Task.sleep(for: .milliseconds(i % 12)); stop.now(); _ = await task.value
    }
    let after = await look(["pack.zip"]); check(after.families.count == 2, "after giving up many times, the next look works")

    let source = FontSource(name: "Library", rootURL: library)
    try fm.createDirectory(at: library, withIntermediateDirectories: true)
    let files = zip.chosen(.variable), steps = zip.steps(files, tidy: true, into: library), first = try await FontImport.copy(steps, into: library)
    let wanted: Set = ["Arial/Arial-Regular.ttf", "Arial/READ ME.txt", "Georgia/Georgia-Regular.ttf", "Georgia/Georgia-BoldItalic.ttf", "Georgia/License.txt", "Georgia/READ ME.txt"]
    check(paths(library) == wanted && first.files.count == 6 && first.folders.count == 2, "a folder for each family: \(paths(library).sorted())")
    let again = try await FontImport.copy(steps, into: library); check(again.files.isEmpty && again.there.count == 6 && paths(library) == wanted, "copying the same again changes nothing")
    try write("something else", library.appendingPathComponent("Arial/Arial-Regular.ttf"))
    let beside = try await FontImport.copy(steps, into: library)
    check(beside.files.map(\.lastPathComponent) == ["Arial-Regular 2.ttf"] && (try? String(contentsOf: library.appendingPathComponent("Arial/Arial-Regular.ttf"), encoding: .utf8)) == "something else", "another file with the same name is never replaced")
    await FontImport.takeBack(beside, toTrash: false); check(paths(library) == wanted, "taking back removes only what was new")
    let inside = zip.steps(zip.chosen(nil, families: ["georgia"]), tidy: true, into: library.appendingPathComponent("Georgia")); check(inside.allSatisfy { !$0.to.contains("/") }, "no second folder inside the one of the family")
    let asIs = zip.steps(files, tidy: false, into: library); check(asIs.contains { $0.to == "My Fönts/Serif/desktop/grg_x1.TTF" } && asIs.filter { $0.to.hasSuffix("READ ME.txt") }.count == 1, "or everything as it was: \(asIs.map(\.to))")

    let known = await FontScanner.scan(source).faces, second = await look(["pack.zip"], known: known)
    check(second.families[1].isKnown && second.chosen(.variable).map(\.name) == ["Arial-Regular.ttf"] && second.chosen(.variable, again: true).count == 3, "what the library has already is left out")
    check(paths(pack).count == 9, "the originals are still there")
    do { _ = try await FontImport.copy([.init(from: pack.appendingPathComponent("Sans/a.ttf"), to: "New/ok.ttf"), .init(from: pack.appendingPathComponent("gone.ttf"), to: "New/gone.ttf")], into: library); check(false, "a missing file is an error") }
    catch { check(!fm.fileExists(atPath: library.appendingPathComponent("New").path), "if something goes wrong, nothing half done stays") }
    let out = try? await FontImport.copy([.init(from: pack.appendingPathComponent("Sans/a.ttf"), to: "../out.ttf")], into: library)
    check(out == nil && !fm.fileExists(atPath: home.appendingPathComponent("out.ttf").path), "nothing leaves the folder")

    // The same styles as variable font, OTF and TTF.
    func face(_ family: String, _ style: String, _ kind: String, variable: Bool = false, ps: String? = nil) -> FontFace {
        FontFace(source: source.id, path: "/x/\(family)-\(style).\(kind)", relativePath: "x", faceIndex: 0, family: family, style: style, fullName: "\(family) \(style)", postScriptName: ps ?? "\(family)-\(style)".replacingOccurrences(of: " ", with: ""), format: kind, isVariable: variable, glyphCount: 1,
                 health: .valid, tables: [], scripts: [], axes: [], added: nil, size: 1, modified: 0, texts: .here(FontTexts()))
    }
    check(FontImport.name(for: [face("Fraunces", "Regular", "TTF", variable: true), face("Fraunces", "Bold", "TTF", variable: true)], ending: "TTF") == "Fraunces-Variable.ttf", "a variable font is called that")
    check(FontImport.name(for: [face("Fraunces", "Italic", "TTF", variable: true)], ending: "ttf") == "Fraunces-Italic-Variable.ttf" && FontImport.name(for: [face("A", "Regular", "TTC"), face("A", "Bold", "TTC")], ending: "ttc") == "A.ttc", "so are italics and collections")
    check(FontImport.name(for: [face("../A/B", "Bold: 7", "OTF")], ending: "otf") == "AB-Bold7.otf" && FontImport.clean("...") == "Font", "a name can't be a path: \(FontImport.name(for: [face("../A/B", "Bold: 7", "OTF")], ending: "otf"))")
    func file(_ faces: [FontFace], _ v: FontImport.Version, _ at: String) -> FontImport.File { .init(url: URL(fileURLWithPath: "/dl/" + at), faces: faces, version: v, scope: 1, relative: at, known: nil) }
    let all = FontImport(families: [
        .init(name: "Fraunces", files: [file([face("Fraunces", "Regular", "TTF", variable: true)], .variable, "F/Fraunces[wght].ttf")], papers: []),
        .init(name: "Fraunces 9pt", files: [file([face("Fraunces 9pt", "Regular", "TTF")], .ttf, "F/static/Fraunces_9pt-Regular.ttf"), file([face("Fraunces 9pt", "Italic", "TTF")], .ttf, "F/static/Fraunces_9pt-Italic.ttf")], papers: []),
        .init(name: "Suisse", files: [file([face("Suisse", "Bold", "OTF")], .otf, "S/OTF/s.otf"), file([face("Suisse", "Bold", "TTF")], .ttf, "S/TTF/s.ttf"), file([face("Suisse", "Thin", "TTF")], .ttf, "S/TTF/t.ttf")], papers: [])])
    check(all.versions == [.variable, .otf, .ttf], "several versions of the same styles are noticed")
    func names(_ v: FontImport.Version?) -> [String] { all.chosen(v).map { $0.url.lastPathComponent } }
    check(names(.variable) == ["Fraunces[wght].ttf", "Fraunces_9pt-Italic.ttf", "s.otf", "t.ttf"], "one of each, and no style is lost: \(names(.variable))")
    check(names(.ttf).contains("s.ttf") && !names(.ttf).contains("s.otf") && names(nil).count == 6, "or the other one, or all")
}
