import Foundation; import ImageIO; import CoreGraphics
// spot <library> <Resources/Finder> <google cache> <pictures> [name part]
setvbuf(stdout, nil, _IOLBF, 0)
let A = CommandLine.arguments, lib = URL(fileURLWithPath: A[1]), res = URL(fileURLWithPath: A[2])
let store = LibraryStore(folder: lib.appendingPathComponent("Data")), loaded = try await store.load()
let model = try Data(contentsOf: res.appendingPathComponent("letters.model")), names = try Data(contentsOf: res.appendingPathComponent("google.txt")), letters = try NSData(contentsOf: res.appendingPathComponent("google.letters.xz")).decompressed(using: .lzma) as Data
let service = GoogleFontsService(cache: URL(fileURLWithPath: A[3])), catalog = await service.saved()
let families = Dictionary((catalog?.families ?? []).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
let spotter = FontSpotter(model: model, google: FontSpotter.Google(names: names, letters: letters), elsewhere: FontSpotter.Elsewhere(names: try Data(contentsOf: res.appendingPathComponent("sold.txt")), letters: try NSData(contentsOf: res.appendingPathComponent("sold.letters.xz")).decompressed(using: .lzma) as Data), previews: GooglePreviews(folder: URL(fileURLWithPath: A[3]).appendingPathComponent("Previews")), cache: lib.appendingPathComponent("Cache/Letters-1"))!
let system = FontScanner.all(in: FontSource(name: "macOS", rootURL: URL(fileURLWithPath: "/System/Library/Fonts"))).filter { $0.health == .valid && !$0.family.hasPrefix(".") }
await spotter.learn(loaded.faces + system) { _ in }
print("# knows", await spotter.knows, "google", families.count)
func name(_ f: FontSpotter.Font) -> String { switch f { case .own(let f): f.fullName; case .google(let f, let s): "g:\(f) \(s)"; case .offer(let o): "s:" + o.name } }
// wild: every line of truth.txt, "name part|text|families". One picture can count for several lines of text.
struct Want { let part: String, text: Regex<AnyRegexOutput>, family: Regex<AnyRegexOutput>, raw: String }
let wants = try String(contentsOfFile: A[5], encoding: .utf8).split(separator: "\n").map { l in let p = l.split(separator: "|", maxSplits: 2).map(String.init); return Want(part: p[0], text: try Regex(p[1]).ignoresCase(), family: try Regex(p[2]).ignoresCase(), raw: String(l)) }
let only = A.count > 6 ? A[6] : ""
var places: [Int] = [], misses: [String] = [], sum = 0.0
var linesOf: [String: (Pixels, [TextReader.Line])] = [:]
for file in try FileManager.default.contentsOfDirectory(atPath: A[4]).sorted() where file.hasSuffix(".jpg") && wants.contains(where: { file.hasPrefix($0.part) }) && (only.isEmpty || file.hasPrefix(only)) {
    guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: A[4] + "/" + file) as CFURL, nil), let im = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 4000] as CFDictionary), let p = Pixels(im) else { continue }
    let lines = TextReader.lines(in: im)
    for w in wants where file.hasPrefix(w.part) {
        guard let l = lines.filter({ $0.text.contains(w.text) }).max(by: { $0.corners.height < $1.corners.height }) else { continue }
        let t = Date(), r = TextReader.readings(l, p), t1 = Date(), f = await spotter.find(r, families: families, limit: 40), t2 = Date(); sum += t2.timeIntervalSince(t)
        let all = (f.own + f.google).sorted { $0.distance < $1.distance }
        let at = all.firstIndex { name($0.font).contains(w.family) || $0.more.contains { name($0).contains(w.family) } }; places.append(at ?? 999)
        let own = all.first { name($0.font).contains(w.family) }
        print("\(at.map { "\($0 + 1)" } ?? "-")\t\(file) “\(l.text)” h\(Int(l.corners.height)) parts \(f.reading?.parts.count ?? 0) ways \(r.count) \(Int(t1.timeIntervalSince(t) * 1000))+\(Int(t2.timeIntervalSince(t1) * 1000)) ms | right \(own.map { "\(name($0.font)) \(String(format: "%.2f", $0.distance)) \($0.closeness)" } ?? "none") | \(f.elsewhere.first.map { "\(name($0.font)) \(String(format: "%.2f", $0.distance)) \($0.closeness)" } ?? "") | \(all.prefix(4).map { "\(name($0.font)) \(String(format: "%.2f", $0.distance)) \($0.closeness)" }.joined(separator: " ; "))")
    }
}
print("SUM of \(places.count): first \(places.filter { $0 < 1 }.count), five \(places.filter { $0 < 5 }.count), twelve \(places.filter { $0 < 12 }.count), seconds \(sum / Double(max(1, places.count)))")
