import Accelerate
import CoreGraphics
import CoreText
import Foundation

/// Turns the shape of a letter into the 32 numbers in which fonts differ most and photographs least, and roughly back again.
/// Learned from the letters of all Google Fonts and from photographed text.
public struct LetterModel: Sendable {
    struct Letter: Sendable { let to: [Float], middle: [Float], step: [Float], back: [Float], base: [Float] }
    public static let size = 32
    static let field = GlyphShape.side * GlyphShape.side
    let letters: [Letter]

    public init?(_ data: Data) {
        var at = 0
        let d = [UInt8](data)
        func int() -> Int { defer { at += 4 }; return at + 4 <= d.count ? Int(d[at]) | Int(d[at + 1]) << 8 | Int(d[at + 2]) << 16 | Int(d[at + 3]) << 24 : -1 }
        func floats(_ n: Int) -> [Float] { (0..<n).map { _ in Float(bitPattern: UInt32(truncatingIfNeeded: int())) } }
        func rows(_ n: Int, _ m: Int) -> [Float] { let scale = floats(n); defer { at += n * m }; return at + n * m <= d.count ? (0..<(n * m)).map { Float(Int8(bitPattern: d[at + $0])) * scale[$0 / m] } : [] }
        guard d.starts(with: Array("FFLM1".utf8)) else { return nil }
        at = 8
        let n = int(), k = int(), side = int()
        guard n == FontShapes.letters.count, k == Self.size, side == GlyphShape.side, d.count == 20 + n * (4 + 2 * k * Self.field + 16 * k + 4 * Self.field) else { return nil }
        var all: [Letter] = []
        for c in FontShapes.letters {
            guard int() == Int(c.unicodeScalars.first!.value) else { return nil }
            all.append(Letter(to: rows(k, Self.field), middle: floats(k), step: floats(k), back: rows(k, Self.field), base: floats(Self.field)))
        }
        letters = all
    }

    func numbers(_ ink: [UInt8], _ letter: Int) -> [Float] {
        let l = letters[letter]
        var x = [Float](repeating: 0, count: Self.field), y = [Float](repeating: 0, count: Self.size)
        vDSP.convertElements(of: ink, to: &x); vDSP.multiply(1 / 255, x, result: &x)
        vDSP_mmul(l.to, 1, x, 1, &y, 1, vDSP_Length(Self.size), 1, vDSP_Length(Self.field))
        return y
    }
}

/// The letters of many fonts in a form that can be searched in a moment, about 1.5 KB for each style.
public struct FontIndex: Sendable {
    static let codes = LetterModel.size / 2, one = codes + 5
    /// Bytes for one font.
    public static let stride = FontShapes.letters.count * one
    public private(set) var bytes: Data
    public var count: Int { bytes.count / Self.stride }
    /// Fonts that are only known from pictures. A letter that is missing just wasn't in any of them.
    let isPartial: Bool
    public init(_ bytes: Data = Data(), isPartial: Bool = false) { self.bytes = bytes.count % Self.stride == 0 ? bytes : Data(); self.isPartial = isPartial }

    func entry(_ i: Int) -> Data { let from = bytes.startIndex + i * Self.stride; return bytes[from..<(from + Self.stride)] }

    /// What is kept about a font. Letters it doesn't have stay empty.
    public static func entry(_ font: CTFont, _ model: LetterModel) -> Data {
        var out = [UInt8](repeating: 0, count: stride)
        let font = CTFontCreateCopyWithAttributes(font, FontShapes.em, nil, nil)
        for (i, c) in FontShapes.letters.enumerated() {
            guard let d = FontShapes.draw(font, c) else { continue }
            let l = model.letters[i], y = model.numbers(d.shape.ink, i), at = i * one
            for k in 0..<LetterModel.size { out[at + k / 2] |= UInt8(min(15, max(0, ((y[k] - l.middle[k]) / l.step[k] + 7.5).rounded()))) << (k % 2 == 0 ? 0 : 4) }
            func small(_ v: Double, _ least: Double) -> UInt8 { UInt8(min(255, max(least, (v * 100).rounded()))) }
            out[at + codes] = small(d.left + 0.6, 0); out[at + codes + 1] = small(d.bottom + 1, 0); out[at + codes + 2] = small(d.width, 1); out[at + codes + 3] = small(d.height, 1); out[at + codes + 4] = small(d.advance, 0)
        }
        return Data(out)
    }
    struct Place { var left, bottom, width, height, advance: Float
        init?(_ p: UnsafePointer<UInt8>) {
            guard p[2] > 0 else { return nil }
            left = Float(p[0]) / 100 - 0.6; bottom = Float(p[1]) / 100 - 1; width = Float(p[2]) / 100; height = Float(p[3]) / 100; advance = Float(p[4]) / 100
        }
    }
}

