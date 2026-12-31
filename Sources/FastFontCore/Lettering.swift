import CoreGraphics
import Foundation
import Vision

/// A picture as plain numbers, so that everything after it is the same on every Mac.
public struct Pixels: Sendable {
    public let width: Int, height: Int
    /// Red, green, blue, each 0 to 1, in rows from the top.
    var rgb: [Float]
    init(width: Int, height: Int, rgb: [Float]) { self.width = width; self.height = height; self.rgb = rgb }

    public init?(_ image: CGImage) {
        let w = image.width, h = image.height
        guard w > 0, h > 0, w * h <= 120_000_000 else { return nil }
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        let done = bytes.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            // What is see-through becomes white, as on paper.
            c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard done else { return nil }
        var rgb = [Float](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) { for k in 0..<3 { rgb[i * 3 + k] = Float(bytes[i * 4 + k]) / 255 } }
        self.init(width: w, height: h, rgb: rgb)
    }
}

/// Four corners in pixels from the top left: top left, top right, bottom right, bottom left.
public struct Corners: Sendable, Hashable {
    public var a, b, c, d: CGPoint
    public init(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) { self.a = a; self.b = b; self.c = c; self.d = d }
    public init(_ r: CGRect) { self.init(CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)) }
    public var width: Double { (hypot(b.x - a.x, b.y - a.y) + hypot(c.x - d.x, c.y - d.y)) / 2 }
    public var height: Double { (hypot(d.x - a.x, d.y - a.y) + hypot(c.x - b.x, c.y - b.y)) / 2 }
    public var box: CGRect { let x = [a.x, b.x, c.x, d.x], y = [a.y, b.y, c.y, d.y]; return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!) }
    /// The point at (u, v) of the unit square, seen in perspective.
    var map: @Sendable (Double, Double) -> CGPoint {
        let dx1 = b.x - c.x, dx2 = d.x - c.x, dx3 = a.x - b.x + c.x - d.x, dy1 = b.y - c.y, dy2 = d.y - c.y, dy3 = a.y - b.y + c.y - d.y, det = dx1 * dy2 - dx2 * dy1
        let g = abs(det) < 1e-9 ? 0 : (dx3 * dy2 - dx2 * dy3) / det, h = abs(det) < 1e-9 ? 0 : (dx1 * dy3 - dx3 * dy1) / det
        let (a, b, d) = (a, b, d)
        return { u, v in
            let w = g * u + h * v + 1
            return CGPoint(x: ((b.x - a.x + g * b.x) * u + (d.x - a.x + h * d.x) * v + a.x) / w, y: ((b.y - a.y + g * b.y) * u + (d.y - a.y + h * d.y) * v + a.y) / w)
        }
    }
    func grown(x: Double, y: Double) -> Corners { let m = map; return Corners(m(-x, -y), m(1 + x, -y), m(1 + x, 1 + y), m(-x, 1 + y)) }
}

/// The shape of a letter, stretched to a square, and where it stood.
public struct GlyphShape: Sendable {
    public static let side = 24
    /// How much ink is in each field, 0 to 255, in rows from the top.
    public var ink: [UInt8]
    /// Fields across. Several letters that touch get more of them.
    public var across = side
    /// In the line's pixels, from the top left.
    public var box: CGRect
    public var aspect: Double { log(max(box.width, 0.5) / max(box.height, 0.5)) }

    /// `mask`: how much ink each pixel has, 0 to 1.
    init(_ mask: [Float], width: Int, box: (x: Int, y: Int, w: Int, h: Int), letters: Int = 1) {
        let m = Self.side, n = Self.across(letters)
        var ink = [UInt8](repeating: 0, count: n * m)
        let sx = Double(box.w) / Double(n), sy = Double(box.h) / Double(m)
        // First across, then down, each field with exactly the part of the pixels that lies in it.
        // A library has millions of letters, so this goes line by line through plain memory.
        precondition(box.x >= 0 && box.y >= 0 && (box.y + box.h) * width <= mask.count && box.x + box.w <= width)
        func parts(_ n: Int, _ s: Double, _ most: Int) -> (from: [Int], weights: [Float]) {
            var from = [0], weights: [Float] = []; from.reserveCapacity(n + 1); weights.reserveCapacity(most + 2 * n)
            for x in 0..<n { let a = Double(x) * s, b = a + s; for i in Int(a)..<max(Int(a), min(Int(b.rounded(.up)), most)) { weights.append(Float(min(b, Double(i + 1)) - max(a, Double(i)))) }; from.append(weights.count) }
            return (from, weights)
        }
        let across = parts(n, sx, box.w), down = parts(m, sy, box.h), whole = 255 / (sx * sy)
        withUnsafeTemporaryAllocation(of: Float.self, capacity: n * box.h) { rows in
            mask.withUnsafeBufferPointer { mask in across.weights.withUnsafeBufferPointer { weight in across.from.withUnsafeBufferPointer { from in
                for y in 0..<box.h {
                    let line = mask.baseAddress! + (box.y + y) * width + box.x
                    for x in 0..<n { var sum: Float = 0; let first = Int(Double(x) * sx); for (k, w) in (from[x]..<from[x + 1]).enumerated() where weight[w] > 0 { sum += line[first + k] * weight[w] }; rows[y * n + x] = sum }
                }
            } } }
            ink.withUnsafeMutableBufferPointer { ink in
                for y in 0..<m {
                    let first = Int(Double(y) * sy)
                    for (k, w) in (down.from[y]..<down.from[y + 1]).enumerated() where down.weights[w] > 0 {
                        let part = down.weights[w], i = first + k
                        for x in 0..<n { ink[y * n + x] = UInt8(min(255, Double(ink[y * n + x]) + Double(rows[i * n + x] * part) * whole)) }
                    }
                }
            }
        }
        self.ink = ink; self.across = n; self.box = CGRect(x: box.x, y: box.y, width: box.w, height: box.h)
    }
    static func across(_ letters: Int) -> Int { side * min(max(letters, 1), 8) }
}

