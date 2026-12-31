@testable import FastFontCore
import CoreText
import Foundation
import ImageIO

// Just enough of Chromium's formats to write a small store by hand.
private indirect enum J { case t(String), n(Double), b(Bool), o([(String, J)]), l([J]) }
private func varint(_ n: Int) -> [UInt8] { var n = n, out: [UInt8] = []; repeat { out.append(UInt8(n & 0x7f) | (n > 0x7f ? 0x80 : 0)); n >>= 7 } while n > 0; return out }
private func little(_ n: UInt64, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8(n >> (8 * UInt64($0)) & 0xff) } }
private func v8(_ j: J) -> [UInt8] {
    switch j {
    case .t(let s):
        if s.unicodeScalars.allSatisfy({ $0.value < 256 }) { let u = s.unicodeScalars.map { UInt8($0.value) }; return [UInt8(ascii: "\"")] + varint(u.count) + u }
        let u = s.utf16.flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] }; return [UInt8(ascii: "c")] + varint(u.count) + u
    case .n(let d): return [UInt8(ascii: "N")] + little(d.bitPattern, 8)
    case .b(let b): return [UInt8(ascii: b ? "T" : "F")]
    case .o(let o): return [UInt8(ascii: "o")] + o.flatMap { v8(.t($0.0)) + v8($0.1) } + [UInt8(ascii: "{")] + varint(o.count)
    case .l(let l): return [UInt8(ascii: "A")] + varint(l.count) + l.flatMap(v8) + [UInt8(ascii: "$")] + varint(0) + varint(l.count)
    }
}
private func store(_ values: [(String, J)], in folder: URL) throws {
    let base = folder.appendingPathComponent("file__0.indexeddb.leveldb"); try fm.createDirectory(at: base, withIntermediateDirectories: true)
    var file: [UInt8] = []
    for (i, (name, value)) in values.enumerated() {
        let key: [UInt8] = [0, 1, 1, 1, 1] + varint(name.utf16.count) + name.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xff)] }
        let data = varint(1) + [0xff, 0x11, 0xff, 0x0f] + v8(value), batch = little(UInt64(i + 1), 8) + little(1, 4) + [1] + varint(key.count) + key + varint(data.count) + data
        // One record may go over several blocks of 32 KB.
        var rest = batch[...], isFirst = true
        while !rest.isEmpty {
            var room = 32768 - file.count % 32768; if room < 8 { file += [UInt8](repeating: 0, count: room); room = 32768 }
            let part = rest.prefix(room - 7); rest = rest.dropFirst(part.count)
            file += [0, 0, 0, 0] + little(UInt64(part.count), 2) + [isFirst ? (rest.isEmpty ? 1 : 2) : (rest.isEmpty ? 4 : 3)] + part; isFirst = false
        }
    }
    try Data(file).write(to: base.appendingPathComponent("000003.log"))
}