public struct FontMatcher: Sendable {
    public let model: LetterModel
    public init(_ model: LetterModel) { self.model = model }

    /// A font and how far its letters are from those in the picture: 0 is the same, 8 has nothing to do with it.
    public struct Hit: Sendable { public var index: Int, font: Int, distance: Double, reading: Int }

    // Tuned with 450 pictures of text whose fonts are known.
    public struct Knobs: Sendable { public init() {}
        var cap = 8.0, aspect = 30.0, metric = 600.0, other = 1.0, group = 90.0, groupAspect = 30.0, groupWeight = 0.8, spacing = 60.0, raw = 0.0, farOther = 1.5, narrow = 15.0, narrowTilted = 3.0, tilt = 0.1, unknown = 0.6, misfit = 3.0, uneven = 2.0
        /// How much narrower all letters are together, given how much they are on average. One or two letters say little about that.
        func narrow(a: Double, _ letters: Int, _ tilted: Bool) -> Double { let k = tilted ? narrowTilted : narrow; return letters < 3 && !tilted ? 0 : min(max(a * aspect / (aspect + k), -0.8), 0.8) }
    }
    public var knobs = Knobs()

    /// Letters from other alphabets that look the same.
    private static let twins = Dictionary(uniqueKeysWithValues: zip("АВЕКМНОРСТХУІаеорсухіİıМΑΒΕΖΗΙΚΝΟΡΤΥΧο", "ABEKMHOPCTXYIaeopcyxiIiMABEZHIKNOPTYXo").reduce(into: [Character: Character]()) { $0[$1.0] = $1.1 }.map { ($0, $1) })
    /// Letters that are easily read as each other.
    private static let alike: [Character: [(Character, Bool)]] = {
        var all: [Character: [(Character, Bool)]] = [:]
        func add(_ a: Character, _ b: Character, _ near: Bool) { if a != b, !(all[a] ?? []).contains(where: { $0.0 == b }) { all[a, default: []].append((b, near)) } }
        for g in ["cC", "oO0", "sS", "vV", "wW", "xX", "zZ", "uU", "kK", "pP", "Il1i!", "jJ", "yY", "5S", "8B", "mM", "tT", "fF"] { for a in g { for b in g { add(a, b, true) } } }
        // Some fonts mix small and capital letters.
        for (a, b) in zip("abcdefghijklmnopqrstuvwxyz", "ABCDEFGHIJKLMNOPQRSTUVWXYZ") { add(a, b, false); add(b, a, false) }
        return all
    }()
    /// The letter itself and what it could be instead, with what that costs.
    private func ways(_ c: Character) -> [(Character, Double)] { [(c, 0)] + (Self.alike[c] ?? []).map { ($0.0, $0.1 ? knobs.other : knobs.farOther) } }
    static func maybe(_ c: Character) -> [Character] { (alike[c] ?? []).map(\.0) }
    /// A big O next to a small t is read as a small one. In letters that touch, nothing but trying helps.
    private static func spellings(_ t: [Character]) -> [[Character]] {
        [t] + t.indices.filter { "cCoOsSvVwWxXzZuUkKpP".contains(t[$0]) }.prefix(4).map { i in var n = t; n[i] = Character(t[i].isLowercase ? t[i].uppercased() : t[i].lowercased()); return n }
    }
    static func plain(_ text: String) -> String { String(text.map { twins[$0] ?? $0 }) }