/// One line of text in a picture, made straight, with the ink taken off its ground.
public struct Lettering: Sendable {
    public struct Part: Sendable { public var text: String, shape: GlyphShape }
    public var text: String
    public let corners: Corners
    /// How sure the text is, 0 to 1.
    public let trust: Double
    public let width: Int, height: Int
    /// How much ink each pixel of the straight line has, 0 to 1.
    public let ink: [Float]
    /// Its letters from left to right. One part can hold several letters that touch.
    public var parts: [Part]
    let blobs: [Blob]
    /// Seen from the side and turned, so all letters may be narrower or wider than they are.
    public private(set) var isTilted = false
    /// How badly the pieces of ink fit the text, for each letter: 0 is as wide as expected and nothing missing or left over.
    let misfit: Double
    /// How much worse than the best reading of the same line.
    var worse = 0.0

    struct Blob: Sendable { var x0, y0, x1, y1, area: Int, names: [Int32]
        var w: Int { x1 - x0 + 1 }; var h: Int { y1 - y0 + 1 }
        func with(_ o: Blob) -> Blob { Blob(x0: min(x0, o.x0), y0: min(y0, o.y0), x1: max(x1, o.x1), y1: max(y1, o.y1), area: area + o.area, names: names + o.names) }
    }

    /// The height the text is brought to.
    static let size = 112.0, edge = 0.28
    /// Up to here the letters were cut out well.
    static let fits = 0.4

