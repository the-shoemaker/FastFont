import Foundation; import ImageIO; import CoreGraphics; import CoreText
// dbg <pictures> <model> <file> <text regex> <postscript name or path>
let A = CommandLine.arguments, m = LetterModel(try Data(contentsOf: URL(fileURLWithPath: A[2])))!, M = FontMatcher(m), rx = try Regex(A[4])
let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: A[1] + "/" + A[3]) as CFURL, nil)!, im = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 4000] as CFDictionary)!, p = Pixels(im)!
let l = TextReader.lines(in: im).filter { $0.text.contains(rx) }.max { $0.corners.height < $1.corners.height }!, rs = TextReader.readings(l, p)
let ds = CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: A[5]) as CFURL) as! [CTFontDescriptor], font = CTFontCreateWithFontDescriptor(ds[Int(A.count > 6 ? A[6] : "0")!], 200, nil)
print(CTFontCopyFullName(font))
for r in rs { print(r.text, r.isTilted, String(format: "misfit %.2f whole %.2f", r.misfit, M.distance([r], font)))
    let c = CTFontCreateCopyWithAttributes(font, FontShapes.em, nil, nil)
    print("  ", r.parts.map { q in let d = q.text.count == 1 ? FontShapes.draw(c, q.text.first!) : nil; guard let d, let i = FontShapes.place[q.text.first!] else { return q.text + ":-" }; let x = m.numbers(q.shape.ink, i), y = m.numbers(d.shape.ink, i); let e = zip(x, y).reduce(Float(0)) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) } / 32; return String(format: "%@ %.1f a%.2f", q.text, e, q.shape.aspect - d.shape.aspect) }.joined(separator: " | ")) }