    /// One part of a reading, ready to be compared.
    private struct Wanted: Sendable {
        enum Kind: Sendable { case single([(letter: Int, extra: Float, y: [Float])]), group([[Int]], ink: [Float], across: Int) }
        var kind: Kind, aspect: Float, weight: Float, box: CGRect
    }
    private func wanted(_ l: Lettering) -> [Wanted] {
        l.parts.compactMap { p in
            let t = Array(Self.plain(p.text)), aspect = Float(p.shape.aspect)
            if t.count == 1 {
                let c = t[0]
                let ways = ways(c).compactMap { c, extra in FontShapes.place[c].map { (letter: $0, extra: Float(extra), y: model.numbers(p.shape.ink, $0)) } }
                return ways.isEmpty ? nil : Wanted(kind: .single(ways), aspect: aspect, weight: 1, box: p.shape.box)
            }
            guard t.count <= 8 else { return nil }
            let all = Self.spellings(t).map { $0.compactMap { FontShapes.place[$0] } }.filter { $0.count == t.count }
            guard !all.isEmpty else { return nil }
            return Wanted(kind: .group(all, ink: p.shape.ink.map { Float($0) / 255 }, across: p.shape.across), aspect: aspect, weight: Float(knobs.groupWeight * Double(t.count).squareRoot()), box: p.shape.box)
        }
    }

    /// Compares all fonts. For each font only the reading that suits it best counts.
    public func search(_ readings: [Lettering], in indexes: [FontIndex]) -> [Hit] {
        let all = readings.enumerated().map { ($0, wanted($1), $1.isTilted, Float(knobs.misfit * $1.worse)) }.filter { !$0.1.isEmpty }
        guard !all.isEmpty else { return [] }
        var hits: [Hit] = []
        for (n, index) in indexes.enumerated() {
            let count = index.count, chunk = 256, chunks = (count + chunk - 1) / chunk
            guard count > 0 else { continue }
            var best = [Float](repeating: .infinity, count: count), which = [Int](repeating: 0, count: count)
            index.bytes.withUnsafeBytes { raw in best.withUnsafeMutableBufferPointer { best in which.withUnsafeMutableBufferPointer { which in
                nonisolated(unsafe) let base = raw.baseAddress!.assumingMemoryBound(to: UInt8.self); nonisolated(unsafe) let best = best; nonisolated(unsafe) let which = which
                DispatchQueue.concurrentPerform(iterations: chunks) { c in
                    let from = c * chunk, to = min(count, from + chunk)
                    for (r, parts, tilted, worse) in all {
                        let d = compare(parts, tilted, index.isPartial, base + from * FontIndex.stride, to - from)
                        for i in from..<to where d[i - from] + worse < best[i] { best[i] = d[i - from] + worse; which[i] = r }
                    }
                }
            } } }
            for i in 0..<count { hits.append(Hit(index: n, font: i, distance: Double(best[i]), reading: which[i])) }
        }
        return hits.sorted { $0.distance < $1.distance }
    }

