import Foundation; import ImageIO; import CoreGraphics; import CoreText
// known <bench> <folder with pictures> <model> <out>: the letters of fonts that are only known from pictures, averaged over all pictures of each.
let A = CommandLine.arguments, bench = A[1], folder = A[2], model = LetterModel(try Data(contentsOf: URL(fileURLWithPath: A[3])))!, out = A[4]
let test = Set(try String(contentsOfFile: bench + "/quick1200.txt", encoding: .utf8).split(whereSeparator: \.isNewline).map { Int($0)! })
struct Row { let id: Int, title: String, text: String, quad: Corners, px: Double }
var rows: [Row] = []
for l in try String(contentsOfFile: bench + "/labels.jsonl", encoding: .utf8).split(separator: "\n") {
    let o = try JSONSerialization.jsonObject(with: Data(l.utf8)) as! [String: Any], id = o["id"] as! Int
    guard !test.contains(id), o["source"] as! String != "Google Fonts", true else { continue }
    var q = o["ink_quad"] as? [[Double]] ?? []
    if q.isEmpty, let b = o["ink_box"] as? [NSNumber], b.count == 4 { let v = b.map(\.doubleValue); q = [[v[0], v[1]], [v[2], v[1]], [v[2], v[3]], [v[0], v[3]]] }
    guard q.count == 4 else { continue }
    func p(_ i: Int) -> CGPoint { CGPoint(x: q[i][0], y: q[i][1]) }
    rows.append(Row(id: id, title: o["title"] as! String, text: o["text"] as! String, quad: Corners(p(0), p(1), p(2), p(3)), px: (o["font_px"] as! NSNumber).doubleValue))
}
let titles = Array(Set(rows.map(\.title))).sorted(), at = Dictionary(uniqueKeysWithValues: titles.enumerated().map { ($1, $0) })
print(rows.count, "pictures of", titles.count, "fonts")
/// One letter from one picture, in parts of the font's size.
struct Seen { let ink: [UInt8], x: Double, bottom: Double, width: Double, height: Double, advance: Double? }
var seen = [[Int: [Seen]]](repeating: [:], count: titles.count); let lock = NSLock(); nonisolated(unsafe) var bad = 0
let standing = Set("ABCDEFGHIKLMNPRSTUVWXYZabcdefhiklmnorstuvwxz0123456789&!?%")
DispatchQueue.concurrentPerform(iterations: rows.count) { k in autoreleasepool {
    let r = rows[k], u = URL(fileURLWithPath: String(format: "%@/%05d.jpg", folder, r.id))
    guard let im = CGImageSourceCreateWithURL(u as CFURL, nil).flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }), let p = Pixels(im), let l = Lettering(p, r.quad, text: r.text) else { lock.lock(); bad += 1; lock.unlock(); return }
    let em = r.px * Lettering.size / r.quad.height
    let feet = l.parts.filter { $0.text.count == 1 && standing.contains($0.text.first!) }.map { $0.shape.box.maxY }.sorted()
    guard em > 10, !feet.isEmpty else { return }
    let base = feet[feet.count / 2]; var new: [(Int, Seen)] = []
    for (i, q) in l.parts.enumerated() where q.text.count == 1 {
        guard let c = FontShapes.place[q.text.first!] else { continue }
        let b = q.shape.box, next = i + 1 < l.parts.count && l.parts[i + 1].text.count == 1 ? l.parts[i + 1].shape.box.minX : nil
        new.append((c, Seen(ink: q.shape.ink, x: b.minX / em, bottom: (base - b.maxY) / em, width: b.width / em, height: b.height / em, advance: next.map { ($0 - b.minX) / em })))
    }
    lock.lock(); for (c, s) in new { seen[at[r.title]!][c, default: []].append(s) }; lock.unlock()
} }
func apart(_ a: [UInt8], _ b: [UInt8]) -> Double { var s = 0; for i in a.indices { let d = Int(a[i]) - Int(b[i]); s += d * d }; return Double(s) / Double(a.count) / 65025 }
func median(_ v: [Double]) -> Double { let v = v.sorted(); return v[v.count / 2] }
var bytes = Data(), letters: [Int] = []
for f in titles.indices {
    var entry = [UInt8](repeating: 0, count: FontIndex.stride), n = 0
    for (c, all) in seen[f] {
        // The one most others look like, and what is close to it. A letter that was cut out badly stays out.
        let middle = all.min { a, b in median(all.map { apart(a.ink, $0.ink) }) < median(all.map { apart(b.ink, $0.ink) }) }!
        let good = all.filter { apart(middle.ink, $0.ink) < 0.05 && abs(log($0.width / $0.height) - log(middle.width / middle.height)) < 0.15 }
        guard good.count * 2 >= all.count || all.count < 3 else { continue }
        let ink = middle.ink.indices.map { i in UInt8(good.reduce(0) { $0 + Int($1.ink[i]) } / good.count) }
        let l = model.letters[c], y = model.numbers(ink, c), o = c * FontIndex.one
        for k in 0..<LetterModel.size { entry[o + k / 2] |= UInt8(min(15, max(0, ((y[k] - l.middle[k]) / l.step[k] + 7.5).rounded()))) << (k % 2 == 0 ? 0 : 4) }
        func small(_ v: Double, _ least: Double) -> UInt8 { UInt8(min(255, max(least, (v * 100).rounded()))) }
        let w = median(good.map(\.width)), h = median(good.map(\.height)), a = good.compactMap(\.advance)
        entry[o + FontIndex.codes] = small(0.6, 0); entry[o + FontIndex.codes + 1] = small(median(good.map(\.bottom)) + 1, 0); entry[o + FontIndex.codes + 2] = small(w, 1); entry[o + FontIndex.codes + 3] = small(h, 1)
        entry[o + FontIndex.codes + 4] = small(a.isEmpty ? w + 0.06 : median(a), 0); n += 1
    }
    bytes.append(contentsOf: entry); letters.append(n)
}
try bytes.write(to: URL(fileURLWithPath: out + ".idx")); try titles.joined(separator: "\n").write(toFile: out + ".txt", atomically: true, encoding: .utf8)
print("unreadable", bad, "letters per font", letters.sorted()[letters.count / 10], median(letters.map(Double.init)), "bytes", bytes.count)
