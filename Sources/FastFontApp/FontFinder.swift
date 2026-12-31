import AppKit
import FastFontCore
import SwiftUI
import UniformTypeIdentifiers

/// Finds the font in a picture: takes the picture, lets the text in it be chosen, and keeps what was found.
@MainActor @Observable
final class FontFinder {
    static let shared = FontFinder()

    struct Picture: @unchecked Sendable { let image: CGImage, pixels: Pixels, id = UUID() }
    private(set) var picture: Picture?
    private(set) var lines: [TextReader.Line] = []
    /// The line that is being looked at. A frame drawn by hand counts as one too.
    private(set) var chosen: TextReader.Line?
    /// The text of the line, which can be corrected.
    var text = "" { didSet { if text != oldValue, text != chosen?.text { retype() } } }
    private(set) var isReading = false
    private(set) var isSearching = false
    private(set) var found: FontSpotter.Found?
    /// How many fonts of this Mac it knows by now, from 0 to 1. Nothing when it knows them all.
    private(set) var learning: Double?
    private(set) var took = 0.0
    var problem: String?
    /// The chosen text cut out of the picture and made straight.
    private(set) var cut: CGImage?
    /// The font under the pointer, laid over it.
    private(set) var over: (font: FontSpotter.Font, path: CGPath)?
    @ObservationIgnored private var laying: Task<Void, Never>?

    @ObservationIgnored private var spotter: FontSpotter?
    @ObservationIgnored private var making: Task<FontSpotter?, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var teaching: Task<Void, Never>?
    @ObservationIgnored private var system: [FontFace]?
    @ObservationIgnored private var learned = -1

    private static let resources = Bundle.main.resourceURL?.appendingPathComponent("Finder", isDirectory: true)
    private func ready() async -> FontSpotter? {
        if let spotter { return spotter }
        // The first picture and learning the fonts can ask at the same time. Both have to get the same one, or what one of them learns is lost.
        if let making { return await making.value }
        guard let folder = Self.resources else { return nil }
        let previews = GoogleFonts.shared.previews, cache = Place.cache.appendingPathComponent("Letters-1")
        let task = Task.detached(priority: .userInitiated) { () -> FontSpotter? in
            guard let model = try? Data(contentsOf: folder.appendingPathComponent("letters.model")) else { return nil }
            let names = try? Data(contentsOf: folder.appendingPathComponent("google.txt")), letters = (try? NSData(contentsOf: folder.appendingPathComponent("google.letters.xz"))).flatMap { try? $0.decompressed(using: .lzma) as Data }
            let offers = try? Data(contentsOf: folder.appendingPathComponent("sold.txt")), theirs = (try? NSData(contentsOf: folder.appendingPathComponent("sold.letters.xz"))).flatMap { try? $0.decompressed(using: .lzma) as Data }
            return FontSpotter(model: model, google: names.flatMap { n in letters.flatMap { FontSpotter.Google(names: n, letters: $0) } }, elsewhere: offers.flatMap { n in theirs.flatMap { FontSpotter.Elsewhere(names: n, letters: $0) } }, previews: previews, cache: cache)
        }
        making = task; spotter = await task.value; making = nil
        return spotter
    }

    /// The page is open: gets to know the fonts of the library, so that the first picture doesn't have to wait for it.
    func open() {
        guard teaching == nil, Library.shared.isLoaded, learned != Library.shared.fonts.faces.count else { return }
        teaching = Task {
            defer { teaching = nil }
            await GoogleFonts.shared.open()
            guard let spotter = await ready() else { return }
            if system == nil { system = await Task.detached(priority: .utility) { Self.systemFonts() }.value }
            let library = Library.shared.fonts.faces, active = Library.shared.active, all = (system ?? []) + library.filter { active.contains($0.fileID) } + library.filter { !active.contains($0.fileID) }
            learned = library.count
            let late = Task { try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled, learning == nil { learning = 0 } }
            await spotter.learn(all) { part in Task { @MainActor in let f = FontFinder.shared; if part >= 1 { f.learning = nil } else if let now = f.learning, part - now > 0.01 { f.learning = part } } }
            late.cancel(); learning = nil
            // A picture that was looked at before all fonts were known gets a second look, also one that is being looked at right now.
            if chosen != nil, !isReading { search() }
        }
    }
    /// What macOS brings along. It isn't in the library, but many pictures show one of these.
    static let macOS = UUID(uuidString: "00000000-0000-0000-0000-00000000AAAA")!
    nonisolated private static func systemFonts() -> [FontFace] {
        let source = FontSource(id: macOS, name: "macOS", rootURL: URL(fileURLWithPath: "/System/Library/Fonts", isDirectory: true))
        return FontScanner.all(in: source).filter { $0.health == .valid && !$0.family.hasPrefix(".") }
    }
    static func isSystem(_ f: FontFace) -> Bool { f.sourceID == macOS }