    /// The same line, read in several ways: the frame as it was found and set upright, letters cut out softly and strictly. Which one is right shows when they are compared with fonts.
    public static func readings(_ picture: Pixels, _ corners: Corners, text: String, trust: Double = 1) -> [Lettering] {
        var frames = [corners]
        let angle = atan2(corners.b.y - corners.a.y + corners.c.y - corners.d.y, corners.b.x - corners.a.x + corners.c.x - corners.d.x)
        // Frames of short words are often askew although the word isn't.
        if abs(angle) > 0.004, abs(angle) < 0.2 { frames.append(Corners(corners.box)) }
        return frames.enumerated().flatMap { n, frame -> [Lettering] in
            guard let first = Lettering(picture, frame, text: text, trust: trust) else { return [] }
            var all = [first]
            if let straight = first.straightened(), let better = Lettering(picture, straight, text: text, trust: trust) { all.append(better) }
            if n == 0, let front = Self.fromTheFront(all.last!, picture) { all.append(front) }
            return all.flatMap { one in [one] + [0.72, 0.88].compactMap { cut in let l = one.cut(at: Float(cut)); return l.parts.isEmpty || l.isLike(one) ? nil : l } }
        }
    }
    /// The letters stand on a line that isn't level: the frame that makes it so.
    private func straightened() -> Corners? {
        let tall = Double(blobs.map(\.h).max() ?? 0), feet = parts.filter { $0.text.allSatisfy { !"gjpqyQ,;'\"".contains($0) } && $0.shape.box.height > tall * 0.35 }.map { ($0.shape.box.midX, $0.shape.box.maxY) }
        guard feet.count >= 3 else { return nil }
        var slopes: [Double] = []
        for i in feet.indices { for j in (i + 1)..<feet.count where feet[j].0 - feet[i].0 > tall * 0.4 { slopes.append((feet[j].1 - feet[i].1) / (feet[j].0 - feet[i].0)) } }
        guard slopes.count > 1 else { return nil }
        slopes.sort(); let slope = slopes[slopes.count / 2]
        guard abs(slope) > 0.007, abs(slope) < 0.25 else { return nil }
        // Turned around its middle.
        let m = CGPoint(x: (corners.a.x + corners.b.x + corners.c.x + corners.d.x) / 4, y: (corners.a.y + corners.b.y + corners.c.y + corners.d.y) / 4), t = atan(slope)
        func turn(_ p: CGPoint) -> CGPoint { let x = p.x - m.x, y = p.y - m.y; return CGPoint(x: m.x + x * cos(t) - y * sin(t), y: m.y + x * sin(t) + y * cos(t)) }
        return Corners(turn(corners.a), turn(corners.b), turn(corners.c), turn(corners.d))
    }
    /// Text on a sign is often seen from the side: letters lean, get smaller towards one end and are narrower than they are. This turns it as if one stood in front of it.
    /// How narrow it was can't be seen from the letters alone, so that stays open (`isTilted`).
    private static func fromTheFront(_ first: Lettering, _ picture: Pixels) -> Lettering? {
        var now = first, turned = false
        for _ in 0..<2 {
            // The lines on which the letters stand and end. Tops only of letters that are equally tall.
            let tall = Double(now.blobs.map(\.h).max() ?? 0)
            func points(_ which: (Character) -> Bool, _ y: (CGRect) -> Double) -> [CGPoint] { now.parts.filter { $0.text.allSatisfy(which) && $0.shape.box.height > tall * 0.4 }.map { CGPoint(x: $0.shape.box.midX, y: y($0.shape.box)) } }
            let feet = points({ !"gjpqyQJ,;'\"&/".contains($0) && ($0.isLetter || $0.isNumber) }, { $0.maxY })
            var heads = points({ $0.isUppercase && !"QJ".contains($0) || $0.isNumber }, { $0.minY })
            if heads.count < 3 { let long = points({ "bdfhkl".contains($0) }, { $0.minY }); if long.count > heads.count { heads = long } }
            guard let low = level(feet, tall) ?? (feet.isEmpty ? nil : (0.0, feet.map { Double($0.y) }.sorted()[feet.count / 2])), let high = level(heads, tall) ?? heads.first.map({ (low.0, Double($0.y) - low.0 * Double($0.x)) }) else { return nil }
            let x0 = now.parts.map(\.shape.box.minX).min()!, x1 = now.parts.map(\.shape.box.maxX).max()!
            func bottom(_ x: Double) -> Double { low.0 * x + low.1 }
            func top(_ x: Double) -> Double { high.0 * x + high.1 }
            let h0 = bottom(x0) - top(x0), h1 = bottom(x1) - top(x1)
            guard h0 > 8, h1 > 8, max(h0, h1) / min(h0, h1) < 4 else { return nil }
            let (lean0, lean1) = now.leans(x0, x1), narrows = abs(log(h0 / h1))
            guard max(abs(lean0), abs(lean1)) > 0.03 || narrows > 0.05 || abs(low.0) > 0.01 else { break }
            // With the same room above and below as the frames that come from the text recognition.
            let room = min(max((size / ((h0 + h1) / 2) - 1) / 2, 0), 0.6)
            func at(_ x: Double, _ y: Double, _ foot: Double) -> CGPoint { let lean = x == x0 ? lean0 : lean1; return now.back(CGPoint(x: x + lean * (foot - y), y: y)) }
            let c = Corners(at(x0, top(x0) - room * h0, bottom(x0)), at(x1, top(x1) - room * h1, bottom(x1)), at(x1, bottom(x1) + room * h1, bottom(x1)), at(x0, bottom(x0) + room * h0, bottom(x0)))
            guard var next = Lettering(picture, c, text: first.text, trust: first.trust), next.parts.count * 2 > first.parts.count else { break }
            next.isTilted = true; now = next; turned = true
        }
        return turned ? now : nil
    }
    /// A line through most of the points: how much it rises, and where it starts.
    private static func level(_ p: [CGPoint], _ tall: Double) -> (Double, Double)? {
        guard p.count >= 3 else { return nil }
        var slopes: [Double] = []
        for i in p.indices { for j in (i + 1)..<p.count where abs(p[j].x - p[i].x) > tall * 0.4 { slopes.append((p[j].y - p[i].y) / (p[j].x - p[i].x)) } }
        guard slopes.count > 1 else { return nil }
        slopes.sort(); let m = slopes[slopes.count / 2], rest = p.map { $0.y - m * $0.x }.sorted()
        return (m, rest[rest.count / 2])
    }
    /// From a place in the straightened line back to the picture.
    private func back(_ p: CGPoint) -> CGPoint { corners.grown(x: Self.edge * corners.height / corners.width, y: Self.edge).map(p.x / Double(width), p.y / Double(height)) }
    /// Seen from below or above, letters lean differently at both ends. Where there are enough of them, each half is looked at on its own.
    private func leans(_ x0: Double, _ x1: Double) -> (Double, Double) {
        let all = lean()
        guard parts.count >= 6 else { return (all, all) }
        let half = parts.count / 2, middle = (parts[half - 1].shape.box.maxX + parts[half].shape.box.minX) / 2, a = lean(x0, middle), b = lean(middle, x1), rise = (b - a) / ((x1 - x0) / 2)
        // One half that has nothing upright in it says nothing.
        guard abs(b - a) > 0.03, abs(b - a) < 0.5, min(a, b) - 0.08 < all, max(a, b) + 0.08 > all else { return (all, all) }
        let m = (a * (middle - x0) + b * (x1 - middle)) / (x1 - x0), centre = (x0 + x1) / 2
        return (m + rise * (x0 - centre), m + rise * (x1 - centre))
    }
    /// How far the upright strokes lean to the right for each pixel up. They are upright when the ink gathers in as few columns as possible.
    private func lean(_ from: Double = 0, _ to: Double = .infinity) -> Double {
        let xs = max(0, Int(from))..<max(1, Int(min(Double(width), to))), y0 = max(0, Int(parts.map(\.shape.box.minY).min() ?? 0)), y1 = min(height, Int(parts.map(\.shape.box.maxY).max() ?? 0)), w = width
        guard y1 - y0 > 10 else { return 0 }
        func gathered(_ k: Double) -> Double {
            var columns = [Float](repeating: 0, count: w * 2 + 2)
            for y in stride(from: y0, to: y1, by: 2) { let shift = k * Double(y1 - y) - 0.5 * Double(w); for x in xs where ink[y * w + x] > 0.3 {
                let q = Double(x) - shift, i = Int(q); if q >= 0, i < w * 2 { let f = Float(q - Double(i)); columns[i] += ink[y * w + x] * (1 - f); columns[i + 1] += ink[y * w + x] * f }
            } }
            return Double(columns.reduce(0) { $0 + $1 * $1 })
        }
        let none = gathered(0); var best = (0.0, none)
        for i in -14...14 { let k = Double(i) * 0.06, g = gathered(k); if g > best.1 { best = (k, g) } }
        for d in [-0.04, -0.02, 0.02, 0.04] { let k = best.0 + d, g = gathered(k); if g > best.1 { best = (k, g) } }
        return best.1 > none * 1.02 ? best.0 : 0
    }
    private func cut(at cut: Float) -> Lettering { Lettering(self, cut) }
    private func isLike(_ o: Lettering) -> Bool { parts.count == o.parts.count && zip(parts, o.parts).allSatisfy { $0.text == $1.text && abs($0.shape.box.minX - $1.shape.box.minX) < 2.5 && abs($0.shape.box.maxX - $1.shape.box.maxX) < 2.5 && abs($0.shape.box.minY - $1.shape.box.minY) < 2.5 && abs($0.shape.box.maxY - $1.shape.box.maxY) < 2.5 } }
    private init(_ o: Lettering, _ cut: Float) {
        isTilted = o.isTilted; text = o.text; corners = o.corners; trust = o.trust; width = o.width; height = o.height; ink = o.ink
        let (blobs, field) = Self.blobs(o.ink, o.width, o.height, cut)
        self.blobs = blobs; (parts, misfit) = Self.match(blobs, field, o.text, o.ink, o.width, o.height)
    }