func checkOthers() async throws {
    let home = root.appendingPathComponent("Other"), fonts = home.appendingPathComponent("My Fönts"), links = home.appendingPathComponent("Links"), data = home.appendingPathComponent("FontBase")
    try fm.createDirectory(at: fonts.appendingPathComponent("Serif"), withIntermediateDirectories: true); try fm.createDirectory(at: links, withIntermediateDirectories: true)
    for (from, to) in [("Supplemental/Georgia.ttf", "Serif/Georgia.ttf"), ("Supplemental/Georgia Bold.ttf", "Serif/Georgia Bold.ttf"), ("Supplemental/Arial.ttf", "Arial.ttf"), ("Supplemental/Arial.ttf", "Copy of Arial.ttf")] { try fm.copyItem(at: system.appendingPathComponent(from), to: fonts.appendingPathComponent(to)) }
    func at(_ id: String, _ path: String) -> (String, J) { (path, .o([("id", .t(id)), ("path", .t(path)), ("url", .b(false))])) }
    func group(_ id: String, _ name: String, _ type: String, _ ids: [String]) -> (String, J) { (id, .o([("name", .t(name)), ("type", .t(type)), ("query", .o([("ids", .l(ids.map(J.t)))]))])) }
    let many = (0..<900).map { at("Gone-\($0)", "/Old/Gone-\($0).otf") }
    try store([
        ("fontbase_settings", .o([("rootFolder", .t(fonts.path)), ("fontBaseDir", .t(links.path)), ("groupFonts", .b(false)), ("autostart", .b(true))])),
        ("fontbase_style", .o([("sample", .t("Grüezi “Welt” 日本")), ("fontSize", .n(60)), ("background", .t("#123")), ("color", .t("#FFEEDD"))])),
        ("fontbase_fontsStatus", .o([("Georgia", .t("/Serif/Georgia.ttf")), ("ArialMT", .t("/Copy of Arial.ttf")), ("Gone-1", .t("/Old/Gone-1.otf"))])),
        ("fontbase_pathsAll", .o([at("Georgia", "/Serif/Georgia.ttf"), at("Georgia-Bold", "/Serif/Georgia Bold.ttf"), at("ArialMT", "/Arial.ttf"), at("ArialMT", "/Copy of Arial.ttf")] + many)),
        ("fontbase_collectionsAll", .o([group("ALL", "All", "default", []), group("FAVORITES", "Favorites", "favorites", ["Georgia-Bold"]), group("a1", "Zürich", "", ["Georgia", "Georgia-Bold", "Gone-2"]), group("a2", "Empty", "", [])])),
        ("fontbase_fontsTagsUser", .o([("ArialMT", .l([.t("Posters")]))])),
    ], in: data.appendingPathComponent("IndexedDB"))
    let temp = home.appendingPathComponent("temp"), s = try FontBase.read(data, home: home, temp: temp)
    check(s.root?.path == fonts.path && s.files == 904 && !fm.fileExists(atPath: temp.path), "FontBase's folder and files are read from a copy: \(s.files)")
    check(s.active.map(\.name) == ["ArialMT", "Georgia", "Gone-1"] && s.active[0].path == fonts.path + "/Copy of Arial.ttf", "which fonts are on, and from which file")
    check(s.groups.map(\.name) == ["Posters", "Zürich"] && s.groups[1].fonts.count == 3 && s.favorites.map(\.name) == ["Georgia-Bold"], "collections, tags and favourites: \(s.groups.map(\.name))")
    check(s.look.text == "Grüezi “Welt” 日本" && s.look.size == 60 && s.look.byFamily == false && s.look.ground == 0x112233 && s.look.ink == 0xFFEEDD && s.opensAtLogin, "how it looked there")

    let library = await FontScanner.scan(FontSource(name: "F", rootURL: fonts)), m = OtherMatcher(library.faces, root: fonts)
    check(m.face(s.active[0])?.relativePath == "Copy of Arial.ttf" && m.face(s.active[1])?.style == "Regular" && m.face(s.active[2]) == nil, "the very file is found again, and what is gone isn't")
    check(m.face(.init(name: "Georgia-Bold", path: fonts.path + "/Moved/x.ttf"))?.relativePath == "Serif/Georgia Bold.ttf", "a file that was moved is found by its name")

    // What it left switched on: one link, one copy, and three things that only look like it.
    try fm.createSymbolicLink(atPath: links.path + "/Georgia.ttf", withDestinationPath: fonts.path + "/Serif/Georgia.ttf"); try fm.copyItem(atPath: fonts.path + "/Copy of Arial.ttf", toPath: links.path + "/ArialMT.ttf")
    try Data("own".utf8).write(to: links.appendingPathComponent("Gone-1.otf")); try Data("own".utf8).write(to: links.appendingPathComponent("Georgia-Bold.ttf"))
    check(Set(FontBase.leftovers(s).map(\.lastPathComponent)) == ["Georgia.ttf", "ArialMT.ttf"], "only its own links are taken away")
    var odd = s; odd.links = fonts; check(FontBase.leftovers(odd).isEmpty, "never anything in the folder with the fonts")
    try fm.removeItem(at: data.appendingPathComponent("IndexedDB/file__0.indexeddb.leveldb/000003.log")); try Data([1, 2, 3]).write(to: data.appendingPathComponent("IndexedDB/file__0.indexeddb.leveldb/000003.log"))
    check((try? FontBase.read(data, home: home, temp: temp)) == nil && !fm.fileExists(atPath: temp.path), "damaged data is refused, and nothing stays behind")

    let store = LibraryStore(folder: home.appendingPathComponent("Data")); var doc = LibraryDocument(); doc.collections = [FontCollection(name: "Before")]
    let copy = try await store.keepCopy("x", of: doc), d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
    check(try d.decode(LibraryDocument.self, from: Data(contentsOf: copy)) == doc, "a copy of the library is kept before something big")
}