    // MARK: Taking a picture

    static let kinds: [UTType] = [.image]
    static func isPicture(_ url: URL) -> Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true || url.pathExtension.lowercased() == "pdf" }

    func take(_ url: URL) {
        show { try? Self.load(url) }
    }
    func take(_ image: NSImage) {
        var r = CGRect(origin: .zero, size: image.size)
        guard let c = image.bestRepresentation(for: r, context: nil, hints: nil).flatMap({ rep in rep.pixelsWide > 0 ? rep.cgImage(forProposedRect: nil, context: nil, hints: nil) : nil }) ?? image.cgImage(forProposedRect: &r, context: nil, hints: nil) else { problem = String(localized: "This isn’t a picture FastFont can read."); return }
        take(c)
    }
    func take(_ image: CGImage) { let box = Raw(image: image); show { Self.small(box.image).map(Raw.init) } }
    private struct Raw: @unchecked Sendable { let image: CGImage }

    /// Turned the way the camera was held, and no bigger than needed.
    nonisolated private static func load(_ url: URL) throws -> Raw? {
        if url.pathExtension.lowercased() == "pdf" {
            guard let page = CGPDFDocument(url as CFURL)?.page(at: 1) else { return nil }
            let box = page.getBoxRect(.cropBox), scale = min(2600 / max(box.width, box.height, 1), 4)
            guard let c = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height)); c.scaleBy(x: scale, y: scale); c.translateBy(x: -box.minX, y: -box.minY); c.drawPDFPage(page)
            return c.makeImage().map(Raw.init)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 4000] as CFDictionary).map(Raw.init)
    }
    nonisolated private static func small(_ image: CGImage) -> CGImage? {
        let big = max(image.width, image.height); guard big > 4000 else { return image }
        let s = 4000 / Double(big)
        guard let c = CGContext(data: nil, width: Int(Double(image.width) * s), height: Int(Double(image.height) * s), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high; c.draw(image, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        return c.makeImage()
    }

    private func show(_ get: @escaping @Sendable () -> Raw?) {
        work?.cancel(); problem = nil; isReading = true; isSearching = false
        Browser.shared.go(.finder)
        open()
        work = Task {
            let got = await Task.detached(priority: .userInitiated) { () -> (Picture, [TextReader.Line])? in
                guard let image = get()?.image, image.width > 7, image.height > 7, let pixels = Pixels(image) else { return nil }
                return (Picture(image: image, pixels: pixels), TextReader.lines(in: image))
            }.value
            guard !Task.isCancelled else { return }
            isReading = false
            guard let got else { problem = String(localized: "This isn’t a picture FastFont can read."); return }
            picture = got.0; lines = got.1; found = nil; over = nil
            // The biggest line is most likely the one that is meant.
            if let first = Self.main(lines) { choose(first) } else { chosen = nil; text = "" }
        }
    }
    static func main(_ lines: [TextReader.Line]) -> TextReader.Line? {
        func size(_ l: TextReader.Line) -> Double { l.corners.height * l.corners.width.squareRoot() * (l.text.filter(\.isLetter).count > 1 ? 1 : 0.4) }
        return lines.max { size($0) < size($1) }
    }
    func clear() { work?.cancel(); picture = nil; lines = []; chosen = nil; text = ""; found = nil; problem = nil; isReading = false; isSearching = false; over = nil; cut = nil }

    // MARK: Which text

    func choose(_ line: TextReader.Line) {
        chosen = line; isTyped = false; text = line.text; found = nil; over = nil
        search(); cutOut(line)
    }
    private func cutOut(_ line: TextReader.Line) {
        guard let picture else { return }
        Task {
            let made = await Task.detached(priority: .userInitiated) { Lettering.cutting(picture.pixels, line.corners).map(Raw.init) }.value
            if chosen?.corners == line.corners, found == nil { cut = made?.image }
        }
    }
    /// Shows a font over the letters of the picture, or takes it away again.
    func lay(_ font: FontSpotter.Font?) {
        laying?.cancel()
        guard let font, let reading = found?.reading, let spotter else { over = nil; return }
        laying = Task {
            let path = await spotter.laidOver(font, reading, families: GoogleFonts.shared.byName)
            var shift = CGAffineTransform(translationX: -reading.middle.minX, y: -reading.middle.minY)
            if !Task.isCancelled { over = path.flatMap { $0.copy(using: &shift) }.map { (font, $0) } }
        }
    }
    /// Whether somebody corrected the text. Then nothing else is tried.
    private(set) var isTyped = false
    /// A frame drawn by hand. What it says is read again, and can be typed if that doesn't work.
    func frame(_ r: CGRect) {
        guard let picture, r.width > 6, r.height > 6 else { return }
        work?.cancel(); isReading = true; found = nil
        let frame = TextReader.Line(text: "", corners: Corners(r)); chosen = frame; text = ""; isTyped = false; over = nil; cutOut(frame)
        work = Task {
            let image = Raw(image: picture.image)
            let part = await Task.detached(priority: .userInitiated) { () -> TextReader.Line? in
                guard let cut = image.image.cropping(to: r.integral), let best = await FontFinder.main(TextReader.lines(in: cut)) else { return nil }
                func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + r.integral.minX, y: p.y + r.integral.minY) }
                return TextReader.Line(text: best.text, corners: Corners(at(best.corners.a), at(best.corners.b), at(best.corners.c), at(best.corners.d)), trust: best.trust, others: best.others)
            }.value
            guard !Task.isCancelled else { return }
            isReading = false
            if let part { choose(part) }
        }
    }
    private func retype() {
        guard var line = chosen else { return }
        line.text = text; line.others = []; chosen = line; isTyped = true
        work?.cancel()
        guard text.contains(where: { !$0.isWhitespace }) else { found = nil; isSearching = false; return }
        work = Task { try? await Task.sleep(for: .milliseconds(350)); if !Task.isCancelled { search() } }
    }

    // MARK: Finding

    func search() {
        guard let picture, let line = chosen, line.text.contains(where: { !$0.isWhitespace }) else { return }
        work?.cancel(); isSearching = true; problem = nil
        let sure = isTyped, families = GoogleFonts.shared.byName, begun = Date()
        work = Task {
            guard let spotter = await ready() else { isSearching = false; problem = String(localized: "The font finder can’t be opened. Install FastFont again."); return }
            let readings = await Task.detached(priority: .userInitiated) { TextReader.readings(line, picture.pixels, sure: sure) }.value
            guard !Task.isCancelled else { return }
            let new = await spotter.find(readings, families: families)
            guard !Task.isCancelled else { return }
            found = new; isSearching = false; took = Date().timeIntervalSince(begun); over = nil
            // Straightened as well as it was for the letters, so that a font can be laid over it.
            if let reading = new.reading { let made = await Task.detached(priority: .userInitiated) { reading.strip(picture.pixels)?.cropping(to: reading.middle).map(Raw.init) }.value; if !Task.isCancelled, let made { cut = made.image } }
        }
    }
    /// For tests: until everything is done.
    func settled() async { while true { let now = work; await now?.value; if now == work, teaching == nil { return }; await teaching?.value } }

    // MARK: What was found

    /// The same letters as in the picture, from both sides.
    var best: [FontSpotter.Match] { ((found?.own ?? []) + (found?.google ?? []) + (found?.elsewhere ?? [])).filter { $0.closeness < .similar } }
    var isSure: Bool { best.contains { $0.closeness == .same } }

    func item(_ font: FontSpotter.Font) -> BrowserItem? {
        switch font {
        case .own(let f): return Library.shared.fonts.byFamily[f.familyKey].map { .fonts(FontEntry($0, active: Library.shared.active)) }
        case .google(let name, _): return GoogleFonts.shared.byName[name].map(BrowserItem.google)
        case .offer: return nil
        }
    }

    // MARK: Asking somewhere else

    /// As a file, for dragging it into a website.
    func file() -> URL? {
        guard let cut else { return nil }
        let folder = Place.cache.appendingPathComponent("Pictures", isDirectory: true), url = folder.appendingPathComponent((text.isEmpty ? "Font" : String(text.filter { $0.isLetter || $0.isNumber }.prefix(30))) + ".png")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, cut, nil)
        return CGImageDestinationFinalize(d) ? url : nil
    }
}