    public init?(_ picture: Pixels, _ corners: Corners, text: String, trust: Double = 1) {
        guard corners.height > 5, corners.width > 3 else { return nil }
        let sideways = Self.edge * corners.height / corners.width, whole = corners.grown(x: sideways, y: Self.edge)
        let scale = Self.size / corners.height
        let h = Int(Self.size * (1 + 2 * Self.edge)), w = min(Int(corners.width * scale + Self.size * 2 * Self.edge), 6000)
        guard w > 8 else { return nil }
        let line = Self.straight(picture, whole, w, h)
        // The ink that looks most like it, unless its pieces don't fit the text and others do.
        var best: (ink: [Float], blobs: [Blob], parts: [Part], misfit: Double)?
        func look(_ ink: [Float], _ handicap: Double) {
            let (blobs, field) = Self.blobs(ink, w, h, 0.5), (parts, misfit) = Self.match(blobs, field, text, ink, w, h)
            if best == nil || misfit + handicap < best!.misfit { best = (ink, blobs, parts, misfit) }
        }
        for ink in Self.lift(line, w, h) { if best == nil || best!.misfit > Self.fits { look(ink, 0.2) } }
        if best == nil || best!.misfit > Self.fits { for ink in Self.colours(line, w, h) { look(ink, 0.2) } }
        guard let best else { return nil }
        self.text = text; self.corners = corners; self.trust = trust; width = w; height = h; ink = best.ink; blobs = best.blobs; parts = best.parts; misfit = best.misfit
    }

    // MARK: Straight

    /// The straightened line in its colours. Places in it are the same as for its letters.
    public func strip(_ picture: Pixels) -> CGImage? { Self.straight(picture, corners.grown(x: Self.edge * corners.height / corners.width, y: Self.edge), width, height).image(width, height) }

    /// The part of the strip that is worth showing. Around it there may be pieces of the lines above and below.
    public var middle: CGRect {
        let line = Double(height) / (1 + 2 * Self.edge), cut = max(0, Double(height) - line) / 2 - 0.13 * line
        return CGRect(x: 0, y: max(0, cut).rounded(), width: Double(width), height: (Double(height) - 2 * max(0, cut)).rounded())
    }

    /// A line of text on its own, for showing it or sending it on.
    public static func cutting(_ picture: Pixels, _ corners: Corners) -> CGImage? {
        guard corners.height > 1, corners.width > 1 else { return nil }
        let c = corners.b.x < corners.a.x ? Corners(corners.c, corners.d, corners.a, corners.b) : corners
        let whole = c.grown(x: min(0.3 * c.height / c.width, 1), y: 0.22), scale = min(max(220 / c.height, 1), 3, 2400 / whole.width), w = max(8, Int(whole.width * scale)), h = max(8, Int(whole.height * scale))
        return straight(picture, whole, w, h).image(w, h)
    }

