import Foundation; import ImageIO; import CoreGraphics; import CoreText
// eval <bench> <gf> <model> <google idx> <known prefix> <out.jsonl>
let A = CommandLine.arguments, bench = A[1], gf = A[2], model = LetterModel(try Data(contentsOf: URL(fileURLWithPath: A[3])))!
let files = try FileManager.default.contentsOfDirectory(atPath: gf).filter { $0.hasSuffix(".ttf") }.sorted(), slugs = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: gf + "/../slugs.json"))) as! [String: String]
let fam = files.map { f in slugs[String(f[..<f.lastIndex(of: "-")!])]! }
let google = FontIndex(try Data(contentsOf: URL(fileURLWithPath: A[4]))), known = FontIndex(try Data(contentsOf: URL(fileURLWithPath: A[5] + ".idx")), isPartial: true), titles = try String(contentsOfFile: A[5] + ".txt", encoding: .utf8).components(separatedBy: "\n")
var label: [Int: [String: Any]] = [:]
for l in try String(contentsOfFile: bench + "/labels.jsonl", encoding: .utf8).split(separator: "\n") { let o = try JSONSerialization.jsonObject(with: Data(l.utf8)) as! [String: Any]; label[o["id"] as! Int] = o }
let ids = try String(contentsOfFile: bench + "/quick1200.txt", encoding: .utf8).split(whereSeparator: \.isNewline).map { Int($0)! }.filter { A.count < 8 || $0 % Int(A[7])! == 0 }
let M = FontMatcher(model); nonisolated(unsafe) var lines: [String] = []; let L = NSLock()
nonisolated(unsafe) var fonts: [Int: CTFont] = [:]
func font(_ i: Int) -> CTFont? { L.lock(); let f = fonts[i]; L.unlock(); if let f { return f }; guard let d = try? Data(contentsOf: URL(fileURLWithPath: gf + "/" + files[i])), let ds = CTFontManagerCreateFontDescriptorsFromData(d as CFData) as? [CTFontDescriptor], let o = ds.first else { return nil }; let g = CTFontCreateWithFontDescriptor(o, 128, nil); L.lock(); fonts[i] = g; L.unlock(); return g }
DispatchQueue.concurrentPerform(iterations: ids.count) { k in autoreleasepool {
    let i = ids[k], o = label[i]!; var js: [String: Any] = ["id": i, "title": o["title"]!, "source": o["source"]!, "text": o["text"]!]
    if let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: String(format: "%@/img/%05d.jpg", bench, i)) as CFURL, nil), let im = CGImageSourceCreateImageAtIndex(s, 0, nil), let p = Pixels(im), let b = TextReader.lines(in: im).max(by: { $0.corners.height * $0.corners.width.squareRoot() < $1.corners.height * $1.corners.width.squareRoot() }) {
        js["read"] = b.text; let r = TextReader.readings(b, p)
        let hits = M.search(r, in: [google, known]), few = FontMatcher.promising(hits, r); js["parts"] = few.first?.parts.count ?? 0
        js["known"] = hits.filter { $0.index == 1 }.prefix(25).map { [titles[$0.font], $0.distance] as [Any] }
        var n: [String: Int] = [:], best: [String: Double] = [:], raw: [String: Double] = [:]
        for h in hits where h.index == 0 { let f = fam[h.font]; if n[f] == nil && n.count >= 40 { continue }; if n[f] ?? 0 >= 3 { continue }; n[f, default: 0] += 1; raw[f] = min(raw[f] ?? .infinity, h.distance); if let c = font(h.font) { best[f] = min(best[f] ?? .infinity, M.distance(few, c)) } }
        js["google"] = best.sorted { $0.value < $1.value }.prefix(25).map { [$0.key, $0.value, raw[$0.key]!] as [Any] }
    }
    let s = String(data: try! JSONSerialization.data(withJSONObject: js), encoding: .utf8)!; L.lock(); lines.append(s); L.unlock()
} }
try lines.joined(separator: "\n").write(toFile: A[6], atomically: true, encoding: .utf8); print("done")