    private func compare(_ parts: [Wanted], _ tilted: Bool, _ partial: Bool, _ base: UnsafePointer<UInt8>, _ count: Int) -> [Float] {
        let n = parts.count, cap = Float(knobs.cap), wa = Float(knobs.aspect), size = LetterModel.size, near = Float(knobs.other), whole = parts.reduce(0) { $0 + $1.weight }
        // Seen from the side, all letters are equally narrow. What is left over counts in full.
        let first = wa * (tilted ? 0.15 : 0.5); var apart = [Float](repeating: 0, count: count * n), off = apart
        var sum = [Float](repeating: 0, count: count), low = [Float](repeating: 0, count: count * n), high = low
        for (p, part) in parts.enumerated() {
            switch part.kind {
            case .single(let ways):
                var d = [Float](repeating: 99, count: count)
                for (w, way) in ways.enumerated() {
                    let l = model.letters[way.letter], table: [Float] = (0..<size).flatMap { k in (0..<16).map { q in let e = way.y[k] - ((Float(q) - 7.5) * l.step[k] + l.middle[k]); return e * e / Float(size) } }
                    for f in 0..<count {
                        let o = base + f * FontIndex.stride + way.letter * FontIndex.one
                        guard let m = FontIndex.Place(o + FontIndex.codes) else { continue }
                        // An unknown small letter isn't the capital one.
                        if partial, w > 0, way.extra > near, base[f * FontIndex.stride + ways[0].letter * FontIndex.one + FontIndex.codes + 2] == 0 { continue }
                        var s: Float = 0
                        table.withUnsafeBufferPointer { t in for k in 0..<FontIndex.codes { let b = Int(o[k]); s += t[k * 32 + (b & 15)] + t[k * 32 + 16 + (b >> 4)] } }
                        let a = part.aspect - log(m.width / m.height)
                        s += way.extra; let all = s + first * a * a
                        if all < d[f] || w == 0 { d[f] = all; apart[f * n + p] = s; off[f * n + p] = a; low[f * n + p] = m.bottom; high[f * n + p] = m.bottom + m.height }
                    }
                }
                for f in 0..<count where d[f] == 99 { apart[f * n + p] = 99 }
            case .group(let spellings, let ink, let across):
                // Back to shapes, put next to each other as the font would, and laid over the picture.
                let side = GlyphShape.side, field = LetterModel.field
                var shapes: [[Float]] = [], seen: [Int: Int] = [:]
                for c in Set(spellings.joined()) {
                    let l = model.letters[c]; var y = [Float](repeating: 0, count: count * size), out = [Float](repeating: 0, count: count * field)
                    for f in 0..<count { let o = base + f * FontIndex.stride + c * FontIndex.one; for k in 0..<size { let q = k % 2 == 0 ? o[k / 2] & 15 : o[k / 2] >> 4; y[f * size + k] = (Float(q) - 7.5) * l.step[k] + l.middle[k] } }
                    vDSP_mmul(y, 1, l.back, 1, &out, 1, vDSP_Length(count), vDSP_Length(field), vDSP_Length(size))
                    seen[c] = shapes.count; shapes.append(out)
                }
                for f in 0..<count {
                  var least = Float.infinity
                  for letters in spellings {
                    var places: [FontIndex.Place] = [], pen: Float = 0, x0 = Float.infinity, x1 = -Float.infinity, y0 = Float.infinity, y1 = -Float.infinity
                    for c in letters {
                        guard var m = FontIndex.Place(base + f * FontIndex.stride + c * FontIndex.one + FontIndex.codes) else { break }
                        m.left += pen; pen += m.advance; places.append(m)
                        x0 = min(x0, m.left); x1 = max(x1, m.left + m.width); y0 = min(y0, m.bottom); y1 = max(y1, m.bottom + m.height)
                    }
                    guard places.count == letters.count else { continue }
                    let a = part.aspect - log((x1 - x0) / (y1 - y0))
                    var s = Float(knobs.groupAspect) * (tilted ? 0.15 : 0.5) * a * a; let narrow = s
                    if s < 3 * cap {
                        var grid = [Float](repeating: 0, count: side * across)
                        let ux = Float(across) / (x1 - x0), uy = Float(side) / (y1 - y0)
                        for (c, m) in zip(letters, places) {
                            let gx = (m.left - x0) * ux, gw = m.width * ux, gy = (y1 - m.bottom - m.height) * uy, gh = m.height * uy, shape = shapes[seen[c]!]
                            let fromX = max(0, Int(gx)), toX = min(across, Int((gx + gw).rounded(.up))), fromY = max(0, Int(gy)), toY = min(side, Int((gy + gh).rounded(.up)))
                            guard fromX < toX, fromY < toY else { continue }
                            for y in fromY..<toY {
                                let v = min(max((Float(y) + 0.5 - gy) / gh, 0), 0.999) * Float(side), r = f * field + Int(v) * side
                                for x in fromX..<toX { let u = Int(min(max((Float(x) + 0.5 - gx) / gw, 0), 0.999) * Float(side)); let q = min(max(shape[r + u], 0), 1); if q > grid[y * across + x] { grid[y * across + x] = q } }
                            }
                        }
                        s += Float(knobs.group) * vDSP.meanSquare(vDSP.subtract(grid, ink))
                    }
                    if s < least { least = s; apart[f * n + p] = s - narrow; off[f * n + p] = a; low[f * n + p] = y0; high[f * n + p] = y1 }
                  }
                  if least > 99 { apart[f * n + p] = 99; off[f * n + p] = 0 }
                }
            }
        }
        for f in 0..<count {
            var a: Float = 0, w: Float = 0
            for p in 0..<n where apart[f * n + p] < cap { a += off[f * n + p] * parts[p].weight; w += parts[p].weight }
            let narrow = Float(knobs.narrow(a: w > 0 ? Double(a / w) : 0, n, tilted))
            for p in 0..<n { let a = off[f * n + p] - narrow, k: Float = if case .group = parts[p].kind { Float(knobs.groupAspect) } else { wa }; sum[f] += Self.soft(apart[f * n + p] + k * a * a, cap) * parts[p].weight }
            sum[f] += (Float(tilted ? knobs.narrowTilted : knobs.narrow) * narrow * narrow + (tilted ? Float(knobs.tilt) : 0)) * whole
        }
        if partial {
            // Only what is known about the font counts, as long as that is enough. Each unknown letter makes it a little less likely.
            return (0..<count).map { f in
                let known = (0..<n).filter { apart[f * n + $0] < 99 }, weight = known.reduce(0) { $0 + parts[$1].weight }
                guard known.count >= min(n, 2), weight * 2 >= whole else { return 99 }
                let missing = parts.indices.filter { apart[f * n + $0] >= 99 }.reduce(0) { $0 + parts[$1].weight }
                let line = Line(known.map { parts[$0].box })
                return (sum[f] - missing * Self.soft(99, cap)) / weight + crooked(line.off(known.map { low[f * n + $0] }[...], known.map { high[f * n + $0] }[...])) + Float(knobs.unknown) * missing / whole
            }
        }
        let line = Line(parts.map(\.box))
        return (0..<count).map { f in sum[f] / whole + crooked(line.off(low[(f * n)..<(f * n + n)], high[(f * n)..<(f * n + n)])) }
    }