func checkLicences() async throws {
    func read(_ t: String?, _ link: String? = nil, _ rights: String? = nil) -> FontLicence? { FontLicence.read(t, link: link, copyright: rights) }
    check(read("This Font Software is licensed under the SIL Open Font License, Version 1.1.") == .open && read(nil, "https://openfontlicense.org") == .open, "the Open Font License is recognised")
    check(read("Licensed under the Apache License, Version 2.0") == .free && read("Free for personal and commercial use") == .free && read("GNU General Public License") == .free, "other free licences")
    check(read("For personal use only.") == .personal && read("Trial version, not for release") == .personal && read(nil, "https://creativecommons.org/licenses/by-nc/4.0/") == .personal, "only for private use or for trying out")
    check(read("Industrial Type Foundry. All terms at our website.") == .own && read(nil, "http://www.adobe.com/type/legal.html") == .own, "terms of its own, and a trial isn't an industrial one")
    check(read(nil) == nil && read("  ", "", "Copyright 2020 Somebody") == nil, "a copyright alone isn't a licence")

    let source = try fixture("Licences", []), folder = source.rootURL
    for (from, to) in [("Supplemental/Georgia.ttf", "Open/static/Georgia.ttf"), ("Supplemental/Arial.ttf", "Loose/Arial.ttf"), ("Supplemental/Verdana.ttf", "Sold/Verdana.ttf")] {
        try fm.createDirectory(at: folder.appendingPathComponent(to).deletingLastPathComponent(), withIntermediateDirectories: true); try fm.copyItem(at: system.appendingPathComponent(from), to: folder.appendingPathComponent(to))
    }
    try Data("SIL OPEN FONT LICENSE Version 1.1".utf8).write(to: folder.appendingPathComponent("Open/OFL.txt")); try Data("You buy a licence for one computer.".utf8).write(to: folder.appendingPathComponent("Sold/EULA.txt"))
    let found = await FontScanner.scan(source), georgia = found.faces.first { $0.family == "Georgia" }!
    check(FontLicence.file(for: georgia)?.lastPathComponent == "OFL.txt", "a licence beside the font counts, also one folder up from “static”")
    check(FontLicence.beside(found.faces.first { $0.family == "Arial" }!) == nil && FontLicence.beside(found.faces.first { $0.family == "Verdana" }!) == .own, "and only for the fonts it lies with")
    var c = SmartFilterCriteria(licences: [.open]); check(try JSONDecoder().decode(SmartFilterCriteria.self, from: JSONEncoder().encode(c)) == c, "a saved filter keeps its licences")
    let old = #"{"searchText":"x","activation":"any","formats":[],"styleTraits":[],"variableOnly":false,"favoritesOnly":false,"requiredTableTags":[],"scripts":[],"sourceIDs":[]}"#
    check(try JSONDecoder().decode(SmartFilterCriteria.self, from: Data(old.utf8)).licences == nil, "filters from older versions still open")
    let library = FontLibrary(FontLibrary.sorted(found.faces)), kinds = Dictionary(grouping: found.faces, by: \.licence)
    for (kind, faces) in kinds { c.licences = [kind]; check(Set(FontQuery.matching(found.faces, c, library: library, favorites: [], active: []).map(\.id)) == Set(faces.map(\.id)), "the filter shows exactly the fonts with this licence: \(kind.rawValue)") }
}

