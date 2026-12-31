import Foundation; import ImageIO; import CoreGraphics; import UniformTypeIdentifiers
// dump <pictures> <truth> <out.png> <name part>...  : strips and their ink, one above the other
let A = CommandLine.arguments, parts = Array(A.dropFirst(4))
let wants = try String(contentsOfFile: A[2], encoding: .utf8).split(separator: "\n").map { l in let p = l.split(separator: "|", maxSplits: 2).map(String.init); return (p[0], try Regex(p[1]).ignoresCase()) }
var rows: [CGImage] = []
for file in try FileManager.default.contentsOfDirectory(atPath: A[1]).sorted() where parts.contains(where: file.hasPrefix) {
    guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: A[1] + "/" + file) as CFURL, nil), let im = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 4000] as CFDictionary), let p = Pixels(im) else { continue }
    let lines = TextReader.lines(in: im)
    for w in wants where file.hasPrefix(w.0) {
        guard let l = lines.filter({ $0.text.contains(w.1) }).max(by: { $0.corners.height < $1.corners.height }) else { continue }
        let r = TextReader.readings(l, p); print(file, l.text, r.map { "\($0.text):\($0.parts.count)\($0.isTilted ? "t" : ""):\(String(format: "%.2f", $0.misfit))" })
        var picks = [r.first].compactMap { $0 }; if let t = r.first(where: \.isTilted) { picks.append(t) }
        for q in picks { if let a = q.strip(p) { rows.append(a) }
            var rgb = [Float](repeating: 0, count: q.width * q.height * 3); for i in 0..<(q.width * q.height) { for k in 0..<3 { rgb[i * 3 + k] = 1 - q.ink[i] } }
            for b in q.parts { let x0 = Int(b.shape.box.minX), x1 = min(q.width - 1, Int(b.shape.box.maxX)), y0 = Int(b.shape.box.minY), y1 = min(q.height - 1, Int(b.shape.box.maxY)); for x in x0...x1 { for y in [y0, y1] { rgb[(y * q.width + x) * 3 + 1] = 0; rgb[(y * q.width + x) * 3 + 2] = 0; rgb[(y * q.width + x) * 3] = 1 } }; for y in y0...y1 { for x in [x0, x1] { rgb[(y * q.width + x) * 3 + 1] = 0; rgb[(y * q.width + x) * 3 + 2] = 0; rgb[(y * q.width + x) * 3] = 1 } } }
            if let a = rgb.image(q.width, q.height) { rows.append(a) } }
    }
}
let W = 1500, h = rows.reduce(0) { $0 + min($1.height, $1.height * W / $1.width) + 4 }
let c = CGContext(data: nil, width: W, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
c.setFillColor(gray: 0.5, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: W, height: h)); var y = h
for r in rows { let k = min(1, Double(W) / Double(r.width)), hh = Int(Double(r.height) * k); y -= hh + 4; c.draw(r, in: CGRect(x: 0, y: y, width: Int(Double(r.width) * k), height: hh)) }
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: A[3]) as CFURL, UTType.png.identifier as CFString, 1, nil)!; CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