    /// Letters on a sign or painted by hand don't stand exactly in line. Beyond a little, that says less about the font.
    private func crooked(_ off: Float) -> Float { let d = Float(knobs.metric) * off, some = Float(knobs.uneven); return d < some ? d : some + (d - some) * 0.4 }

    /// One size and one line for all letters: how far tops and bottoms are off, allowing for a line that isn't quite level.
    private struct Line: Sendable {
        var tilt: [Float] = [], want: [Float] = [], size: Float = 1, n = 0
        init(_ boxes: [CGRect]) {
            n = boxes.count; guard n > 1 else { return }
            let xs = boxes.map { Float($0.midX) }, m = xs.reduce(0, +) / Float(n)
            tilt = xs.map { $0 - m }; let len = sqrt(2 * tilt.reduce(0) { $0 + $1 * $1 }); tilt = n > 2 && len > 1 ? tilt.map { $0 / len } : tilt.map { _ in 0 }
            want = clean(boxes.map { -Float($0.maxY) }, boxes.map { -Float($0.minY) }); size = Float(boxes.map(\.height).sorted()[n / 2])
        }
        private func clean(_ low: [Float], _ high: [Float]) -> [Float] {
            var mean: Float = 0, t: Float = 0
            for i in 0..<n { mean += low[i] + high[i]; t += (low[i] + high[i]) * tilt[i] }
            mean /= Float(2 * n)
            return (0..<n).map { low[$0] - mean - t * tilt[$0] } + (0..<n).map { high[$0] - mean - t * tilt[$0] }
        }
        func off(_ low: ArraySlice<Float>, _ high: ArraySlice<Float>) -> Float {
            guard n > 1 else { return 0 }
            let m = clean(Array(low), Array(high)); var ab: Float = 0, aa: Float = 1e-9
            for i in m.indices { ab += m[i] * want[i]; aa += m[i] * m[i] }
            let s = ab / aa; var e: Float = 0
            for i in m.indices { let d = (want[i] - s * m[i]) / size; e += min(d * d, 0.02) }
            return e / Float(m.count)
        }
    }

    // MARK: A closer look