    static func straight(_ p: Pixels, _ c: Corners, _ w: Int, _ h: Int) -> [Float] {
        let map = c.map, step = max(c.width / Double(w), c.height / Double(h)), n = max(1, min(6, Int(step.rounded(.up))))
        var out = [Float](repeating: 0, count: w * h * 3)
        let maxX = Double(p.width - 1), maxY = Double(p.height - 1), share = 1 / Float(n * n)
        out.withUnsafeMutableBufferPointer { o in
            nonisolated(unsafe) let o = o
            p.rgb.withUnsafeBufferPointer { s in
                nonisolated(unsafe) let s = s
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    for x in 0..<w { for j in 0..<n { for i in 0..<n {
                        let q = map((Double(x) + (Double(i) + 0.5) / Double(n)) / Double(w), (Double(y) + (Double(j) + 0.5) / Double(n)) / Double(h))
                        let px = min(max(q.x - 0.5, 0), maxX), py = min(max(q.y - 0.5, 0), maxY), x0 = Int(px), y0 = Int(py), x1 = min(x0 + 1, p.width - 1), y1 = min(y0 + 1, p.height - 1), fx = Float(px - Double(x0)), fy = Float(py - Double(y0))
                        for k in 0..<3 {
                            let a = s[(y0 * p.width + x0) * 3 + k] * (1 - fx) + s[(y0 * p.width + x1) * 3 + k] * fx, b = s[(y1 * p.width + x0) * 3 + k] * (1 - fx) + s[(y1 * p.width + x1) * 3 + k] * fx
                            o[(y * w + x) * 3 + k] += (a * (1 - fy) + b * fy) * share
                        }
                    } } }
                }
            }
        }
        return out
    }

    // MARK: Ink

    /// Finds the colour of the ink and of the ground, both allowed to change across the line, as they do under a shadow.
    /// Dark on light and light on dark, the likelier one first.
    private static func lift(_ rgb: [Float], _ w: Int, _ h: Int) -> [[Float]] {
        let n = w * h
        var grey = [Float](repeating: 0, count: n)
        for i in 0..<n { grey[i] = rgb[i * 3] * 0.3 + rgb[i * 3 + 1] * 0.59 + rgb[i * 3 + 2] * 0.11 }
        // A first guess from the brightness, compared with the surroundings.
        let around = blur(grey, w, h, Double(h) * 0.45)
        var flat = [Float](repeating: 0, count: n)
        for i in 0..<n { flat[i] = grey[i] - around[i] }
        let smooth = blur(flat, w, h, 1.2), cut = otsu(smooth)
        var all: [(score: Double, ink: [Float])] = []
        for dark in [true, false] {
            var ink = smooth.map { ($0 < cut) == dark ? Float(1) : 0 }
            for turn in 0..<4 { guard let next = settle(rgb, ink, w, h, soft: turn < 3) else { ink = []; break }; ink = next }
            if !ink.isEmpty { all.append((score(ink, w, h), ink)) }
        }
        return all.sorted { $0.score > $1.score }.map(\.ink)
    }

    /// Letters with an outline, a shadow or painted sides have more than two colours. Each colour of the line on its own, as if it were the ink.
    private static func colours(_ rgb: [Float], _ w: Int, _ h: Int) -> [[Float]] {
        let n = w * h, top = Int(Double(h) * edge / (1 + 2 * edge)); var all: [[Float]] = []
        typealias Colour = SIMD3<Float>
        func at(_ i: Int) -> Colour { Colour(rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2]) }
        func far(_ a: Colour, _ b: Colour) -> Float { let d = a - b; return (d * d).sum() }
        let some = Swift.stride(from: top * w, to: (h - top) * w, by: max(1, (h - 2 * top) * w / 6000)).map(at)
        guard some.count > 100 else { return [] }
        for k in [3, 4] {
            // The first colours lie as far apart as possible.
            var middle = [some.reduce(Colour.zero, +) / Float(some.count)]
            middle[0] = some.max { far($0, middle[0]) < far($1, middle[0]) }!
            while middle.count < k { middle.append(some.max { a, b in middle.map { far(a, $0) }.min()! < middle.map { far(b, $0) }.min()! }!) }
            for _ in 0..<12 {
                var sum = [Colour](repeating: .zero, count: k), count = [Float](repeating: 0, count: k)
                for c in some { let i = middle.indices.min { far(c, middle[$0]) < far(c, middle[$1]) }!; sum[i] += c; count[i] += 1 }
                for i in 0..<k where count[i] > 0 { middle[i] = sum[i] / count[i] }
            }
            for i in 0..<k {
                var ink = [Float](repeating: 0, count: n)
                for p in 0..<n {
                    let c = at(p), own = far(c, middle[i]).squareRoot(); var other = Float.infinity
                    for j in 0..<k where j != i { other = min(other, far(c, middle[j])) }
                    other = other.squareRoot(); ink[p] = min(max((other - own) / max(other + own, 1e-6) * 1.5 + 0.5, 0), 1)
                }
                all.append(blur(ink, w, h, 0.9))
            }
        }
        return all
    }

    /// Letters lie in the middle and hardly touch the edge. The ground does the opposite.
    private static func score(_ ink: [Float], _ w: Int, _ h: Int) -> Double {
        let m = Int(Double(h) * edge / (1 + 2 * edge)), ring = max(2, m / 2)
        var edgeInk = 0.0, edgeCount = 0.0, midInk = 0.0, midCount = 0.0
        for y in 0..<h { for x in 0..<w {
            let v = Double(ink[y * w + x])
            if y < ring || y >= h - ring || x < ring || x >= w - ring { edgeInk += v; edgeCount += 1 } else if y >= m, y < h - m { midInk += v; midCount += 1 }
        } }
        return midInk / max(midCount, 1) - 2.2 * edgeInk / max(edgeCount, 1)
    }

    private static func settle(_ rgb: [Float], _ ink: [Float], _ w: Int, _ h: Int, soft: Bool) -> [Float]? {
        let n = w * h
        // Only pixels that are clearly one or the other say something about the colours.
        var a = [Double](repeating: 0, count: 3), b = a, na = 0.0, nb = 0.0
        for i in 0..<n { let v = ink[i]; if v > 0.85 { na += 1; for k in 0..<3 { a[k] += Double(rgb[i * 3 + k]) } } else if v < 0.15 { nb += 1; for k in 0..<3 { b[k] += Double(rgb[i * 3 + k]) } } }
        guard na > 20, nb > 20 else { return nil }
        for k in 0..<3 { a[k] /= na; b[k] /= nb }
        var s = [Double](repeating: 0, count: 9)
        for i in stride(from: 0, to: n, by: 2) {
            let v = ink[i]; guard v > 0.85 || v < 0.15 else { continue }
            let m = v > 0.85 ? a : b, r0 = Double(rgb[i * 3]) - m[0], r1 = Double(rgb[i * 3 + 1]) - m[1], r2 = Double(rgb[i * 3 + 2]) - m[2]
            s[0] += r0 * r0; s[1] += r0 * r1; s[2] += r0 * r2; s[4] += r1 * r1; s[5] += r1 * r2; s[8] += r2 * r2
        }
        let count = (na + nb) / 2
        for i in 0..<9 { s[i] /= count }
        s[3] = s[1]; s[6] = s[2]; s[7] = s[5]
        let more = 0.0006 + 0.15 * (s[0] + s[4] + s[8]) / 3
        s[0] += more; s[4] += more; s[8] += more
        // The mix of colours in which ink and ground differ most, compared with how much each varies by itself.
        guard let d = solve(s, [a[0] - b[0], a[1] - b[1], a[2] - b[2]]) else { return nil }
        let one = max(d[0] * (a[0] - b[0]) + d[1] * (a[1] - b[1]) + d[2] * (a[2] - b[2]), 1e-9)
        var p = [Float](repeating: 0, count: n)
        for i in 0..<n { p[i] = Float((d[0] * Double(rgb[i * 3]) + d[1] * Double(rgb[i * 3 + 1]) + d[2] * Double(rgb[i * 3 + 2])) / one) }
        // Ink and ground around each place.
        var inkW = [Float](repeating: 0, count: n), groundW = inkW, inkV = inkW, groundV = inkW
        for i in 0..<n { if ink[i] > 0.85 { inkW[i] = 1; inkV[i] = p[i] } else if ink[i] < 0.15 { groundW[i] = 1; groundV[i] = p[i] } }
        let far = Double(h) * 0.55, near = Double(h) * 0.22
        let iw = blur(inkW, w, h, far), iv = blur(inkV, w, h, far), gw = blur(groundW, w, h, near), gv = blur(groundV, w, h, near)
        let ma = Float(d[0] * a[0] + d[1] * a[1] + d[2] * a[2]) / Float(one), mb = Float(d[0] * b[0] + d[1] * b[1] + d[2] * b[2]) / Float(one), hold: Float = 0.03
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let g = (gv[i] + mb * hold) / (gw[i] + hold), k = (iv[i] + ma * hold) / (iw[i] + hold), gap = max(k - g, 0.35)
            out[i] = min(max((p[i] - g) / gap, 0), 1)
        }
        if soft { out = blur(out, w, h, 0.9); for i in 0..<n { out[i] = min(max((out[i] - 0.5) * 2.2 + 0.5, 0), 1) } }
        return out
    }

    static func solve(_ m: [Double], _ v: [Double]) -> [Double]? {
        func det(_ a: [Double]) -> Double { a[0] * (a[4] * a[8] - a[5] * a[7]) - a[1] * (a[3] * a[8] - a[5] * a[6]) + a[2] * (a[3] * a[7] - a[4] * a[6]) }
        let all = det(m); guard abs(all) > 1e-18 else { return nil }
        return (0..<3).map { c in var n = m; for r in 0..<3 { n[r * 3 + c] = v[r] }; return det(n) / all }
    }
    private static func otsu(_ v: [Float]) -> Float {
        let low = v.min()!, high = v.max()!, span = max(high - low, 1e-6)
        var bins = [Double](repeating: 0, count: 256)
        for x in v { bins[min(255, Int((x - low) / span * 255))] += 1 }
        let all = Double(v.count), sum = bins.indices.reduce(0) { $0 + Double($1) * bins[$1] }
        var n = 0.0, s = 0.0, best = 0.0, at = 128
        for i in 0..<255 { n += bins[i]; s += Double(i) * bins[i]; guard n > 0, n < all else { continue }; let d = s / n - (sum - s) / (all - n), var2 = n * (all - n) * d * d; if var2 > best { best = var2; at = i } }
        return low + (Float(at) + 0.5) / 255 * span
    }
    /// Three boxes one after the other come close to a bell curve.
    static func blur(_ v: [Float], _ w: Int, _ h: Int, _ sigma: Double) -> [Float] {
        let r = max(1, Int((sqrt(4 * sigma * sigma + 1) - 1) / 2 + 0.5))
        var a = v, b = v
        func pass(_ from: [Float], _ to: inout [Float], _ lines: Int, _ length: Int, _ next: Int, _ step: Int, _ r: Int) {
            let r = min(r, length - 1); guard r > 0 else { to = from; return }
            from.withUnsafeBufferPointer { f in to.withUnsafeMutableBufferPointer { t in
                for l in 0..<lines {
                    let o = l * next; var sum: Float = 0, count: Float = 0
                    for i in 0...r { sum += f[o + i * step]; count += 1 }
                    for i in 0..<length {
                        t[o + i * step] = sum / count
                        if i + r + 1 < length { sum += f[o + (i + r + 1) * step]; count += 1 }
                        if i - r >= 0 { sum -= f[o + (i - r) * step]; count -= 1 }
                    }
                }
            } }
        }
        for _ in 0..<3 { pass(a, &b, h, w, w, 1, r); pass(b, &a, w, h, 1, w, r) }
        return a
    }

    // MARK: Letters

    /// Pieces of ink that hang together, and for every pixel the number of its piece.
    private static func blobs(_ ink: [Float], _ w: Int, _ h: Int, _ cut: Float) -> ([Blob], [Int32]) {
        var field = [Int32](repeating: 0, count: w * h), all: [Blob] = [], stack: [Int] = [], number: Int32 = 0
        for i in 0..<(w * h) where ink[i] > cut && field[i] == 0 {
            number += 1
            var b = Blob(x0: i % w, y0: i / w, x1: i % w, y1: i / w, area: 0, names: [number])
            stack.append(i); field[i] = number
            while let p = stack.popLast() {
                let x = p % w, y = p / w
                b.x0 = min(b.x0, x); b.x1 = max(b.x1, x); b.y0 = min(b.y0, y); b.y1 = max(b.y1, y); b.area += 1
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] { let nx = x + dx, ny = y + dy; if nx >= 0, nx < w, ny >= 0, ny < h { let q = ny * w + nx; if field[q] == 0, ink[q] > cut { field[q] = number; stack.append(q) } } }
            }
            all.append(b)
        }
        let top = Double(h) * edge / (1 + 2 * edge), bottom = Double(h) - top, tall = bottom - top
        // Specks, and what comes in from outside.
        all = all.filter { b in
            guard Double(b.area) > tall * tall * 0.0022, max(b.w, b.h) > 5 else { return false }
            let touches = b.x0 == 0 || b.x1 == w - 1 || b.y0 == 0 || b.y1 == h - 1, mid = Double(b.y0 + b.y1) / 2
            if touches, !(Double(b.y0) > 0 && Double(b.y1) < Double(h - 1) && Double(b.h) > tall * 0.6) { return false }
            return mid > top - tall * 0.12 && mid < bottom + tall * 0.12
        }
        // The next line, or a stroke under the text: whatever begins below the feet of the tall letters.
        let high = Double(all.map(\.h).max() ?? 0), letters = all.filter { Double($0.h) > high * 0.55 && Double($0.h) < tall * 1.5 }, feet = letters.map(\.y1).sorted(), heads = letters.map(\.y0).sorted()
        if letters.count > 2 { let foot = Double(feet[feet.count / 2]) - tall * 0.03; all.removeAll { Double($0.y0) > foot } }
        // Dots belong to what is below or above them.
        all.sort { $0.x0 < $1.x0 }
        var i = 0
        while i < all.count {
            var j = i + 1, joined = false
            while j < all.count {
                let a = all[i], b = all[j], over = min(a.x1, b.x1) - max(a.x0, b.x0) + 1, least = min(a.w, b.w), apart = max(a.y0, b.y0) > min(a.y1, b.y1) - 2, inside = b.x0 >= a.x0 && b.x1 <= a.x1 && b.y0 >= a.y0 && b.y1 <= a.y1
                let small = Double(min(a.h, b.h)) < 0.4 * Double(max(a.h, b.h)) || Double(max(a.h, b.h)) < tall * 0.35
                if inside || (apart && small && over > 0 && Double(over) > Double(least) * 0.5) { all[i] = a.with(b); all.remove(at: j); joined = true } else { j += 1 }
            }
            if !joined { i += 1 }
        }
        if letters.count > 2 { let head = heads[heads.count / 2]; all.removeAll { $0.y1 < head } }
        return (all.sorted { $0.x0 + $0.x1 < $1.x0 + $1.x1 }, field)
    }

    /// Only its own ink, with the soft rim around it. A neighbour that reaches into the box doesn't count.
    private static func shape(_ b: Blob, _ letters: Int, _ field: [Int32], _ ink: [Float], _ w: Int, _ h: Int) -> GlyphShape {
        let rim = 2, bx = max(0, b.x0 - rim), by = max(0, b.y0 - rim), bw = min(w, b.x1 + rim + 1) - bx, bh = min(h, b.y1 + rim + 1) - by
        var near = [Bool](repeating: false, count: bw * bh), own = [Float](repeating: 0, count: bw * bh)
        for y in b.y0...b.y1 { for x in b.x0...b.x1 where field[y * w + x] != 0 && b.names.contains(field[y * w + x]) {
            for j in max(by, y - rim)...min(by + bh - 1, y + rim) { for i in max(bx, x - rim)...min(bx + bw - 1, x + rim) { near[(j - by) * bw + i - bx] = true } }
        } }
        var x0 = bw, x1 = -1, y0 = bh, y1 = -1
        for y in 0..<bh { for x in 0..<bw where near[y * bw + x] { let v = ink[(y + by) * w + x + bx]; own[y * bw + x] = v; if v > 0.5 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } } }
        var s = GlyphShape(own, width: bw, box: x1 >= x0 && y1 >= y0 ? (x0, y0, x1 - x0 + 1, y1 - y0 + 1) : (0, 0, bw, bh), letters: letters)
        s.box = s.box.offsetBy(dx: Double(bx), dy: Double(by))
        return s
    }

    /// How wide letters usually are, compared with a capital's height.
    private static func usual(_ c: Character) -> Double {
        switch c { case "i", "l", "I", "|", "!", "'", ".", ",", ":", ";", "1", "j": 0.22; case "f", "t", "r", "J", "(", ")", "-": 0.42; case "m", "w", "M", "W", "@", "%": 1.0; case let x where x.isUppercase || x == "&": 0.74; default: 0.58 }
    }

    /// Gives each letter of the text its shape, and says how well that worked. Letters may touch, and specks may be left over.
    private static func match(_ blobs: [Blob], _ field: [Int32], _ text: String, _ ink: [Float], _ w: Int, _ h: Int) -> ([Part], Double) {
        let letters = text.filter { !$0.isWhitespace }.map { $0 }, m = blobs.count, n = letters.count
        guard m > 0, n > 0, m < 200, n < 200 else { return ([], .infinity) }
        func part(_ b: Blob, _ t: String) -> Part { Part(text: t, shape: shape(b, t.count, field, ink, w, h)) }
        let tall = Double(blobs.map(\.h).max()!), widths = letters.map { usual($0) * tall }
        // One size for all: how wide the letters here are compared with usual ones.
        let ratio = max(0.4, min(2.5, Double(blobs.reduce(0) { $0 + $1.w }) / widths.reduce(0, +)))
        // Letters that hang together may well be written so, but where they can be had apart, that is better. And what is much smaller, taller or wider than text can be isn't text.
        func judge(_ parts: [Part], _ cost: Double) -> Double {
            let high = Double(parts.map(\.shape.box.height).max() ?? 0) / size, alone = Double(parts.count { $0.text.count == 1 }) / Double(n)
            return cost / Double(n) + 0.6 * (1 - alone) + 0.8 * max(0, abs(log(ratio)) - 0.4) + 3 * max(0, 0.5 - high) + 2 * max(0, high - 1.2)
        }
        if m == n { let parts = zip(blobs, letters).map { part($0, String($1)) }; return (parts, judge(parts, zip(blobs, widths).reduce(0) { $0 + abs(log(Double($1.0.w) / ($1.1 * ratio))) })) }
        var cost = [[Double]](repeating: [Double](repeating: .infinity, count: n + 1), count: m + 1), from = [[(Int, Int)]](repeating: [(Int, Int)](repeating: (0, 0), count: n + 1), count: m + 1)
        cost[0][0] = 0
        for i in 0...m { for j in 0...n where cost[i][j] < .infinity {
            func go(_ a: Int, _ b: Int, _ c: Double) { if i + a <= m, j + b <= n, cost[i][j] + c < cost[i + a][j + b] { cost[i + a][j + b] = cost[i][j] + c; from[i + a][j + b] = (a, b) } }
            func fit(_ w: Int, _ k: Int) -> Double { let want = widths[j..<(j + k)].reduce(0, +) * ratio; return abs(log(Double(w) / want)) }
            if i < m {
                let b = blobs[i]
                go(1, 0, 0.7 + 2.5 * min(1, Double(b.h) / tall))
                for k in 1...max(1, min(12, n - j)) where j + k <= n { go(1, k, fit(b.w, k) + (k == 1 ? 0 : 0.25 + 0.1 * Double(k))) }
                if i + 1 < m, j < n { go(2, 1, fit(blobs[i].with(blobs[i + 1]).w, 1) + 0.8) }
            }
            if j < n { go(0, 1, 3) }
        } }
        guard cost[m][n] < .infinity else { return ([], .infinity) }
        var parts: [Part] = [], i = m, j = n
        while i > 0 || j > 0 {
            let (a, b) = from[i][j]
            if a > 0, b > 0 { let blob = a == 1 ? blobs[i - 1] : blobs[i - 2].with(blobs[i - 1]); parts.append(part(blob, String(letters[(j - b)..<j]))) }
            i -= a; j -= b
            if a == 0, b == 0 { return ([], .infinity) }
        }
        return (parts.reversed(), judge(parts, cost[m][n]))
    }
}