func checkFinder() async throws {
    let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Finder")
    let model = try Data(contentsOf: folder.appendingPathComponent("letters.model")), names = try Data(contentsOf: folder.appendingPathComponent("google.txt")), letters = try NSData(contentsOf: folder.appendingPathComponent("google.letters.xz")).decompressed(using: .lzma) as Data
    let google = FontSpotter.Google(names: names, letters: letters)
    check((google?.styles.count ?? 0) > 7000, "the letters of all Google Fonts are there: \(google?.styles.count ?? 0) styles")
    check(FontSpotter.Google(names: Data("Inter\t400\n".utf8), letters: letters) == nil && LetterModel(Data("junk".utf8)) == nil, "files that don't belong together are refused")
    let source = FontSource(name: "macOS", rootURL: system.appendingPathComponent("Supplemental")), faces = FontScanner.all(in: source).filter { $0.health == .valid && !$0.family.hasPrefix(".") }
    let cache = root.appendingPathComponent("letters"), clock = ContinuousClock()
    let spotter = FontSpotter(model: model, google: nil, previews: GooglePreviews(folder: root.appendingPathComponent("Previews")), cache: cache)!
    let first = await clock.measure { await spotter.learn(faces) { _ in } }, again = FontSpotter(model: model, google: nil, previews: GooglePreviews(folder: root.appendingPathComponent("Previews")), cache: cache)!, second = await clock.measure { await again.learn(faces) { _ in } }
    print("learned \(faces.count) styles in \(ms(first)), from the cache in \(ms(second))")

    // Dark on light and light on dark, straight and at an angle.
    func picture(_ text: String, _ font: String, _ size: CGFloat, turned: CGFloat, dark: Bool) -> CGImage {
        let c = CGContext(data: nil, width: 1400, height: 700, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(dark ? CGColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1) : CGColor(srgbRed: 0.98, green: 0.95, blue: 0.9, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1400, height: 700))
        c.translateBy(x: 700, y: 350); c.rotate(by: turned * .pi / 180)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil), .init(kCTForegroundColorAttributeName as String): dark ? CGColor(gray: 1, alpha: 1) : CGColor(srgbRed: 0.3, green: 0.1, blue: 0.1, alpha: 1)]))
        let box = CTLineGetBoundsWithOptions(line, .useOpticalBounds); c.textPosition = CGPoint(x: -box.width / 2, y: -box.height / 4); CTLineDraw(line, c)
        return c.makeImage()!
    }
    for (text, font, family, turned, dark) in [("Gallery Nights", "Georgia-Bold", "Georgia", CGFloat(0), false), ("Bring Umbrella", "GillSans-SemiBold", "Gill Sans", 7, true), ("Reading Room", "Baskerville", "Baskerville", -5, false), ("OPEN DAILY", "Futura-Medium", "Futura", 0, true)] {
        let image = picture(text, font, 130, turned: turned, dark: dark), pixels = Pixels(image)!
        var found = FontSpotter.Found()
        let time = await clock.measure { if let line = TextReader.lines(in: image).max(by: { $0.corners.width < $1.corners.width }) { found = await again.find(TextReader.readings(line, pixels, sure: false), families: [:]) } }
        guard case .own(let best)? = found.own.first?.font else { check(false, "“\(text)” is found at all: \(TextReader.lines(in: image).map { l in "\(l.text) \(TextReader.readings(l, pixels).map { "\($0.parts.count) \($0.misfit)" })" })"); continue }
        check(best.family == family && found.own[0].closeness == .same, "“\(text)” is \(family): \(best.fullName) \((found.own[0].distance * 100).rounded() / 100) in \(ms(time))")
        if let r = found.reading { let over = await again.laidOver(.own(best), r, families: [:]); check(over.map { !$0.isEmpty && $0.boundingBox.width > Double(r.width) * 0.5 } ?? false, "and can be laid over the picture") }
    }
    check(TextReader.lines(in: picture("", "Georgia", 50, turned: 0, dark: false)).isEmpty, "an empty picture has no text")

    // Seen from the side: letters lean, and get smaller towards one end.
    let sign = Pixels(picture("RIVER STREET", "Baskerville-Bold", 150, turned: 0, dark: true))!, slanted = Lettering.straight(sign, Corners(CGPoint(x: -100, y: 60), CGPoint(x: 1500, y: -160), CGPoint(x: 1340, y: 860), CGPoint(x: -230, y: 640)), 1400, 700), side = slanted.image(1400, 700)!
    if let to = ProcessInfo.processInfo.environment["FASTFONT_SHOW"], let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: to) as CFURL, "public.png" as CFString, 1, nil) { CGImageDestinationAddImage(d, side, nil); CGImageDestinationFinalize(d) }
    if let line = TextReader.lines(in: side).max(by: { $0.corners.width < $1.corners.width }) {
        let readings = TextReader.readings(line, Pixels(side)!), found = await again.find(readings, families: [:])
        check(readings.contains(where: \.isTilted), "a sign seen from the side is turned to the front")
        if case .own(let best)? = found.own.first?.font { check(best.family == "Baskerville", "and its font is found: \(best.fullName) \((found.own[0].distance * 100).rounded() / 100)") } else { check(false, "and its font is found") }
    } else { check(false, "a sign seen from the side is read") }

    // Letters with an outline have three colours.
    let c = CGContext(data: nil, width: 1200, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(CGColor(srgbRed: 0.1, green: 0.15, blue: 0.8, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1200, height: 400))
    for (key, value) in [(kCTStrokeWidthAttributeName, 9.0), (kCTStrokeWidthAttributeName, 0.0)] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "FLOWERS", attributes: [.init(kCTFontAttributeName as String): CTFontCreateWithName("GillSans-Bold" as CFString, 190, nil), .init(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 0.85, green: 0.1, blue: 0.15, alpha: 1), .init(kCTStrokeColorAttributeName as String): CGColor(gray: 1, alpha: 1), .init(key as String): value]))
        c.textPosition = CGPoint(x: 160, y: 130); CTLineDraw(line, c)
    }
    let outlined = c.makeImage()!
    if let line = TextReader.lines(in: outlined).first, case .own(let best)? = await again.find(TextReader.readings(line, Pixels(outlined)!), families: [:]).own.first?.font { check(best.family == "Gill Sans", "letters with an outline are found too: \(best.fullName)") } else { check(false, "letters with an outline are found too") }

    // Fonts from other shops: known by name, with a link.
    let sold = try Data(contentsOf: folder.appendingPathComponent("sold.txt")), theirs = try NSData(contentsOf: folder.appendingPathComponent("sold.letters.xz")).decompressed(using: .lzma) as Data
    let shops = FontSpotter.Elsewhere(names: sold, letters: theirs)
    check((shops?.fonts.count ?? 0) > 2000 && shops!.fonts.allSatisfy { $0.page.scheme == "https" }, "fonts from other shops are there, each with its page: \(shops?.fonts.count ?? 0)")
    check(FontSpotter.Offer(name: "Campaign Serif SemiBold Italic", shop: "A")?.page.absoluteString == "https://fonts.adobe.com/fonts?query=Campaign%20Serif" && FontSpotter.Offer(name: "Bold", shop: "Dbold")?.page.absoluteString == "https://www.dafont.com/bold.font" && FontSpotter.Offer(name: "x", shop: "Z") == nil, "the links lead to the family")
    // One of them, known only by some of its letters: Georgia, as if it were sold.
    let known = Set("GaleryNihts".compactMap { FontShapes.place[$0] }), whole = FontIndex.entry(CTFontCreateWithName("Georgia-Bold" as CFString, 200, nil), LetterModel(model)!)
    var some = [UInt8](whole); for l in FontShapes.letters.indices where !known.contains(l) { for k in 0..<FontIndex.one { some[l * FontIndex.one + k] = 0 } }
    let other = FontSpotter(model: model, google: nil, elsewhere: FontSpotter.Elsewhere(names: Data("Village Serif Bold\tA\n".utf8), letters: Data(some)), previews: GooglePreviews(folder: root.appendingPathComponent("Previews")), cache: root.appendingPathComponent("letters-2"))!
    let shown = picture("Gallery Nights", "Georgia-Bold", 130, turned: 0, dark: false)
    if let line = TextReader.lines(in: shown).first { let found = await other.find(TextReader.readings(line, Pixels(shown)!), families: [:]); check(found.elsewhere.first?.closeness == .same, "a font from a shop is recognised by the letters that are known: \((found.elsewhere.first?.distance ?? 9) * 100)") }
}