    /// The same text in another font, moved and scaled so that it lies over the letters of the picture. From the top left, in the pixels of the line.
    public static func laidOver(_ l: Lettering, _ font: CTFont) -> CGPath? {
        let font = CTFontCreateCopyWithAttributes(font, FontShapes.em, nil, nil), parts = l.parts.map { ($0, Array(plain($0.text))) }
        guard let paths = FontShapes.outlines(font, String(parts.flatMap(\.1))) else { return nil }
        var spots: [(x: Double, want: Double, n: Double)] = [], tall: [(Double, Double)] = [], at = 0
        for (p, t) in parts {
            let joined = CGMutablePath(); for q in paths[at..<min(at + t.count, paths.count)] { joined.addPath(q) }
            let b = joined.boundingBoxOfPath
            if !b.isNull {
                spots += [(b.minX, p.shape.box.minX, Double(at)), (b.maxX, p.shape.box.maxX, Double(at + t.count - 1))]
                tall += [(b.minY, p.shape.box.maxY), (b.maxY, p.shape.box.minY)]
            }
            at += t.count
        }
        guard spots.count >= 2 else { return nil }
        // Up and down with one size and one line, sideways also with looser or tighter letters.
        func line(_ p: [(Double, Double)]) -> (Double, Double)? {
            let n = Double(p.count), mx = p.reduce(0) { $0 + $1.0 } / n, my = p.reduce(0) { $0 + $1.1 } / n, xx = p.reduce(0) { $0 + ($1.0 - mx) * ($1.0 - mx) }, xy = p.reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
            return xx > 1e-6 ? (xy / xx, my - xy / xx * mx) : nil
        }
        guard let (sy, y0) = line(tall), sy < 0 else { return nil }
        var m = [Double](repeating: 0, count: 9), v = [0.0, 0.0, 0.0]
        for p in spots { let r = [p.x, p.n, 1]; for i in 0..<3 { v[i] += r[i] * p.want; for j in 0..<3 { m[i * 3 + j] += r[i] * r[j] } } }
        m[4] += 1e-3
        guard let q = Lettering.solve(m, v), q[0] > 0 else { return nil }
        let whole = CGMutablePath()
        for (i, p) in paths.enumerated() { whole.addPath(p, transform: CGAffineTransform(a: q[0], b: 0, c: 0, d: sy, tx: q[1] * Double(i) + q[2], ty: y0)) }
        return whole
    }

    /// The readings that suited the best fonts. The others needn't be looked at again.
    public static func promising(_ hits: [Hit], _ readings: [Lettering]) -> [Lettering] {
        var seen: [Int] = []
        for h in hits.prefix(40) where !seen.contains(h.reading) { seen.append(h.reading) }
        return seen.prefix(3).map { readings[$0] }
    }