// MARK: Reading

public enum TextReader {
    public struct Line: Sendable, Hashable { public var text: String, corners: Corners, trust: Double, others: [String] = []
        public init(text: String, corners: Corners, trust: Double = 1, others: [String] = []) { self.text = text; self.corners = corners; self.trust = trust; self.others = others }
    }

    private static func ask(_ picture: CGImage) -> [Line] {
        let ask = VNRecognizeTextRequest()
        ask.recognitionLevel = .accurate; ask.usesLanguageCorrection = false; ask.recognitionLanguages = ["en-US", "de-DE", "fr-FR"]; ask.minimumTextHeight = 0
        do { try VNImageRequestHandler(cgImage: picture).perform([ask]) } catch {
            // On a very busy Mac the graphics or neural part may refuse. The processor can always do it.
            if let stages = try? ask.supportedComputeStageDevices { for (stage, devices) in stages { if let cpu = devices.first(where: { if case .cpu = $0 { true } else { false } }) { ask.setComputeDevice(cpu, for: stage) } } }
            try? VNImageRequestHandler(cgImage: picture).perform([ask])
        }
        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: 1 - p.y) }
        return (ask.results ?? []).compactMap { o in
            let all = o.topCandidates(4)
            guard let best = all.first else { return nil }
            return Line(text: best.string, corners: Corners(point(o.topLeft), point(o.topRight), point(o.bottomRight), point(o.bottomLeft)), trust: Double(best.confidence), others: all.dropFirst().map(\.string))
        }
    }

    /// All lines of text in a picture, on this Mac, without a connection.
    public static func lines(in image: CGImage) -> [Line] {
        let w = image.width, h = image.height
        // With some room around it, also letters that fill the whole picture are found.
        func look(_ room: Int, _ most: Double) -> [Line] {
            let scale = min(most / Double(max(w, h) + 2 * room), room > max(w, h) ? 1 : 3), pw = Int(Double(w + 2 * room) * scale), ph = Int(Double(h + 2 * room) * scale)
            guard let c = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return [] }
            c.setFillColor(edgeColour(image)); c.fill(CGRect(x: 0, y: 0, width: pw, height: ph)); c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: Double(room) * scale, y: Double(room) * scale, width: Double(w) * scale, height: Double(h) * scale))
            guard let picture = c.makeImage() else { return [] }
            func back(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * Double(pw) / scale - Double(room), y: p.y * Double(ph) / scale - Double(room)) }
            return ask(picture).map { l in var l = l; l.corners = Corners(back(l.corners.a), back(l.corners.b), back(l.corners.c), back(l.corners.d)); return l }
        }
        let big = max(w, h)
        for (room, most) in [(max(24, big / 4), Double(min(3200, max(big * 3 / 2 + 48, 900)))), (big / 8, 3200.0), (big * 3 / 2, 1600.0)] { let found = look(room, most); if !found.isEmpty { return found } }
        return []
    }

    /// The same line once more, big and straight. That often corrects a letter and the frame.
    static func again(_ line: Line, _ picture: Pixels) -> Line? {
        var c = line.corners
        // Found upside down: nobody holds a sign like that, and H, O and N read both ways.
        if c.b.x < c.a.x, abs(c.b.x - c.a.x) > abs(c.b.y - c.a.y) { c = Corners(c.c, c.d, c.a, c.b) }
        guard c.height > 4, c.width > 4 else { return nil }
        let whole = c.grown(x: min(0.9 * c.height / c.width, 3), y: 0.7), scale = min(130 / c.height, 3000 / max(whole.width, 1)), w = max(16, Int(whole.width * scale)), h = max(16, Int(whole.height * scale))
        guard let image = Lettering.straight(picture, whole, w, h).image(w, h) else { return nil }
        let map = whole.map, middle = CGPoint(x: 0.5, y: 0.5)
        // Whatever lies in the middle is the one that was meant.
        guard let best = ask(image).filter({ $0.corners.box.contains(middle) }).max(by: { $0.corners.width * $0.corners.height < $1.corners.width * $1.corners.height }) else { return nil }
        func back(_ p: CGPoint) -> CGPoint { map(p.x, p.y) }
        return Line(text: best.text, corners: Corners(back(best.corners.a), back(best.corners.b), back(best.corners.c), back(best.corners.d)), trust: best.trust, others: best.others)
    }

    /// The letters of a line, cut out in every way that may be right. `sure`: somebody has typed the text, so nothing else is tried.
    public static func readings(_ line: Line, _ picture: Pixels, sure: Bool = false) -> [Lettering] {
        var ways: [(String, Corners)] = [], known = Set<String>()
        func add(_ text: String, _ c: Corners) { if known.insert("\(text.filter { !$0.isWhitespace })|\(Int(c.a.x / 3)),\(Int(c.a.y / 3)),\(Int(c.c.x / 3)),\(Int(c.c.y / 3))").inserted { ways.append((text, c)) } }
        let second = again(line, picture)
        let first = line.corners.b.x < line.corners.a.x ? nil : line
        for l in [first, second].compactMap({ $0 }) { add(sure ? line.text : l.text, l.corners) }
        if ways.isEmpty { add(line.text, line.corners) }
        if !sure, let l = second ?? first {
            let length = l.text.filter { !$0.isWhitespace }.count
            for o in (l.others + [first?.text, second?.text].compactMap { $0 }).prefix(4) where abs(o.filter { !$0.isWhitespace }.count - length) <= 2 { add(o, l.corners) }
        }
        var all = ways.prefix(5).flatMap { Lettering.readings(picture, $1, text: $0, trust: line.trust) }.filter { !$0.parts.isEmpty }
        // Where the letters were cut out badly although another way worked, comparing them with every font would only take time.
        let fits = all.map(\.misfit).sorted()
        guard let best = fits.first else { return [] }
        for i in all.indices { all[i].worse = all[i].misfit - best }
        return all.count <= 6 ? all.filter { $0.misfit < best + 1.5 } : Array(all.filter { $0.misfit <= min(max(best + 0.5, Lettering.fits), fits[min(13, fits.count - 1)]) }.prefix(16))
    }

    private static func edgeColour(_ image: CGImage) -> CGColor {
        let n = 16
        var bytes = [UInt8](repeating: 255, count: n * n * 4)
        bytes.withUnsafeMutableBytes { b in
            guard let c = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            c.interpolationQuality = .medium; c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: n, height: n)); c.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        var sums = [0, 0, 0], count = 0
        for y in 0..<n { for x in 0..<n where x == 0 || y == 0 || x == n - 1 || y == n - 1 { for k in 0..<3 { sums[k] += Int(bytes[(y * n + x) * 4 + k]) }; count += 1 } }
        return CGColor(srgbRed: Double(sums[0]) / Double(count) / 255, green: Double(sums[1]) / Double(count) / 255, blue: Double(sums[2]) / Double(count) / 255, alpha: 1)
    }
}

extension [Float] {
    /// Red, green and blue in rows, as a picture.
    func image(_ w: Int, _ h: Int) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) { for k in 0..<3 { bytes[i * 4 + k] = UInt8(Swift.min(Swift.max(self[i * 3 + k], 0), 1) * 255) } }
        return CGDataProvider(data: Data(bytes) as CFData).flatMap { CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent) }
    }
}
