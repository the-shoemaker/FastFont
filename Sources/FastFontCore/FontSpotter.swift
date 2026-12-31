import CoreGraphics
import CoreText
import Foundation

/// Finds the font of a line of text in a picture, among the fonts on this Mac and all Google Fonts. Everything happens on this Mac.
public actor FontSpotter {
    /// The letters of all Google Fonts, as they came with the app.
    public struct Google: Sendable {
        public let styles: [(family: String, style: String)]
        let index: FontIndex
        public init?(names: Data, letters: Data) {
            styles = String(decoding: names, as: UTF8.self).split(separator: "\n").compactMap { let p = $0.split(separator: "\t"); return p.count == 2 ? (String(p[0]), String(p[1])) : nil }
            index = FontIndex(letters)
            guard index.count == styles.count, !styles.isEmpty else { return nil }
        }
    }
    /// Fonts that are sold or offered elsewhere. Their letters were learned from pictures, so they can be named and linked to, but not shown.
    public struct Elsewhere: Sendable {
        public let fonts: [Offer]
        let index: FontIndex
        public init?(names: Data, letters: Data) {
            fonts = String(decoding: names, as: UTF8.self).split(separator: "\n").compactMap { let p = $0.split(separator: "\t"); return p.count == 2 ? Offer(name: String(p[0]), shop: String(p[1])) : nil }
            index = FontIndex(letters, isPartial: true)
            guard index.count == fonts.count, !fonts.isEmpty else { return nil }
        }
    }
    public struct Offer: Hashable, Sendable {
        public let name: String, shop: String, page: URL
        /// `shop`: A for Adobe Fonts, C for Creative Fabrica, D and the page's name for DaFont.
        init?(name: String, shop: String) {
            var c: URLComponents
            switch shop.first {
            case "A": self.shop = "Adobe Fonts"; c = URLComponents(string: "https://fonts.adobe.com/fonts")!; c.queryItems = [URLQueryItem(name: "query", value: Self.family(name))]
            case "C": self.shop = "Creative Fabrica"; c = URLComponents(string: "https://www.creativefabrica.com/search/")!; c.queryItems = [URLQueryItem(name: "query", value: Self.family(name))]
            case "D": self.shop = "DaFont"; c = URLComponents(string: "https://www.dafont.com")!; c.path = "/\(shop.dropFirst()).font"
            default: return nil
            }
            guard let u = c.url else { return nil }
            self.name = name; page = u
        }
        /// The name without its weight, as shops list it.
        static func family(_ name: String) -> String {
            var words = name.split(separator: " ").map(String.init)
            let styles: Set = ["regular", "italic", "oblique", "bold", "semibold", "demibold", "extrabold", "ultrabold", "light", "extralight", "ultralight", "thin", "hairline", "medium", "black", "heavy", "book", "roman", "normal", "demi", "semi", "extra", "ultra", "extlight", "blk", "bd", "lt", "rg", "md"]
            while words.count > 1, styles.contains(words.last!.lowercased()) { words.removeLast() }
            return words.joined(separator: " ")
        }
    }
    public enum Font: Hashable, Sendable { case own(FontFace), google(family: String, style: String), offer(Offer) }
    public struct Match: Sendable, Identifiable {
        public let font: Font, distance: Double
        /// Other styles of the same family that come close, best first.
        public var more: [Font] = []
        public var id: Font { font }
        /// How sure it is that this is the font, by what is usual for right and wrong ones.
        public enum Closeness: Int, Sendable, Comparable { case same, near, similar; public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue } }
        public fileprivate(set) var closeness = Closeness.similar
    }
    public struct Found: Sendable {
        public var own: [Match] = [], google: [Match] = [], elsewhere: [Match] = []
        /// The way of cutting out the letters that led to it, for laying a font over the picture.
        public var reading: Lettering?
        public var isEmpty: Bool { own.isEmpty && google.isEmpty && elsewhere.isEmpty }
    }
    /// Measured with 1,200 pictures of known fonts. "Same" was said for 1 to 2 of 100 fonts that aren't at Google and only look like one from there, "near" for 9 of 100.
    static let sameBelow = 0.6, nearBelow = 1.2
    /// Next to one that fits this much better, a font only looks alike.
    static let clearlyBetter = 0.25
    /// Up to here a font can be the likely one because all others are much further away.
    static let leadBelow = 5.0, lettersForLead = 5
    /// Two letters are the same in many fonts.
    static let lettersForSure = 3

    /// Their letters are known less exactly, and nothing can be looked at more closely. So it takes more to be sure, and what is close counts a little closer.
    static let offerSame = 0.5, offerNear = 0.9, offerScale = 0.9

    private let matcher: FontMatcher, google: Google?, elsewhere: Elsewhere?, previews: GooglePreviews, cache: URL
    private var own = FontIndex(), faces: [FontFace] = [], places: [String: Int] = [:]

    /// `cache`: where the letters of the fonts on this Mac are kept.
    public init?(model: Data, google: Google?, elsewhere: Elsewhere? = nil, previews: GooglePreviews, cache: URL) {
        guard let m = LetterModel(model) else { return nil }
        matcher = FontMatcher(m); self.google = google; self.elsewhere = elsewhere; self.previews = previews; self.cache = cache
    }

    // MARK: The fonts on this Mac

    private static func key(_ f: FontFace) -> String { "\(f.styleKey)|\(f.size)|\(f.faceIndex)" }
    private struct Kept { static let magic = Data("FFOL1\n".utf8) }

    /// Learns fonts it doesn't know yet. The first time that takes a while for a big library, later only what is new.
    public func learn(_ all: [FontFace], progress: @escaping @Sendable (Double) -> Void) async {
        var seen = Set<String>(); let wanted = all.filter { ($0.health == .valid || $0.health == .warning) && ($0.scripts.isEmpty || $0.scripts.contains("Latin")) && seen.insert(Self.key($0)).inserted }
        if places.isEmpty, let kept = try? Data(contentsOf: cache, options: .mappedIfSafe), kept.starts(with: Kept.magic) {
            // The names, a line with a dot, then the letters.
            let body = kept.dropFirst(Kept.magic.count)
            if let end = body.range(of: Data("\n.\n".utf8)) {
                let names = String(decoding: body[body.startIndex..<end.lowerBound], as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false), index = FontIndex(Data(body[end.upperBound...]))
                if index.count == names.count { own = index; for (i, n) in names.enumerated() { places[String(n)] = i } }
            }
        }
        let missing = wanted.filter { places[Self.key($0)] == nil }
        if !missing.isEmpty {
            // What isn't there any more goes, or the file would only ever grow.
            let still = Set(wanted.map(Self.key)); var names: [String] = [], bytes = Data(capacity: wanted.count * FontIndex.stride)
            for (name, i) in places.sorted(by: { $0.value < $1.value }) where still.contains(name) { names.append(name); bytes.append(own.entry(i)) }
            own = FontIndex(bytes); places = Dictionary(names.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            // Every file is opened once, however many styles are in it. The order is that of the list, so what matters most can go first.
            var order: [String] = [], byFile: [String: [FontFace]] = [:]
            for f in missing { if byFile[f.path] == nil { order.append(f.path) }; byFile[f.path, default: []].append(f) }
            let files = order.map { byFile[$0]! }, model = matcher.model; var from = 0, kept = Date()
            // In parts: what is known can be searched right away, and nothing is lost when the app quits.
            while from < files.count, !Task.isCancelled {
                let part = Array(files[from..<min(files.count, from + 400)]), before = from; from += part.count
                let made = await withCheckedContinuation { (done: CheckedContinuation<[(String, Data)], Never>) in
                    DispatchQueue.global(qos: .userInitiated).async {
                        let lock = NSLock(); nonisolated(unsafe) var parts: [(String, Data)] = [], count = 0
                        DispatchQueue.concurrentPerform(iterations: part.count) { i in autoreleasepool {
                            let list = part[i], fonts = (CTFontManagerCreateFontDescriptorsFromURL(list[0].url as CFURL) as? [CTFontDescriptor]) ?? []
                            let new = list.map { f in (Self.key(f), fonts.indices.contains(f.faceIndex) ? FontIndex.entry(CTFontCreateWithFontDescriptor(fonts[f.faceIndex], FontShapes.em, nil), model) : Data(count: FontIndex.stride)) }
                            lock.lock(); parts += new; count += 1; let now = count, tells = now % 50 == 0; lock.unlock()
                            if tells { progress(min(0.999, Double(before + now) / Double(files.count))) }
                        } }
                        done.resume(returning: parts)
                    }
                }
                for (name, d) in made { places[name] = names.count; names.append(name); bytes.append(d) }
                own = FontIndex(bytes); faces = wanted
                if from >= files.count || Date().timeIntervalSince(kept) > 5 { kept = Date(); keep(names, bytes) }
            }
            if from < files.count { return keep(names, bytes) }
        }
        faces = wanted
        progress(1)
    }
    private func keep(_ names: [String], _ bytes: Data) {
        var file = Kept.magic; file.append(Data(names.joined(separator: "\n").utf8)); file.append(Data("\n.\n".utf8)); file.append(bytes)
        try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true); try? file.write(to: cache, options: .atomic)
    }
    public var knows: Int { faces.count }

    // MARK: Finding

    /// `families`: what Google has today. Fonts that are gone from there aren't offered.
    public func find(_ readings: [Lettering], families: [String: GoogleFamily], limit: Int = 12) async -> Found {
        guard !readings.isEmpty else { return Found() }
        var at = [Int?](repeating: nil, count: own.count); for (i, f) in faces.enumerated() { if let p = places[Self.key(f)] { at[p] = i } }
        let hits = matcher.search(readings, in: [own, google?.index ?? FontIndex(), elsewhere?.index ?? FontIndex()])
        guard !Task.isCancelled else { return Found() }
        let few = FontMatcher.promising(hits, readings), all = google?.styles ?? [], faces = faces
        func family(_ h: FontMatcher.Hit) -> String? { h.index == 2 ? nil : h.index == 0 ? at[h.font].map { "o:" + faces[$0].familyKey } : families[all[h.font].family] != nil ? "g:" + all[h.font].family : nil }
        // The best styles of the best families, from both sides.
        var styles: [String: Int] = [:], counts = ["o": 0, "g": 0], chosen: [(hit: FontMatcher.Hit, family: String)] = []
        for h in hits {
            guard let f = family(h) else { continue }
            let side = String(f.prefix(1)); let n = styles[f] ?? 0
            if n == 0 { guard counts[side]! < 40 else { continue }; counts[side]! += 1 } else if n >= 3 { continue }
            styles[f] = n + 1; chosen.append((h, f))
            if counts["o"]! >= 40, counts["g"]! >= 40, chosen.count > 200 { break }
        }
        // Now with the fonts themselves. Google's come over the net with only these letters, and without a connection the index has to do.
        let text = Self.letters(few), wanted = chosen.enumerated().filter { $0.element.hit.index == 1 }.compactMap { i, c in families[all[c.hit.font].family].map { (i, $0, all[c.hit.font].style) } }
        let loaded = await previews.fonts(for: wanted.map { ($0.1, $0.2) }, letters: text)
        guard !Task.isCancelled else { return Found() }
        var fonts: [Int: LoadedFont] = [:]; for (k, w) in wanted.enumerated() { fonts[w.0] = loaded[k] }
        let matcher = matcher, got = fonts, places = at, picked = chosen
        let distances = await withCheckedContinuation { (done: CheckedContinuation<[(Double, Bool)], Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let lock = NSLock(); nonisolated(unsafe) var out = picked.map { ($0.hit.distance, false) }
                DispatchQueue.concurrentPerform(iterations: picked.count) { i in autoreleasepool {
                    let h = picked[i].hit, d = h.index == 0 ? places[h.font].flatMap { FontRenderer.descriptor(faces[$0]) } : got[i]?.descriptor
                    guard let d else { return }
                    let v = matcher.distance(few, CTFontCreateWithFontDescriptor(d, FontShapes.em, nil)); lock.lock(); out[i] = (v, true); lock.unlock()
                } }
                done.resume(returning: out)
            }
        }
        var found = Found(reading: few.first), groups: [String: [(Font, Double, Bool)]] = [:]
        for (i, c) in chosen.enumerated() { groups[c.family, default: []].append((c.hit.index == 0 ? .own(faces[at[c.hit.font]!]) : .google(family: all[c.hit.font].family, style: all[c.hit.font].style), distances[i].0, distances[i].1)) }
        let offers = elsewhere?.fonts ?? [], sold = hits.lazy.filter { $0.index == 2 && $0.distance < 50 }.prefix(12).map { ($0.distance * Self.offerScale, offers[$0.font]) }
        let best = min(distances.map(\.0).min() ?? .infinity, sold.first?.0 ?? .infinity), letters = few.first?.parts.count ?? 0
        for (key, list) in groups {
            let list = list.sorted { $0.1 < $1.1 }, d = list[0].1; var m = Match(font: list[0].0, distance: d, more: list.dropFirst().filter { $0.1 < Self.nearBelow }.map(\.0))
            // Without the font itself, which has to come over the net, only its description was compared. That isn't enough to be sure.
            m.closeness = d < Self.sameBelow && d < best + Self.clearlyBetter && letters >= Self.lettersForSure && list[0].2 ? .same : d < Self.nearBelow ? .near : .similar
            if key.hasPrefix("o:") { found.own.append(m) } else { found.google.append(m) }
        }
        // Families with the same letters, such as Inter and Inter Tight, can't be told apart by them. Then the better known one goes first.
        func inOrder(_ list: [Match]) -> [Match] {
            func fame(_ m: Match) -> Int { if case .google(let f, _) = m.font { families[f]?.popularity ?? .max } else { 0 } }
            var list = list.sorted { $0.distance < $1.distance }
            if let first = list.first { let ties = list.prefix { $0.distance < first.distance + 0.05 }.count; list = list.prefix(ties).sorted { fame($0) < fame($1) } + list.dropFirst(ties) }
            return Array(list.prefix(limit))
        }
        // Somebody who has the font doesn't need to be told where to get it.
        func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let had = Set(hits.lazy.filter { $0.index == 0 }.prefix(400).compactMap { h in at[h.font].map { plain(faces[$0].family) } })
        for (d, o) in sold where !had.contains(plain(Offer.family(o.name))) && !had.contains(plain(o.name)) {
            var m = Match(font: .offer(o), distance: d)
            m.closeness = d < best + Self.clearlyBetter && letters >= Self.lettersForSure ? d < Self.offerSame ? .same : d < Self.offerNear ? .near : .similar : .similar
            found.elsewhere.append(m)
        }
        found.own = inOrder(found.own); found.google = inOrder(found.google)
        // On a sign or a worn package no font fits exactly. But when one fits much better than every other family, that says enough.
        func start(_ m: Match) -> String { let n = switch m.font { case .own(let f): f.family; case .google(let f, _): f; case .offer(let o): o.name }; return String(plain(n).prefix(6)) }
        let field = (found.own + found.google + found.elsewhere).sorted { $0.distance < $1.distance }
        if letters >= Self.lettersForLead, let first = field.first, first.closeness == .similar, first.distance < Self.leadBelow, let next = field.first(where: { start($0) != start(first) }), next.distance - first.distance > first.distance * 0.25 + 0.15 {
            if let i = found.own.firstIndex(where: { $0.id == first.id }) { found.own[i].closeness = .near } else if let i = found.google.firstIndex(where: { $0.id == first.id }) { found.google[i].closeness = .near }
        }
        return found
    }
    /// A found font laid over the line it was found for.
    public func laidOver(_ font: Font, _ reading: Lettering, families: [String: GoogleFamily]) async -> CGPath? {
        switch font {
        case .own(let f): return FontRenderer.descriptor(f).flatMap { FontMatcher.laidOver(reading, CTFontCreateWithFontDescriptor($0, FontShapes.em, nil)) }
        case .offer: return nil
        case .google(let name, let style):
            guard let f = families[name], let font = await previews.fonts(for: [(f, style)], letters: Self.letters([reading]))[0] else { return nil }
            return FontMatcher.laidOver(reading, CTFontCreateWithFontDescriptor(font.descriptor, FontShapes.em, nil))
        }
    }
    /// All letters that may have been meant, so that a font can be tried with each.
    static func letters(_ readings: [Lettering]) -> String {
        let all = Set(readings.flatMap { $0.parts.flatMap { FontMatcher.plain($0.text) } })
        return String((all.union(all.flatMap(FontMatcher.maybe))).sorted())
    }
}