    /// Compares the picture with the font itself instead of what the index remembers, with its own spacing and joined letters.
    public func distance(_ readings: [Lettering], _ font: CTFont) -> Double {
        let font = CTFontCreateCopyWithAttributes(font, FontShapes.em, nil, nil)
        return readings.map { look($0, font) + knobs.misfit * $0.worse }.min() ?? .infinity
    }
    private func look(_ l: Lettering, _ font: CTFont) -> Double {
        let parts = l.parts, text = parts.map { Self.plain($0.text) }
        guard !parts.isEmpty else { return .infinity }
        var chosen: [[Character]] = [], whole = 0.0, seen: [(apart: Double, off: Double, k: Double, weight: Double)] = [], low: [Float] = [], high: [Float] = [], boxes: [CGRect] = []
        // Which of the letters that look alike it is, one by one.
        for (p, t) in zip(parts, text) {
            guard t.count == 1, let c = t.first else {
                chosen.append(Self.spellings(Array(t)).min { group(p.shape, $0, font) < group(p.shape, $1, font) } ?? Array(t))
                continue
            }
            var best: (d: Double, c: Character, drawn: FontShapes.Drawn)?, its = (0.0, 0.0)
            for (c, extra) in ways(c) {
                guard let d = FontShapes.draw(font, c) else { continue }
                let s = single(p.shape, c, d) + extra, a = p.shape.aspect - d.shape.aspect, all = s + knobs.aspect * (l.isTilted ? 0.15 : 0.5) * a * a
                if all < best?.d ?? .infinity { best = (all, c, d); its = (s, a) }
            }
            guard let best else { seen.append((knobs.cap, 0, 0, 1)); whole += 1; chosen.append([c]); continue }
            seen.append((its.0, its.1, knobs.aspect, 1)); whole += 1; chosen.append([best.c]); low.append(Float(best.drawn.bottom)); high.append(Float(best.drawn.bottom + best.drawn.height)); boxes.append(p.shape.box)
        }
        let paths = FontShapes.outlines(font, String(chosen.joined()))
        var at = 0, spots: [(x: Double, want: Double, n: Double)] = []
        for (p, t) in zip(parts, chosen) {
            defer { at += t.count }
            guard let paths, at + t.count <= paths.count else { if t.count > 1 { seen.append((knobs.cap, 0, 0, 1)); whole += 1 }; continue }
            let path = CGMutablePath(); for q in paths[at..<(at + t.count)] { path.addPath(q) }
            let b = path.boundingBoxOfPath
            if !b.isNull { spots.append((b.midX / FontShapes.em, p.shape.box.midX, Double(at) + Double(t.count - 1) / 2)) }
            guard t.count > 1 else { continue }
            let weight = knobs.groupWeight * Double(t.count).squareRoot(); whole += weight
            guard let d = FontShapes.draw(path, letters: t.count) else { seen.append((knobs.cap, 0, 0, weight)); continue }
            let a = p.shape.aspect - d.shape.aspect
            seen.append((knobs.group * Self.apart(p.shape.ink, d.shape.ink), a, knobs.groupAspect, weight))
            low.append(Float(d.bottom)); high.append(Float(d.bottom + d.height)); boxes.append(p.shape.box)
        }
        guard whole > 0 else { return .infinity }
        let good = seen.filter { $0.k > 0 && $0.apart < knobs.cap }, w = good.reduce(0) { $0 + $1.weight }
        let narrow = knobs.narrow(a: w > 0 ? good.reduce(0) { $0 + $1.off * $1.weight } / w : 0, parts.count, l.isTilted)
        let sum = seen.reduce(0) { $0 + Self.soft($1.apart + $1.k * ($1.off - narrow) * ($1.off - narrow), knobs.cap) * $1.weight } + ((l.isTilted ? knobs.narrowTilted : knobs.narrow) * narrow * narrow + (l.isTilted ? knobs.tilt : 0)) * whole
        return sum / whole + Double(crooked(Line(boxes).off(low[...], high[...]))) + knobs.spacing * Self.spacing(spots)
    }
    private func group(_ s: GlyphShape, _ t: [Character], _ font: CTFont) -> Double {
        guard let paths = FontShapes.outlines(font, String(t)) else { return .infinity }
        let path = CGMutablePath(); for q in paths { path.addPath(q) }
        guard let d = FontShapes.draw(path, letters: t.count) else { return .infinity }
        let a = s.aspect - d.shape.aspect
        return knobs.groupAspect * a * a + knobs.group * Self.apart(s.ink, d.shape.ink)
    }
    /// Only the shape. How wide it is counts later, for all letters together.
    private func single(_ s: GlyphShape, _ c: Character, _ d: FontShapes.Drawn) -> Double {
        let raw = Self.apart(s.ink, d.shape.ink)
        guard let i = FontShapes.place[c] else { return knobs.group * raw }
        let x = model.numbers(s.ink, i), y = model.numbers(d.shape.ink, i)
        return Double(vDSP.meanSquare(vDSP.subtract(x, y))) + knobs.raw * raw
    }
    /// One letter that is damaged or read wrongly mustn't decide everything.
    private static func soft<V: BinaryFloatingPoint>(_ v: V, _ cap: V) -> V { v < cap ? v : cap + (min(v, 8 * cap) - cap) / 50 }
    private static func apart(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count else { return 1 }
        var s = 0; for i in a.indices { let d = Int(a[i]) - Int(b[i]); s += d * d }
        return Double(s) / Double(a.count) / 65025
    }
    /// Where the letters stand next to each other. The whole line may be set wider or tighter.
    private static func spacing(_ s: [(x: Double, want: Double, n: Double)]) -> Double {
        guard s.count > 3 else { return 0 }
        // want = a * x + b * n + c
        var m = [Double](repeating: 0, count: 9), v = [0.0, 0.0, 0.0]
        for p in s { let r = [p.x, p.n, 1]; for i in 0..<3 { v[i] += r[i] * p.want; for j in 0..<3 { m[i * 3 + j] += r[i] * r[j] } } }
        m[0] += 1e-6; m[4] += 1e-4
        guard let q = Lettering.solve(m, v), abs(q[0]) > 1 else { return 0.05 }
        return s.reduce(0) { let e = (q[0] * $1.x + q[1] * $1.n + q[2] - $1.want) / q[0]; return $0 + min(e * e, 0.02) } / Double(s.count - 3 + 1)
    }
}
